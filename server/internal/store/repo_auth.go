package store

import (
	"database/sql"
	"errors"
	"time"
)

func boolToInt(b bool) int {
	if b {
		return 1
	}
	return 0
}

// GetSetting reads a system_settings key. Returns empty string and nil if absent.
func (s *Store) GetSetting(key string) (string, error) {
	var val string
	err := s.DB.QueryRow(`SELECT value FROM system_settings WHERE key = ?`, key).Scan(&val)
	if errors.Is(err, sql.ErrNoRows) {
		return "", nil
	}
	return val, err
}

// SetSetting upserts a system_settings key.
func (s *Store) SetSetting(key, value string) error {
	_, err := s.DB.Exec(
		`INSERT INTO system_settings(key, value, updated_at) VALUES(?,?,?)
		 ON CONFLICT(key) DO UPDATE SET value=excluded.value, updated_at=excluded.updated_at`,
		key, value, time.Now().Unix(),
	)
	return err
}

// CountUsers returns total user count.
func (s *Store) CountUsers() (int, error) {
	var cnt int
	err := s.DB.QueryRow(`SELECT COUNT(1) FROM users`).Scan(&cnt)
	return cnt, err
}

// CreateUser inserts a new user.
func (s *Store) CreateUser(u User) error {
	_, err := s.DB.Exec(
		`INSERT INTO users(id, username, password_hash, role, totp_secret_enc, totp_enabled, created_at, updated_at)
		 VALUES(?,?,?,?,?,?,?,?)`,
		u.ID, u.Username, u.PasswordHash, u.Role, u.TOTPSecretEnc, boolToInt(u.TOTPEnabled), u.CreatedAt, u.UpdatedAt,
	)
	return err
}

// GetUserByUsername fetches a user by username.
func (s *Store) GetUserByUsername(username string) (*User, error) {
	var u User
	var totpEnabled int
	err := s.DB.QueryRow(
		`SELECT id, username, password_hash, role, totp_secret_enc, totp_enabled, created_at, updated_at
		 FROM users WHERE username = ?`, username,
	).Scan(&u.ID, &u.Username, &u.PasswordHash, &u.Role, &u.TOTPSecretEnc, &totpEnabled, &u.CreatedAt, &u.UpdatedAt)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	u.TOTPEnabled = totpEnabled == 1
	return &u, nil
}

// GetUserByID fetches a user by ID.
func (s *Store) GetUserByID(id string) (*User, error) {
	var u User
	var totpEnabled int
	err := s.DB.QueryRow(
		`SELECT id, username, password_hash, role, totp_secret_enc, totp_enabled, created_at, updated_at
		 FROM users WHERE id = ?`, id,
	).Scan(&u.ID, &u.Username, &u.PasswordHash, &u.Role, &u.TOTPSecretEnc, &totpEnabled, &u.CreatedAt, &u.UpdatedAt)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	u.TOTPEnabled = totpEnabled == 1
	return &u, nil
}

// ListUsers returns all users ordered by created_at.
func (s *Store) ListUsers() ([]User, error) {
	rows, err := s.DB.Query(`SELECT id, username, password_hash, role, totp_secret_enc, totp_enabled, created_at, updated_at FROM users ORDER BY created_at ASC`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := make([]User, 0)
	for rows.Next() {
		var u User
		var totpEnabled int
		if err := rows.Scan(&u.ID, &u.Username, &u.PasswordHash, &u.Role, &u.TOTPSecretEnc, &totpEnabled, &u.CreatedAt, &u.UpdatedAt); err != nil {
			return nil, err
		}
		u.TOTPEnabled = totpEnabled == 1
		out = append(out, u)
	}
	return out, rows.Err()
}

// UpdateUser updates role, optional password_hash, and updated_at.
func (s *Store) UpdateUser(u User) error {
	_, err := s.DB.Exec(
		`UPDATE users SET username=?, password_hash=?, role=?, totp_secret_enc=?, totp_enabled=?, updated_at=? WHERE id=?`,
		u.Username, u.PasswordHash, u.Role, u.TOTPSecretEnc, boolToInt(u.TOTPEnabled), u.UpdatedAt, u.ID,
	)
	return err
}

// DeleteUser removes a user by ID.
func (s *Store) DeleteUser(id string) error {
	_, err := s.DB.Exec(`DELETE FROM users WHERE id=?`, id)
	return err
}

// CreateSession stores a refresh token session.
func (s *Store) CreateSession(sess UserSession) error {
	_, err := s.DB.Exec(
		`INSERT INTO user_sessions(id, user_id, refresh_token_hash, user_agent, ip_addr, expires_at, last_used_at, created_at)
		 VALUES(?,?,?,?,?,?,?,?)`,
		sess.ID, sess.UserID, sess.RefreshTokenHash, sess.UserAgent, sess.IPAddr, sess.ExpiresAt, sess.LastUsedAt, sess.CreatedAt,
	)
	return err
}

// GetSessionByHash finds an active session by refresh token hash.
func (s *Store) GetSessionByHash(hash string) (*UserSession, error) {
	var sess UserSession
	err := s.DB.QueryRow(
		`SELECT id, user_id, refresh_token_hash, user_agent, ip_addr, expires_at, last_used_at, created_at
		 FROM user_sessions WHERE refresh_token_hash = ?`, hash,
	).Scan(&sess.ID, &sess.UserID, &sess.RefreshTokenHash, &sess.UserAgent, &sess.IPAddr, &sess.ExpiresAt, &sess.LastUsedAt, &sess.CreatedAt)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	return &sess, nil
}

// TouchSession updates refresh token hash and last_used_at.
func (s *Store) TouchSession(id, newHash string, expiresAt, now int64) error {
	_, err := s.DB.Exec(
		`UPDATE user_sessions SET refresh_token_hash=?, expires_at=?, last_used_at=? WHERE id=?`,
		newHash, expiresAt, now, id,
	)
	return err
}

// ListUserSessions returns active sessions for a user.
func (s *Store) ListUserSessions(userID string) ([]UserSession, error) {
	rows, err := s.DB.Query(
		`SELECT id, user_id, refresh_token_hash, user_agent, ip_addr, expires_at, last_used_at, created_at
		 FROM user_sessions WHERE user_id=? AND expires_at > ? ORDER BY last_used_at DESC`,
		userID, time.Now().Unix(),
	)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := make([]UserSession, 0)
	for rows.Next() {
		var sess UserSession
		if err := rows.Scan(&sess.ID, &sess.UserID, &sess.RefreshTokenHash, &sess.UserAgent, &sess.IPAddr, &sess.ExpiresAt, &sess.LastUsedAt, &sess.CreatedAt); err != nil {
			return nil, err
		}
		out = append(out, sess)
	}
	return out, rows.Err()
}

// DeleteSession revokes a session by ID and userID (if non-empty).
func (s *Store) DeleteSession(id, userID string) error {
	if userID != "" {
		_, err := s.DB.Exec(`DELETE FROM user_sessions WHERE id=? AND user_id=?`, id, userID)
		return err
	}
	_, err := s.DB.Exec(`DELETE FROM user_sessions WHERE id=?`, id)
	return err
}

// DeleteSessionByHash revokes a session matching refresh_token_hash.
func (s *Store) DeleteSessionByHash(hash string) error {
	_, err := s.DB.Exec(`DELETE FROM user_sessions WHERE refresh_token_hash=?`, hash)
	return err
}
