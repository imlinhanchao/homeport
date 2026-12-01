//go:build !linux && !darwin

package sshpool

import (
	"errors"
	"io"
	"os"
	"os/exec"
)

type localPTYProcess struct {
	rwc    io.ReadWriteCloser
	resize func(cols, rows int) error
	wait   func() int
	kill   func()
}

type pipeRWC struct {
	io.ReadCloser
	io.WriteCloser
}

func (p *pipeRWC) Close() error {
	_ = p.WriteCloser.Close()
	return p.ReadCloser.Close()
}

func startLocalPTY(cols, rows int) (*localPTYProcess, error) {
	sh := "powershell.exe"
	args := []string{"-NoLogo"}
	if _, err := exec.LookPath(sh); err != nil {
		sh = "cmd.exe"
		args = nil
	}
	cmd := exec.Command(sh, args...)
	if home, err := os.UserHomeDir(); err == nil && home != "" {
		cmd.Dir = home
	}
	stdin, err := cmd.StdinPipe()
	if err != nil {
		return nil, err
	}
	stdout, err := cmd.StdoutPipe()
	if err != nil {
		return nil, err
	}
	cmd.Stderr = cmd.Stdout
	if err := cmd.Start(); err != nil {
		return nil, err
	}
	rwc := &pipeRWC{ReadCloser: stdout, WriteCloser: stdin}
	return &localPTYProcess{
		rwc:    rwc,
		resize: func(int, int) error { return nil },
		wait: func() int {
			err := cmd.Wait()
			_ = rwc.Close()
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
			_ = rwc.Close()
		},
	}, nil
}
