package mcp

import (
	"bytes"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	"server-master/internal/audit"
	"server-master/internal/crypto"
	"server-master/internal/store"
)

func TestMCPScopeAndAllowlist(t *testing.T) {
	st, err := store.Open(":memory:")
	if err != nil {
		t.Fatal(err)
	}
	defer st.Close()

	_ = st.CreateCredential(store.Credential{
		ID: "cred-1", Name: "c", AuthType: "password", Username: "root", SecretEnc: []byte("enc"),
	})
	_ = st.CreateServer(store.Server{ID: "srv-allowed", Name: "allowed", Host: "10.0.0.1", Port: 22, CredentialID: "cred-1", PollIntervalSec: 15})
	_ = st.CreateServer(store.Server{ID: "srv-denied", Name: "denied", Host: "10.0.0.2", Port: 22, CredentialID: "cred-1", PollIntervalSec: 15})

	rawToken := "sm_mcp_test_secret"
	_ = st.CreateMCPToken(store.MCPToken{
		ID:               "tok-1",
		Name:             "diag",
		TokenPrefix:      "sm_mcp_test",
		TokenHash:        crypto.HashToken(rawToken),
		PermissionLevel:  "diag_readonly",
		AllowAllServers:  false,
		AllowedServerIDs: []string{"srv-allowed"},
		CreatedAt:        time.Now().Unix(),
	})

	srv := NewServer(st, nil, audit.NewLogger(st))

	// 1. Initialize
	req := httptest.NewRequest(http.MethodPost, "/mcp", bytes.NewBufferString(`{"jsonrpc":"2.0","id":1,"method":"initialize"}`))
	req.Header.Set("Authorization", "Bearer "+rawToken)
	rec := httptest.NewRecorder()
	srv.HandleStreamableHTTP(rec, req)
	if rec.Code != http.StatusOK {
		t.Fatalf("expected 200 on initialize, got %d: %s", rec.Code, rec.Body.String())
	}

	// 2. tools/call list_servers should only return srv-allowed
	req2 := httptest.NewRequest(http.MethodPost, "/mcp", bytes.NewBufferString(`{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"list_servers","arguments":{}}}`))
	req2.Header.Set("Authorization", "Bearer "+rawToken)
	rec2 := httptest.NewRecorder()
	srv.HandleStreamableHTTP(rec2, req2)
	var rpc2 struct {
		Result struct {
			Content []struct {
				Text string `json:"text"`
			} `json:"content"`
		} `json:"result"`
	}
	_ = json.Unmarshal(rec2.Body.Bytes(), &rpc2)
	if len(rpc2.Result.Content) == 0 || !bytes.Contains([]byte(rpc2.Result.Content[0].Text), []byte("srv-allowed")) || bytes.Contains([]byte(rpc2.Result.Content[0].Text), []byte("srv-denied")) {
		t.Fatalf("allowlist enforcement failed: %s", rec2.Body.String())
	}

	// 3. diag_readonly token must reject mutating execute_shell_command
	req3 := httptest.NewRequest(http.MethodPost, "/mcp", bytes.NewBufferString(`{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"execute_shell_command","arguments":{"server_id":"srv-allowed","command":"systemctl restart nginx"}}}`))
	req3.Header.Set("Authorization", "Bearer "+rawToken)
	rec3 := httptest.NewRecorder()
	srv.HandleStreamableHTTP(rec3, req3)
	if !bytes.Contains(rec3.Body.Bytes(), []byte(`"isError":true`)) {
		t.Fatalf("expected diag_readonly to reject mutating command: %s", rec3.Body.String())
	}
}
