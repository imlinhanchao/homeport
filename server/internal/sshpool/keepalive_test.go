package sshpool

import (
	"crypto/rand"
	"crypto/rsa"
	"net"
	"sync/atomic"
	"testing"
	"time"

	"golang.org/x/crypto/ssh"
)

func startLoopbackSSHServer(t *testing.T, replyKeepAlive bool) (string, *atomic.Int32, func()) {
	t.Helper()
	key, err := rsa.GenerateKey(rand.Reader, 2048)
	if err != nil {
		t.Fatal(err)
	}
	signer, err := ssh.NewSignerFromKey(key)
	if err != nil {
		t.Fatal(err)
	}

	cfg := &ssh.ServerConfig{NoClientAuth: true}
	cfg.AddHostKey(signer)

	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}

	var keepAliveCount atomic.Int32
	done := make(chan struct{})

	go func() {
		for {
			conn, err := ln.Accept()
			if err != nil {
				return
			}
			go func(c net.Conn) {
				defer c.Close()
				sConn, chans, reqs, err := ssh.NewServerConn(c, cfg)
				if err != nil {
					return
				}
				defer sConn.Close()
				go func() {
					for req := range reqs {
						if req.Type == "keepalive@openssh.com" {
							keepAliveCount.Add(1)
							if replyKeepAlive && req.WantReply {
								_ = req.Reply(true, nil)
							}
							// When replyKeepAlive == false, deliberately withhold reply
							// to simulate a stalled / blackholed peer.
							continue
						}
						if req.WantReply {
							_ = req.Reply(false, nil)
						}
					}
				}()
				for newCh := range chans {
					_ = newCh.Reject(ssh.Prohibited, "no channels")
				}
				<-done
			}(conn)
		}
	}()

	stop := func() {
		close(done)
		_ = ln.Close()
	}
	return ln.Addr().String(), &keepAliveCount, stop
}

func dialLoopbackSSHClient(t *testing.T, addr string) *ssh.Client {
	t.Helper()
	client, err := ssh.Dial("tcp", addr, &ssh.ClientConfig{
		User:            "test",
		HostKeyCallback: ssh.InsecureIgnoreHostKey(),
		Timeout:         5 * time.Second,
	})
	if err != nil {
		t.Fatalf("ssh.Dial(%s): %v", addr, err)
	}
	return client
}

func TestStartSSHKeepAliveSendsPeriodicProbes(t *testing.T) {
	addr, count, stopServer := startLoopbackSSHServer(t, true)
	defer stopServer()

	client := dialLoopbackSSHClient(t, addr)
	defer client.Close()

	stopKA := startSSHKeepAlive(client, 20*time.Millisecond, 100*time.Millisecond, 3)
	defer stopKA()

	deadline := time.Now().Add(2 * time.Second)
	for time.Now().Before(deadline) {
		if count.Load() >= 3 {
			break
		}
		time.Sleep(10 * time.Millisecond)
	}
	if count.Load() < 3 {
		t.Fatalf("expected at least 3 keepalive probes, got %d", count.Load())
	}

	// Client must still be alive after successful keepalives
	ok, _, err := client.SendRequest("ping@test", true, nil)
	if err != nil {
		t.Fatalf("expected SSH client to remain open, got err=%v (ok=%v)", err, ok)
	}
}

func TestStartSSHKeepAliveClosesUnresponsiveClient(t *testing.T) {
	addr, count, stopServer := startLoopbackSSHServer(t, false)
	defer stopServer()

	client := dialLoopbackSSHClient(t, addr)
	defer client.Close()

	waitCh := make(chan error, 1)
	go func() {
		waitCh <- client.Wait()
	}()

	stopKA := startSSHKeepAlive(client, 15*time.Millisecond, 20*time.Millisecond, 2)
	defer stopKA()

	select {
	case <-waitCh:
		// Closed as expected after missed keepalives
	case <-time.After(3 * time.Second):
		t.Fatalf("expected unresponsive SSH client to close after maxMissed probes (probes=%d)", count.Load())
	}
}
