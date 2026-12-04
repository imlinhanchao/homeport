package api

import (
	"encoding/json"
	"net/http"
	"strconv"
	"sync"
	"time"

	"github.com/go-chi/chi/v5"
	"github.com/google/uuid"
	"github.com/gorilla/websocket"
	"homeport/internal/audit"
	"homeport/internal/auth"
	"homeport/internal/sshpool"
	"homeport/internal/store"
)

var wsUpgrader = websocket.Upgrader{
	ReadBufferSize:  8192,
	WriteBufferSize: 8192,
	CheckOrigin:     func(r *http.Request) bool { return true },
}

var (
	wsPingInterval = 25 * time.Second
	wsPongWait     = 75 * time.Second
)

// WSHub manages live event subscribers (/api/v1/ws/events).
type WSHub struct {
	mu      sync.Mutex
	clients map[*wsClient]bool
}

type wsClient struct {
	conn *websocket.Conn
	send chan []byte
}

// NewWSHub creates a WSHub.
func NewWSHub() *WSHub {
	return &WSHub{clients: make(map[*wsClient]bool)}
}

// BroadcastEvent sends a JSON event envelope to all connected clients.
func (h *WSHub) BroadcastEvent(eventType string, payload any) {
	b, err := json.Marshal(map[string]any{
		"type": eventType,
		"data": payload,
		"ts":   time.Now().Unix(),
	})
	if err != nil {
		return
	}
	h.mu.Lock()
	defer h.mu.Unlock()
	for c := range h.clients {
		select {
		case c.send <- b:
		default:
		}
	}
}

// HandleEventsWS upgrades /api/v1/ws/events to push real-time metrics and alerts.
func (h *WSHub) HandleEventsWS(w http.ResponseWriter, r *http.Request) {
	conn, err := wsUpgrader.Upgrade(w, r, nil)
	if err != nil {
		return
	}
	c := &wsClient{conn: conn, send: make(chan []byte, 64)}
	h.mu.Lock()
	h.clients[c] = true
	h.mu.Unlock()

	defer func() {
		h.mu.Lock()
		delete(h.clients, c)
		h.mu.Unlock()
		close(c.send)
		_ = conn.Close()
	}()

	_ = conn.SetReadDeadline(time.Now().Add(wsPongWait))
	conn.SetPongHandler(func(string) error {
		_ = conn.SetReadDeadline(time.Now().Add(wsPongWait))
		return nil
	})

	go func() {
		pingTicker := time.NewTicker(wsPingInterval)
		defer pingTicker.Stop()
		for {
			select {
			case msg, ok := <-c.send:
				if !ok {
					return
				}
				_ = conn.SetWriteDeadline(time.Now().Add(10 * time.Second))
				if err := conn.WriteMessage(websocket.TextMessage, msg); err != nil {
					return
				}
			case <-pingTicker.C:
				_ = conn.SetWriteDeadline(time.Now().Add(10 * time.Second))
				if err := conn.WriteMessage(websocket.PingMessage, nil); err != nil {
					return
				}
			}
		}
	}()

	// Keep reading until client closes
	for {
		if _, _, err := conn.ReadMessage(); err != nil {
			return
		}
		_ = conn.SetReadDeadline(time.Now().Add(wsPongWait))
	}
}

// HandleTerminalWS handles interactive PTY sessions with ring-buffer reconnect recovery.
func HandleTerminalWS(st *store.Store, ptyMgr *sshpool.PTYManager, aud *audit.Logger) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		claims := auth.ClaimsFromContext(r.Context())
		if claims == nil || (claims.Role != "admin" && claims.Role != "operator") {
			http.Error(w, `{"error":"forbidden"}`, http.StatusForbidden)
			return
		}
		serverID := chi.URLParam(r, "serverId")
		srv, err := st.GetServer(serverID)
		if err != nil || srv == nil {
			http.Error(w, `{"error":"server not found"}`, http.StatusNotFound)
			return
		}

		sessionID := r.URL.Query().Get("session_id")
		cols, _ := strconv.Atoi(r.URL.Query().Get("cols"))
		rows, _ := strconv.Atoi(r.URL.Query().Get("rows"))

		conn, err := wsUpgrader.Upgrade(w, r, nil)
		if err != nil {
			return
		}
		defer conn.Close()

		ptySess, resumed, err := ptyMgr.OpenOrResume(r.Context(), srv.ID, srv.Name, sessionID, cols, rows)
		if err != nil {
			errMsg, _ := json.Marshal(map[string]any{"type": "error", "message": err.Error()})
			_ = conn.WriteMessage(websocket.TextMessage, errMsg)
			return
		}

		aud.Record("web_shell", claims.Username, srv.ID, srv.Name, "terminal_open", "", "ok", "session="+ptySess.ID, 0)

		var writeMu sync.Mutex
		writeWS := func(msgType int, data []byte) error {
			writeMu.Lock()
			defer writeMu.Unlock()
			_ = conn.SetWriteDeadline(time.Now().Add(10 * time.Second))
			return conn.WriteMessage(msgType, data)
		}

		metaMsg, _ := json.Marshal(map[string]any{
			"type":        "session",
			"session_id":  ptySess.ID,
			"resumed":     resumed,
			"server_id":   srv.ID,
			"server_name": srv.Name,
		})
		if err := writeWS(websocket.TextMessage, metaMsg); err != nil {
			return
		}

		subID := uuid.NewString()
		snap, outCh, unsub := ptySess.Subscribe(subID)
		defer unsub()

		if len(snap) > 0 {
			if err := writeWS(websocket.BinaryMessage, snap); err != nil {
				return
			}
		}

		doneCh := make(chan struct{})
		var closeDoneOnce sync.Once
		closeDone := func() {
			closeDoneOnce.Do(func() {
				close(doneCh)
			})
		}
		defer closeDone()

		ptySess.OnExit(func(code int) {
			msg, _ := json.Marshal(map[string]any{"type": "exit", "code": code})
			_ = writeWS(websocket.TextMessage, msg)
			closeDone()
		})

		_ = conn.SetReadDeadline(time.Now().Add(wsPongWait))
		conn.SetPongHandler(func(string) error {
			_ = conn.SetReadDeadline(time.Now().Add(wsPongWait))
			return nil
		})

		// Writer pump from PTY -> WebSocket (+ periodic WS ping)
		go func() {
			pingTicker := time.NewTicker(wsPingInterval)
			defer pingTicker.Stop()
			for {
				select {
				case <-doneCh:
					return
				case chunk, ok := <-outCh:
					if !ok {
						return
					}
					if err := writeWS(websocket.BinaryMessage, chunk); err != nil {
						return
					}
				case <-pingTicker.C:
					if err := writeWS(websocket.PingMessage, nil); err != nil {
						return
					}
				}
			}
		}()

		// Reader loop from WebSocket -> PTY
		for {
			msgType, payload, err := conn.ReadMessage()
			if err != nil {
				return
			}
			_ = conn.SetReadDeadline(time.Now().Add(wsPongWait))
			if msgType == websocket.BinaryMessage {
				_ = ptySess.WriteInput(payload)
				continue
			}
			// Text JSON control frame
			var ctrl struct {
				Type string `json:"type"`
				Cols int    `json:"cols"`
				Rows int    `json:"rows"`
				Data string `json:"data"`
			}
			if err := json.Unmarshal(payload, &ctrl); err != nil {
				// Treat plain text as stdin fallback
				_ = ptySess.WriteInput(payload)
				continue
			}
			switch ctrl.Type {
			case "resize":
				_ = ptySess.Resize(ctrl.Cols, ctrl.Rows)
			case "input":
				_ = ptySess.WriteInput([]byte(ctrl.Data))
			case "close":
				ptyMgr.Kill(ptySess.ID)
				return
			case "ping":
				_ = writeWS(websocket.TextMessage, []byte(`{"type":"pong"}`))
			}
		}
	}
}
