package api

import (
	"encoding/json"
	"net/http"
	"strings"
	"time"

	"github.com/go-chi/chi/v5"
	"github.com/google/uuid"
	"server-master/internal/auth"
	"server-master/internal/crypto"
	"server-master/internal/store"
)

func writeJSON(w http.ResponseWriter, status int, v any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(v)
}

func writeErr(w http.ResponseWriter, status int, msg string) {
	writeJSON(w, status, map[string]string{"error": msg})
}

func (a *App) handleSetupStatus(w http.ResponseWriter, r *http.Request) {
	cnt, err := a.St.CountUsers()
	if err != nil {
		writeErr(w, http.StatusInternalServerError, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"initialized": cnt > 0})
}

func (a *App) handleSetupInit(w http.ResponseWriter, r *http.Request) {
	cnt, err := a.St.CountUsers()
	if err != nil {
		writeErr(w, http.StatusInternalServerError, err.Error())
		return
	}
	if cnt > 0 {
		writeErr(w, http.StatusConflict, "system already initialized")
		return
	}
	var req struct {
		Username string `json:"username"`
		Password string `json:"password"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeErr(w, http.StatusBadRequest, "invalid request body")
		return
	}
	req.Username = strings.TrimSpace(req.Username)
	if len(req.Username) < 2 || len(req.Password) < 6 {
		writeErr(w, http.StatusBadRequest, "username >= 2 chars and password >= 6 chars required")
		return
	}
	hash, err := auth.HashPassword(req.Password)
	if err != nil {
		writeErr(w, http.StatusInternalServerError, err.Error())
		return
	}
	now := time.Now().Unix()
	u := store.User{
		ID:           uuid.NewString(),
		Username:     req.Username,
		PasswordHash: hash,
		Role:         "admin",
		CreatedAt:    now,
		UpdatedAt:    now,
	}
	if err := a.St.CreateUser(u); err != nil {
		writeErr(w, http.StatusInternalServerError, err.Error())
		return
	}
	a.issueSessionTokens(w, r, u)
}

func (a *App) handleLogin(w http.ResponseWriter, r *http.Request) {
	var req struct {
		Username  string `json:"username"`
		Password  string `json:"password"`
		TOTPCode  string `json:"totp_code"`
		MFATicket string `json:"mfa_ticket"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeErr(w, http.StatusBadRequest, "invalid JSON")
		return
	}

	var u *store.User
	var err error
	if req.MFATicket != "" {
		claims, err := a.JWT.Parse(req.MFATicket, "mfa_ticket")
		if err != nil {
			writeErr(w, http.StatusUnauthorized, "invalid or expired mfa_ticket")
			return
		}
		u, err = a.St.GetUserByID(claims.UserID)
		if err != nil || u == nil {
			writeErr(w, http.StatusUnauthorized, "user not found")
			return
		}
	} else {
		u, err = a.St.GetUserByUsername(strings.TrimSpace(req.Username))
		if err != nil || u == nil || !auth.CheckPassword(u.PasswordHash, req.Password) {
			writeErr(w, http.StatusUnauthorized, "invalid username or password")
			return
		}
	}

	if u.TOTPEnabled {
		if strings.TrimSpace(req.TOTPCode) == "" {
			ticket, err := a.JWT.SignMFATicket(u.ID, u.Username, u.Role)
			if err != nil {
				writeErr(w, http.StatusInternalServerError, err.Error())
				return
			}
			writeJSON(w, http.StatusOK, map[string]any{
				"mfa_required": true,
				"mfa_ticket":   ticket,
			})
			return
		}
		plainSecret, err := a.Cipher.DecryptBytes(u.TOTPSecretEnc)
		if err != nil || !auth.ValidateTOTP(string(plainSecret), req.TOTPCode, time.Now()) {
			writeErr(w, http.StatusUnauthorized, "invalid TOTP code")
			return
		}
	}

	a.issueSessionTokens(w, r, *u)
}

func (a *App) issueSessionTokens(w http.ResponseWriter, r *http.Request, u store.User) {
	access, err := a.JWT.SignAccessToken(u.ID, u.Username, u.Role)
	if err != nil {
		writeErr(w, http.StatusInternalServerError, err.Error())
		return
	}
	refresh, err := crypto.GenerateRandomToken("sm_rt_", 32)
	if err != nil {
		writeErr(w, http.StatusInternalServerError, err.Error())
		return
	}
	now := time.Now().Unix()
	_ = a.St.CreateSession(store.UserSession{
		ID:               uuid.NewString(),
		UserID:           u.ID,
		RefreshTokenHash: crypto.HashToken(refresh),
		UserAgent:        r.UserAgent(),
		IPAddr:           r.RemoteAddr,
		ExpiresAt:        now + 30*24*3600,
		LastUsedAt:       now,
		CreatedAt:        now,
	})
	writeJSON(w, http.StatusOK, map[string]any{
		"access_token":  access,
		"refresh_token": refresh,
		"user":          u,
	})
}

func (a *App) handleRefresh(w http.ResponseWriter, r *http.Request) {
	var req struct {
		RefreshToken string `json:"refresh_token"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil || req.RefreshToken == "" {
		writeErr(w, http.StatusBadRequest, "refresh_token required")
		return
	}
	sess, err := a.St.GetSessionByHash(crypto.HashToken(req.RefreshToken))
	if err != nil || sess == nil || time.Now().Unix() > sess.ExpiresAt {
		writeErr(w, http.StatusUnauthorized, "invalid or expired refresh token")
		return
	}
	u, err := a.St.GetUserByID(sess.UserID)
	if err != nil || u == nil {
		writeErr(w, http.StatusUnauthorized, "user not found")
		return
	}
	newRefresh, err := crypto.GenerateRandomToken("sm_rt_", 32)
	if err != nil {
		writeErr(w, http.StatusInternalServerError, err.Error())
		return
	}
	now := time.Now().Unix()
	_ = a.St.TouchSession(sess.ID, crypto.HashToken(newRefresh), now+30*24*3600, now)
	access, err := a.JWT.SignAccessToken(u.ID, u.Username, u.Role)
	if err != nil {
		writeErr(w, http.StatusInternalServerError, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"access_token":  access,
		"refresh_token": newRefresh,
		"user":          u,
	})
}

func (a *App) handleLogout(w http.ResponseWriter, r *http.Request) {
	var req struct {
		RefreshToken string `json:"refresh_token"`
	}
	_ = json.NewDecoder(r.Body).Decode(&req)
	if req.RefreshToken != "" {
		_ = a.St.DeleteSessionByHash(crypto.HashToken(req.RefreshToken))
	}
	writeJSON(w, http.StatusOK, map[string]bool{"ok": true})
}

func (a *App) handleMe(w http.ResponseWriter, r *http.Request) {
	claims := auth.ClaimsFromContext(r.Context())
	u, err := a.St.GetUserByID(claims.UserID)
	if err != nil || u == nil {
		writeErr(w, http.StatusNotFound, "user not found")
		return
	}
	writeJSON(w, http.StatusOK, u)
}

func (a *App) handleTOTPSetup(w http.ResponseWriter, r *http.Request) {
	claims := auth.ClaimsFromContext(r.Context())
	u, err := a.St.GetUserByID(claims.UserID)
	if err != nil || u == nil {
		writeErr(w, http.StatusNotFound, "user not found")
		return
	}
	secret, err := auth.GenerateTOTPSecret()
	if err != nil {
		writeErr(w, http.StatusInternalServerError, err.Error())
		return
	}
	enc, err := a.Cipher.EncryptBytes([]byte(secret))
	if err != nil {
		writeErr(w, http.StatusInternalServerError, err.Error())
		return
	}
	u.TOTPSecretEnc = enc
	u.TOTPEnabled = false
	u.UpdatedAt = time.Now().Unix()
	if err := a.St.UpdateUser(*u); err != nil {
		writeErr(w, http.StatusInternalServerError, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"secret":      secret,
		"otpauth_uri": auth.BuildOTPAuthURI("ServerMaster", u.Username, secret),
	})
}

func (a *App) handleTOTPEnable(w http.ResponseWriter, r *http.Request) {
	claims := auth.ClaimsFromContext(r.Context())
	var req struct {
		Code string `json:"code"`
	}
	_ = json.NewDecoder(r.Body).Decode(&req)
	u, err := a.St.GetUserByID(claims.UserID)
	if err != nil || u == nil || len(u.TOTPSecretEnc) == 0 {
		writeErr(w, http.StatusBadRequest, "call /auth/totp/setup first")
		return
	}
	plain, err := a.Cipher.DecryptBytes(u.TOTPSecretEnc)
	if err != nil || !auth.ValidateTOTP(string(plain), req.Code, time.Now()) {
		writeErr(w, http.StatusBadRequest, "invalid TOTP verification code")
		return
	}
	u.TOTPEnabled = true
	u.UpdatedAt = time.Now().Unix()
	_ = a.St.UpdateUser(*u)
	writeJSON(w, http.StatusOK, map[string]bool{"totp_enabled": true})
}

func (a *App) handleTOTPDisable(w http.ResponseWriter, r *http.Request) {
	claims := auth.ClaimsFromContext(r.Context())
	u, err := a.St.GetUserByID(claims.UserID)
	if err != nil || u == nil {
		writeErr(w, http.StatusNotFound, "user not found")
		return
	}
	u.TOTPEnabled = false
	u.TOTPSecretEnc = nil
	u.UpdatedAt = time.Now().Unix()
	_ = a.St.UpdateUser(*u)
	writeJSON(w, http.StatusOK, map[string]bool{"totp_enabled": false})
}

func (a *App) handleListSessions(w http.ResponseWriter, r *http.Request) {
	claims := auth.ClaimsFromContext(r.Context())
	list, err := a.St.ListUserSessions(claims.UserID)
	if err != nil {
		writeErr(w, http.StatusInternalServerError, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, list)
}

func (a *App) handleDeleteSession(w http.ResponseWriter, r *http.Request) {
	claims := auth.ClaimsFromContext(r.Context())
	id := chi.URLParam(r, "id")
	if err := a.St.DeleteSession(id, claims.UserID); err != nil {
		writeErr(w, http.StatusInternalServerError, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]bool{"ok": true})
}

func (a *App) handleListUsers(w http.ResponseWriter, r *http.Request) {
	users, err := a.St.ListUsers()
	if err != nil {
		writeErr(w, http.StatusInternalServerError, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, users)
}

func (a *App) handleCreateUser(w http.ResponseWriter, r *http.Request) {
	var req struct {
		Username string `json:"username"`
		Password string `json:"password"`
		Role     string `json:"role"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeErr(w, http.StatusBadRequest, "invalid JSON")
		return
	}
	if req.Role == "" {
		req.Role = "operator"
	}
	if req.Role != "admin" && req.Role != "operator" && req.Role != "viewer" {
		writeErr(w, http.StatusBadRequest, "invalid role")
		return
	}
	if len(strings.TrimSpace(req.Username)) < 2 || len(req.Password) < 6 {
		writeErr(w, http.StatusBadRequest, "username >= 2 chars and password >= 6 chars required")
		return
	}
	hash, err := auth.HashPassword(req.Password)
	if err != nil {
		writeErr(w, http.StatusInternalServerError, err.Error())
		return
	}
	now := time.Now().Unix()
	u := store.User{
		ID:           uuid.NewString(),
		Username:     strings.TrimSpace(req.Username),
		PasswordHash: hash,
		Role:         req.Role,
		CreatedAt:    now,
		UpdatedAt:    now,
	}
	if err := a.St.CreateUser(u); err != nil {
		writeErr(w, http.StatusConflict, err.Error())
		return
	}
	writeJSON(w, http.StatusCreated, u)
}

func (a *App) handleUpdateUser(w http.ResponseWriter, r *http.Request) {
	id := chi.URLParam(r, "id")
	u, err := a.St.GetUserByID(id)
	if err != nil || u == nil {
		writeErr(w, http.StatusNotFound, "user not found")
		return
	}
	var req struct {
		Role     string `json:"role"`
		Password string `json:"password"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeErr(w, http.StatusBadRequest, "invalid JSON")
		return
	}
	if req.Role != "" {
		if req.Role != "admin" && req.Role != "operator" && req.Role != "viewer" {
			writeErr(w, http.StatusBadRequest, "invalid role")
			return
		}
		u.Role = req.Role
	}
	if req.Password != "" {
		if len(req.Password) < 6 {
			writeErr(w, http.StatusBadRequest, "password >= 6 chars required")
			return
		}
		h, err := auth.HashPassword(req.Password)
		if err != nil {
			writeErr(w, http.StatusInternalServerError, err.Error())
			return
		}
		u.PasswordHash = h
	}
	u.UpdatedAt = time.Now().Unix()
	if err := a.St.UpdateUser(*u); err != nil {
		writeErr(w, http.StatusInternalServerError, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, u)
}

func (a *App) handleDeleteUser(w http.ResponseWriter, r *http.Request) {
	claims := auth.ClaimsFromContext(r.Context())
	id := chi.URLParam(r, "id")
	if claims.UserID == id {
		writeErr(w, http.StatusBadRequest, "cannot delete yourself")
		return
	}
	if err := a.St.DeleteUser(id); err != nil {
		writeErr(w, http.StatusInternalServerError, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]bool{"ok": true})
}
