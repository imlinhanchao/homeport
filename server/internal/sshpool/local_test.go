package sshpool

import (
	"context"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"server-master/internal/crypto"
	"server-master/internal/store"
)

func TestLocalServerExecSFTPAndPTY(t *testing.T) {
	st, err := store.Open(":memory:")
	if err != nil {
		t.Fatalf("store.Open: %v", err)
	}
	defer st.Close()

	if err := st.EnsureDefaultLocalServer(); err != nil {
		t.Fatalf("EnsureDefaultLocalServer: %v", err)
	}
	srvs, err := st.ListServers()
	if err != nil || len(srvs) != 1 || !srvs[0].IsLocal {
		t.Fatalf("expected 1 seeded local server, got %+v (err=%v)", srvs, err)
	}
	localID := srvs[0].ID

	cipher, err := crypto.NewCipher(make([]byte, 32))
	if err != nil {
		t.Fatalf("NewCipher: %v", err)
	}
	pool := NewPool(st, cipher)
	defer pool.Close()

	ctx := context.Background()
	res, err := pool.RunCommand(ctx, localID, "echo hello-local-host", 5*time.Second, false)
	if err != nil || res.ExitCode != 0 || !strings.Contains(res.Output, "hello-local-host") {
		t.Fatalf("RunCommand local failed: res=%+v err=%v", res, err)
	}

	tmpDir := t.TempDir()
	testFile := filepath.Join(tmpDir, "probe.txt")
	if err := pool.SFTPWriteText(ctx, localID, testFile, "local-sftp-ok"); err != nil {
		t.Fatalf("SFTPWriteText local failed: %v", err)
	}
	content, sz, err := pool.SFTPReadText(ctx, localID, testFile)
	if err != nil || content != "local-sftp-ok" || sz != int64(len("local-sftp-ok")) {
		t.Fatalf("SFTPReadText local failed: content=%q sz=%d err=%v", content, sz, err)
	}
	resolved, entries, err := pool.SFTPList(ctx, localID, tmpDir)
	if err != nil || resolved == "" || len(entries) != 1 || entries[0].Name != "probe.txt" {
		t.Fatalf("SFTPList local failed: resolved=%q entries=%+v err=%v", resolved, entries, err)
	}

	ptyMgr := NewPTYManager(ctx, pool)
	defer ptyMgr.CloseAll()
	sess, resumed, err := ptyMgr.OpenOrResume(ctx, localID, srvs[0].Name, "", 80, 24)
	if err != nil || resumed {
		t.Fatalf("OpenOrResume local PTY failed: resumed=%v err=%v", resumed, err)
	}
	_, outCh, unsub := sess.Subscribe("test-sub")
	defer unsub()

	if err := sess.WriteInput([]byte("echo local-pty-marker\nexit\n")); err != nil {
		t.Fatalf("WriteInput local PTY failed: %v", err)
	}
	deadline := time.After(5 * time.Second)
	var collected strings.Builder
	for {
		select {
		case chunk, ok := <-outCh:
			if !ok {
				goto done
			}
			collected.Write(chunk)
			if strings.Contains(collected.String(), "local-pty-marker") {
				goto done
			}
		case <-deadline:
			t.Fatalf("timed out waiting for local PTY output, got %q", collected.String())
		}
	}
done:
}
