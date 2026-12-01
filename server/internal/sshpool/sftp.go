package sshpool

import (
	"context"
	"errors"
	"fmt"
	"io"
	"os"
	"sort"
	"strings"

	"github.com/pkg/sftp"
)

const maxEditableFileSize = 2 * 1024 * 1024 // 2MB

func normalizeRemotePath(p string) string {
	p = strings.ReplaceAll(strings.TrimSpace(p), `\`, "/")
	if p == "" {
		return "."
	}
	return p
}

func joinRemotePath(dir, name string) string {
	dir = normalizeRemotePath(dir)
	name = strings.TrimLeft(normalizeRemotePath(name), "/")
	if dir == "." {
		return name
	}
	if strings.HasSuffix(dir, "/") || strings.HasSuffix(dir, ":") {
		return dir + name
	}
	return dir + "/" + name
}

// FileEntry describes a remote file or directory over SFTP.
type FileEntry struct {
	Name    string `json:"name"`
	Path    string `json:"path"`
	Size    int64  `json:"size"`
	Mode    string `json:"mode"`
	ModeOct string `json:"mode_octal"`
	IsDir   bool   `json:"is_dir"`
	ModTime int64  `json:"mod_time"`
}

func (p *Pool) withSFTP(ctx context.Context, serverID string, fn func(*sftp.Client) error) error {
	client, err := p.GetClient(ctx, serverID)
	if err != nil {
		return err
	}
	sc, err := sftp.NewClient(client)
	if err != nil {
		p.Invalidate(serverID)
		client, err = p.GetClient(ctx, serverID)
		if err != nil {
			return err
		}
		sc, err = sftp.NewClient(client)
		if err != nil {
			return fmt.Errorf("open sftp subsystem: %w", err)
		}
	}
	defer sc.Close()
	return fn(sc)
}

// SFTPList lists a remote directory (defaulting to "." home directory).
func (p *Pool) SFTPList(ctx context.Context, serverID, dirPath string) (string, []FileEntry, error) {
	if _, isLocal, err := p.getLocalServer(serverID); err != nil {
		return "", nil, err
	} else if isLocal {
		return p.localList(dirPath)
	}
	dirPath = normalizeRemotePath(dirPath)
	var resolved string
	var entries []FileEntry
	err := p.withSFTP(ctx, serverID, func(sc *sftp.Client) error {
		wd, err := sc.RealPath(dirPath)
		if err != nil {
			resolved = dirPath
		} else {
			resolved = normalizeRemotePath(wd)
		}
		infos, err := sc.ReadDir(resolved)
		if err != nil {
			return err
		}
		entries = make([]FileEntry, 0, len(infos))
		for _, fi := range infos {
			perm := fi.Mode().Perm()
			isDir := fi.IsDir()
			childPath := joinRemotePath(resolved, fi.Name())
			if fi.Mode()&os.ModeSymlink != 0 {
				if targetStat, err := sc.Stat(childPath); err == nil {
					isDir = targetStat.IsDir()
				}
			}
			entries = append(entries, FileEntry{
				Name:    fi.Name(),
				Path:    childPath,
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
		return nil
	})
	return resolved, entries, err
}

// SFTPReadText reads a text file up to 2MB.
func (p *Pool) SFTPReadText(ctx context.Context, serverID, filePath string) (string, int64, error) {
	if _, isLocal, err := p.getLocalServer(serverID); err != nil {
		return "", 0, err
	} else if isLocal {
		return p.localReadText(filePath)
	}
	filePath = normalizeRemotePath(filePath)
	var content string
	var size int64
	err := p.withSFTP(ctx, serverID, func(sc *sftp.Client) error {
		fi, err := sc.Stat(filePath)
		if err != nil {
			return err
		}
		if fi.IsDir() {
			return errors.New("cannot read a directory")
		}
		if fi.Size() > maxEditableFileSize {
			return fmt.Errorf("file size %d exceeds 2MB inline edit limit", fi.Size())
		}
		size = fi.Size()
		f, err := sc.Open(filePath)
		if err != nil {
			return err
		}
		defer f.Close()
		b, err := io.ReadAll(io.LimitReader(f, maxEditableFileSize+1))
		if err != nil {
			return err
		}
		content = string(b)
		return nil
	})
	return content, size, err
}

// SFTPWriteText writes text content to a remote file.
func (p *Pool) SFTPWriteText(ctx context.Context, serverID, filePath, content string) error {
	if _, isLocal, err := p.getLocalServer(serverID); err != nil {
		return err
	} else if isLocal {
		return p.localWriteText(filePath, content)
	}
	filePath = normalizeRemotePath(filePath)
	return p.withSFTP(ctx, serverID, func(sc *sftp.Client) error {
		f, err := sc.OpenFile(filePath, os.O_WRONLY|os.O_CREATE|os.O_TRUNC)
		if err != nil {
			return err
		}
		defer f.Close()
		_, err = io.WriteString(f, content)
		return err
	})
}

// SFTPMkdir creates a directory (recursively).
func (p *Pool) SFTPMkdir(ctx context.Context, serverID, dirPath string) error {
	if _, isLocal, err := p.getLocalServer(serverID); err != nil {
		return err
	} else if isLocal {
		return p.localMkdir(dirPath)
	}
	dirPath = normalizeRemotePath(dirPath)
	return p.withSFTP(ctx, serverID, func(sc *sftp.Client) error {
		return sc.MkdirAll(dirPath)
	})
}

// SFTPRename renames or moves a remote file or directory.
func (p *Pool) SFTPRename(ctx context.Context, serverID, oldPath, newPath string) error {
	if _, isLocal, err := p.getLocalServer(serverID); err != nil {
		return err
	} else if isLocal {
		return p.localRename(oldPath, newPath)
	}
	oldPath = normalizeRemotePath(oldPath)
	newPath = normalizeRemotePath(newPath)
	return p.withSFTP(ctx, serverID, func(sc *sftp.Client) error {
		return sc.Rename(oldPath, newPath)
	})
}

// SFTPRemove removes a remote file or empty/recursive directory.
func (p *Pool) SFTPRemove(ctx context.Context, serverID, targetPath string) error {
	if _, isLocal, err := p.getLocalServer(serverID); err != nil {
		return err
	} else if isLocal {
		return p.localRemove(targetPath)
	}
	targetPath = normalizeRemotePath(targetPath)
	return p.withSFTP(ctx, serverID, func(sc *sftp.Client) error {
		fi, err := sc.Stat(targetPath)
		if err != nil {
			return err
		}
		if fi.IsDir() {
			return sc.RemoveAll(targetPath)
		}
		return sc.Remove(targetPath)
	})
}

// SFTPChmod changes octal permissions (e.g., 0755) of a remote file/dir.
func (p *Pool) SFTPChmod(ctx context.Context, serverID, targetPath string, mode os.FileMode) error {
	if _, isLocal, err := p.getLocalServer(serverID); err != nil {
		return err
	} else if isLocal {
		return p.localChmod(targetPath, mode)
	}
	targetPath = normalizeRemotePath(targetPath)
	return p.withSFTP(ctx, serverID, func(sc *sftp.Client) error {
		if err := sc.Chmod(targetPath, mode); err != nil {
			lower := strings.ToLower(err.Error())
			if strings.Contains(lower, "unsupported") || strings.Contains(lower, "not supported") {
				return errors.New("target SFTP server (e.g. Windows OpenSSH) does not support POSIX octal chmod")
			}
			return err
		}
		return nil
	})
}

// SFTPUpload streams an uploaded file into a remote path.
func (p *Pool) SFTPUpload(ctx context.Context, serverID, remotePath string, src io.Reader) (int64, error) {
	if _, isLocal, err := p.getLocalServer(serverID); err != nil {
		return 0, err
	} else if isLocal {
		return p.localUpload(remotePath, src)
	}
	remotePath = normalizeRemotePath(remotePath)
	var written int64
	err := p.withSFTP(ctx, serverID, func(sc *sftp.Client) error {
		f, err := sc.OpenFile(remotePath, os.O_WRONLY|os.O_CREATE|os.O_TRUNC)
		if err != nil {
			return err
		}
		defer f.Close()
		n, err := io.Copy(f, src)
		written = n
		return err
	})
	return written, err
}

// SFTPDownload streams a remote file to dst.
func (p *Pool) SFTPDownload(ctx context.Context, serverID, remotePath string, dst io.Writer) (int64, error) {
	if _, isLocal, err := p.getLocalServer(serverID); err != nil {
		return 0, err
	} else if isLocal {
		return p.localDownload(remotePath, dst)
	}
	remotePath = normalizeRemotePath(remotePath)
	var copied int64
	err := p.withSFTP(ctx, serverID, func(sc *sftp.Client) error {
		f, err := sc.Open(remotePath)
		if err != nil {
			return err
		}
		defer f.Close()
		n, err := io.Copy(dst, f)
		copied = n
		return err
	})
	return copied, err
}
