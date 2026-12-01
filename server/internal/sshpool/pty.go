package sshpool

import (
	"context"
	"fmt"
	"io"
	"sync"
	"time"

	"github.com/google/uuid"
	"golang.org/x/crypto/ssh"
)

const (
	ptyRingBufferSize = 64 * 1024
	ptyDetachTTL      = 10 * time.Minute
)

// PTYSessionInfo is a public snapshot of a live/detached terminal session.
type PTYSessionInfo struct {
	SessionID  string `json:"session_id"`
	ServerID   string `json:"server_id"`
	ServerName string `json:"server_name"`
	CreatedAt  int64  `json:"created_at"`
	DetachedAt int64  `json:"detached_at"`
	Attached   bool   `json:"attached"`
}

type ringBuffer struct {
	mu   sync.Mutex
	data []byte
	max  int
}

func newRingBuffer(max int) *ringBuffer {
	return &ringBuffer{max: max}
}

func (r *ringBuffer) Write(p []byte) {
	r.mu.Lock()
	defer r.mu.Unlock()
	if len(p) >= r.max {
		r.data = append([]byte(nil), p[len(p)-r.max:]...)
		return
	}
	r.data = append(r.data, p...)
	if len(r.data) > r.max {
		r.data = append([]byte(nil), r.data[len(r.data)-r.max:]...)
	}
}

func (r *ringBuffer) Snapshot() []byte {
	r.mu.Lock()
	defer r.mu.Unlock()
	cp := make([]byte, len(r.data))
	copy(cp, r.data)
	return cp
}

// PTYSession holds a live interactive SSH PTY that survives transient WS disconnects.
type PTYSession struct {
	ID         string
	ServerID   string
	ServerName string
	CreatedAt  int64

	client      *ssh.Client
	cleanup     func()
	session     *ssh.Session
	stdin       io.WriteCloser
	localResize func(cols, rows int) error
	localKill   func()
	ring        *ringBuffer

	mu         sync.Mutex
	subs       map[string]chan []byte
	detachedAt time.Time
	closed     bool
	exitCode   int
	onExit     []func(code int)
}

// WriteInput sends raw terminal keystrokes to the remote shell.
func (s *PTYSession) WriteInput(p []byte) error {
	s.mu.Lock()
	closed := s.closed
	stdin := s.stdin
	s.mu.Unlock()
	if closed || stdin == nil {
		return io.ErrClosedPipe
	}
	_, err := stdin.Write(p)
	return err
}

// Resize updates the PTY window size (local or remote SSH).
func (s *PTYSession) Resize(cols, rows int) error {
	if cols <= 0 || rows <= 0 {
		return nil
	}
	s.mu.Lock()
	closed := s.closed
	sess := s.session
	localResize := s.localResize
	s.mu.Unlock()
	if closed {
		return nil
	}
	if localResize != nil {
		return localResize(cols, rows)
	}
	if sess == nil {
		return nil
	}
	return sess.WindowChange(rows, cols)
}

// RecentOutput returns a snapshot of the 64KB ring buffer (useful for Agent context injection or reconnect replay).
func (s *PTYSession) RecentOutput() []byte {
	return s.ring.Snapshot()
}

// Subscribe attaches a listener channel and returns the initial buffer snapshot plus an unsubscribe function.
func (s *PTYSession) Subscribe(subID string) ([]byte, <-chan []byte, func()) {
	ch := make(chan []byte, 128)
	s.mu.Lock()
	s.subs[subID] = ch
	s.detachedAt = time.Time{}
	snap := s.ring.Snapshot()
	s.mu.Unlock()

	unsub := func() {
		s.mu.Lock()
		if existing, ok := s.subs[subID]; ok {
			delete(s.subs, subID)
			close(existing)
		}
		if len(s.subs) == 0 {
			s.detachedAt = time.Now()
		}
		s.mu.Unlock()
	}
	return snap, ch, unsub
}

// OnExit registers a callback triggered when the remote shell terminates.
func (s *PTYSession) OnExit(fn func(int)) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.closed {
		go fn(s.exitCode)
		return
	}
	s.onExit = append(s.onExit, fn)
}

func (s *PTYSession) broadcast(chunk []byte) {
	s.ring.Write(chunk)
	s.mu.Lock()
	defer s.mu.Unlock()
	for _, ch := range s.subs {
		cp := make([]byte, len(chunk))
		copy(cp, chunk)
		select {
		case ch <- cp:
		default:
			// Slow consumer dropped chunk; ring buffer retains recent state
		}
	}
}

func (s *PTYSession) closeWithCode(code int) {
	s.mu.Lock()
	if s.closed {
		s.mu.Unlock()
		return
	}
	s.closed = true
	s.exitCode = code
	cbs := s.onExit
	s.onExit = nil
	if s.stdin != nil {
		_ = s.stdin.Close()
	}
	if s.session != nil {
		_ = s.session.Close()
	}
	cleanup := s.cleanup
	localKill := s.localKill
	s.mu.Unlock()

	if localKill != nil {
		localKill()
	}
	if cleanup != nil {
		cleanup()
	}
	for _, fn := range cbs {
		go fn(code)
	}
}

// PTYManager owns active and detached PTY sessions with automatic idle eviction.
type PTYManager struct {
	pool     *Pool
	mu       sync.RWMutex
	sessions map[string]*PTYSession
}

// NewPTYManager creates a PTYManager and starts its background reaper goroutine.
func NewPTYManager(ctx context.Context, pool *Pool) *PTYManager {
	m := &PTYManager{
		pool:     pool,
		sessions: make(map[string]*PTYSession),
	}
	go m.reaper(ctx)
	return m
}

func (m *PTYManager) reaper(ctx context.Context) {
	ticker := time.NewTicker(30 * time.Second)
	defer ticker.Stop()
	for {
		select {
		case <-ctx.Done():
			m.CloseAll()
			return
		case <-ticker.C:
			now := time.Now()
			var expired []*PTYSession
			m.mu.RLock()
			for _, s := range m.sessions {
				s.mu.Lock()
				if len(s.subs) == 0 && !s.detachedAt.IsZero() && now.Sub(s.detachedAt) > ptyDetachTTL {
					expired = append(expired, s)
				}
				s.mu.Unlock()
			}
			m.mu.RUnlock()
			for _, s := range expired {
				m.Kill(s.ID)
			}
		}
	}
}

// CloseAll terminates all managed PTY sessions.
func (m *PTYManager) CloseAll() {
	m.mu.Lock()
	all := make([]*PTYSession, 0, len(m.sessions))
	for _, s := range m.sessions {
		all = append(all, s)
	}
	m.sessions = make(map[string]*PTYSession)
	m.mu.Unlock()
	for _, s := range all {
		s.closeWithCode(0)
	}
}

// Get returns a live session by ID if still open.
func (m *PTYManager) Get(sessionID string) *PTYSession {
	m.mu.RLock()
	defer m.mu.RUnlock()
	s := m.sessions[sessionID]
	if s == nil {
		return nil
	}
	s.mu.Lock()
	closed := s.closed
	s.mu.Unlock()
	if closed {
		return nil
	}
	return s
}

// List returns metadata for all active/detached sessions.
func (m *PTYManager) List() []PTYSessionInfo {
	m.mu.RLock()
	defer m.mu.RUnlock()
	out := make([]PTYSessionInfo, 0, len(m.sessions))
	for _, s := range m.sessions {
		s.mu.Lock()
		if !s.closed {
			var det int64
			if !s.detachedAt.IsZero() {
				det = s.detachedAt.Unix()
			}
			out = append(out, PTYSessionInfo{
				SessionID:  s.ID,
				ServerID:   s.ServerID,
				ServerName: s.ServerName,
				CreatedAt:  s.CreatedAt,
				DetachedAt: det,
				Attached:   len(s.subs) > 0,
			})
		}
		s.mu.Unlock()
	}
	return out
}

// Kill terminates a PTY session immediately.
func (m *PTYManager) Kill(sessionID string) {
	m.mu.Lock()
	s, ok := m.sessions[sessionID]
	if ok {
		delete(m.sessions, sessionID)
	}
	m.mu.Unlock()
	if ok && s != nil {
		s.closeWithCode(0)
	}
}

// OpenOrResume resumes an existing sessionID (if matching serverID and alive) or spawns a fresh SSH PTY.
func (m *PTYManager) OpenOrResume(ctx context.Context, serverID, serverName, sessionID string, cols, rows int) (*PTYSession, bool, error) {
	if sessionID != "" {
		if existing := m.Get(sessionID); existing != nil && existing.ServerID == serverID {
			if cols > 0 && rows > 0 {
				_ = existing.Resize(cols, rows)
			}
			return existing, true, nil
		}
	}

	if cols <= 0 {
		cols = 120
	}
	if rows <= 0 {
		rows = 36
	}

	if srv, err := m.pool.GetServerRecord(serverID); err == nil && srv != nil && srv.IsLocal {
		lp, err := startLocalPTY(cols, rows)
		if err != nil {
			return nil, false, err
		}
		id := uuid.NewString()
		ps := &PTYSession{
			ID:          id,
			ServerID:    serverID,
			ServerName:  serverName,
			CreatedAt:   time.Now().Unix(),
			stdin:       lp.rwc,
			localResize: lp.resize,
			localKill:   lp.kill,
			ring:        newRingBuffer(ptyRingBufferSize),
			subs:        make(map[string]chan []byte),
		}

		m.mu.Lock()
		m.sessions[id] = ps
		m.mu.Unlock()

		doneRead := make(chan struct{})
		go func() {
			defer close(doneRead)
			buf := make([]byte, 8192)
			for {
				n, err := lp.rwc.Read(buf)
				if n > 0 {
					ps.broadcast(buf[:n])
				}
				if err != nil {
					return
				}
			}
		}()
		go func() {
			code := lp.wait()
			<-doneRead
			m.mu.Lock()
			delete(m.sessions, id)
			m.mu.Unlock()
			ps.closeWithCode(code)
		}()
		return ps, false, nil
	}

	client, cleanup, err := m.pool.DialEphemeral(ctx, serverID)
	if err != nil {
		return nil, false, err
	}

	sess, err := client.NewSession()
	if err != nil {
		cleanup()
		return nil, false, fmt.Errorf("new ssh session: %w", err)
	}

	modes := ssh.TerminalModes{
		ssh.ECHO:          1,
		ssh.TTY_OP_ISPEED: 14400,
		ssh.TTY_OP_OSPEED: 14400,
	}
	if err := sess.RequestPty("xterm-256color", rows, cols, modes); err != nil {
		_ = sess.Close()
		cleanup()
		return nil, false, fmt.Errorf("request pty: %w", err)
	}

	stdin, err := sess.StdinPipe()
	if err != nil {
		_ = sess.Close()
		cleanup()
		return nil, false, err
	}
	stdout, err := sess.StdoutPipe()
	if err != nil {
		_ = sess.Close()
		cleanup()
		return nil, false, err
	}
	stderr, err := sess.StderrPipe()
	if err != nil {
		_ = sess.Close()
		cleanup()
		return nil, false, err
	}

	if err := sess.Shell(); err != nil {
		_ = sess.Close()
		cleanup()
		return nil, false, fmt.Errorf("start shell: %w", err)
	}

	id := uuid.NewString()
	ps := &PTYSession{
		ID:         id,
		ServerID:   serverID,
		ServerName: serverName,
		CreatedAt:  time.Now().Unix(),
		client:     client,
		cleanup:    cleanup,
		session:    sess,
		stdin:      stdin,
		ring:       newRingBuffer(ptyRingBufferSize),
		subs:       make(map[string]chan []byte),
	}

	m.mu.Lock()
	m.sessions[id] = ps
	m.mu.Unlock()

	pipeReader := func(r io.Reader) {
		buf := make([]byte, 8192)
		for {
			n, err := r.Read(buf)
			if n > 0 {
				ps.broadcast(buf[:n])
			}
			if err != nil {
				return
			}
		}
	}
	go pipeReader(stdout)
	go pipeReader(stderr)
	go func() {
		err := sess.Wait()
		code := 0
		if err != nil {
			if ee, ok := err.(*ssh.ExitError); ok {
				code = ee.ExitStatus()
			}
		}
		m.mu.Lock()
		delete(m.sessions, id)
		m.mu.Unlock()
		ps.closeWithCode(code)
	}()

	return ps, false, nil
}
