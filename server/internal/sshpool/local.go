package sshpool

import (
	"context"
	"errors"
	"fmt"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"sort"
	"strings"
	"time"

	"server-master/internal/store"
)

// GetServerRecord returns the stored server record for a server ID.
func (p *Pool) GetServerRecord(serverID string) (*store.Server, error) {
	return p.st.GetServer(serverID)
}

func (p *Pool) getLocalServer(serverID string) (*store.Server, bool, error) {
	srv, err := p.st.GetServer(serverID)
	if err != nil {
		return nil, false, err
	}
	if srv == nil {
		return nil, false, fmt.Errorf("server not found: %s", serverID)
	}
	return srv, srv.IsLocal, nil
}

// TestLocalConnection verifies local command execution latency and returns local OS metadata.
func (p *Pool) TestLocalConnection(ctx context.Context) (int64, string, error) {
	start := time.Now()
	var cmd *exec.Cmd
	if runtime.GOOS == "windows" {
		cmd = exec.CommandContext(ctx, "cmd.exe", "/C", "ver")
	} else {
		cmd = exec.CommandContext(ctx, "uname", "-srm")
	}
	out, err := cmd.CombinedOutput()
	latencyMs := time.Since(start).Milliseconds()
	if err != nil {
		return latencyMs, "", err
	}
	label := strings.TrimSpace(string(out))
	if label == "" {
		label = runtime.GOOS + "/" + runtime.GOARCH
	}
	return latencyMs, label + " (Local Direct)", nil
}

func (p *Pool) runLocalCommand(ctx context.Context, srv *store.Server, command string, timeout time.Duration, useSudo bool) (*ExecResult, error) {
	if timeout <= 0 {
		timeout = 30 * time.Second
	}
	ctx, cancel := context.WithTimeout(ctx, timeout)
	defer cancel()

	var cmd *exec.Cmd
	if runtime.GOOS == "windows" {
		cmd = exec.CommandContext(ctx, "cmd.exe", "/C", command)
	} else {
		finalCmd := command
		var stdinReader io.Reader
		if useSudo && os.Geteuid() != 0 {
			escaped := strings.ReplaceAll(command, `'`, `'\''`)
			var sudoPass string
			if srv != nil && srv.CredentialID != "" {
				if _, _, sec, err := p.GetCredentialSecret(srv.ID); err == nil && sec != nil {
					sudoPass = sec.SudoPassword
				}
			}
			if sudoPass != "" {
				finalCmd = fmt.Sprintf("sudo -S -p '' sh -c '%s'", escaped)
				stdinReader = strings.NewReader(sudoPass + "\n")
			} else {
				finalCmd = fmt.Sprintf("sudo -n sh -c '%s'", escaped)
			}
		}
		cmd = exec.CommandContext(ctx, "sh", "-c", finalCmd)
		if stdinReader != nil {
			cmd.Stdin = stdinReader
		}
	}

	outBuf := &limitedBuffer{limit: maxCommandOutputBytes}
	cmd.Stdout = outBuf
	cmd.Stderr = outBuf

	start := time.Now()
	err := cmd.Run()
	if errors.Is(ctx.Err(), context.DeadlineExceeded) {
		return &ExecResult{
			Output:     outBuf.buf.String() + "\n[command timed out]",
			ExitCode:   124,
			Truncated:  outBuf.truncated,
			DurationMs: time.Since(start).Milliseconds(),
		}, ctx.Err()
	}

	exitCode := 0
	if err != nil {
		var exitErr *exec.ExitError
		if errors.As(err, &exitErr) {
			exitCode = exitErr.ExitCode()
		} else {
			return &ExecResult{
				Output:     outBuf.buf.String(),
				ExitCode:   -1,
				Truncated:  outBuf.truncated,
				DurationMs: time.Since(start).Milliseconds(),
			}, err
		}
	}

	return &ExecResult{
		Output:     outBuf.buf.String(),
		ExitCode:   exitCode,
		Truncated:  outBuf.truncated,
		DurationMs: time.Since(start).Milliseconds(),
	}, nil
}

func resolveLocalPath(p string) string {
	norm := normalizeRemotePath(p)
	home, err := os.UserHomeDir()
	if err != nil || home == "" {
		if wd, wdErr := os.Getwd(); wdErr == nil {
			home = wd
		} else {
			home = "/"
		}
	}
	if norm == "" || norm == "." {
		return home
	}
	if runtime.GOOS == "windows" {
		if len(norm) >= 3 && norm[0] == '/' && ((norm[1] >= 'A' && norm[1] <= 'Z') || (norm[1] >= 'a' && norm[1] <= 'z')) && norm[2] == ':' {
			norm = norm[1:]
		}
		if len(norm) == 2 && norm[1] == ':' {
			norm += "/"
		}
		return filepath.Clean(filepath.FromSlash(norm))
	}
	if strings.HasPrefix(norm, "/") {
		return filepath.Clean(norm)
	}
	return filepath.Clean(filepath.Join(home, norm))
}

func toDisplayLocalPath(absPath string) string {
	slash := filepath.ToSlash(absPath)
	if slash == "" {
		return "/"
	}
	return slash
}

func (p *Pool) localList(dirPath string) (string, []FileEntry, error) {
	norm := normalizeRemotePath(dirPath)
	if runtime.GOOS == "windows" && norm == "/" {
		var roots []FileEntry
		for ch := byte('A'); ch <= 'Z'; ch++ {
			drive := string(ch) + ":"
			if _, err := os.Stat(drive + `\`); err == nil {
				roots = append(roots, FileEntry{
					Name:    drive,
					Path:    drive + "/",
					IsDir:   true,
					Mode:    "drwxr-xr-x",
					ModeOct: "0755",
				})
			}
		}
		return "/", roots, nil
	}

	absDir := resolveLocalPath(dirPath)
	infos, err := os.ReadDir(absDir)
	if err != nil {
		return "", nil, err
	}
	displayDir := toDisplayLocalPath(absDir)
	entries := make([]FileEntry, 0, len(infos))
	for _, de := range infos {
		fi, infoErr := de.Info()
		if infoErr != nil {
			continue
		}
		childAbs := filepath.Join(absDir, de.Name())
		isDir := de.IsDir()
		if fi.Mode()&os.ModeSymlink != 0 {
			if st, stErr := os.Stat(childAbs); stErr == nil {
				isDir = st.IsDir()
			}
		}
		perm := fi.Mode().Perm()
		entries = append(entries, FileEntry{
			Name:    de.Name(),
			Path:    toDisplayLocalPath(childAbs),
			Size:    fi.Size(),
			Mode:    fi.Mode().String(),
			ModeOct: fmt.Sprintf("%04o", perm),
			IsDir:   isDir,
			ModTime: fi.ModTime().Unix(),
		})
	}
	sort.Slice(entries, func(i, j int) bool {
		if entries[i].IsDir != entries[j].IsDir {
			return entries[i].IsDir
		}
		return strings.ToLower(entries[i].Name) < strings.ToLower(entries[j].Name)
	})
	return displayDir, entries, nil
}

func (p *Pool) localReadText(filePath string) (string, int64, error) {
	abs := resolveLocalPath(filePath)
	fi, err := os.Stat(abs)
	if err != nil {
		return "", 0, err
	}
	if fi.IsDir() {
		return "", 0, errors.New("cannot read a directory")
	}
	if fi.Size() > maxEditableFileSize {
		return "", 0, fmt.Errorf("file size %d exceeds 2MB inline edit limit", fi.Size())
	}
	f, err := os.Open(abs)
	if err != nil {
		return "", 0, err
	}
	defer f.Close()
	b, err := io.ReadAll(io.LimitReader(f, maxEditableFileSize+1))
	if err != nil {
		return "", 0, err
	}
	return string(b), fi.Size(), nil
}

func (p *Pool) localWriteText(filePath, content string) error {
	abs := resolveLocalPath(filePath)
	return os.WriteFile(abs, []byte(content), 0o644)
}

func (p *Pool) localMkdir(dirPath string) error {
	return os.MkdirAll(resolveLocalPath(dirPath), 0o755)
}

func (p *Pool) localRename(oldPath, newPath string) error {
	return os.Rename(resolveLocalPath(oldPath), resolveLocalPath(newPath))
}

func (p *Pool) localRemove(targetPath string) error {
	abs := resolveLocalPath(targetPath)
	fi, err := os.Stat(abs)
	if err != nil {
		return err
	}
	if fi.IsDir() {
		return os.RemoveAll(abs)
	}
	return os.Remove(abs)
}

func (p *Pool) localChmod(targetPath string, mode os.FileMode) error {
	if runtime.GOOS == "windows" {
		return errors.New("target host (Windows) does not support POSIX octal chmod")
	}
	return os.Chmod(resolveLocalPath(targetPath), mode)
}

func (p *Pool) localUpload(remotePath string, src io.Reader) (int64, error) {
	abs := resolveLocalPath(remotePath)
	f, err := os.OpenFile(abs, os.O_WRONLY|os.O_CREATE|os.O_TRUNC, 0o644)
	if err != nil {
		return 0, err
	}
	defer f.Close()
	return io.Copy(f, src)
}

func (p *Pool) localDownload(remotePath string, dst io.Writer) (int64, error) {
	f, err := os.Open(resolveLocalPath(remotePath))
	if err != nil {
		return 0, err
	}
	defer f.Close()
	return io.Copy(dst, f)
}
