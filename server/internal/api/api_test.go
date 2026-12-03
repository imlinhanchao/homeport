package api

import (
	"bytes"
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"

	"homeport/internal/agent"
	"homeport/internal/alert"
	"homeport/internal/audit"
	"homeport/internal/auth"
	"homeport/internal/crypto"
	"homeport/internal/mcp"
	"homeport/internal/monitor"
	"homeport/internal/sshpool"
	"homeport/internal/store"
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

func TestReleaseConfigAndLatestProxy(t *testing.T) {
	router, st := newTestRouter(t)
	defer st.Close()

	// Setup admin user so we can test PUT /releases/config
	rec := httptest.NewRecorder()
	req := httptest.NewRequest(http.MethodPost, "/api/v1/setup/init", bytes.NewBufferString(`{"username":"admin","password":"Password123!"}`))
	req.Header.Set("Content-Type", "application/json")
	router.ServeHTTP(rec, req)
	if rec.Code != 200 {
		t.Fatalf("setup/init failed: %d %s", rec.Code, rec.Body.String())
	}
	var setupData map[string]any
	_ = json.Unmarshal(rec.Body.Bytes(), &setupData)
	token, _ := setupData["access_token"].(string)

	// Default config should return imlinhanchao/homeport
	rec = httptest.NewRecorder()
	router.ServeHTTP(rec, httptest.NewRequest(http.MethodGet, "/api/v1/releases/config", nil))
	if rec.Code != 200 {
		t.Fatalf("get release config failed: %d %s", rec.Code, rec.Body.String())
	}
	var cfg map[string]string
	_ = json.Unmarshal(rec.Body.Bytes(), &cfg)
	if cfg["github_repo"] != "imlinhanchao/homeport" {
		t.Fatalf("expected default repo imlinhanchao/homeport, got %q", cfg["github_repo"])
	}

	// Update config with full GitHub URL -> normalized owner/repo
	rec = httptest.NewRecorder()
	putReq := httptest.NewRequest(http.MethodPut, "/api/v1/releases/config", bytes.NewBufferString(`{"github_repo":"https://github.com/custom-org/custom-svr.git"}`))
	putReq.Header.Set("Authorization", "Bearer "+token)
	putReq.Header.Set("Content-Type", "application/json")
	router.ServeHTTP(rec, putReq)
	if rec.Code != 200 {
		t.Fatalf("put release config failed: %d %s", rec.Code, rec.Body.String())
	}
	_ = json.Unmarshal(rec.Body.Bytes(), &cfg)
	if cfg["github_repo"] != "custom-org/custom-svr" {
		t.Fatalf("expected normalized repo custom-org/custom-svr, got %q", cfg["github_repo"])
	}

	// Invalid repo format should be rejected
	rec = httptest.NewRecorder()
	badReq := httptest.NewRequest(http.MethodPut, "/api/v1/releases/config", bytes.NewBufferString(`{"github_repo":"not-a-repo"}`))
	badReq.Header.Set("Authorization", "Bearer "+token)
	badReq.Header.Set("Content-Type", "application/json")
	router.ServeHTTP(rec, badReq)
	if rec.Code != 400 {
		t.Fatalf("expected 400 for invalid repo, got %d", rec.Code)
	}

	// Proxy /releases/latest against mock GitHub API server
	mockGH := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/repos/custom-org/custom-svr/releases/latest" {
			http.NotFound(w, r)
			return
		}
		w.Header().Set("Content-Type", "application/json")
		_, _ = w.Write([]byte(`{"tag_name":"v1.2.3","name":"Homeport v1.2.3","assets":[{"name":"homeport-android-v1.2.3.apk","size":12345,"browser_download_url":"https://example.com/app.apk","download_count":3}]}`))
	}))
	defer mockGH.Close()
	t.Setenv("HOMEPORT_GITHUB_API_URL", mockGH.URL)

	rec = httptest.NewRecorder()
	router.ServeHTTP(rec, httptest.NewRequest(http.MethodGet, "/api/v1/releases/latest?refresh=1", nil))
	if rec.Code != 200 {
		t.Fatalf("releases/latest failed: %d %s", rec.Code, rec.Body.String())
	}
	var rel map[string]any
	_ = json.Unmarshal(rec.Body.Bytes(), &rel)
	if rel["tag_name"] != "v1.2.3" {
		t.Fatalf("expected tag_name v1.2.3, got %v", rel["tag_name"])
	}
}

func TestQuickCommandAPIGuards(t *testing.T) {
	router, st := newTestRouter(t)
	defer st.Close()

	rec := httptest.NewRecorder()
	req := httptest.NewRequest(http.MethodPost, "/api/v1/setup/init", bytes.NewBufferString(`{"username":"admin","password":"Password123!"}`))
	router.ServeHTTP(rec, req)
	if rec.Code != 200 {
		t.Fatalf("setup init failed: %d %s", rec.Code, rec.Body.String())
	}
	var authResp struct {
		AccessToken string `json:"access_token"`
	}
	_ = json.Unmarshal(rec.Body.Bytes(), &authResp)

	// Create Credential & Server
	rec = httptest.NewRecorder()
	req = httptest.NewRequest(http.MethodPost, "/api/v1/credentials", bytes.NewBufferString(`{"name":"k1","auth_type":"password","username":"root","password":"pw"}`))
	req.Header.Set("Authorization", "Bearer "+authResp.AccessToken)
	router.ServeHTTP(rec, req)
	var cred struct {
		ID string `json:"id"`
	}
	_ = json.Unmarshal(rec.Body.Bytes(), &cred)

	rec = httptest.NewRecorder()
	req = httptest.NewRequest(http.MethodPost, "/api/v1/servers", bytes.NewBufferString(`{"name":"quick-srv","host":"127.0.0.1","port":22,"credential_id":"`+cred.ID+`"}`))
	req.Header.Set("Authorization", "Bearer "+authResp.AccessToken)
	router.ServeHTTP(rec, req)
	if rec.Code != 201 {
		t.Fatalf("create server failed: %d %s", rec.Code, rec.Body.String())
	}
	var srv struct {
		ID string `json:"id"`
	}
	_ = json.Unmarshal(rec.Body.Bytes(), &srv)

	// 1. Empty question rejected with 400
	rec = httptest.NewRecorder()
	req = httptest.NewRequest(http.MethodPost, "/api/v1/ai/quick-command", bytes.NewBufferString(`{"server_id":"`+srv.ID+`","question":"   "}`))
	req.Header.Set("Authorization", "Bearer "+authResp.AccessToken)
	router.ServeHTTP(rec, req)
	if rec.Code != http.StatusBadRequest {
		t.Fatalf("expected 400 for empty quick question, got %d %s", rec.Code, rec.Body.String())
	}

	// 2. Blocked command rejected with 400
	rec = httptest.NewRecorder()
	req = httptest.NewRequest(http.MethodPost, "/api/v1/ai/quick-execute", bytes.NewBufferString(`{"server_id":"`+srv.ID+`","command":"rm -rf /"}`))
	req.Header.Set("Authorization", "Bearer "+authResp.AccessToken)
	router.ServeHTTP(rec, req)
	if rec.Code != http.StatusBadRequest {
		t.Fatalf("expected 400 for blocked quick command, got %d %s", rec.Code, rec.Body.String())
	}
}
