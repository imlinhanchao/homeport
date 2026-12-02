package agent

import (
	"context"
	"crypto/rand"
	"crypto/subtle"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"io"
	"net"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"time"

	"github.com/google/uuid"
)

type cursorMCPToolHandler func(ctx context.Context, name string, argsJSON string) (output string, isErr bool)

type cursorMCPServer struct {
	listener    net.Listener
	httpSrv     *http.Server
	url         string
	bearerToken string
}

type cursorMCPRPCRequest struct {
	JSONRPC string          `json:"jsonrpc"`
	ID      json.RawMessage `json:"id,omitempty"`
	Method  string          `json:"method"`
	Params  json.RawMessage `json:"params,omitempty"`
}

type cursorMCPRPCResponse struct {
	JSONRPC string          `json:"jsonrpc"`
	ID      json.RawMessage `json:"id,omitempty"`
	Result  any             `json:"result,omitempty"`
	Error   *cursorMCPError `json:"error,omitempty"`
}

type cursorMCPError struct {
	Code    int    `json:"code"`
	Message string `json:"message"`
}

func startCursorMCPServer(tools []ToolSpec, handler cursorMCPToolHandler) (*cursorMCPServer, error) {
	if handler == nil {
		return nil, fmt.Errorf("cursor mcp tool handler is required")
	}
	tokenBytes := make([]byte, 32)
	if _, err := rand.Read(tokenBytes); err != nil {
		return nil, fmt.Errorf("generate mcp token: %w", err)
	}
	bearer := hex.EncodeToString(tokenBytes)

	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		return nil, fmt.Errorf("listen loopback mcp: %w", err)
	}

	s := &cursorMCPServer{
		listener:    ln,
		url:         "http://" + ln.Addr().String() + "/mcp",
		bearerToken: bearer,
	}

	mux := http.NewServeMux()
	mux.HandleFunc("/mcp", func(w http.ResponseWriter, r *http.Request) {
		s.handleMCP(w, r, tools, handler)
	})

	s.httpSrv = &http.Server{
		Handler:           mux,
		ReadHeaderTimeout: 10 * time.Second,
	}

	go func() {
		_ = s.httpSrv.Serve(ln)
	}()

	return s, nil
}

func (s *cursorMCPServer) handleMCP(w http.ResponseWriter, r *http.Request, tools []ToolSpec, handler cursorMCPToolHandler) {
	authHdr := r.Header.Get("Authorization")
	const prefix = "Bearer "
	if !strings.HasPrefix(authHdr, prefix) {
		http.Error(w, `{"error":"unauthorized"}`, http.StatusUnauthorized)
		return
	}
	provided := strings.TrimSpace(strings.TrimPrefix(authHdr, prefix))
	if subtle.ConstantTimeCompare([]byte(provided), []byte(s.bearerToken)) != 1 {
		http.Error(w, `{"error":"unauthorized"}`, http.StatusUnauthorized)
		return
	}

	switch r.Method {
	case http.MethodGet:
		http.Error(w, "method not allowed", http.StatusMethodNotAllowed)
		return
	case http.MethodDelete:
		w.WriteHeader(http.StatusOK)
		return
	case http.MethodPost:
		body, err := io.ReadAll(io.LimitReader(r.Body, 4*1024*1024))
		if err != nil {
			http.Error(w, `{"error":"read body"}`, http.StatusBadRequest)
			return
		}
		var req cursorMCPRPCRequest
		if err := json.Unmarshal(body, &req); err != nil {
			writeCursorRPC(w, r, cursorMCPRPCResponse{
				JSONRPC: "2.0",
				Error:   &cursorMCPError{Code: -32700, Message: "parse error"},
			})
			return
		}

		// JSON-RPC notification (no ID or null ID)
		if len(req.ID) == 0 || string(req.ID) == "null" {
			w.WriteHeader(http.StatusAccepted)
			return
		}

		switch req.Method {
		case "initialize":
			writeCursorRPC(w, r, cursorMCPRPCResponse{
				JSONRPC: "2.0",
				ID:      req.ID,
				Result: map[string]any{
					"protocolVersion": "2025-03-26",
					"capabilities": map[string]any{
						"tools": map[string]any{"listChanged": false},
					},
					"serverInfo": map[string]any{
						"name":    "homeport-mcp",
						"version": "1.0.0",
					},
				},
			})
		case "ping":
			writeCursorRPC(w, r, cursorMCPRPCResponse{
				JSONRPC: "2.0",
				ID:      req.ID,
				Result:  map[string]any{},
			})
		case "tools/list":
			mcpTools := make([]map[string]any, 0, len(tools))
			for _, t := range tools {
				schema := t.Parameters
				if schema == nil {
					schema = map[string]any{"type": "object", "properties": map[string]any{}}
				}
				mcpTools = append(mcpTools, map[string]any{
					"name":        t.Name,
					"description": t.Description,
					"inputSchema": schema,
				})
			}
			writeCursorRPC(w, r, cursorMCPRPCResponse{
				JSONRPC: "2.0",
				ID:      req.ID,
				Result: map[string]any{
					"tools": mcpTools,
				},
			})
		case "tools/call":
			var params struct {
				Name      string         `json:"name"`
				Arguments map[string]any `json:"arguments"`
			}
			if err := json.Unmarshal(req.Params, &params); err != nil || params.Name == "" {
				writeCursorRPC(w, r, cursorMCPRPCResponse{
					JSONRPC: "2.0",
					ID:      req.ID,
					Error:   &cursorMCPError{Code: -32602, Message: "invalid params"},
				})
				return
			}
			if params.Arguments == nil {
				params.Arguments = map[string]any{}
			}
			argsBytes, err := json.Marshal(params.Arguments)
			if err != nil {
				argsBytes = []byte("{}")
			}
			output, isErr := handler(r.Context(), params.Name, string(argsBytes))
			writeCursorRPC(w, r, cursorMCPRPCResponse{
				JSONRPC: "2.0",
				ID:      req.ID,
				Result: map[string]any{
					"content": []map[string]any{{"type": "text", "text": output}},
					"isError": isErr,
				},
			})
		default:
			writeCursorRPC(w, r, cursorMCPRPCResponse{
				JSONRPC: "2.0",
				ID:      req.ID,
				Error:   &cursorMCPError{Code: -32601, Message: "method not found: " + req.Method},
			})
		}
	default:
		http.Error(w, "method not allowed", http.StatusMethodNotAllowed)
	}
}

func writeCursorRPC(w http.ResponseWriter, r *http.Request, resp cursorMCPRPCResponse) {
	if sid := r.Header.Get("Mcp-Session-Id"); sid != "" {
		w.Header().Set("Mcp-Session-Id", sid)
	} else {
		w.Header().Set("Mcp-Session-Id", uuid.NewString())
	}
	w.Header().Set("Content-Type", "application/json")
	_ = json.NewEncoder(w).Encode(resp)
}

func (s *cursorMCPServer) Close() {
	if s == nil {
		return
	}
	if s.httpSrv != nil {
		ctx, cancel := context.WithTimeout(context.Background(), 2*time.Second)
		defer cancel()
		_ = s.httpSrv.Shutdown(ctx)
	}
	if s.listener != nil {
		_ = s.listener.Close()
	}
}

func writeCursorWorkspaceConfig(tmpDir, mcpURL, bearerToken string) error {
	cursorDir := filepath.Join(tmpDir, ".cursor")
	if err := os.MkdirAll(cursorDir, 0o700); err != nil {
		return fmt.Errorf("create .cursor dir: %w", err)
	}

	cliCfg := map[string]any{
		"permissions": map[string]any{
			"allow": []string{},
			"deny":  []string{"Shell(*)", "Write(*)", "Read(*)"},
		},
	}
	cliBytes, err := json.MarshalIndent(cliCfg, "", "  ")
	if err != nil {
		return err
	}
	if err := os.WriteFile(filepath.Join(cursorDir, "cli.json"), cliBytes, 0o600); err != nil {
		return fmt.Errorf("write .cursor/cli.json: %w", err)
	}

	if mcpURL != "" {
		mcpCfg := map[string]any{
			"mcpServers": map[string]any{
				"homeport": map[string]any{
					"url": mcpURL,
					"headers": map[string]any{
						"Authorization": "Bearer " + bearerToken,
					},
				},
			},
		}
		mcpBytes, err := json.MarshalIndent(mcpCfg, "", "  ")
		if err != nil {
			return err
		}
		if err := os.WriteFile(filepath.Join(cursorDir, "mcp.json"), mcpBytes, 0o600); err != nil {
			return fmt.Errorf("write .cursor/mcp.json: %w", err)
		}
	}

	return nil
}
