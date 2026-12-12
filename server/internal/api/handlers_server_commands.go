package api

import (
	"encoding/json"
	"net/http"
	"strings"
	"time"
	"unicode/utf8"

	"github.com/go-chi/chi/v5"
	"github.com/google/uuid"
	"homeport/internal/agent"
	"homeport/internal/auth"
	"homeport/internal/store"
)

const (
	maxServerCommandNameRunes    = 120
	maxServerCommandContentBytes = 16 * 1024
	maxServerCommandOutputBytes  = 64 * 1024
	serverCommandRunTimeout      = 60 * time.Second
)

func (a *App) handleListServerCommands(w http.ResponseWriter, r *http.Request) {
	serverID := chi.URLParam(r, "id")
	srv, err := a.St.GetServer(serverID)
	if err != nil {
		writeErr(w, http.StatusInternalServerError, err.Error())
		return
	}
	if srv == nil {
		writeErr(w, http.StatusNotFound, "server not found")
		return
	}
	list, err := a.St.ListServerCommands(serverID)
	if err != nil {
		writeErr(w, http.StatusInternalServerError, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, list)
}

func (a *App) handleCreateServerCommand(w http.ResponseWriter, r *http.Request) {
	serverID := chi.URLParam(r, "id")
	srv, err := a.St.GetServer(serverID)
	if err != nil {
		writeErr(w, http.StatusInternalServerError, err.Error())
		return
	}
	if srv == nil {
		writeErr(w, http.StatusNotFound, "server not found")
		return
	}
	var req struct {
		Name        string `json:"name"`
		Content     string `json:"content"`
		Description string `json:"description"`
		UseSudo     bool   `json:"use_sudo"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeErr(w, http.StatusBadRequest, "invalid JSON")
		return
	}
	name := strings.TrimSpace(req.Name)
	content := strings.TrimSpace(req.Content)
	if name == "" || content == "" {
		writeErr(w, http.StatusBadRequest, "name and content are required")
		return
	}
	if utf8.RuneCountInString(name) > maxServerCommandNameRunes {
		writeErr(w, http.StatusBadRequest, "name is too long")
		return
	}
	if len(content) > maxServerCommandContentBytes {
		writeErr(w, http.StatusBadRequest, "content is too long")
		return
	}
	now := time.Now().Unix()
	cmd := store.ServerCommand{
		ID:          uuid.NewString(),
		ServerID:    serverID,
		Name:        name,
		Content:     content,
		Description: strings.TrimSpace(req.Description),
		UseSudo:     req.UseSudo,
		CreatedAt:   now,
		UpdatedAt:   now,
	}
	if err := a.St.CreateServerCommand(cmd); err != nil {
		writeErr(w, http.StatusInternalServerError, err.Error())
		return
	}
	writeJSON(w, http.StatusCreated, cmd)
}

func (a *App) handleUpdateServerCommand(w http.ResponseWriter, r *http.Request) {
	serverID := chi.URLParam(r, "id")
	existing, err := a.St.GetServerCommand(serverID, chi.URLParam(r, "cmdId"))
	if err != nil {
		writeErr(w, http.StatusInternalServerError, err.Error())
		return
	}
	if existing == nil {
		writeErr(w, http.StatusNotFound, "command not found")
		return
	}
	var req struct {
		Name        string `json:"name"`
		Content     string `json:"content"`
		Description string `json:"description"`
		UseSudo     bool   `json:"use_sudo"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeErr(w, http.StatusBadRequest, "invalid JSON")
		return
	}
	name := strings.TrimSpace(req.Name)
	content := strings.TrimSpace(req.Content)
	if name == "" || content == "" {
		writeErr(w, http.StatusBadRequest, "name and content are required")
		return
	}
	if utf8.RuneCountInString(name) > maxServerCommandNameRunes {
		writeErr(w, http.StatusBadRequest, "name is too long")
		return
	}
	if len(content) > maxServerCommandContentBytes {
		writeErr(w, http.StatusBadRequest, "content is too long")
		return
	}
	existing.Name = name
	existing.Content = content
	existing.Description = strings.TrimSpace(req.Description)
	existing.UseSudo = req.UseSudo
	existing.UpdatedAt = time.Now().Unix()
	if existing.UpdatedAt <= existing.CreatedAt {
		existing.UpdatedAt = existing.CreatedAt + 1
	}
	if err := a.St.UpdateServerCommand(*existing); err != nil {
		writeErr(w, http.StatusInternalServerError, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, existing)
}

func (a *App) handleDeleteServerCommand(w http.ResponseWriter, r *http.Request) {
	serverID := chi.URLParam(r, "id")
	cmdID := chi.URLParam(r, "cmdId")
	existing, err := a.St.GetServerCommand(serverID, cmdID)
	if err != nil {
		writeErr(w, http.StatusInternalServerError, err.Error())
		return
	}
	if existing == nil {
		writeErr(w, http.StatusNotFound, "command not found")
		return
	}
	if err := a.St.DeleteServerCommand(serverID, cmdID); err != nil {
		writeErr(w, http.StatusInternalServerError, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]bool{"ok": true})
}

func (a *App) handleRunServerCommand(w http.ResponseWriter, r *http.Request) {
	serverID := chi.URLParam(r, "id")
	claims := auth.ClaimsFromContext(r.Context())
	actor := ""
	if claims != nil {
		actor = claims.Username
	}

	srv, err := a.St.GetServer(serverID)
	if err != nil {
		writeErr(w, http.StatusInternalServerError, err.Error())
		return
	}
	if srv == nil {
		writeErr(w, http.StatusNotFound, "server not found")
		return
	}
	cmd, err := a.St.GetServerCommand(serverID, chi.URLParam(r, "cmdId"))
	if err != nil {
		writeErr(w, http.StatusInternalServerError, err.Error())
		return
	}
	if cmd == nil {
		writeErr(w, http.StatusNotFound, "command not found")
		return
	}

	if safety := agent.ClassifyCommand(cmd.Content); safety.Level == agent.RiskBlocked {
		a.Audit.Record("server_command", actor, srv.ID, srv.Name, "run_command", cmd.Content, "blocked", safety.Reason, 0)
		writeErr(w, http.StatusBadRequest, "命令被安全策略拦截: "+safety.Reason)
		return
	}

	res, execErr := a.Pool.RunCommand(r.Context(), srv.ID, cmd.Content, serverCommandRunTimeout, cmd.UseSudo)
	if execErr != nil && res == nil {
		a.Audit.Record("server_command", actor, srv.ID, srv.Name, "run_command", cmd.Content, "error", execErr.Error(), 0)
		writeErr(w, http.StatusBadGateway, execErr.Error())
		return
	}

	status := "ok"
	detail := cmd.Name
	if execErr != nil {
		status = "error"
		detail = execErr.Error()
	}
	a.Audit.Record("server_command", actor, srv.ID, srv.Name, "run_command", cmd.Content, status, detail, res.DurationMs)

	clean := agent.StripTerminalEscapes(res.Output)
	output, clipped := agent.TruncateUTF8(clean, maxServerCommandOutputBytes, false)
	writeJSON(w, http.StatusOK, map[string]any{
		"command":     cmd.Content,
		"name":        cmd.Name,
		"output":      output,
		"exit_code":   res.ExitCode,
		"truncated":   res.Truncated || clipped,
		"duration_ms": res.DurationMs,
	})
}
