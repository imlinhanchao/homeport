package sshpool

import (
	"bytes"
	"context"
	"errors"
	"fmt"
	"io"
	"strings"
	"time"

	"golang.org/x/crypto/ssh"
	"server-master/internal/store"
)

const maxCommandOutputBytes = 256 * 1024

// ExecResult contains stdout/stderr output and exit status from a remote command execution.
type ExecResult struct {
	Output     string `json:"output"`
	ExitCode   int    `json:"exit_code"`
	Truncated  bool   `json:"truncated"`
	DurationMs int64  `json:"duration_ms"`
}

type limitedBuffer struct {
	buf       bytes.Buffer
	limit     int
	truncated bool
}

func (l *limitedBuffer) Write(p []byte) (int, error) {
	if l.buf.Len() >= l.limit {
		l.truncated = true
		return len(p), nil
	}
	remain := l.limit - l.buf.Len()
	if len(p) > remain {
		l.buf.Write(p[:remain])
		l.truncated = true
		return len(p), nil
	}
	return l.buf.Write(p)
}

// RunCommand executes a shell command on the target server (local direct or via SSH) with timeout, output capping, and safe sudo -S injection.
func (p *Pool) RunCommand(ctx context.Context, serverID, command string, timeout time.Duration, useSudo bool) (*ExecResult, error) {
	if srv, isLocal, err := p.getLocalServer(serverID); err != nil {
		return nil, err
	} else if isLocal {
		return p.runLocalCommand(ctx, srv, command, timeout, useSudo)
	}
	if timeout <= 0 {
		timeout = 30 * time.Second
	}
	ctx, cancel := context.WithTimeout(ctx, timeout)
	defer cancel()

	client, err := p.GetClient(ctx, serverID)
	if err != nil {
		return nil, err
	}

	sess, err := client.NewSession()
	if err != nil {
		// Stale connection retry once
		p.Invalidate(serverID)
		client, err = p.GetClient(ctx, serverID)
		if err != nil {
			return nil, err
		}
		sess, err = client.NewSession()
		if err != nil {
			return nil, fmt.Errorf("create ssh session: %w", err)
		}
	}
	defer sess.Close()

	outBuf := &limitedBuffer{limit: maxCommandOutputBytes}
	sess.Stdout = outBuf
	sess.Stderr = outBuf

	finalCmd := command
	if useSudo {
		srv, _, sec, err := p.GetCredentialSecret(serverID)
		if err != nil {
			return nil, err
		}
		if srv != nil && store.EffectiveOSType(*srv) == "windows" {
			// Windows OpenSSH runs commands directly in PowerShell/CMD without POSIX sudo.
			finalCmd = command
		} else {
			escaped := strings.ReplaceAll(command, `'`, `'\''`)
			if sec.SudoPassword != "" {
				finalCmd = fmt.Sprintf("sudo -S -p '' sh -c '%s'", escaped)
				sess.Stdin = strings.NewReader(sec.SudoPassword + "\n")
			} else {
				finalCmd = fmt.Sprintf("sudo -n sh -c '%s'", escaped)
			}
		}
	}

	start := time.Now()
	done := make(chan error, 1)
	go func() {
		done <- sess.Run(finalCmd)
	}()

	var runErr error
	select {
	case <-ctx.Done():
		_ = sess.Signal(ssh.SIGKILL)
		_ = sess.Close()
		return &ExecResult{
			Output:     outBuf.buf.String() + "\n[command timed out]",
			ExitCode:   124,
			Truncated:  outBuf.truncated,
			DurationMs: time.Since(start).Milliseconds(),
		}, ctx.Err()
	case runErr = <-done:
	}

	exitCode := 0
	if runErr != nil {
		var exitErr *ssh.ExitError
		if errors.As(runErr, &exitErr) {
			exitCode = exitErr.ExitStatus()
		} else if !errors.Is(runErr, io.EOF) {
			return &ExecResult{
				Output:     outBuf.buf.String(),
				ExitCode:   -1,
				Truncated:  outBuf.truncated,
				DurationMs: time.Since(start).Milliseconds(),
			}, runErr
		}
	}

	return &ExecResult{
		Output:     outBuf.buf.String(),
		ExitCode:   exitCode,
		Truncated:  outBuf.truncated,
		DurationMs: time.Since(start).Milliseconds(),
	}, nil
}
