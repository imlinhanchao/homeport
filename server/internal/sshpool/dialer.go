package sshpool

import (
	"context"
	"errors"
	"fmt"
	"net"
	"strings"
	"sync"
	"time"

	"golang.org/x/crypto/ssh"
	"homeport/internal/crypto"
	"homeport/internal/store"
)

type pooledClient struct {
	client     *ssh.Client
	closers    []func()
	lastUsedAt time.Time
}

var (
	sshKeepAliveInterval  = 20 * time.Second
	sshKeepAliveTimeout   = 10 * time.Second
	sshKeepAliveMaxMissed = 3
)

func startSSHKeepAlive(client *ssh.Client, interval, timeout time.Duration, maxMissed int) func() {
	if client == nil || interval <= 0 {
		return func() {}
	}
	if timeout <= 0 {
		timeout = 10 * time.Second
	}
	if maxMissed <= 0 {
		maxMissed = 3
	}

	done := make(chan struct{})
	var once sync.Once
	stop := func() {
		once.Do(func() { close(done) })
	}

	go func() {
		ticker := time.NewTicker(interval)
		defer ticker.Stop()

		missed := 0
		var inFlight chan error

		for {
			select {
			case <-done:
				return
			case err := <-inFlight:
				inFlight = nil
				if err != nil {
					_ = client.Close()
					return
				}
				missed = 0
			case <-ticker.C:
				if inFlight == nil {
					ch := make(chan error, 1)
					inFlight = ch
					go func() {
						_, _, err := client.SendRequest("keepalive@openssh.com", true, nil)
						ch <- err
					}()
				}

				timer := time.NewTimer(timeout)
				select {
				case <-done:
					timer.Stop()
					return
				case err := <-inFlight:
					timer.Stop()
					inFlight = nil
					if err != nil {
						_ = client.Close()
						return
					}
					missed = 0
				case <-timer.C:
					missed++
					if missed >= maxMissed {
						_ = client.Close()
						return
					}
				}
			}
		}
	}()

	return stop
}

// Pool manages reusable SSH client connections, supporting recursive ProxyJump bastion chains.
type Pool struct {
	st     *store.Store
	cipher *crypto.Cipher
	mu     sync.Mutex
	conns  map[string]*pooledClient
}

// NewPool creates an SSH connection pool.
func NewPool(st *store.Store, cipher *crypto.Cipher) *Pool {
	p := &Pool{
		st:     st,
		cipher: cipher,
		conns:  make(map[string]*pooledClient),
	}
	return p
}

// Close closes all cached SSH connections.
func (p *Pool) Close() {
	p.mu.Lock()
	defer p.mu.Unlock()
	for id, pc := range p.conns {
		p.closeEntry(pc)
		delete(p.conns, id)
	}
}

// Invalidate drops a cached SSH connection so the next operation redials cleanly.
func (p *Pool) Invalidate(serverID string) {
	p.mu.Lock()
	defer p.mu.Unlock()
	if pc, ok := p.conns[serverID]; ok {
		p.closeEntry(pc)
		delete(p.conns, serverID)
	}
}

func (p *Pool) closeEntry(pc *pooledClient) {
	if pc == nil {
		return
	}
	if pc.client != nil {
		_ = pc.client.Close()
	}
	for i := len(pc.closers) - 1; i >= 0; i-- {
		pc.closers[i]()
	}
}

// GetClient returns an active pooled SSH client or dials a fresh one.
func (p *Pool) GetClient(ctx context.Context, serverID string) (*ssh.Client, error) {
	p.mu.Lock()
	pc, ok := p.conns[serverID]
	p.mu.Unlock()

	if ok && pc != nil && pc.client != nil {
		// Quick liveness check via SendRequest keepalive with timeout guard
		probeErrCh := make(chan error, 1)
		go func() {
			_, _, err := pc.client.SendRequest("keepalive@openssh.com", true, nil)
			probeErrCh <- err
		}()
		probeTimer := time.NewTimer(5 * time.Second)
		var err error
		select {
		case err = <-probeErrCh:
			probeTimer.Stop()
		case <-probeTimer.C:
			err = errors.New("ssh keepalive probe timeout")
		case <-ctx.Done():
			probeTimer.Stop()
			return nil, ctx.Err()
		}
		if err == nil {
			p.mu.Lock()
			pc.lastUsedAt = time.Now()
			p.mu.Unlock()
			return pc.client, nil
		}
		p.Invalidate(serverID)
	}

	client, closers, err := p.dialFreshChain(ctx, serverID, map[string]bool{}, 0)
	if err != nil {
		return nil, err
	}

	p.mu.Lock()
	if old, exists := p.conns[serverID]; exists {
		p.closeEntry(old)
	}
	p.conns[serverID] = &pooledClient{
		client:     client,
		closers:    closers,
		lastUsedAt: time.Now(),
	}
	p.mu.Unlock()
	return client, nil
}

// DialEphemeral dials a dedicated SSH client (e.g., for long-lived interactive PTY) not shared in the pool.
func (p *Pool) DialEphemeral(ctx context.Context, serverID string) (*ssh.Client, func(), error) {
	client, closers, err := p.dialFreshChain(ctx, serverID, map[string]bool{}, 0)
	if err != nil {
		return nil, nil, err
	}
	cleanup := func() {
		_ = client.Close()
		for i := len(closers) - 1; i >= 0; i-- {
			closers[i]()
		}
	}
	return client, cleanup, nil
}

// TestConnection tests dialing a saved server (or running local check for is_local), measures latency, and fetches basic OS info.
func (p *Pool) TestConnection(ctx context.Context, serverID string) (int64, string, error) {
	if _, isLocal, err := p.getLocalServer(serverID); err != nil {
		return 0, "", err
	} else if isLocal {
		return p.TestLocalConnection(ctx)
	}
	start := time.Now()
	client, cleanup, err := p.DialEphemeral(ctx, serverID)
	if err != nil {
		return 0, "", err
	}
	defer cleanup()
	return measureClientUname(client, start)
}

// TestDraftConnection tests dialing unsaved server connection parameters (with optional ProxyJump) before saving.
func (p *Pool) TestDraftConnection(ctx context.Context, host string, port int, credentialID, jumpServerID string) (int64, string, error) {
	if host == "" || credentialID == "" {
		return 0, "", errors.New("host and credential_id are required")
	}
	if port <= 0 {
		port = 22
	}
	cred, err := p.st.GetCredential(credentialID)
	if err != nil || cred == nil {
		return 0, "", fmt.Errorf("credential not found: %s", credentialID)
	}
	var sec store.CredentialSecret
	if err := p.cipher.DecryptJSON(cred.SecretEnc, &sec); err != nil {
		return 0, "", fmt.Errorf("decrypt credential: %w", err)
	}
	sshCfg, err := buildSSHConfig(cred, &sec)
	if err != nil {
		return 0, "", err
	}

	start := time.Now()
	targetAddr := fmt.Sprintf("%s:%d", host, port)
	var closers []func()
	var netConn net.Conn

	if jumpServerID != "" {
		jumpClient, jumpClosers, err := p.dialFreshChain(ctx, jumpServerID, map[string]bool{}, 1)
		if err != nil {
			return 0, "", fmt.Errorf("jump host %s: %w", jumpServerID, err)
		}
		closers = append(closers, jumpClosers...)
		closers = append(closers, func() { _ = jumpClient.Close() })
		netConn, err = jumpClient.Dial("tcp", targetAddr)
		if err != nil {
			for i := len(closers) - 1; i >= 0; i-- {
				closers[i]()
			}
			return 0, "", fmt.Errorf("dial via jump host to %s: %w", targetAddr, err)
		}
	} else {
		dialer := net.Dialer{Timeout: 10 * time.Second, KeepAlive: 15 * time.Second}
		netConn, err = dialer.DialContext(ctx, "tcp", targetAddr)
		if err != nil {
			return 0, "", fmt.Errorf("tcp dial %s: %w", targetAddr, err)
		}
	}

	c, chans, reqs, err := ssh.NewClientConn(netConn, targetAddr, sshCfg)
	if err != nil {
		_ = netConn.Close()
		for i := len(closers) - 1; i >= 0; i-- {
			closers[i]()
		}
		return 0, "", fmt.Errorf("ssh handshake %s: %w", targetAddr, err)
	}
	client := ssh.NewClient(c, chans, reqs)
	defer func() {
		_ = client.Close()
		for i := len(closers) - 1; i >= 0; i-- {
			closers[i]()
		}
	}()
	return measureClientUname(client, start)
}

func measureClientUname(client *ssh.Client, start time.Time) (int64, string, error) {
	latencyMs := time.Since(start).Milliseconds()

	runQuick := func(cmd string) string {
		sess, err := client.NewSession()
		if err != nil {
			return ""
		}
		defer sess.Close()
		out, runErr := sess.CombinedOutput(cmd)
		if runErr != nil && len(strings.TrimSpace(string(out))) == 0 {
			return ""
		}
		return strings.TrimSpace(string(out))
	}

	if out := runQuick(`uname -srm`); out != "" && !strings.Contains(strings.ToLower(out), "not recognized") {
		return latencyMs, out, nil
	}
	if out := runQuick(`powershell -NoProfile -NonInteractive -Command "[Console]::OutputEncoding=[System.Text.Encoding]::UTF8; [System.Environment]::OSVersion.VersionString + ' (' + $env:PROCESSOR_ARCHITECTURE + ')'"`); out != "" {
		return latencyMs, out, nil
	}
	if out := runQuick(`cmd /c ver`); out != "" {
		return latencyMs, out, nil
	}
	return latencyMs, "SSH Connected", nil
}

// GetCredentialSecret decrypts the credential associated with a server.
func (p *Pool) GetCredentialSecret(serverID string) (*store.Server, *store.Credential, *store.CredentialSecret, error) {
	srv, err := p.st.GetServer(serverID)
	if err != nil || srv == nil {
		return nil, nil, nil, fmt.Errorf("server not found: %s", serverID)
	}
	cred, err := p.st.GetCredential(srv.CredentialID)
	if err != nil || cred == nil {
		return nil, nil, nil, fmt.Errorf("credential not found for server %s", srv.Name)
	}
	var sec store.CredentialSecret
	if err := p.cipher.DecryptJSON(cred.SecretEnc, &sec); err != nil {
		return nil, nil, nil, fmt.Errorf("decrypt credential: %w", err)
	}
	return srv, cred, &sec, nil
}

func (p *Pool) dialFreshChain(ctx context.Context, serverID string, visited map[string]bool, depth int) (*ssh.Client, []func(), error) {
	if depth > 5 {
		return nil, nil, errors.New("proxyjump chain exceeds maximum depth of 5")
	}
	if visited[serverID] {
		return nil, nil, fmt.Errorf("proxyjump cycle detected at server %s", serverID)
	}
	visited[serverID] = true

	srv, cred, sec, err := p.GetCredentialSecret(serverID)
	if err != nil {
		return nil, nil, err
	}
	if srv.IsLocal {
		return nil, nil, errors.New("local server uses direct execution, not SSH")
	}

	sshCfg, err := buildSSHConfig(cred, sec)
	if err != nil {
		return nil, nil, err
	}

	targetAddr := fmt.Sprintf("%s:%d", srv.Host, srv.Port)
	var closers []func()
	var netConn net.Conn

	if srv.JumpServerID != "" {
		jumpClient, jumpClosers, err := p.dialFreshChain(ctx, srv.JumpServerID, visited, depth+1)
		if err != nil {
			return nil, nil, fmt.Errorf("jump host %s: %w", srv.JumpServerID, err)
		}
		closers = append(closers, jumpClosers...)
		closers = append(closers, func() { _ = jumpClient.Close() })

		netConn, err = jumpClient.Dial("tcp", targetAddr)
		if err != nil {
			for i := len(closers) - 1; i >= 0; i-- {
				closers[i]()
			}
			return nil, nil, fmt.Errorf("dial via jump host to %s: %w", targetAddr, err)
		}
	} else {
		dialer := net.Dialer{Timeout: 10 * time.Second, KeepAlive: 15 * time.Second}
		netConn, err = dialer.DialContext(ctx, "tcp", targetAddr)
		if err != nil {
			return nil, nil, fmt.Errorf("tcp dial %s: %w", targetAddr, err)
		}
	}

	c, chans, reqs, err := ssh.NewClientConn(netConn, targetAddr, sshCfg)
	if err != nil {
		_ = netConn.Close()
		for i := len(closers) - 1; i >= 0; i-- {
			closers[i]()
		}
		return nil, nil, fmt.Errorf("ssh handshake %s: %w", targetAddr, err)
	}
	client := ssh.NewClient(c, chans, reqs)
	stopKA := startSSHKeepAlive(client, sshKeepAliveInterval, sshKeepAliveTimeout, sshKeepAliveMaxMissed)
	closers = append(closers, stopKA)
	return client, closers, nil
}

func buildSSHConfig(cred *store.Credential, sec *store.CredentialSecret) (*ssh.ClientConfig, error) {
	var authMethods []ssh.AuthMethod
	switch cred.AuthType {
	case "password":
		authMethods = append(authMethods, ssh.Password(sec.Password))
		authMethods = append(authMethods, ssh.KeyboardInteractive(func(user, instruction string, questions []string, echos []bool) ([]string, error) {
			ans := make([]string, len(questions))
			for i := range questions {
				ans[i] = sec.Password
			}
			return ans, nil
		}))
	case "private_key":
		var signer ssh.Signer
		var err error
		if sec.Passphrase != "" {
			signer, err = ssh.ParsePrivateKeyWithPassphrase([]byte(sec.PrivateKey), []byte(sec.Passphrase))
		} else {
			signer, err = ssh.ParsePrivateKey([]byte(sec.PrivateKey))
		}
		if err != nil {
			return nil, fmt.Errorf("parse private key: %w", err)
		}
		authMethods = append(authMethods, ssh.PublicKeys(signer))
	default:
		return nil, fmt.Errorf("unsupported auth_type: %s", cred.AuthType)
	}

	return &ssh.ClientConfig{
		User:            cred.Username,
		Auth:            authMethods,
		HostKeyCallback: ssh.InsecureIgnoreHostKey(), // Managed private fleet; fingerprints can be added later
		Timeout:         12 * time.Second,
	}, nil
}
