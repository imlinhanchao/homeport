package api

import (
	"bytes"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"github.com/gorilla/websocket"
)

func TestTerminalWSPingPongAndServerHeartbeat(t *testing.T) {
	origPing := wsPingInterval
	origWait := wsPongWait
	wsPingInterval = 40 * time.Millisecond
	wsPongWait = 2 * time.Second
	t.Cleanup(func() {
		wsPingInterval = origPing
		wsPongWait = origWait
	})

	router, st := newTestRouter(t)
	defer st.Close()

	// Setup admin user
	rec := httptest.NewRecorder()
	req := httptest.NewRequest(http.MethodPost, "/api/v1/setup/init", bytes.NewBufferString(`{"username":"admin","password":"Password123"}`))
	router.ServeHTTP(rec, req)
	if rec.Code != 200 {
		t.Fatalf("setup init failed: %d %s", rec.Code, rec.Body.String())
	}
	var authResp struct {
		AccessToken string `json:"access_token"`
	}
	_ = json.Unmarshal(rec.Body.Bytes(), &authResp)

	// Create local host server so terminal WS uses local PTY without external SSH
	rec = httptest.NewRecorder()
	req = httptest.NewRequest(http.MethodPost, "/api/v1/servers", bytes.NewBufferString(`{"name":"local-node","host":"127.0.0.1","port":22,"is_local":true}`))
	req.Header.Set("Authorization", "Bearer "+authResp.AccessToken)
	router.ServeHTTP(rec, req)
	if rec.Code != 201 {
		t.Fatalf("create local server failed: %d %s", rec.Code, rec.Body.String())
	}
	var srvResp struct {
		ID string `json:"id"`
	}
	_ = json.Unmarshal(rec.Body.Bytes(), &srvResp)

	ts := httptest.NewServer(router)
	defer ts.Close()

	wsURL := "ws" + strings.TrimPrefix(ts.URL, "http") + "/api/v1/ws/terminal/" + srvResp.ID + "?token=" + authResp.AccessToken
	conn, _, err := websocket.DefaultDialer.Dial(wsURL, nil)
	if err != nil {
		t.Fatalf("ws dial failed: %v", err)
	}
	defer conn.Close()

	var serverPingCount atomic.Int32
	conn.SetPingHandler(func(appData string) error {
		serverPingCount.Add(1)
		return conn.WriteControl(websocket.PongMessage, []byte(appData), time.Now().Add(time.Second))
	})

	// Send JSON ping from client -> expect JSON {"type":"pong"}
	if err := conn.WriteMessage(websocket.TextMessage, []byte(`{"type":"ping"}`)); err != nil {
		t.Fatalf("write ping failed: %v", err)
	}

	gotPong := false
	deadline := time.Now().Add(2 * time.Second)
	_ = conn.SetReadDeadline(deadline)
	for time.Now().Before(deadline) {
		msgType, data, err := conn.ReadMessage()
		if err != nil {
			t.Fatalf("read ws message failed: %v", err)
		}
		if msgType == websocket.TextMessage {
			var envelope map[string]any
			if json.Unmarshal(data, &envelope) == nil && envelope["type"] == "pong" {
				gotPong = true
			}
		}
		if gotPong && serverPingCount.Load() >= 2 {
			break
		}
	}

	if !gotPong {
		t.Fatal("expected JSON pong response to client ping")
	}
	if serverPingCount.Load() < 2 {
		t.Fatalf("expected server to emit periodic WS ping frames, got %d", serverPingCount.Load())
	}

	// Cleanly close PTY session via close control message
	_ = conn.WriteMessage(websocket.TextMessage, []byte(`{"type":"close"}`))
}
