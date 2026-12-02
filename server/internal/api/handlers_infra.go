package api

import (
	"encoding/json"
	"net/http"
	"runtime"
	"strings"
	"time"

	"github.com/go-chi/chi/v5"
	"github.com/google/uuid"
	"server-master/internal/crypto"
	"server-master/internal/store"
)

func (a *App) enrichCredentialFlags(c *store.Credential) {
	var sec store.CredentialSecret
	if err := a.Cipher.DecryptJSON(c.SecretEnc, &sec); err == nil {
		c.HasPassword = sec.Password != ""
		c.HasPrivateKey = sec.PrivateKey != ""
		c.HasPassphrase = sec.Passphrase != ""
		c.HasSudoPassword = sec.SudoPassword != ""
	}
}

func (a *App) handleListCredentials(w http.ResponseWriter, r *http.Request) {
	list, err := a.St.ListCredentials()
	if err != nil {
		writeErr(w, http.StatusInternalServerError, err.Error())
		return
	}
	for i := range list {
		a.enrichCredentialFlags(&list[i])
	}
	writeJSON(w, http.StatusOK, list)
}

func (a *App) handleCreateCredential(w http.ResponseWriter, r *http.Request) {
	var req struct {
		Name         string `json:"name"`
		AuthType     string `json:"auth_type"`
		Username     string `json:"username"`
		Password     string `json:"password"`
		PrivateKey   string `json:"private_key"`
		Passphrase   string `json:"passphrase"`
		SudoPassword string `json:"sudo_password"`
		Description  string `json:"description"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeErr(w, http.StatusBadRequest, "invalid JSON")
		return
	}
	if strings.TrimSpace(req.Name) == "" || strings.TrimSpace(req.Username) == "" {
		writeErr(w, http.StatusBadRequest, "name and username are required")
		return
	}
	if req.AuthType != "password" && req.AuthType != "private_key" {
		writeErr(w, http.StatusBadRequest, "auth_type must be password or private_key")
		return
	}
	sec := store.CredentialSecret{
		Password:     req.Password,
		PrivateKey:   req.PrivateKey,
		Passphrase:   req.Passphrase,
		SudoPassword: req.SudoPassword,
	}
	enc, err := a.Cipher.EncryptJSON(sec)
	if err != nil {
		writeErr(w, http.StatusInternalServerError, err.Error())
		return
	}
	now := time.Now().Unix()
	c := store.Credential{
		ID:          uuid.NewString(),
		Name:        strings.TrimSpace(req.Name),
		AuthType:    req.AuthType,
		Username:    strings.TrimSpace(req.Username),
		SecretEnc:   enc,
		Description: req.Description,
		CreatedAt:   now,
		UpdatedAt:   now,
	}
	if err := a.St.CreateCredential(c); err != nil {
		writeErr(w, http.StatusInternalServerError, err.Error())
		return
	}
	a.enrichCredentialFlags(&c)
	writeJSON(w, http.StatusCreated, c)
}

func (a *App) handleUpdateCredential(w http.ResponseWriter, r *http.Request) {
	id := chi.URLParam(r, "id")
	c, err := a.St.GetCredential(id)
	if err != nil || c == nil {
		writeErr(w, http.StatusNotFound, "credential not found")
		return
	}
	var req struct {
		Name         string  `json:"name"`
		AuthType     string  `json:"auth_type"`
		Username     string  `json:"username"`
		Password     *string `json:"password"`
		PrivateKey   *string `json:"private_key"`
		Passphrase   *string `json:"passphrase"`
		SudoPassword *string `json:"sudo_password"`
		Description  string  `json:"description"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeErr(w, http.StatusBadRequest, "invalid JSON")
		return
	}
	var sec store.CredentialSecret
	_ = a.Cipher.DecryptJSON(c.SecretEnc, &sec)
	if req.Password != nil {
		sec.Password = *req.Password
	}
	if req.PrivateKey != nil {
		sec.PrivateKey = *req.PrivateKey
	}
	if req.Passphrase != nil {
		sec.Passphrase = *req.Passphrase
	}
	if req.SudoPassword != nil {
		sec.SudoPassword = *req.SudoPassword
	}
	enc, err := a.Cipher.EncryptJSON(sec)
	if err != nil {
		writeErr(w, http.StatusInternalServerError, err.Error())
		return
	}
	if strings.TrimSpace(req.Name) != "" {
		c.Name = strings.TrimSpace(req.Name)
	}
	if req.AuthType == "password" || req.AuthType == "private_key" {
		c.AuthType = req.AuthType
	}
	if strings.TrimSpace(req.Username) != "" {
		c.Username = strings.TrimSpace(req.Username)
	}
	c.Description = req.Description
	c.SecretEnc = enc
	now := time.Now().Unix()
	if now <= c.UpdatedAt {
		now = c.UpdatedAt + 1
	}
	c.UpdatedAt = now
	if err := a.St.UpdateCredential(*c); err != nil {
		writeErr(w, http.StatusInternalServerError, err.Error())
		return
	}
	a.Pool.Close()
	a.enrichCredentialFlags(c)
	writeJSON(w, http.StatusOK, c)
}

func (a *App) handleDeleteCredential(w http.ResponseWriter, r *http.Request) {
	id := chi.URLParam(r, "id")
	if err := a.St.DeleteCredential(id); err != nil {
		writeErr(w, http.StatusConflict, "credential is still referenced by servers or delete failed")
		return
	}
	writeJSON(w, http.StatusOK, map[string]bool{"ok": true})
}

func (a *App) handleListServerGroups(w http.ResponseWriter, r *http.Request) {
	list, err := a.St.ListServerGroups()
	if err != nil {
		writeErr(w, http.StatusInternalServerError, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, list)
}

func (a *App) handleCreateServerGroup(w http.ResponseWriter, r *http.Request) {
	var req struct {
		Name        string `json:"name"`
		Description string `json:"description"`
		SortOrder   int    `json:"sort_order"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil || strings.TrimSpace(req.Name) == "" {
		writeErr(w, http.StatusBadRequest, "name is required")
		return
	}
	now := time.Now().Unix()
	g := store.ServerGroup{
		ID:          uuid.NewString(),
		Name:        strings.TrimSpace(req.Name),
		Description: req.Description,
		SortOrder:   req.SortOrder,
		CreatedAt:   now,
		UpdatedAt:   now,
	}
	if err := a.St.CreateServerGroup(g); err != nil {
		writeErr(w, http.StatusConflict, err.Error())
		return
	}
	writeJSON(w, http.StatusCreated, g)
}

func (a *App) handleUpdateServerGroup(w http.ResponseWriter, r *http.Request) {
	id := chi.URLParam(r, "id")
	existing, _ := a.St.GetServerGroup(id)
	var req struct {
		Name        string `json:"name"`
		Description string `json:"description"`
		SortOrder   int    `json:"sort_order"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil || strings.TrimSpace(req.Name) == "" {
		writeErr(w, http.StatusBadRequest, "name is required")
		return
	}
	now := time.Now().Unix()
	if existing != nil && now <= existing.UpdatedAt {
		now = existing.UpdatedAt + 1
	}
	var createdAt int64 = now
	if existing != nil && existing.CreatedAt > 0 {
		createdAt = existing.CreatedAt
	}
	g := store.ServerGroup{
		ID:          id,
		Name:        strings.TrimSpace(req.Name),
		Description: req.Description,
		SortOrder:   req.SortOrder,
		CreatedAt:   createdAt,
		UpdatedAt:   now,
	}
	if err := a.St.UpdateServerGroup(g); err != nil {
		writeErr(w, http.StatusInternalServerError, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, g)
}

func (a *App) handleDeleteServerGroup(w http.ResponseWriter, r *http.Request) {
	if err := a.St.DeleteServerGroup(chi.URLParam(r, "id")); err != nil {
		writeErr(w, http.StatusInternalServerError, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]bool{"ok": true})
}

func (a *App) handleListServers(w http.ResponseWriter, r *http.Request) {
	srvs, err := a.St.ListServers()
	if err != nil {
		writeErr(w, http.StatusInternalServerError, err.Error())
		return
	}
	type serverWithMetrics struct {
		store.Server
		LatestMetrics *store.MetricsSample `json:"latest_metrics,omitempty"`
	}
	out := make([]serverWithMetrics, 0, len(srvs))
	for _, s := range srvs {
		m, _ := a.St.GetLatestMetrics(s.ID)
		out = append(out, serverWithMetrics{Server: s, LatestMetrics: m})
	}
	writeJSON(w, http.StatusOK, out)
}

func (a *App) handleCreateServer(w http.ResponseWriter, r *http.Request) {
	var req struct {
		Name            string   `json:"name"`
		GroupID         string   `json:"group_id"`
		Host            string   `json:"host"`
		Port            int      `json:"port"`
		CredentialID    string   `json:"credential_id"`
		JumpServerID    string   `json:"jump_server_id"`
		IsLocal         bool     `json:"is_local"`
		OSType          string   `json:"os_type"`
		Tags            []string `json:"tags"`
		PollIntervalSec int      `json:"poll_interval_sec"`
		Notes           string   `json:"notes"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeErr(w, http.StatusBadRequest, "invalid JSON")
		return
	}
	if req.IsLocal {
		if strings.TrimSpace(req.Name) == "" {
			req.Name = "本机服务器"
		}
		if strings.TrimSpace(req.Host) == "" {
			req.Host = "127.0.0.1"
		}
		req.Port = 0
		req.JumpServerID = ""
		if strings.TrimSpace(req.OSType) == "" || strings.EqualFold(strings.TrimSpace(req.OSType), "auto") {
			req.OSType = runtime.GOOS
		}
	} else {
		if strings.TrimSpace(req.Name) == "" || strings.TrimSpace(req.Host) == "" || req.CredentialID == "" {
			writeErr(w, http.StatusBadRequest, "name, host, and credential_id are required")
			return
		}
		if req.Port <= 0 {
			req.Port = 22
		}
	}
	if req.PollIntervalSec < 5 {
		req.PollIntervalSec = 15
	}
	if req.Tags == nil {
		req.Tags = []string{}
	}
	now := time.Now().Unix()
	srv := store.Server{
		ID:              uuid.NewString(),
		Name:            strings.TrimSpace(req.Name),
		GroupID:         req.GroupID,
		Host:            strings.TrimSpace(req.Host),
		Port:            req.Port,
		CredentialID:    req.CredentialID,
		JumpServerID:    req.JumpServerID,
		IsLocal:         req.IsLocal,
		OSType:          store.NormalizeOSType(req.OSType),
		Tags:            req.Tags,
		PollIntervalSec: req.PollIntervalSec,
		Status:          "unknown",
		Notes:           req.Notes,
		CreatedAt:       now,
		UpdatedAt:       now,
	}
	if err := a.St.CreateServer(srv); err != nil {
		writeErr(w, http.StatusBadRequest, err.Error())
		return
	}
	writeJSON(w, http.StatusCreated, srv)
}

func (a *App) handleGetServer(w http.ResponseWriter, r *http.Request) {
	srv, err := a.St.GetServer(chi.URLParam(r, "id"))
	if err != nil || srv == nil {
		writeErr(w, http.StatusNotFound, "server not found")
		return
	}
	m, _ := a.St.GetLatestMetrics(srv.ID)
	writeJSON(w, http.StatusOK, map[string]any{
		"server":         srv,
		"latest_metrics": m,
	})
}

func (a *App) handleUpdateServer(w http.ResponseWriter, r *http.Request) {
	id := chi.URLParam(r, "id")
	srv, err := a.St.GetServer(id)
	if err != nil || srv == nil {
		writeErr(w, http.StatusNotFound, "server not found")
		return
	}
	var req struct {
		Name            string   `json:"name"`
		GroupID         string   `json:"group_id"`
		Host            string   `json:"host"`
		Port            int      `json:"port"`
		CredentialID    string   `json:"credential_id"`
		JumpServerID    string   `json:"jump_server_id"`
		IsLocal         *bool    `json:"is_local"`
		OSType          string   `json:"os_type"`
		Tags            []string `json:"tags"`
		PollIntervalSec int      `json:"poll_interval_sec"`
		Notes           string   `json:"notes"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeErr(w, http.StatusBadRequest, "invalid JSON")
		return
	}
	if req.JumpServerID == id {
		writeErr(w, http.StatusBadRequest, "server cannot jump to itself")
		return
	}
	if strings.TrimSpace(req.Name) != "" {
		srv.Name = strings.TrimSpace(req.Name)
	}
	srv.GroupID = req.GroupID
	if req.IsLocal != nil {
		srv.IsLocal = *req.IsLocal
	}
	if srv.IsLocal {
		if strings.TrimSpace(req.Host) != "" {
			srv.Host = strings.TrimSpace(req.Host)
		} else if strings.TrimSpace(srv.Host) == "" {
			srv.Host = "127.0.0.1"
		}
		srv.Port = 0
		srv.CredentialID = req.CredentialID
		srv.JumpServerID = ""
	} else {
		if strings.TrimSpace(req.Host) != "" {
			srv.Host = strings.TrimSpace(req.Host)
		}
		if req.Port > 0 {
			srv.Port = req.Port
		} else if srv.Port <= 0 {
			srv.Port = 22
		}
		if req.CredentialID != "" {
			srv.CredentialID = req.CredentialID
		}
		if srv.CredentialID == "" {
			writeErr(w, http.StatusBadRequest, "credential_id is required for SSH server")
			return
		}
		srv.JumpServerID = req.JumpServerID
	}
	if req.OSType != "" {
		srv.OSType = store.NormalizeOSType(req.OSType)
	}
	if req.Tags != nil {
		srv.Tags = req.Tags
	}
	if req.PollIntervalSec >= 5 {
		srv.PollIntervalSec = req.PollIntervalSec
	}
	srv.Notes = req.Notes
	now := time.Now().Unix()
	if now <= srv.UpdatedAt {
		now = srv.UpdatedAt + 1
	}
	srv.UpdatedAt = now

	if err := a.St.UpdateServer(*srv); err != nil {
		writeErr(w, http.StatusBadRequest, err.Error())
		return
	}
	a.Pool.Invalidate(id)
	writeJSON(w, http.StatusOK, srv)
}

func (a *App) handleDeleteServer(w http.ResponseWriter, r *http.Request) {
	id := chi.URLParam(r, "id")
	a.Pool.Invalidate(id)
	if err := a.St.DeleteServer(id); err != nil {
		writeErr(w, http.StatusInternalServerError, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]bool{"ok": true})
}

func (a *App) handleTestServer(w http.ResponseWriter, r *http.Request) {
	id := chi.URLParam(r, "id")
	latency, osLine, err := a.Pool.TestConnection(r.Context(), id)
	if err != nil {
		writeJSON(w, http.StatusOK, map[string]any{
			"ok":    false,
			"error": err.Error(),
		})
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"ok":         true,
		"latency_ms": latency,
		"uname":      strings.TrimSpace(osLine),
	})
}

func (a *App) handleTestDraftServer(w http.ResponseWriter, r *http.Request) {
	var req struct {
		Host         string `json:"host"`
		Port         int    `json:"port"`
		CredentialID string `json:"credential_id"`
		JumpServerID string `json:"jump_server_id"`
		IsLocal      bool   `json:"is_local"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeErr(w, http.StatusBadRequest, "invalid JSON")
		return
	}
	if req.IsLocal {
		latency, osLine, err := a.Pool.TestLocalConnection(r.Context())
		if err != nil {
			writeJSON(w, http.StatusOK, map[string]any{"ok": false, "error": err.Error()})
			return
		}
		writeJSON(w, http.StatusOK, map[string]any{
			"ok":         true,
			"latency_ms": latency,
			"uname":      strings.TrimSpace(osLine),
		})
		return
	}
	req.Host = strings.TrimSpace(req.Host)
	if req.Host == "" || req.CredentialID == "" {
		writeErr(w, http.StatusBadRequest, "host and credential_id are required")
		return
	}
	if req.Port <= 0 {
		req.Port = 22
	}
	latency, osLine, err := a.Pool.TestDraftConnection(r.Context(), req.Host, req.Port, req.CredentialID, req.JumpServerID)
	if err != nil {
		writeJSON(w, http.StatusOK, map[string]any{
			"ok":    false,
			"error": err.Error(),
		})
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"ok":         true,
		"latency_ms": latency,
		"uname":      strings.TrimSpace(osLine),
	})
}

func (a *App) handleCollectServer(w http.ResponseWriter, r *http.Request) {
	id := chi.URLParam(r, "id")
	srv, err := a.St.GetServer(id)
	if err != nil || srv == nil {
		writeErr(w, http.StatusNotFound, "server not found")
		return
	}
	sample, err := a.Collector.CollectOnce(r.Context(), *srv)
	if err != nil {
		writeErr(w, http.StatusBadGateway, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, sample)
}

func (a *App) handleLatestMetrics(w http.ResponseWriter, r *http.Request) {
	m, err := a.St.GetLatestMetrics(chi.URLParam(r, "id"))
	if err != nil {
		writeErr(w, http.StatusInternalServerError, err.Error())
		return
	}
	if m == nil {
		writeJSON(w, http.StatusOK, nil)
		return
	}
	writeJSON(w, http.StatusOK, m)
}

func (a *App) handleHistoryMetrics(w http.ResponseWriter, r *http.Request) {
	id := chi.URLParam(r, "id")
	rng := r.URL.Query().Get("range")
	if rng == "" {
		rng = "1h"
	}
	now := time.Now().Unix()
	switch rng {
	case "1h":
		pts, err := a.St.QueryMetricsRaw(id, now-3600, now)
		if err != nil {
			writeErr(w, http.StatusInternalServerError, err.Error())
			return
		}
		writeJSON(w, http.StatusOK, map[string]any{"resolution": "raw", "points": pts})
	case "24h":
		pts, err := a.St.QueryMetricsRaw(id, now-24*3600, now)
		if err != nil {
			writeErr(w, http.StatusInternalServerError, err.Error())
			return
		}
		writeJSON(w, http.StatusOK, map[string]any{"resolution": "raw", "points": pts})
	case "7d":
		pts, err := a.St.QueryMetricsRollup("metrics_5m", id, now-7*24*3600, now)
		if err != nil {
			writeErr(w, http.StatusInternalServerError, err.Error())
			return
		}
		writeJSON(w, http.StatusOK, map[string]any{"resolution": "5m", "points": pts})
	case "30d":
		pts, err := a.St.QueryMetricsRollup("metrics_1h", id, now-30*24*3600, now)
		if err != nil {
			writeErr(w, http.StatusInternalServerError, err.Error())
			return
		}
		writeJSON(w, http.StatusOK, map[string]any{"resolution": "1h", "points": pts})
	default:
		writeErr(w, http.StatusBadRequest, "range must be 1h, 24h, 7d, or 30d")
	}
}

func (a *App) handleProbeReport(w http.ResponseWriter, r *http.Request) {
	hdr := r.Header.Get("Authorization")
	if !strings.HasPrefix(hdr, "Bearer ") {
		writeErr(w, http.StatusUnauthorized, "probe bearer token required")
		return
	}
	tok := strings.TrimSpace(strings.TrimPrefix(hdr, "Bearer "))
	srv, err := a.St.GetServerByProbeTokenHash(crypto.HashToken(tok))
	if err != nil || srv == nil {
		writeErr(w, http.StatusUnauthorized, "invalid probe token")
		return
	}
	var sample store.MetricsSample
	if err := json.NewDecoder(r.Body).Decode(&sample); err != nil {
		writeErr(w, http.StatusBadRequest, "invalid metrics payload")
		return
	}
	if err := a.Collector.IngestProbeSample(*srv, sample); err != nil {
		writeErr(w, http.StatusInternalServerError, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]bool{"ok": true})
}
