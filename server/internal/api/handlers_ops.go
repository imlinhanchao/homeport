package api

import (
	"encoding/json"
	"fmt"
	"net/http"
	"os"
	"path"
	"strconv"
	"strings"
	"time"

	"github.com/go-chi/chi/v5"
	"github.com/google/uuid"
	"server-master/internal/auth"
	"server-master/internal/store"
)

func (a *App) handleListAlerts(w http.ResponseWriter, r *http.Request) {
	status := r.URL.Query().Get("status")
	if status == "" {
		status = "all"
	}
	list, err := a.St.ListAlertEvents(status, 200)
	if err != nil {
		writeErr(w, http.StatusInternalServerError, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, list)
}

func (a *App) handleAckAlert(w http.ResponseWriter, r *http.Request) {
	if err := a.St.AckAlertEvent(chi.URLParam(r, "id")); err != nil {
		writeErr(w, http.StatusInternalServerError, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]bool{"ok": true})
}

func (a *App) handleAckAllAlerts(w http.ResponseWriter, r *http.Request) {
	if err := a.St.AckAllAlertEvents(); err != nil {
		writeErr(w, http.StatusInternalServerError, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]bool{"ok": true})
}

func (a *App) handleListAlertRules(w http.ResponseWriter, r *http.Request) {
	rules, err := a.St.ListAlertRules()
	if err != nil {
		writeErr(w, http.StatusInternalServerError, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, rules)
}

func (a *App) handleCreateAlertRule(w http.ResponseWriter, r *http.Request) {
	var req store.AlertRule
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeErr(w, http.StatusBadRequest, "invalid JSON")
		return
	}
	if strings.TrimSpace(req.Name) == "" {
		writeErr(w, http.StatusBadRequest, "name is required")
		return
	}
	if req.ScopeType == "" {
		req.ScopeType = "global"
	}
	if req.Operator == "" {
		req.Operator = ">"
	}
	if req.Severity == "" {
		req.Severity = "warning"
	}
	if req.ChannelIDs == nil {
		req.ChannelIDs = []string{}
	}
	now := time.Now().Unix()
	req.ID = uuid.NewString()
	req.CreatedAt = now
	req.UpdatedAt = now
	if err := a.St.CreateAlertRule(req); err != nil {
		writeErr(w, http.StatusBadRequest, err.Error())
		return
	}
	writeJSON(w, http.StatusCreated, req)
}

func (a *App) handleUpdateAlertRule(w http.ResponseWriter, r *http.Request) {
	id := chi.URLParam(r, "id")
	var req store.AlertRule
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeErr(w, http.StatusBadRequest, "invalid JSON")
		return
	}
	req.ID = id
	if req.ChannelIDs == nil {
		req.ChannelIDs = []string{}
	}
	req.UpdatedAt = time.Now().Unix()
	if err := a.St.UpdateAlertRule(req); err != nil {
		writeErr(w, http.StatusBadRequest, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, req)
}

func (a *App) handleDeleteAlertRule(w http.ResponseWriter, r *http.Request) {
	if err := a.St.DeleteAlertRule(chi.URLParam(r, "id")); err != nil {
		writeErr(w, http.StatusInternalServerError, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]bool{"ok": true})
}

func (a *App) handleListNotificationChannels(w http.ResponseWriter, r *http.Request) {
	list, err := a.St.ListNotificationChannels()
	if err != nil {
		writeErr(w, http.StatusInternalServerError, err.Error())
		return
	}
	for i := range list {
		var cfg store.WebhookConfig
		if err := a.Cipher.DecryptJSON(list[i].ConfigEnc, &cfg); err == nil {
			list[i].URL = cfg.URL
			list[i].HasSecret = cfg.Secret != ""
			list[i].Headers = cfg.Headers
		}
	}
	writeJSON(w, http.StatusOK, list)
}

func (a *App) handleCreateNotificationChannel(w http.ResponseWriter, r *http.Request) {
	var req struct {
		Name    string            `json:"name"`
		Type    string            `json:"type"`
		URL     string            `json:"url"`
		Secret  string            `json:"secret"`
		Headers map[string]string `json:"headers"`
		Enabled bool              `json:"enabled"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil || strings.TrimSpace(req.Name) == "" || strings.TrimSpace(req.URL) == "" {
		writeErr(w, http.StatusBadRequest, "name and url are required")
		return
	}
	if req.Type == "" {
		req.Type = "webhook"
	}
	enc, err := a.Cipher.EncryptJSON(store.WebhookConfig{URL: req.URL, Secret: req.Secret, Headers: req.Headers})
	if err != nil {
		writeErr(w, http.StatusInternalServerError, err.Error())
		return
	}
	ch := store.NotificationChannel{
		ID:        uuid.NewString(),
		Name:      strings.TrimSpace(req.Name),
		Type:      req.Type,
		ConfigEnc: enc,
		URL:       req.URL,
		HasSecret: req.Secret != "",
		Headers:   req.Headers,
		Enabled:   req.Enabled,
		CreatedAt: time.Now().Unix(),
	}
	if err := a.St.CreateNotificationChannel(ch); err != nil {
		writeErr(w, http.StatusInternalServerError, err.Error())
		return
	}
	writeJSON(w, http.StatusCreated, ch)
}

func (a *App) handleUpdateNotificationChannel(w http.ResponseWriter, r *http.Request) {
	id := chi.URLParam(r, "id")
	existing, err := a.St.GetNotificationChannel(id)
	if err != nil || existing == nil {
		writeErr(w, http.StatusNotFound, "channel not found")
		return
	}
	var req struct {
		Name    string            `json:"name"`
		Type    string            `json:"type"`
		URL     string            `json:"url"`
		Secret  *string           `json:"secret"`
		Headers map[string]string `json:"headers"`
		Enabled bool              `json:"enabled"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeErr(w, http.StatusBadRequest, "invalid JSON")
		return
	}
	var cfg store.WebhookConfig
	_ = a.Cipher.DecryptJSON(existing.ConfigEnc, &cfg)
	if req.URL != "" {
		cfg.URL = req.URL
	}
	if req.Secret != nil {
		cfg.Secret = *req.Secret
	}
	if req.Headers != nil {
		cfg.Headers = req.Headers
	}
	enc, err := a.Cipher.EncryptJSON(cfg)
	if err != nil {
		writeErr(w, http.StatusInternalServerError, err.Error())
		return
	}
	existing.Name = strings.TrimSpace(req.Name)
	if existing.Name == "" {
		existing.Name = "webhook"
	}
	existing.ConfigEnc = enc
	existing.Enabled = req.Enabled
	if err := a.St.UpdateNotificationChannel(*existing); err != nil {
		writeErr(w, http.StatusInternalServerError, err.Error())
		return
	}
	existing.URL = cfg.URL
	existing.HasSecret = cfg.Secret != ""
	existing.Headers = cfg.Headers
	writeJSON(w, http.StatusOK, existing)
}

func (a *App) handleDeleteNotificationChannel(w http.ResponseWriter, r *http.Request) {
	if err := a.St.DeleteNotificationChannel(chi.URLParam(r, "id")); err != nil {
		writeErr(w, http.StatusInternalServerError, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]bool{"ok": true})
}

func (a *App) handleTestNotificationChannel(w http.ResponseWriter, r *http.Request) {
	ch, err := a.St.GetNotificationChannel(chi.URLParam(r, "id"))
	if err != nil || ch == nil {
		writeErr(w, http.StatusNotFound, "channel not found")
		return
	}
	var cfg store.WebhookConfig
	if err := a.Cipher.DecryptJSON(ch.ConfigEnc, &cfg); err != nil {
		writeErr(w, http.StatusInternalServerError, err.Error())
		return
	}
	sampleEvent := store.AlertEvent{
		ID:         "test-event",
		RuleName:   "Test Webhook Verification",
		ServerName: "server-master",
		Severity:   "info",
		Metric:     "cpu_pct",
		Value:      42.5,
		Threshold:  80,
		Status:     "firing",
		Message:    "This is a test webhook delivery from Server Master.",
		FiredAt:    time.Now().Unix(),
	}
	if err := a.Notifier.SendWebhook(r.Context(), cfg, sampleEvent); err != nil {
		writeJSON(w, http.StatusOK, map[string]any{"ok": false, "error": err.Error()})
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"ok": true})
}

func (a *App) handleListTerminalSessions(w http.ResponseWriter, r *http.Request) {
	writeJSON(w, http.StatusOK, a.PTYMgr.List())
}

func (a *App) handleDeleteTerminalSession(w http.ResponseWriter, r *http.Request) {
	a.PTYMgr.Kill(chi.URLParam(r, "sessionId"))
	writeJSON(w, http.StatusOK, map[string]bool{"ok": true})
}

func (a *App) handleListSnippets(w http.ResponseWriter, r *http.Request) {
	list, err := a.St.ListSnippets()
	if err != nil {
		writeErr(w, http.StatusInternalServerError, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, list)
}

func (a *App) handleCreateSnippet(w http.ResponseWriter, r *http.Request) {
	var req store.Snippet
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil || strings.TrimSpace(req.Name) == "" || strings.TrimSpace(req.Content) == "" {
		writeErr(w, http.StatusBadRequest, "name and content are required")
		return
	}
	if req.Category == "" {
		req.Category = "general"
	}
	now := time.Now().Unix()
	req.ID = uuid.NewString()
	req.CreatedAt = now
	req.UpdatedAt = now
	if err := a.St.CreateSnippet(req); err != nil {
		writeErr(w, http.StatusInternalServerError, err.Error())
		return
	}
	writeJSON(w, http.StatusCreated, req)
}

func (a *App) handleUpdateSnippet(w http.ResponseWriter, r *http.Request) {
	var req store.Snippet
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeErr(w, http.StatusBadRequest, "invalid JSON")
		return
	}
	req.ID = chi.URLParam(r, "id")
	req.UpdatedAt = time.Now().Unix()
	if err := a.St.UpdateSnippet(req); err != nil {
		writeErr(w, http.StatusInternalServerError, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, req)
}

func (a *App) handleDeleteSnippet(w http.ResponseWriter, r *http.Request) {
	if err := a.St.DeleteSnippet(chi.URLParam(r, "id")); err != nil {
		writeErr(w, http.StatusInternalServerError, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]bool{"ok": true})
}

func (a *App) handleSFTPList(w http.ResponseWriter, r *http.Request) {
	srvID := chi.URLParam(r, "id")
	p := r.URL.Query().Get("path")
	resolved, entries, err := a.Pool.SFTPList(r.Context(), srvID, p)
	if err != nil {
		writeErr(w, http.StatusBadGateway, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"path": resolved, "entries": entries})
}

func (a *App) handleSFTPRead(w http.ResponseWriter, r *http.Request) {
	srvID := chi.URLParam(r, "id")
	p := r.URL.Query().Get("path")
	content, sz, err := a.Pool.SFTPReadText(r.Context(), srvID, p)
	if err != nil {
		writeErr(w, http.StatusBadGateway, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"path": p, "size": sz, "content": content})
}

func (a *App) handleSFTPWrite(w http.ResponseWriter, r *http.Request) {
	claims := auth.ClaimsFromContext(r.Context())
	srvID := chi.URLParam(r, "id")
	var req struct {
		Path    string `json:"path"`
		Content string `json:"content"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil || req.Path == "" {
		writeErr(w, http.StatusBadRequest, "path and content required")
		return
	}
	if err := a.Pool.SFTPWriteText(r.Context(), srvID, req.Path, req.Content); err != nil {
		writeErr(w, http.StatusBadGateway, err.Error())
		return
	}
	a.Audit.Record("sftp", claims.Username, srvID, "", "sftp_write", req.Path, "ok", "", 0)
	writeJSON(w, http.StatusOK, map[string]bool{"ok": true})
}

func (a *App) handleSFTPMkdir(w http.ResponseWriter, r *http.Request) {
	claims := auth.ClaimsFromContext(r.Context())
	srvID := chi.URLParam(r, "id")
	var req struct {
		Path string `json:"path"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil || req.Path == "" {
		writeErr(w, http.StatusBadRequest, "path required")
		return
	}
	if err := a.Pool.SFTPMkdir(r.Context(), srvID, req.Path); err != nil {
		writeErr(w, http.StatusBadGateway, err.Error())
		return
	}
	a.Audit.Record("sftp", claims.Username, srvID, "", "sftp_mkdir", req.Path, "ok", "", 0)
	writeJSON(w, http.StatusOK, map[string]bool{"ok": true})
}

func (a *App) handleSFTPRename(w http.ResponseWriter, r *http.Request) {
	claims := auth.ClaimsFromContext(r.Context())
	srvID := chi.URLParam(r, "id")
	var req struct {
		OldPath string `json:"old_path"`
		NewPath string `json:"new_path"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil || req.OldPath == "" || req.NewPath == "" {
		writeErr(w, http.StatusBadRequest, "old_path and new_path required")
		return
	}
	if err := a.Pool.SFTPRename(r.Context(), srvID, req.OldPath, req.NewPath); err != nil {
		writeErr(w, http.StatusBadGateway, err.Error())
		return
	}
	a.Audit.Record("sftp", claims.Username, srvID, "", "sftp_rename", req.OldPath+" -> "+req.NewPath, "ok", "", 0)
	writeJSON(w, http.StatusOK, map[string]bool{"ok": true})
}

func isProtectedRootPath(p string) bool {
	norm := strings.ReplaceAll(strings.TrimSpace(p), `\`, "/")
	if norm == "" || norm == "/" || norm == "." {
		return true
	}
	trimmed := strings.TrimSuffix(strings.TrimPrefix(norm, "/"), "/")
	return len(trimmed) == 2 && ((trimmed[0] >= 'A' && trimmed[0] <= 'Z') || (trimmed[0] >= 'a' && trimmed[0] <= 'z')) && trimmed[1] == ':'
}

func (a *App) handleSFTPRemove(w http.ResponseWriter, r *http.Request) {
	claims := auth.ClaimsFromContext(r.Context())
	srvID := chi.URLParam(r, "id")
	p := r.URL.Query().Get("path")
	if isProtectedRootPath(p) {
		writeErr(w, http.StatusBadRequest, "invalid path")
		return
	}
	if err := a.Pool.SFTPRemove(r.Context(), srvID, p); err != nil {
		writeErr(w, http.StatusBadGateway, err.Error())
		return
	}
	a.Audit.Record("sftp", claims.Username, srvID, "", "sftp_remove", p, "ok", "", 0)
	writeJSON(w, http.StatusOK, map[string]bool{"ok": true})
}

func (a *App) handleSFTPChmod(w http.ResponseWriter, r *http.Request) {
	claims := auth.ClaimsFromContext(r.Context())
	srvID := chi.URLParam(r, "id")
	var req struct {
		Path string `json:"path"`
		Mode string `json:"mode"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil || req.Path == "" || req.Mode == "" {
		writeErr(w, http.StatusBadRequest, "path and mode required")
		return
	}
	parsed, err := strconv.ParseUint(strings.TrimPrefix(req.Mode, "0"), 8, 32)
	if err != nil {
		writeErr(w, http.StatusBadRequest, "invalid octal mode")
		return
	}
	if err := a.Pool.SFTPChmod(r.Context(), srvID, req.Path, os.FileMode(parsed)); err != nil {
		writeErr(w, http.StatusBadGateway, err.Error())
		return
	}
	a.Audit.Record("sftp", claims.Username, srvID, "", "sftp_chmod", req.Mode+" "+req.Path, "ok", "", 0)
	writeJSON(w, http.StatusOK, map[string]bool{"ok": true})
}

func (a *App) handleSFTPUpload(w http.ResponseWriter, r *http.Request) {
	claims := auth.ClaimsFromContext(r.Context())
	srvID := chi.URLParam(r, "id")
	if err := r.ParseMultipartForm(64 << 20); err != nil {
		writeErr(w, http.StatusBadRequest, "multipart parse failed")
		return
	}
	dir := r.FormValue("dir")
	if dir == "" {
		dir = "."
	}
	file, hdr, err := r.FormFile("file")
	if err != nil {
		writeErr(w, http.StatusBadRequest, "file field required")
		return
	}
	defer file.Close()
	dirNorm := strings.ReplaceAll(strings.TrimSpace(dir), `\`, "/")
	baseName := path.Base(strings.ReplaceAll(hdr.Filename, `\`, "/"))
	var remotePath string
	if dirNorm == "." {
		remotePath = baseName
	} else if strings.HasSuffix(dirNorm, "/") || strings.HasSuffix(dirNorm, ":") {
		remotePath = dirNorm + baseName
	} else {
		remotePath = dirNorm + "/" + baseName
	}
	written, err := a.Pool.SFTPUpload(r.Context(), srvID, remotePath, file)
	if err != nil {
		writeErr(w, http.StatusBadGateway, err.Error())
		return
	}
	a.Audit.Record("sftp", claims.Username, srvID, "", "sftp_upload", remotePath, "ok", fmt.Sprintf("%d bytes", written), 0)
	writeJSON(w, http.StatusOK, map[string]any{"ok": true, "path": remotePath, "size": written})
}

func (a *App) handleSFTPDownload(w http.ResponseWriter, r *http.Request) {
	srvID := chi.URLParam(r, "id")
	p := r.URL.Query().Get("path")
	if p == "" {
		writeErr(w, http.StatusBadRequest, "path required")
		return
	}
	w.Header().Set("Content-Disposition", fmt.Sprintf(`attachment; filename="%s"`, path.Base(p)))
	w.Header().Set("Content-Type", "application/octet-stream")
	if _, err := a.Pool.SFTPDownload(r.Context(), srvID, p, w); err != nil {
		writeErr(w, http.StatusBadGateway, err.Error())
		return
	}
}
