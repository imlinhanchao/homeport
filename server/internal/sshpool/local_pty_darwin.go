//go:build darwin

package sshpool

import (
	"bytes"
	"errors"
	"fmt"
	"io"
	"os"
	"os/exec"
	"syscall"
	"unsafe"

	"golang.org/x/sys/unix"
)

type localPTYProcess struct {
	rwc    io.ReadWriteCloser
	resize func(cols, rows int) error
	wait   func() int
	kill   func()
}

func pickUnixShell() string {
	if sh := os.Getenv("SHELL"); sh != "" {
		if _, err := os.Stat(sh); err == nil {
			return sh
		}
	}
	for _, candidate := range []string{"/bin/zsh", "/bin/bash", "/bin/sh"} {
		if _, err := os.Stat(candidate); err == nil {
			return candidate
		}
	}
	return "/bin/sh"
}

func startLocalPTY(cols, rows int) (*localPTYProcess, error) {
	master, err := os.OpenFile("/dev/ptmx", os.O_RDWR, 0)
	if err != nil {
		return nil, fmt.Errorf("open /dev/ptmx: %w", err)
	}

	fd := int(master.Fd())
	if err := unix.IoctlSetInt(fd, unix.TIOCPTYGRANT, 0); err != nil {
		_ = master.Close()
		return nil, fmt.Errorf("TIOCPTYGRANT: %w", err)
	}
	if err := unix.IoctlSetInt(fd, unix.TIOCPTYUNLK, 0); err != nil {
		_ = master.Close()
		return nil, fmt.Errorf("TIOCPTYUNLK: %w", err)
	}
	var nameBuf [128]byte
	if _, _, errno := syscall.Syscall(syscall.SYS_IOCTL, uintptr(fd), uintptr(unix.TIOCPTYGNAME), uintptr(unsafe.Pointer(&nameBuf[0]))); errno != 0 {
		_ = master.Close()
		return nil, fmt.Errorf("TIOCPTYGNAME: %w", errno)
	}
	if idx := bytes.IndexByte(nameBuf[:], 0); idx >= 0 {
		slavePath := string(nameBuf[:idx])
		_ = unix.IoctlSetWinsize(fd, unix.TIOCSWINSZ, &unix.Winsize{
			Row: uint16(rows),
			Col: uint16(cols),
		})
		slave, err := os.OpenFile(slavePath, os.O_RDWR|syscall.O_NOCTTY, 0)
		if err != nil {
			_ = master.Close()
			return nil, fmt.Errorf("open %s: %w", slavePath, err)
		}

		sh := pickUnixShell()
		cmd := exec.Command(sh, "-l")
		if home, err := os.UserHomeDir(); err == nil && home != "" {
			cmd.Dir = home
		}
		cmd.Env = append(os.Environ(), "TERM=xterm-256color")
		cmd.Stdin = slave
		cmd.Stdout = slave
		cmd.Stderr = slave
		cmd.SysProcAttr = &syscall.SysProcAttr{
			Setsid:  true,
			Setctty: true,
			Ctty:    0,
		}

		if err := cmd.Start(); err != nil {
			_ = slave.Close()
			_ = master.Close()
			return nil, fmt.Errorf("start local shell %s: %w", sh, err)
		}
		_ = slave.Close()

		return &localPTYProcess{
			rwc: master,
			resize: func(c, r int) error {
				if c <= 0 || r <= 0 {
					return nil
				}
				return unix.IoctlSetWinsize(int(master.Fd()), unix.TIOCSWINSZ, &unix.Winsize{
					Row: uint16(r),
					Col: uint16(c),
				})
			},
			wait: func() int {
				err := cmd.Wait()
				_ = master.Close()
				if err != nil {
					var ee *exec.ExitError
					if errors.As(err, &ee) {
						return ee.ExitCode()
					}
				}
				return 0
			},
			kill: func() {
				if cmd.Process != nil {
					_ = cmd.Process.Kill()
				}
				_ = master.Close()
			},
		}, nil
	}
	_ = master.Close()
	return nil, errors.New("invalid pty name")
}
