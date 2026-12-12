package api

import (
	"bytes"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"

	"homeport/internal/store"
)

func setupServerCommandTest(t *testing.T) (http.Handler, *store.Store, string) {
	t.Helper()
	router, st := newTestRouter(t)
	rec := httptest.NewRecorder()
	req := httptest.NewRequest(http.MethodPost, "/api/v1/setup/init", bytes.NewBufferString(`{"username":"admin","password":"Password123!"}`))
	req.Header.Set("Content-Type", "application/json")
	router.ServeHTTP(rec, req)
	if rec.Code != http.StatusOK {
		t.Fatalf("setup init failed: %d %s", rec.Code, rec.Body.String())
	}
	var authResp struct {
		AccessToken string `json:"access_token"`
	}
	if err := json.Unmarshal(rec.Body.Bytes(), &authResp); err != nil || authResp.AccessToken == "" {
		t.Fatalf("missing access token: %s", rec.Body.String())
	}
	srv := store.Server{
		ID:              "srv-commands",
		Name:            "edge-01",
		Host:            "127.0.0.1",
		Port:            22,
		OSType:          "linux",
		PollIntervalSec: 15,
		Status:          "unknown",
		CreatedAt:       1700000000,
		UpdatedAt:       1700000000,
	}
	if err := st.CreateServer(srv); err != nil {
		t.Fatal(err)
	}
	return router, st, authResp.AccessToken
}

func authedRequest(router http.Handler, method, path, token, body string) *httptest.ResponseRecorder {
	var reader *bytes.Reader
	if body == "" {
		reader = bytes.NewReader(nil)
	} else {
		reader = bytes.NewReader([]byte(body))
	}
	req := httptest.NewRequest(method, path, reader)
	req.Header.Set("Authorization", "Bearer "+token)
	if body != "" {
		req.Header.Set("Content-Type", "application/json")
	}
	rec := httptest.NewRecorder()
	router.ServeHTTP(rec, req)
	return rec
}

func TestServerCommandCRUDAndCascade(t *testing.T) {
	router, st, token := setupServerCommandTest(t)
	defer st.Close()

	rec := authedRequest(router, http.MethodGet, "/api/v1/servers/srv-commands/commands", token, "")
	if rec.Code != http.StatusOK || bytes.TrimSpace(rec.Body.Bytes())[0] != '[' {
		t.Fatalf("expected empty command list, got %d %s", rec.Code, rec.Body.String())
	}

	rec = authedRequest(router, http.MethodPost, "/api/v1/servers/srv-commands/commands", token,
		`{"name":"磁盘空间","content":"df -h","description":"查看挂载点","use_sudo":false}`)
	if rec.Code != http.StatusCreated {
		t.Fatalf("create command failed: %d %s", rec.Code, rec.Body.String())
	}
	var created store.ServerCommand
	if err := json.Unmarshal(rec.Body.Bytes(), &created); err != nil {
		t.Fatal(err)
	}
	if created.ID == "" || created.ServerID != "srv-commands" || created.Name != "磁盘空间" {
		t.Fatalf("unexpected created command: %+v", created)
	}

	rec = authedRequest(router, http.MethodPost, "/api/v1/servers/srv-commands/commands", token, `{"name":"","content":""}`)
	if rec.Code != http.StatusBadRequest {
		t.Fatalf("expected 400 for empty command, got %d", rec.Code)
	}

	rec = authedRequest(router, http.MethodPut, "/api/v1/servers/srv-commands/commands/"+created.ID, token,
		`{"name":"磁盘与 inode","content":"df -hT && df -i","description":"","use_sudo":true}`)
	if rec.Code != http.StatusOK {
		t.Fatalf("update command failed: %d %s", rec.Code, rec.Body.String())
	}
	got, err := st.GetServerCommand("srv-commands", created.ID)
	if err != nil || got == nil {
		t.Fatalf("get command failed: %v %+v", err, got)
	}
	if got.Name != "磁盘与 inode" || !got.UseSudo || got.Content != "df -hT && df -i" {
		t.Fatalf("unexpected updated command: %+v", got)
	}

	// Cross-server writes must not find the command.
	other := store.Server{ID: "srv-other", Name: "other", Host: "127.0.0.2", Port: 22, CreatedAt: 1, UpdatedAt: 1}
	if err := st.CreateServer(other); err != nil {
		t.Fatal(err)
	}
	rec = authedRequest(router, http.MethodPut, "/api/v1/servers/srv-other/commands/"+created.ID, token,
		`{"name":"x","content":"ls"}`)
	if rec.Code != http.StatusNotFound {
		t.Fatalf("expected 404 for cross-server update, got %d", rec.Code)
	}

	// Deleting a server cascades its saved commands.
	if err := st.DeleteServer("srv-commands"); err != nil {
		t.Fatal(err)
	}
	got, err = st.GetServerCommand("srv-commands", created.ID)
	if err != nil || got != nil {
		t.Fatalf("expected command cascade delete, got %+v err=%v", got, err)
	}
}

func TestRunLocalServerCommandReturnsOutput(t *testing.T) {
	router, st, token := setupServerCommandTest(t)
	defer st.Close()

	local := store.Server{
		ID:              "srv-local-commands",
		Name:            "local",
		Host:            "127.0.0.1",
		IsLocal:         true,
		OSType:          "linux",
		PollIntervalSec: 15,
		Status:          "online",
		CreatedAt:       1700000000,
		UpdatedAt:       1700000000,
	}
	if err := st.CreateServer(local); err != nil {
		t.Fatal(err)
	}

	rec := authedRequest(router, http.MethodPost, "/api/v1/servers/srv-local-commands/commands", token,
		`{"name":"echo test","content":"echo homeport-command-ok"}`)
	if rec.Code != http.StatusCreated {
		t.Fatalf("create local command failed: %d %s", rec.Code, rec.Body.String())
	}
	var created store.ServerCommand
	_ = json.Unmarshal(rec.Body.Bytes(), &created)

	rec = authedRequest(router, http.MethodPost, "/api/v1/servers/srv-local-commands/commands/"+created.ID+"/run", token, `{}`)
	if rec.Code != http.StatusOK {
		t.Fatalf("run local command failed: %d %s", rec.Code, rec.Body.String())
	}
	var result struct {
		Output   string `json:"output"`
		ExitCode int    `json:"exit_code"`
		Name     string `json:"name"`
	}
	if err := json.Unmarshal(rec.Body.Bytes(), &result); err != nil {
		t.Fatal(err)
	}
	if result.ExitCode != 0 || result.Name != "echo test" || !bytes.Contains([]byte(result.Output), []byte("homeport-command-ok")) {
		t.Fatalf("unexpected local command result: %+v", result)
	}

	// A failing command still returns a structured result with its exit code.
	rec = authedRequest(router, http.MethodPost, "/api/v1/servers/srv-local-commands/commands", token,
		`{"name":"fail test","content":"exit 7"}`)
	if rec.Code != http.StatusCreated {
		t.Fatalf("create failing command failed: %d %s", rec.Code, rec.Body.String())
	}
	_ = json.Unmarshal(rec.Body.Bytes(), &created)
	rec = authedRequest(router, http.MethodPost, "/api/v1/servers/srv-local-commands/commands/"+created.ID+"/run", token, `{}`)
	if rec.Code != http.StatusOK {
		t.Fatalf("run failing command failed: %d %s", rec.Code, rec.Body.String())
	}
	result = struct {
		Output   string `json:"output"`
		ExitCode int    `json:"exit_code"`
		Name     string `json:"name"`
	}{}
	_ = json.Unmarshal(rec.Body.Bytes(), &result)
	if result.ExitCode != 7 {
		t.Fatalf("expected exit code 7, got %+v", result)
	}
}

func TestRunServerCommandBlocksDangerousCommands(t *testing.T) {
	router, st, token := setupServerCommandTest(t)
	defer st.Close()

	rec := authedRequest(router, http.MethodPost, "/api/v1/servers/srv-commands/commands", token,
		`{"name":"危险命令","content":"rm -rf /"}`)
	if rec.Code != http.StatusCreated {
		t.Fatalf("create blocked command failed: %d %s", rec.Code, rec.Body.String())
	}
	var created store.ServerCommand
	_ = json.Unmarshal(rec.Body.Bytes(), &created)

	rec = authedRequest(router, http.MethodPost, "/api/v1/servers/srv-commands/commands/"+created.ID+"/run", token, `{}`)
	if rec.Code != http.StatusBadRequest {
		t.Fatalf("expected 400 for blocked run, got %d %s", rec.Code, rec.Body.String())
	}
	if !bytes.Contains(rec.Body.Bytes(), []byte("安全策略")) {
		t.Fatalf("expected safety policy message, got %s", rec.Body.String())
	}
}

func TestServerCommandViewerReadOnly(t *testing.T) {
	router, st, token := setupServerCommandTest(t)
	defer st.Close()

	rec := authedRequest(router, http.MethodPost, "/api/v1/users", token,
		`{"username":"viewer1","password":"Password123!","role":"viewer"}`)
	if rec.Code != http.StatusCreated {
		t.Fatalf("create viewer failed: %d %s", rec.Code, rec.Body.String())
	}
	rec = authedRequest(router, http.MethodPost, "/api/v1/auth/login", "", `{"username":"viewer1","password":"Password123!"}`)
	if rec.Code != http.StatusOK {
		t.Fatalf("viewer login failed: %d %s", rec.Code, rec.Body.String())
	}
	var viewerAuth struct {
		AccessToken string `json:"access_token"`
	}
	_ = json.Unmarshal(rec.Body.Bytes(), &viewerAuth)

	rec = authedRequest(router, http.MethodGet, "/api/v1/servers/srv-commands/commands", viewerAuth.AccessToken, "")
	if rec.Code != http.StatusOK {
		t.Fatalf("viewer should read commands, got %d", rec.Code)
	}
	rec = authedRequest(router, http.MethodPost, "/api/v1/servers/srv-commands/commands", viewerAuth.AccessToken, `{"name":"x","content":"ls"}`)
	if rec.Code != http.StatusForbidden {
		t.Fatalf("viewer should not create commands, got %d", rec.Code)
	}
}
