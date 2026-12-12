package api

import (
	"io/fs"
	"net/http"
	"path"
	"strings"

	"github.com/go-chi/chi/v5"
	"github.com/go-chi/chi/v5/middleware"
	"github.com/go-chi/cors"
	"homeport/internal/agent"
	"homeport/internal/alert"
	"homeport/internal/audit"
	"homeport/internal/auth"
	"homeport/internal/crypto"
	"homeport/internal/mcp"
	"homeport/internal/monitor"
	"homeport/internal/sshpool"
	"homeport/internal/store"
	"homeport/webdist"
)

// App bundles all core services and exposes the HTTP/WebSocket/MCP router.
type App struct {
	St          *store.Store
	Cipher      *crypto.Cipher
	JWT         *auth.JWTManager
	Audit       *audit.Logger
	Pool        *sshpool.Pool
	PTYMgr      *sshpool.PTYManager
	Collector   *monitor.Collector
	AlertEngine *alert.Engine
	Notifier    *alert.Notifier
	WSHub       *WSHub
	AgentRunner *agent.Runner
	MCPServer   *mcp.Server
}

// Router builds the complete chi HTTP handler including REST, WebSocket, MCP, and embedded SPA.
func (a *App) Router() http.Handler {
	r := chi.NewRouter()
	r.Use(middleware.Recoverer)
	r.Use(middleware.RealIP)
	r.Use(cors.Handler(cors.Options{
		AllowedOrigins:   []string{"*"},
		AllowedMethods:   []string{"GET", "POST", "PUT", "PATCH", "DELETE", "OPTIONS"},
		AllowedHeaders:   []string{"Accept", "Authorization", "Content-Type", "Mcp-Session-Id"},
		ExposedHeaders:   []string{"Mcp-Session-Id"},
		AllowCredentials: false,
		MaxAge:           300,
	}))

	// Healthcheck
	r.Get("/healthz", func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, http.StatusOK, map[string]string{"status": "ok"})
	})

	// Native MCP endpoints (Token-authenticated)
	r.HandleFunc("/mcp", a.MCPServer.HandleStreamableHTTP)
	r.Get("/mcp/sse", a.MCPServer.HandleLegacySSE)
	r.Post("/mcp/message", a.MCPServer.HandleLegacyMessage)

	// REST & WebSocket API v1
	r.Route("/api/v1", func(r chi.Router) {
		// Public endpoints
		r.Get("/setup/status", a.handleSetupStatus)
		r.Post("/setup/init", a.handleSetupInit)
		r.Post("/auth/login", a.handleLogin)
		r.Post("/auth/refresh", a.handleRefresh)
		r.Post("/auth/logout", a.handleLogout)
		r.Post("/probe/report", a.handleProbeReport)
		r.Get("/releases/config", a.handleGetReleaseConfig)
		r.Get("/releases/latest", a.handleGetLatestRelease)

		// Authenticated endpoints
		r.Group(func(r chi.Router) {
			r.Use(a.JWT.Middleware)

			r.Get("/auth/me", a.handleMe)
			r.Post("/auth/totp/setup", a.handleTOTPSetup)
			r.Post("/auth/totp/enable", a.handleTOTPEnable)
			r.Post("/auth/totp/disable", a.handleTOTPDisable)
			r.Get("/auth/sessions", a.handleListSessions)
			r.Delete("/auth/sessions/{id}", a.handleDeleteSession)

			// WebSocket streams
			r.Get("/ws/events", a.WSHub.HandleEventsWS)
			r.Get("/ws/terminal/{serverId}", HandleTerminalWS(a.St, a.PTYMgr, a.Audit))

			// Viewer + Operator + Admin read endpoints
			r.Get("/server-groups", a.handleListServerGroups)
			r.Get("/servers", a.handleListServers)
			r.Get("/servers/{id}", a.handleGetServer)
			r.Get("/servers/{id}/commands", a.handleListServerCommands)
			r.Get("/servers/{id}/metrics/latest", a.handleLatestMetrics)
			r.Get("/servers/{id}/metrics/history", a.handleHistoryMetrics)
			r.Get("/alerts", a.handleListAlerts)
			r.Get("/alert-rules", a.handleListAlertRules)

			// Operator + Admin operational endpoints
			r.Group(func(r chi.Router) {
				r.Use(auth.RequireRole("admin", "operator"))

				r.Get("/credentials", a.handleListCredentials)
				r.Post("/servers/test-connection", a.handleTestDraftServer)
				r.Post("/servers/{id}/test", a.handleTestServer)
				r.Post("/servers/{id}/collect", a.handleCollectServer)
				r.Post("/servers/{id}/commands", a.handleCreateServerCommand)
				r.Put("/servers/{id}/commands/{cmdId}", a.handleUpdateServerCommand)
				r.Delete("/servers/{id}/commands/{cmdId}", a.handleDeleteServerCommand)
				r.Post("/servers/{id}/commands/{cmdId}/run", a.handleRunServerCommand)

				r.Post("/alerts/{id}/ack", a.handleAckAlert)
				r.Post("/alerts/ack-all", a.handleAckAllAlerts)
				r.Post("/alert-rules", a.handleCreateAlertRule)
				r.Put("/alert-rules/{id}", a.handleUpdateAlertRule)
				r.Delete("/alert-rules/{id}", a.handleDeleteAlertRule)
				r.Get("/notification-channels", a.handleListNotificationChannels)

				r.Get("/terminal/sessions", a.handleListTerminalSessions)
				r.Delete("/terminal/sessions/{sessionId}", a.handleDeleteTerminalSession)
				r.Get("/snippets", a.handleListSnippets)
				r.Post("/snippets", a.handleCreateSnippet)
				r.Put("/snippets/{id}", a.handleUpdateSnippet)
				r.Delete("/snippets/{id}", a.handleDeleteSnippet)

				r.Get("/servers/{id}/sftp/list", a.handleSFTPList)
				r.Get("/servers/{id}/sftp/read", a.handleSFTPRead)
				r.Post("/servers/{id}/sftp/write", a.handleSFTPWrite)
				r.Post("/servers/{id}/sftp/mkdir", a.handleSFTPMkdir)
				r.Post("/servers/{id}/sftp/rename", a.handleSFTPRename)
				r.Delete("/servers/{id}/sftp/remove", a.handleSFTPRemove)
				r.Post("/servers/{id}/sftp/chmod", a.handleSFTPChmod)
				r.Post("/servers/{id}/sftp/upload", a.handleSFTPUpload)
				r.Get("/servers/{id}/sftp/download", a.handleSFTPDownload)

				r.Get("/llm-providers", a.handleListLLMProviders)
				r.Get("/llm-providers/cli-info", a.handleGetCLIProviderInfo)
				r.Get("/agent/conversations", a.handleListConversations)
				r.Post("/agent/conversations", a.handleCreateConversation)
				r.Get("/agent/conversations/{id}", a.handleGetConversation)
				r.Patch("/agent/conversations/{id}", a.handleUpdateConversation)
				r.Delete("/agent/conversations/{id}", a.handleDeleteConversation)
				r.Post("/agent/conversations/{id}/chat", a.handleAgentChat)
				r.Post("/agent/approvals/{approvalId}", a.handleAgentApproval)
				r.Post("/ai/quick-command", a.handleQuickCommand)
				r.Post("/ai/quick-execute", a.handleQuickExecute)
				r.Post("/ai/quick-explain", a.handleQuickExplain)

				r.Get("/audit-logs", a.handleListAuditLogs)
			})

			// Admin-only endpoints
			r.Group(func(r chi.Router) {
				r.Use(auth.RequireRole("admin"))

				r.Get("/users", a.handleListUsers)
				r.Post("/users", a.handleCreateUser)
				r.Put("/users/{id}", a.handleUpdateUser)
				r.Delete("/users/{id}", a.handleDeleteUser)

				r.Post("/credentials", a.handleCreateCredential)
				r.Put("/credentials/{id}", a.handleUpdateCredential)
				r.Delete("/credentials/{id}", a.handleDeleteCredential)

				r.Post("/server-groups", a.handleCreateServerGroup)
				r.Put("/server-groups/{id}", a.handleUpdateServerGroup)
				r.Delete("/server-groups/{id}", a.handleDeleteServerGroup)

				r.Post("/servers", a.handleCreateServer)
				r.Put("/servers/{id}", a.handleUpdateServer)
				r.Delete("/servers/{id}", a.handleDeleteServer)
				r.Post("/sync", a.handleSync)

				r.Post("/notification-channels", a.handleCreateNotificationChannel)
				r.Put("/notification-channels/{id}", a.handleUpdateNotificationChannel)
				r.Delete("/notification-channels/{id}", a.handleDeleteNotificationChannel)
				r.Post("/notification-channels/{id}/test", a.handleTestNotificationChannel)

				r.Post("/llm-providers", a.handleCreateLLMProvider)
				r.Put("/llm-providers/{id}", a.handleUpdateLLMProvider)
				r.Delete("/llm-providers/{id}", a.handleDeleteLLMProvider)
				r.Post("/llm-providers/{id}/test", a.handleTestLLMProvider)

				r.Get("/mcp-tokens", a.handleListMCPTokens)
				r.Post("/mcp-tokens", a.handleCreateMCPToken)
				r.Delete("/mcp-tokens/{id}", a.handleDeleteMCPToken)

				r.Put("/releases/config", a.handleUpdateReleaseConfig)
			})
		})
	})

	// Embedded Vue 3 SPA static handler
	subFS, err := fs.Sub(webdist.DistFS, "dist")
	if err == nil {
		fileServer := http.FileServer(http.FS(subFS))
		r.NotFound(func(w http.ResponseWriter, r *http.Request) {
			if strings.HasPrefix(r.URL.Path, "/api/") || strings.HasPrefix(r.URL.Path, "/mcp") {
				writeErr(w, http.StatusNotFound, "not found")
				return
			}
			cleanPath := strings.TrimPrefix(path.Clean(r.URL.Path), "/")
			if cleanPath == "" || cleanPath == "." {
				cleanPath = "index.html"
			}
			if _, statErr := fs.Stat(subFS, cleanPath); statErr == nil {
				fileServer.ServeHTTP(w, r)
				return
			}
			// SPA history fallback
			indexBytes, readErr := fs.ReadFile(subFS, "index.html")
			if readErr != nil {
				http.NotFound(w, r)
				return
			}
			w.Header().Set("Content-Type", "text/html; charset=utf-8")
			_, _ = w.Write(indexBytes)
		})
	}

	return r
}
