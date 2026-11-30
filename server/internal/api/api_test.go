package api

import (
	"bytes"
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"

	"server-master/internal/agent"
	"server-master/internal/alert"
	"server-master/internal/audit"
	"server-master/internal/auth"
	"server-master/internal/crypto"
	"server-master/internal/mcp"
	"server-master/internal/monitor"
	"server-master/internal/sshpool"
	"server-master/internal/store"
)

func newTestRouter(t *testing.T) (http.Handler, *store.Store) {
	t.Helper()
	st, err := store.Open(":memory:")
	if err != nil {
		t.Fatal(err)
	}
	cipher, _ := crypto.NewCipher(bytes.Repeat([]byte{0x11}, 32))
	jwtMgr := auth.NewJWTManager(bytes.Repeat([]byte{0x22}, 32))
	wsHub := NewWSHub()
	aud := audit.NewLogger(st)
	pool := sshpool.NewPool(st, cipher)
	ptyMgr := sshpool.NewPTYManager(context.Background(), pool)
	notif := alert.NewNotifier(st, cipher, wsHub)
	eng := alert.NewEngine(st, notif)
	col := monitor.NewCollector(st, pool, nil)

	app := &App{
		St:          st,
		Cipher:      cipher,
		JWT:         jwtMgr,
		Audit:       aud,
		Pool:        pool,
		PTYMgr:      ptyMgr,
		Collector:   col,
		AlertEngine: eng,
		Notifier:    notif,
		WSHub:       wsHub,
		AgentRunner: agent.NewRunner(st, cipher, pool, ptyMgr, aud),
		MCPServer:   mcp.NewServer(st, pool, aud),
	}
	return app.Router(), st
}

func TestEndToEndSetupAuthCredentialServerMCP(t *testing.T) {
	router, st := newTestRouter(t)
	defer st.Close()

	// 1. Setup status -> initialized: false
	rec := httptest.NewRecorder()
	router.ServeHTTP(rec, httptest.NewRequest(http.MethodGet, "/api/v1/setup/status", nil))
	if rec.Code != 200 || !bytes.Contains(rec.Body.Bytes(), []byte(`"initialized":false`)) {
		t.Fatalf("unexpected setup status: %d %s", rec.Code, rec.Body.String())
	}

	// 2. Initialize admin
	rec = httptest.NewRecorder()
	req := httptest.NewRequest(http.MethodPost, "/api/v1/setup/init", bytes.NewBufferString(`{"username":"admin","password":"Password123"}`))
	router.ServeHTTP(rec, req)
	if rec.Code != 200 {
		t.Fatalf("setup init failed: %d %s", rec.Code, rec.Body.String())
	}
	var authResp struct {
		AccessToken string `json:"access_token"`
	}
	_ = json.Unmarshal(rec.Body.Bytes(), &authResp)
	if authResp.AccessToken == "" {
		t.Fatal("missing access token")
	}

	// 3. Create Credential (must never return secret in response)
	rec = httptest.NewRecorder()
	req = httptest.NewRequest(http.MethodPost, "/api/v1/credentials", bytes.NewBufferString(`{"name":"prod-key","auth_type":"password","username":"root","password":"top-secret-password","sudo_password":"sudo-pw"}`))
	req.Header.Set("Authorization", "Bearer "+authResp.AccessToken)
	router.ServeHTTP(rec, req)
	if rec.Code != 201 {
		t.Fatalf("create credential failed: %d %s", rec.Code, rec.Body.String())
	}
	if bytes.Contains(rec.Body.Bytes(), []byte("top-secret-password")) {
		t.Fatal("secret leaked in API response!")
	}
	var credResp struct {
		ID              string `json:"id"`
		HasPassword     bool   `json:"has_password"`
		HasSudoPassword bool   `json:"has_sudo_password"`
	}
	_ = json.Unmarshal(rec.Body.Bytes(), &credResp)
	if !credResp.HasPassword || !credResp.HasSudoPassword {
		t.Fatalf("expected has_password & has_sudo_password true, got %+v", credResp)
	}

	// 4. Create Server
	rec = httptest.NewRecorder()
	req = httptest.NewRequest(http.MethodPost, "/api/v1/servers", bytes.NewBufferString(`{"name":"edge-01","host":"192.168.1.50","port":22,"credential_id":"`+credResp.ID+`"}`))
	req.Header.Set("Authorization", "Bearer "+authResp.AccessToken)
	router.ServeHTTP(rec, req)
	if rec.Code != 201 {
		t.Fatalf("create server failed: %d %s", rec.Code, rec.Body.String())
	}

	// 5. Create Viewer user and verify RBAC blocks write endpoints
	rec = httptest.NewRecorder()
	req = httptest.NewRequest(http.MethodPost, "/api/v1/users", bytes.NewBufferString(`{"username":"viewer1","password":"Password123","role":"viewer"}`))
	req.Header.Set("Authorization", "Bearer "+authResp.AccessToken)
	router.ServeHTTP(rec, req)
	if rec.Code != 201 {
		t.Fatalf("create viewer failed: %d %s", rec.Code, rec.Body.String())
	}
	rec = httptest.NewRecorder()
	req = httptest.NewRequest(http.MethodPost, "/api/v1/auth/login", bytes.NewBufferString(`{"username":"viewer1","password":"Password123"}`))
	router.ServeHTTP(rec, req)
	var viewerAuth struct {
		AccessToken string `json:"access_token"`
	}
	_ = json.Unmarshal(rec.Body.Bytes(), &viewerAuth)
	rec = httptest.NewRecorder()
	req = httptest.NewRequest(http.MethodPost, "/api/v1/snippets", bytes.NewBufferString(`{"name":"x","content":"ls"}`))
	req.Header.Set("Authorization", "Bearer "+viewerAuth.AccessToken)
	router.ServeHTTP(rec, req)
	if rec.Code != http.StatusForbidden {
		t.Fatalf("expected viewer RBAC 403, got %d", rec.Code)
	}

	// 6. Create MCP Token and call /mcp tools/list
	rec = httptest.NewRecorder()
	req = httptest.NewRequest(http.MethodPost, "/api/v1/mcp-tokens", bytes.NewBufferString(`{"name":"cursor","permission_level":"ops_readwrite","allow_all_servers":true}`))
	req.Header.Set("Authorization", "Bearer "+authResp.AccessToken)
	router.ServeHTTP(rec, req)
	if rec.Code != 201 {
		t.Fatalf("create mcp token failed: %d %s", rec.Code, rec.Body.String())
	}
	var mcpResp struct {
		PlainToken string `json:"plain_token"`
	}
	_ = json.Unmarshal(rec.Body.Bytes(), &mcpResp)

	rec = httptest.NewRecorder()
	req = httptest.NewRequest(http.MethodPost, "/mcp", bytes.NewBufferString(`{"jsonrpc":"2.0","id":1,"method":"tools/list"}`))
	req.Header.Set("Authorization", "Bearer "+mcpResp.PlainToken)
	router.ServeHTTP(rec, req)
	if rec.Code != 200 || !bytes.Contains(rec.Body.Bytes(), []byte("execute_shell_command")) {
		t.Fatalf("mcp tools/list failed: %d %s", rec.Code, rec.Body.String())
	}

	// 7. Draft SSH test-connection validates required params and returns structured result
	rec = httptest.NewRecorder()
	req = httptest.NewRequest(http.MethodPost, "/api/v1/servers/test-connection", bytes.NewBufferString(`{"host":"","credential_id":""}`))
	req.Header.Set("Authorization", "Bearer "+authResp.AccessToken)
	router.ServeHTTP(rec, req)
	if rec.Code != http.StatusBadRequest {
		t.Fatalf("expected 400 for empty draft test-connection, got %d", rec.Code)
	}
	rec = httptest.NewRecorder()
	req = httptest.NewRequest(http.MethodPost, "/api/v1/servers/test-connection", bytes.NewBufferString(`{"host":"127.0.0.1","port":1,"credential_id":"`+credResp.ID+`"}`))
	req.Header.Set("Authorization", "Bearer "+authResp.AccessToken)
	router.ServeHTTP(rec, req)
	if rec.Code != http.StatusOK || !bytes.Contains(rec.Body.Bytes(), []byte(`"ok":false`)) {
		t.Fatalf("expected 200 ok:false for closed port draft test, got %d %s", rec.Code, rec.Body.String())
	}
}
