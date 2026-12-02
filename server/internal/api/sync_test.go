package api

import (
	"bytes"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"

	"server-master/internal/store"
)

func TestTwoWaySyncLWWAndTombstones(t *testing.T) {
	router, st := newTestRouter(t)
	defer st.Close()

	// 1. Initialize admin & get token
	rec := httptest.NewRecorder()
	req := httptest.NewRequest(http.MethodPost, "/api/v1/setup/init", bytes.NewBufferString(`{"username":"admin","password":"Password123"}`))
	router.ServeHTTP(rec, req)
	if rec.Code != 200 {
		t.Fatalf("setup init failed: %d %s", rec.Code, rec.Body.String())
	}
	var adminAuth struct {
		AccessToken string `json:"access_token"`
	}
	_ = json.Unmarshal(rec.Body.Bytes(), &adminAuth)

	// 2. Non-admin operator must be rejected with 403 on /api/v1/sync
	rec = httptest.NewRecorder()
	req = httptest.NewRequest(http.MethodPost, "/api/v1/users", bytes.NewBufferString(`{"username":"op1","password":"Password123","role":"operator"}`))
	req.Header.Set("Authorization", "Bearer "+adminAuth.AccessToken)
	router.ServeHTTP(rec, req)
	if rec.Code != 201 {
		t.Fatalf("create operator failed: %d %s", rec.Code, rec.Body.String())
	}
	rec = httptest.NewRecorder()
	req = httptest.NewRequest(http.MethodPost, "/api/v1/auth/login", bytes.NewBufferString(`{"username":"op1","password":"Password123"}`))
	router.ServeHTTP(rec, req)
	var opAuth struct {
		AccessToken string `json:"access_token"`
	}
	_ = json.Unmarshal(rec.Body.Bytes(), &opAuth)

	rec = httptest.NewRecorder()
	req = httptest.NewRequest(http.MethodPost, "/api/v1/sync", bytes.NewBufferString(`{}`))
	req.Header.Set("Authorization", "Bearer "+opAuth.AccessToken)
	router.ServeHTTP(rec, req)
	if rec.Code != http.StatusForbidden {
		t.Fatalf("expected 403 for non-admin sync, got %d", rec.Code)
	}

	// 3. Create an existing server-side credential + host at 10.0.0.99:22
	rec = httptest.NewRecorder()
	req = httptest.NewRequest(http.MethodPost, "/api/v1/credentials", bytes.NewBufferString(`{"name":"srv-cred","auth_type":"password","username":"ubuntu","password":"srv-secret"}`))
	req.Header.Set("Authorization", "Bearer "+adminAuth.AccessToken)
	router.ServeHTTP(rec, req)
	if rec.Code != 201 {
		t.Fatalf("create credential failed: %d %s", rec.Code, rec.Body.String())
	}
	var srvCred store.Credential
	_ = json.Unmarshal(rec.Body.Bytes(), &srvCred)

	rec = httptest.NewRecorder()
	req = httptest.NewRequest(http.MethodPost, "/api/v1/servers", bytes.NewBufferString(`{"name":"web-01","host":"10.0.0.99","port":22,"credential_id":"`+srvCred.ID+`"}`))
	req.Header.Set("Authorization", "Bearer "+adminAuth.AccessToken)
	router.ServeHTTP(rec, req)
	if rec.Code != 201 {
		t.Fatalf("create server failed: %d %s", rec.Code, rec.Body.String())
	}
	var srvExisting store.Server
	_ = json.Unmarshal(rec.Body.Bytes(), &srvExisting)

	// 4. Client pushes a group, credential, jump server + target server (target references jump in reverse order), plus a duplicate host:port server
	syncReq := SyncRequest{
		Groups: []SyncGroupItem{
			{ID: "grp-1", Name: "Production", CreatedAt: 1000, UpdatedAt: 1000},
		},
		Credentials: []SyncCredentialItem{
			{
				ID:       "cred-1",
				Name:     "client-key",
				AuthType: "password",
				Username: "root",
				Secret:   store.CredentialSecret{Password: "client-pw-123"},
				CreatedAt: 1000,
				UpdatedAt: 1000,
			},
		},
		Servers: []SyncServerItem{
			// Target appears before Jump to verify two-pass jump_server_id resolution
			{
				ID:           "srv-target",
				Name:         "app-node",
				GroupID:      "grp-1",
				Host:         "10.0.1.20",
				Port:         22,
				CredentialID: "cred-1",
				JumpServerID: "srv-jump",
				CreatedAt:    1000,
				UpdatedAt:    1000,
			},
			{
				ID:           "srv-jump",
				Name:         "bastion",
				GroupID:      "grp-1",
				Host:         "203.0.113.10",
				Port:         2222,
				CredentialID: "cred-1",
				CreatedAt:    1000,
				UpdatedAt:    1000,
			},
			// Duplicate host:port with same name -> preserved as dual entry + conflict report
			{
				ID:           "srv-dup",
				Name:         "web-01",
				Host:         "10.0.0.99",
				Port:         22,
				CredentialID: "cred-1",
				CreatedAt:    1000,
				UpdatedAt:    1000,
			},
		},
	}
	bodyBytes, _ := json.Marshal(syncReq)
	rec = httptest.NewRecorder()
	req = httptest.NewRequest(http.MethodPost, "/api/v1/sync", bytes.NewReader(bodyBytes))
	req.Header.Set("Authorization", "Bearer "+adminAuth.AccessToken)
	router.ServeHTTP(rec, req)
	if rec.Code != 200 {
		t.Fatalf("sync failed: %d %s", rec.Code, rec.Body.String())
	}
	var resp SyncResponse
	if err := json.Unmarshal(rec.Body.Bytes(), &resp); err != nil {
		t.Fatal(err)
	}
	if len(resp.Conflicts) != 1 || resp.Conflicts[0].ClientID != "srv-dup" {
		t.Fatalf("expected 1 duplicate host conflict for srv-dup, got %+v", resp.Conflicts)
	}
	foundTargetJump := false
	for _, s := range resp.Servers {
		if s.ID == "srv-target" && s.JumpServerID == "srv-jump" {
			foundTargetJump = true
		}
	}
	if !foundTargetJump {
		t.Fatalf("expected srv-target jump_server_id=srv-jump after two-pass insert")
	}

	// Verify regular GET /api/v1/credentials NEVER leaks plaintext secrets
	rec = httptest.NewRecorder()
	req = httptest.NewRequest(http.MethodGet, "/api/v1/credentials", nil)
	req.Header.Set("Authorization", "Bearer "+adminAuth.AccessToken)
	router.ServeHTTP(rec, req)
	if bytes.Contains(rec.Body.Bytes(), []byte("client-pw-123")) {
		t.Fatal("GET /api/v1/credentials leaked plaintext password")
	}

	// 5. LWW test: client sends newer UpdatedAt for srv-jump, and older UpdatedAt for srvExisting
	syncLWW := SyncRequest{
		Servers: []SyncServerItem{
			{
				ID:           "srv-jump",
				Name:         "bastion-renamed",
				GroupID:      "grp-1",
				Host:         "203.0.113.10",
				Port:         2222,
				CredentialID: "cred-1",
				CreatedAt:    1000,
				UpdatedAt:    2000, // newer than 1000 -> wins
			},
			{
				ID:           srvExisting.ID,
				Name:         "stale-client-name",
				Host:         "10.0.0.99",
				Port:         22,
				CredentialID: srvCred.ID,
				CreatedAt:    1,
				UpdatedAt:    1, // older than server UpdatedAt -> server wins
			},
		},
	}
	b2, _ := json.Marshal(syncLWW)
	rec = httptest.NewRecorder()
	req = httptest.NewRequest(http.MethodPost, "/api/v1/sync", bytes.NewReader(b2))
	req.Header.Set("Authorization", "Bearer "+adminAuth.AccessToken)
	router.ServeHTTP(rec, req)
	if rec.Code != 200 {
		t.Fatalf("sync LWW failed: %d %s", rec.Code, rec.Body.String())
	}
	var resp2 SyncResponse
	_ = json.Unmarshal(rec.Body.Bytes(), &resp2)
	for _, s := range resp2.Servers {
		if s.ID == "srv-jump" && s.Name != "bastion-renamed" {
			t.Fatalf("expected srv-jump renamed by client LWW, got %q", s.Name)
		}
		if s.ID == srvExisting.ID && s.Name != "web-01" {
			t.Fatalf("expected server LWW to preserve web-01, got %q", s.Name)
		}
	}

	// 6. Tombstone propagation: client deletes srv-dup, server deletes srv-target
	if err := st.DeleteServer("srv-target"); err != nil {
		t.Fatal(err)
	}
	syncTomb := SyncRequest{
		Tombstones: []store.SyncTombstone{
			{EntityType: "server", EntityID: "srv-dup", DeletedAt: 9999999999},
		},
	}
	b3, _ := json.Marshal(syncTomb)
	rec = httptest.NewRecorder()
	req = httptest.NewRequest(http.MethodPost, "/api/v1/sync", bytes.NewReader(b3))
	req.Header.Set("Authorization", "Bearer "+adminAuth.AccessToken)
	router.ServeHTTP(rec, req)
	if rec.Code != 200 {
		t.Fatalf("sync tombstone failed: %d %s", rec.Code, rec.Body.String())
	}
	var resp3 SyncResponse
	_ = json.Unmarshal(rec.Body.Bytes(), &resp3)
	for _, s := range resp3.Servers {
		if s.ID == "srv-dup" || s.ID == "srv-target" {
			t.Fatalf("expected tombstoned server %s to be absent", s.ID)
		}
	}
	if len(resp3.Tombstones) < 2 {
		t.Fatalf("expected both tombstones returned, got %+v", resp3.Tombstones)
	}
}
