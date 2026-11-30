package mcp

import (
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"strings"
	"sync"
	"time"

	"github.com/google/uuid"
	"server-master/internal/audit"
	"server-master/internal/crypto"
	"server-master/internal/sshpool"
	"server-master/internal/store"
)

// Server implements MCP over Streamable HTTP (/mcp) and legacy HTTP+SSE (/mcp/sse + /mcp/message).
type Server struct {
	st         *store.Store
	dispatcher *ToolDispatcher

	mu          sync.Mutex
	sseSessions map[string]chan string
}

// NewServer creates an MCP Server.
func NewServer(st *store.Store, pool *sshpool.Pool, aud *audit.Logger) *Server {
	return &Server{
		st:          st,
		dispatcher:  NewToolDispatcher(st, pool, aud),
		sseSessions: make(map[string]chan string),
	}
}

type rpcRequest struct {
	JSONRPC string          `json:"jsonrpc"`
	ID      json.RawMessage `json:"id,omitempty"`
	Method  string          `json:"method"`
	Params  json.RawMessage `json:"params,omitempty"`
}

type rpcResponse struct {
	JSONRPC string          `json:"jsonrpc"`
	ID      json.RawMessage `json:"id,omitempty"`
	Result  any             `json:"result,omitempty"`
	Error   *rpcError       `json:"error,omitempty"`
}

type rpcError struct {
	Code    int    `json:"code"`
	Message string `json:"message"`
}

func (s *Server) authenticate(r *http.Request) (*store.MCPToken, error) {
	hdr := r.Header.Get("Authorization")
	raw := ""
	if strings.HasPrefix(hdr, "Bearer ") {
		raw = strings.TrimSpace(strings.TrimPrefix(hdr, "Bearer "))
	} else if q := strings.TrimSpace(r.URL.Query().Get("token")); q != "" {
		raw = q
	}
	if raw == "" {
		return nil, fmt.Errorf("missing bearer token")
	}
	hash := crypto.HashToken(raw)
	tok, err := s.st.GetMCPTokenByHash(hash)
	if err != nil || tok == nil {
		return nil, fmt.Errorf("invalid mcp token")
	}
	if tok.ExpiresAt > 0 && time.Now().Unix() > tok.ExpiresAt {
		return nil, fmt.Errorf("mcp token expired")
	}
	_ = s.st.TouchMCPToken(tok.ID, time.Now().Unix())
	return tok, nil
}

// HandleStreamableHTTP handles MCP Streamable HTTP specification at POST/GET/DELETE /mcp.
func (s *Server) HandleStreamableHTTP(w http.ResponseWriter, r *http.Request) {
	tok, err := s.authenticate(r)
	if err != nil {
		http.Error(w, `{"error":"`+err.Error()+`"}`, http.StatusUnauthorized)
		return
	}

	switch r.Method {
	case http.MethodDelete:
		w.WriteHeader(http.StatusOK)
		return
	case http.MethodGet:
		// Optional server-initiated SSE stream for Streamable HTTP clients
		flusher, ok := w.(http.Flusher)
		if !ok {
			http.Error(w, "streaming unsupported", http.StatusInternalServerError)
			return
		}
		w.Header().Set("Content-Type", "text/event-stream")
		w.Header().Set("Cache-Control", "no-cache")
		w.Header().Set("Connection", "keep-alive")
		flusher.Flush()
		ticker := time.NewTicker(25 * time.Second)
		defer ticker.Stop()
		for {
			select {
			case <-r.Context().Done():
				return
			case <-ticker.C:
				_, _ = fmt.Fprintf(w, ": ping\n\n")
				flusher.Flush()
			}
		}
	case http.MethodPost:
		body, err := io.ReadAll(io.LimitReader(r.Body, 4*1024*1024))
		if err != nil {
			http.Error(w, `{"error":"read body"}`, http.StatusBadRequest)
			return
		}
		resp, isNotif := s.HandleJSONRPC(r, tok, body)
		if isNotif {
			w.WriteHeader(http.StatusAccepted)
			return
		}
		if sid := r.Header.Get("Mcp-Session-Id"); sid != "" {
			w.Header().Set("Mcp-Session-Id", sid)
		} else {
			w.Header().Set("Mcp-Session-Id", uuid.NewString())
		}
		w.Header().Set("Content-Type", "application/json")
		_ = json.NewEncoder(w).Encode(resp)
	default:
		http.Error(w, "method not allowed", http.StatusMethodNotAllowed)
	}
}

// HandleLegacySSE opens a legacy MCP SSE stream at GET /mcp/sse.
func (s *Server) HandleLegacySSE(w http.ResponseWriter, r *http.Request) {
	if _, err := s.authenticate(r); err != nil {
		http.Error(w, `{"error":"`+err.Error()+`"}`, http.StatusUnauthorized)
		return
	}
	flusher, ok := w.(http.Flusher)
	if !ok {
		http.Error(w, "streaming unsupported", http.StatusInternalServerError)
		return
	}

	sid := uuid.NewString()
	ch := make(chan string, 32)
	s.mu.Lock()
	s.sseSessions[sid] = ch
	s.mu.Unlock()
	defer func() {
		s.mu.Lock()
		delete(s.sseSessions, sid)
		s.mu.Unlock()
		close(ch)
	}()

	w.Header().Set("Content-Type", "text/event-stream")
	w.Header().Set("Cache-Control", "no-cache")
	w.Header().Set("Connection", "keep-alive")

	_, _ = fmt.Fprintf(w, "event: endpoint\ndata: /mcp/message?sessionId=%s\n\n", sid)
	flusher.Flush()

	ticker := time.NewTicker(25 * time.Second)
	defer ticker.Stop()
	for {
		select {
		case <-r.Context().Done():
			return
		case msg := <-ch:
			_, _ = fmt.Fprintf(w, "event: message\ndata: %s\n\n", msg)
			flusher.Flush()
		case <-ticker.C:
			_, _ = fmt.Fprintf(w, ": ping\n\n")
			flusher.Flush()
		}
	}
}

// HandleLegacyMessage receives JSON-RPC POSTs at /mcp/message?sessionId=...
func (s *Server) HandleLegacyMessage(w http.ResponseWriter, r *http.Request) {
	tok, err := s.authenticate(r)
	if err != nil {
		http.Error(w, `{"error":"`+err.Error()+`"}`, http.StatusUnauthorized)
		return
	}
	sid := r.URL.Query().Get("sessionId")
	body, err := io.ReadAll(io.LimitReader(r.Body, 4*1024*1024))
	if err != nil {
		http.Error(w, "bad body", http.StatusBadRequest)
		return
	}
	resp, isNotif := s.HandleJSONRPC(r, tok, body)
	if !isNotif {
		b, _ := json.Marshal(resp)
		s.mu.Lock()
		ch := s.sseSessions[sid]
		s.mu.Unlock()
		if ch != nil {
			select {
			case ch <- string(b):
			default:
			}
		}
	}
	w.WriteHeader(http.StatusAccepted)
}

// HandleJSONRPC processes a single JSON-RPC 2.0 MCP request.
func (s *Server) HandleJSONRPC(r *http.Request, tok *store.MCPToken, raw []byte) (rpcResponse, bool) {
	var req rpcRequest
	if err := json.Unmarshal(raw, &req); err != nil {
		return rpcResponse{
			JSONRPC: "2.0",
			Error:   &rpcError{Code: -32700, Message: "parse error"},
		}, false
	}

	// Notification (no ID)
	if len(req.ID) == 0 || string(req.ID) == "null" {
		if req.Method == "notifications/initialized" || req.Method == "initialized" {
			return rpcResponse{}, true
		}
		return rpcResponse{}, true
	}

	switch req.Method {
	case "initialize":
		return rpcResponse{
			JSONRPC: "2.0",
			ID:      req.ID,
			Result: map[string]any{
				"protocolVersion": "2025-03-26",
				"capabilities": map[string]any{
					"tools": map[string]any{"listChanged": false},
				},
				"serverInfo": map[string]any{
					"name":    "server-master-mcp",
					"version": "1.0.0",
				},
			},
		}, false

	case "ping":
		return rpcResponse{JSONRPC: "2.0", ID: req.ID, Result: map[string]any{}}, false

	case "tools/list":
		return rpcResponse{
			JSONRPC: "2.0",
			ID:      req.ID,
			Result: map[string]any{
				"tools": s.dispatcher.ListTools(tok),
			},
		}, false

	case "tools/call":
		var params struct {
			Name      string         `json:"name"`
			Arguments map[string]any `json:"arguments"`
		}
		if err := json.Unmarshal(req.Params, &params); err != nil {
			return rpcResponse{
				JSONRPC: "2.0",
				ID:      req.ID,
				Error:   &rpcError{Code: -32602, Message: "invalid params"},
			}, false
		}
		if params.Arguments == nil {
			params.Arguments = map[string]any{}
		}
		text, isErr := s.dispatcher.CallTool(r.Context(), tok, params.Name, params.Arguments)
		return rpcResponse{
			JSONRPC: "2.0",
			ID:      req.ID,
			Result: map[string]any{
				"content": []map[string]any{{"type": "text", "text": text}},
				"isError": isErr,
			},
		}, false

	default:
		return rpcResponse{
			JSONRPC: "2.0",
			ID:      req.ID,
			Error:   &rpcError{Code: -32601, Message: "method not found: " + req.Method},
		}, false
	}
}
