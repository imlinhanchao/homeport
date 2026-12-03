package api

import (
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"strconv"
	"strings"
	"time"

	"github.com/go-chi/chi/v5"
	"github.com/google/uuid"
	"homeport/internal/agent"
	"homeport/internal/auth"
	"homeport/internal/crypto"
	"homeport/internal/store"
)

func (a *App) handleListLLMProviders(w http.ResponseWriter, r *http.Request) {
	list, err := a.St.ListLLMProviders()
	if err != nil {
		writeErr(w, http.StatusInternalServerError, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, list)
}

func isValidProviderType(pt string) bool {
	switch pt {
	case "openai_compatible", "anthropic", "gemini", "opencode", "cursor":
		return true
	default:
		return false
	}
}

func (a *App) handleGetCLIProviderInfo(w http.ResponseWriter, r *http.Request) {
	kind := strings.TrimSpace(r.URL.Query().Get("type"))
	if kind != "opencode" && kind != "cursor" {
		writeErr(w, http.StatusBadRequest, "type must be opencode or cursor")
		return
	}
	writeJSON(w, http.StatusOK, agent.DiscoverCLIInfo(r.Context(), kind))
}

func (a *App) handleCreateLLMProvider(w http.ResponseWriter, r *http.Request) {
	var req struct {
		Name         string   `json:"name"`
		ProviderType string   `json:"provider_type"`
		BaseURL      string   `json:"base_url"`
		APIKey       string   `json:"api_key"`
		DefaultModel string   `json:"default_model"`
		Models       []string `json:"models"`
		IsDefault    bool     `json:"is_default"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeErr(w, http.StatusBadRequest, "invalid JSON")
		return
	}
	if !isValidProviderType(req.ProviderType) {
		writeErr(w, http.StatusBadRequest, "provider_type must be openai_compatible, anthropic, gemini, opencode, or cursor")
		return
	}
	if strings.TrimSpace(req.DefaultModel) == "" && (req.ProviderType == "opencode" || req.ProviderType == "cursor") {
		req.DefaultModel = "default"
	}
	if strings.TrimSpace(req.Name) == "" || strings.TrimSpace(req.DefaultModel) == "" {
		writeErr(w, http.StatusBadRequest, "name and default_model are required")
		return
	}
	var enc []byte
	if req.APIKey != "" {
		var err error
		enc, err = a.Cipher.EncryptBytes([]byte(req.APIKey))
		if err != nil {
			writeErr(w, http.StatusInternalServerError, err.Error())
			return
		}
	}
	if req.Models == nil {
		req.Models = []string{strings.TrimSpace(req.DefaultModel)}
	}
	now := time.Now().Unix()
	p := store.LLMProvider{
		ID:           uuid.NewString(),
		Name:         strings.TrimSpace(req.Name),
		ProviderType: req.ProviderType,
		BaseURL:      strings.TrimSpace(req.BaseURL),
		APIKeyEnc:    enc,
		HasAPIKey:    len(enc) > 0,
		DefaultModel: strings.TrimSpace(req.DefaultModel),
		Models:       req.Models,
		IsDefault:    req.IsDefault,
		CreatedAt:    now,
		UpdatedAt:    now,
	}
	if err := a.St.CreateLLMProvider(p); err != nil {
		writeErr(w, http.StatusInternalServerError, err.Error())
		return
	}
	writeJSON(w, http.StatusCreated, p)
}

func (a *App) handleUpdateLLMProvider(w http.ResponseWriter, r *http.Request) {
	id := chi.URLParam(r, "id")
	existing, err := a.St.GetLLMProvider(id)
	if err != nil || existing == nil {
		writeErr(w, http.StatusNotFound, "provider not found")
		return
	}
	var req struct {
		Name         string   `json:"name"`
		ProviderType string   `json:"provider_type"`
		BaseURL      string   `json:"base_url"`
		APIKey       *string  `json:"api_key"`
		DefaultModel string   `json:"default_model"`
		Models       []string `json:"models"`
		IsDefault    bool     `json:"is_default"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeErr(w, http.StatusBadRequest, "invalid JSON")
		return
	}
	if req.APIKey != nil && *req.APIKey != "" {
		enc, err := a.Cipher.EncryptBytes([]byte(*req.APIKey))
		if err != nil {
			writeErr(w, http.StatusInternalServerError, err.Error())
			return
		}
		existing.APIKeyEnc = enc
	}
	if strings.TrimSpace(req.Name) != "" {
		existing.Name = strings.TrimSpace(req.Name)
	}
	if req.ProviderType != "" {
		if !isValidProviderType(req.ProviderType) {
			writeErr(w, http.StatusBadRequest, "invalid provider_type")
			return
		}
		existing.ProviderType = req.ProviderType
	}
	existing.BaseURL = strings.TrimSpace(req.BaseURL)
	if strings.TrimSpace(req.DefaultModel) != "" {
		existing.DefaultModel = strings.TrimSpace(req.DefaultModel)
	}
	if req.Models != nil {
		existing.Models = req.Models
	}
	existing.IsDefault = req.IsDefault
	existing.UpdatedAt = time.Now().Unix()

	if err := a.St.UpdateLLMProvider(*existing); err != nil {
		writeErr(w, http.StatusInternalServerError, err.Error())
		return
	}
	existing.HasAPIKey = len(existing.APIKeyEnc) > 0
	writeJSON(w, http.StatusOK, existing)
}

func (a *App) handleDeleteLLMProvider(w http.ResponseWriter, r *http.Request) {
	if err := a.St.DeleteLLMProvider(chi.URLParam(r, "id")); err != nil {
		writeErr(w, http.StatusInternalServerError, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]bool{"ok": true})
}

func (a *App) handleTestLLMProvider(w http.ResponseWriter, r *http.Request) {
	p, err := a.St.GetLLMProvider(chi.URLParam(r, "id"))
	if err != nil || p == nil {
		writeErr(w, http.StatusNotFound, "provider not found")
		return
	}
	var key []byte
	if len(p.APIKeyEnc) > 0 {
		key, _ = a.Cipher.DecryptBytes(p.APIKeyEnc)
	}
	resp, err := agent.StreamCompletion(
		r.Context(), p.ProviderType, p.BaseURL, string(key), p.DefaultModel,
		[]agent.ChatMsg{{Role: "user", Content: "Reply with OK only."}}, nil, nil,
	)
	if err != nil {
		writeJSON(w, http.StatusOK, map[string]any{"ok": false, "error": err.Error()})
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"ok": true, "reply": strings.TrimSpace(resp.Content)})
}

func (a *App) handleListConversations(w http.ResponseWriter, r *http.Request) {
	claims := auth.ClaimsFromContext(r.Context())
	list, err := a.St.ListConversations(claims.UserID)
	if err != nil {
		writeErr(w, http.StatusInternalServerError, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, list)
}

func (a *App) handleCreateConversation(w http.ResponseWriter, r *http.Request) {
	claims := auth.ClaimsFromContext(r.Context())
	var req struct {
		Title      string `json:"title"`
		ServerID   string `json:"server_id"`
		ProviderID string `json:"provider_id"`
		Model      string `json:"model"`
		SafetyMode string `json:"safety_mode"`
	}
	_ = json.NewDecoder(r.Body).Decode(&req)
	if req.Title == "" {
		req.Title = "New Session"
	}
	if req.SafetyMode == "" {
		req.SafetyMode = "smart"
	}
	now := time.Now().Unix()
	c := store.AgentConversation{
		ID:         uuid.NewString(),
		UserID:     claims.UserID,
		Title:      req.Title,
		ServerID:   req.ServerID,
		ProviderID: req.ProviderID,
		Model:      req.Model,
		SafetyMode: req.SafetyMode,
		CreatedAt:  now,
		UpdatedAt:  now,
	}
	if err := a.St.CreateConversation(c); err != nil {
		writeErr(w, http.StatusInternalServerError, err.Error())
		return
	}
	writeJSON(w, http.StatusCreated, c)
}

func (a *App) handleGetConversation(w http.ResponseWriter, r *http.Request) {
	claims := auth.ClaimsFromContext(r.Context())
	id := chi.URLParam(r, "id")
	c, err := a.St.GetConversation(id)
	if err != nil || c == nil || (c.UserID != claims.UserID && claims.Role != "admin") {
		writeErr(w, http.StatusNotFound, "conversation not found")
		return
	}
	msgs, err := a.St.ListAgentMessages(id)
	if err != nil {
		writeErr(w, http.StatusInternalServerError, err.Error())
		return
	}
	approvals, _ := a.St.ListPendingApprovals(id)
	writeJSON(w, http.StatusOK, map[string]any{
		"conversation":      c,
		"messages":          msgs,
		"pending_approvals": approvals,
	})
}

func (a *App) handleUpdateConversation(w http.ResponseWriter, r *http.Request) {
	claims := auth.ClaimsFromContext(r.Context())
	id := chi.URLParam(r, "id")
	c, err := a.St.GetConversation(id)
	if err != nil || c == nil || (c.UserID != claims.UserID && claims.Role != "admin") {
		writeErr(w, http.StatusNotFound, "conversation not found")
		return
	}
	var req struct {
		Title      *string `json:"title"`
		ServerID   *string `json:"server_id"`
		ProviderID *string `json:"provider_id"`
		Model      *string `json:"model"`
		SafetyMode *string `json:"safety_mode"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeErr(w, http.StatusBadRequest, "invalid JSON")
		return
	}
	if req.Title != nil {
		c.Title = *req.Title
	}
	if req.ServerID != nil {
		c.ServerID = *req.ServerID
	}
	if req.ProviderID != nil {
		c.ProviderID = *req.ProviderID
	}
	if req.Model != nil {
		c.Model = *req.Model
	}
	if req.SafetyMode != nil && (*req.SafetyMode == "smart" || *req.SafetyMode == "strict" || *req.SafetyMode == "auto") {
		c.SafetyMode = *req.SafetyMode
	}
	c.UpdatedAt = time.Now().Unix()
	_ = a.St.UpdateConversation(*c)
	writeJSON(w, http.StatusOK, c)
}

func (a *App) handleDeleteConversation(w http.ResponseWriter, r *http.Request) {
	claims := auth.ClaimsFromContext(r.Context())
	id := chi.URLParam(r, "id")
	c, err := a.St.GetConversation(id)
	if err != nil || c == nil || (c.UserID != claims.UserID && claims.Role != "admin") {
		writeErr(w, http.StatusNotFound, "conversation not found")
		return
	}
	_ = a.St.DeleteConversation(id)
	writeJSON(w, http.StatusOK, map[string]bool{"ok": true})
}

func streamAgentSSE(w http.ResponseWriter, runFn func(emit func(agent.SSEEvent))) {
	flusher, ok := w.(http.Flusher)
	if !ok {
		writeErr(w, http.StatusInternalServerError, "streaming unsupported")
		return
	}
	w.Header().Set("Content-Type", "text/event-stream")
	w.Header().Set("Cache-Control", "no-cache")
	w.Header().Set("Connection", "keep-alive")
	w.Header().Set("X-Accel-Buffering", "no")

	emit := func(ev agent.SSEEvent) {
		b, _ := json.Marshal(ev.Data)
		_, _ = fmt.Fprintf(w, "event: %s\ndata: %s\n\n", ev.Event, string(b))
		flusher.Flush()
	}
	runFn(emit)
}

func (a *App) handleAgentChat(w http.ResponseWriter, r *http.Request) {
	claims := auth.ClaimsFromContext(r.Context())
	id := chi.URLParam(r, "id")
	c, err := a.St.GetConversation(id)
	if err != nil || c == nil || (c.UserID != claims.UserID && claims.Role != "admin") {
		writeErr(w, http.StatusNotFound, "conversation not found")
		return
	}
	var req struct {
		Message           string `json:"message"`
		ServerID          string `json:"server_id"`
		ProviderID        string `json:"provider_id"`
		Model             string `json:"model"`
		SafetyMode        string `json:"safety_mode"`
		TerminalSessionID string `json:"terminal_session_id"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeErr(w, http.StatusBadRequest, "invalid JSON")
		return
	}
	if req.ServerID != "" {
		c.ServerID = req.ServerID
	}
	if req.ProviderID != "" {
		c.ProviderID = req.ProviderID
	}
	if req.Model != "" {
		c.Model = req.Model
	}
	if req.SafetyMode == "smart" || req.SafetyMode == "strict" || req.SafetyMode == "auto" {
		c.SafetyMode = req.SafetyMode
	}
	_ = a.St.UpdateConversation(*c)

	streamAgentSSE(w, func(emit func(agent.SSEEvent)) {
		_ = a.AgentRunner.RunChatTurn(r.Context(), c, claims.Username, req.Message, req.TerminalSessionID, emit)
	})
}

func (a *App) handleAgentApproval(w http.ResponseWriter, r *http.Request) {
	claims := auth.ClaimsFromContext(r.Context())
	approvalID := chi.URLParam(r, "approvalId")
	appr, err := a.St.GetAgentApproval(approvalID)
	if err != nil || appr == nil || appr.Status != "pending" {
		writeErr(w, http.StatusNotFound, "pending approval not found")
		return
	}
	c, _ := a.St.GetConversation(appr.ConversationID)
	if c == nil || (c.UserID != claims.UserID && claims.Role != "admin") {
		writeErr(w, http.StatusForbidden, "forbidden")
		return
	}
	var req struct {
		Action          string `json:"action"` // approve | reject
		ModifiedCommand string `json:"modified_command"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeErr(w, http.StatusBadRequest, "invalid JSON")
		return
	}
	if req.Action != "approve" && req.Action != "reject" {
		writeErr(w, http.StatusBadRequest, "action must be approve or reject")
		return
	}
	streamAgentSSE(w, func(emit func(agent.SSEEvent)) {
		_ = a.AgentRunner.ResolveApproval(r.Context(), appr, claims.Username, req.Action, req.ModifiedCommand, emit)
	})
}

func writeQuickAgentError(w http.ResponseWriter, err error) {
	switch {
	case errors.Is(err, agent.ErrQuickValidation), errors.Is(err, agent.ErrQuickBlocked):
		writeErr(w, http.StatusBadRequest, err.Error())
	case errors.Is(err, agent.ErrQuickNotFound):
		writeErr(w, http.StatusNotFound, err.Error())
	default:
		writeErr(w, http.StatusInternalServerError, err.Error())
	}
}

func (a *App) handleQuickCommand(w http.ResponseWriter, r *http.Request) {
	var req agent.QuickCommandRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeErr(w, http.StatusBadRequest, "invalid JSON")
		return
	}
	resp, err := a.AgentRunner.SuggestQuickCommand(r.Context(), req)
	if err != nil {
		writeQuickAgentError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, resp)
}

func (a *App) handleQuickExecute(w http.ResponseWriter, r *http.Request) {
	claims := auth.ClaimsFromContext(r.Context())
	var req agent.QuickExecRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeErr(w, http.StatusBadRequest, "invalid JSON")
		return
	}
	resp, err := a.AgentRunner.ExecuteQuickCommand(r.Context(), claims.Username, req)
	if err != nil {
		writeQuickAgentError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, resp)
}

func (a *App) handleQuickExplain(w http.ResponseWriter, r *http.Request) {
	var req agent.QuickExplainRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeErr(w, http.StatusBadRequest, "invalid JSON")
		return
	}
	resp, err := a.AgentRunner.ExplainQuickOutput(r.Context(), req)
	if err != nil {
		writeQuickAgentError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, resp)
}

func (a *App) handleListMCPTokens(w http.ResponseWriter, r *http.Request) {
	list, err := a.St.ListMCPTokens()
	if err != nil {
		writeErr(w, http.StatusInternalServerError, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, list)
}

func (a *App) handleCreateMCPToken(w http.ResponseWriter, r *http.Request) {
	var req struct {
		Name             string   `json:"name"`
		PermissionLevel  string   `json:"permission_level"`
		AllowAllServers  bool     `json:"allow_all_servers"`
		AllowedGroupIDs  []string `json:"allowed_group_ids"`
		AllowedServerIDs []string `json:"allowed_server_ids"`
		ExpiresInDays    int      `json:"expires_in_days"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil || strings.TrimSpace(req.Name) == "" {
		writeErr(w, http.StatusBadRequest, "name is required")
		return
	}
	if req.PermissionLevel == "" {
		req.PermissionLevel = "diag_readonly"
	}
	if req.PermissionLevel != "metrics_readonly" && req.PermissionLevel != "diag_readonly" && req.PermissionLevel != "ops_readwrite" {
		writeErr(w, http.StatusBadRequest, "invalid permission_level")
		return
	}
	plainToken, err := crypto.GenerateRandomToken("sm_mcp_", 24)
	if err != nil {
		writeErr(w, http.StatusInternalServerError, err.Error())
		return
	}
	var expiresAt int64
	if req.ExpiresInDays > 0 {
		expiresAt = time.Now().Add(time.Duration(req.ExpiresInDays) * 24 * time.Hour).Unix()
	}
	if req.AllowedGroupIDs == nil {
		req.AllowedGroupIDs = []string{}
	}
	if req.AllowedServerIDs == nil {
		req.AllowedServerIDs = []string{}
	}
	tok := store.MCPToken{
		ID:               uuid.NewString(),
		Name:             strings.TrimSpace(req.Name),
		TokenPrefix:      plainToken[:14],
		TokenHash:        crypto.HashToken(plainToken),
		PermissionLevel:  req.PermissionLevel,
		AllowAllServers:  req.AllowAllServers,
		AllowedGroupIDs:  req.AllowedGroupIDs,
		AllowedServerIDs: req.AllowedServerIDs,
		ExpiresAt:        expiresAt,
		CreatedAt:        time.Now().Unix(),
	}
	if err := a.St.CreateMCPToken(tok); err != nil {
		writeErr(w, http.StatusInternalServerError, err.Error())
		return
	}

	scheme := "http"
	if r.TLS != nil || r.Header.Get("X-Forwarded-Proto") == "https" {
		scheme = "https"
	}
	baseURL := fmt.Sprintf("%s://%s", scheme, r.Host)
	writeJSON(w, http.StatusCreated, map[string]any{
		"token":       tok,
		"plain_token": plainToken,
		"http_config": map[string]any{
			"mcpServers": map[string]any{
				"homeport": map[string]any{
					"type": "streamable-http",
					"url":  baseURL + "/mcp",
					"headers": map[string]string{
						"Authorization": "Bearer " + plainToken,
					},
				},
			},
		},
		"stdio_config": map[string]any{
			"mcpServers": map[string]any{
				"homeport": map[string]any{
					"command": "homeport",
					"args":    []string{"mcp-stdio", "--url", baseURL, "--token", plainToken},
				},
			},
		},
	})
}

func (a *App) handleDeleteMCPToken(w http.ResponseWriter, r *http.Request) {
	if err := a.St.DeleteMCPToken(chi.URLParam(r, "id")); err != nil {
		writeErr(w, http.StatusInternalServerError, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]bool{"ok": true})
}

func (a *App) handleListAuditLogs(w http.ResponseWriter, r *http.Request) {
	src := r.URL.Query().Get("source")
	srvID := r.URL.Query().Get("server_id")
	limit, _ := strconv.Atoi(r.URL.Query().Get("limit"))
	offset, _ := strconv.Atoi(r.URL.Query().Get("offset"))
	list, err := a.St.ListAuditLogs(src, srvID, limit, offset)
	if err != nil {
		writeErr(w, http.StatusInternalServerError, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, list)
}
