package store

import (
	"database/sql"
	"encoding/json"
	"errors"
	"time"
)

func nextSyncTS(prev int64) int64 {
	now := time.Now().Unix()
	if now <= prev {
		return prev + 1
	}
	return now
}

// CreateCredential inserts a new credential record.
func (s *Store) CreateCredential(c Credential) error {
	if c.UpdatedAt == 0 {
		c.UpdatedAt = c.CreatedAt
	}
	_, err := s.DB.Exec(
		`INSERT INTO credentials(id, name, auth_type, username, secret_enc, description, created_at, updated_at)
		 VALUES(?,?,?,?,?,?,?,?)`,
		c.ID, c.Name, c.AuthType, c.Username, c.SecretEnc, c.Description, c.CreatedAt, c.UpdatedAt,
	)
	if err == nil {
		_ = s.DeleteTombstone("credential", c.ID)
	}
	return err
}

// GetCredential fetches a credential by ID.
func (s *Store) GetCredential(id string) (*Credential, error) {
	var c Credential
	err := s.DB.QueryRow(
		`SELECT id, name, auth_type, username, secret_enc, description, created_at, updated_at
		 FROM credentials WHERE id=?`, id,
	).Scan(&c.ID, &c.Name, &c.AuthType, &c.Username, &c.SecretEnc, &c.Description, &c.CreatedAt, &c.UpdatedAt)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	return &c, nil
}

// ListCredentials returns all stored credentials.
func (s *Store) ListCredentials() ([]Credential, error) {
	rows, err := s.DB.Query(`SELECT id, name, auth_type, username, secret_enc, description, created_at, updated_at FROM credentials ORDER BY created_at DESC`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := make([]Credential, 0)
	for rows.Next() {
		var c Credential
		if err := rows.Scan(&c.ID, &c.Name, &c.AuthType, &c.Username, &c.SecretEnc, &c.Description, &c.CreatedAt, &c.UpdatedAt); err != nil {
			return nil, err
		}
		out = append(out, c)
	}
	return out, rows.Err()
}

// UpdateCredential updates credential fields.
func (s *Store) UpdateCredential(c Credential) error {
	_, err := s.DB.Exec(
		`UPDATE credentials SET name=?, auth_type=?, username=?, secret_enc=?, description=?, updated_at=? WHERE id=?`,
		c.Name, c.AuthType, c.Username, c.SecretEnc, c.Description, c.UpdatedAt, c.ID,
	)
	return err
}

// DeleteCredential deletes a credential by ID and records a sync tombstone.
func (s *Store) DeleteCredential(id string) error {
	res, err := s.DB.Exec(`DELETE FROM credentials WHERE id=?`, id)
	if err != nil {
		return err
	}
	if rows, _ := res.RowsAffected(); rows > 0 {
		_ = s.UpsertTombstone("credential", id, nextSyncTS(0))
	}
	return nil
}

// CreateServerGroup creates a server group.
func (s *Store) CreateServerGroup(g ServerGroup) error {
	if g.UpdatedAt == 0 {
		g.UpdatedAt = g.CreatedAt
	}
	_, err := s.DB.Exec(
		`INSERT INTO server_groups(id, name, description, sort_order, created_at, updated_at) VALUES(?,?,?,?,?,?)`,
		g.ID, g.Name, g.Description, g.SortOrder, g.CreatedAt, g.UpdatedAt,
	)
	if err == nil {
		_ = s.DeleteTombstone("group", g.ID)
	}
	return err
}

// GetServerGroup fetches a group by ID.
func (s *Store) GetServerGroup(id string) (*ServerGroup, error) {
	var g ServerGroup
	err := s.DB.QueryRow(
		`SELECT id, name, description, sort_order, created_at, updated_at FROM server_groups WHERE id=?`, id,
	).Scan(&g.ID, &g.Name, &g.Description, &g.SortOrder, &g.CreatedAt, &g.UpdatedAt)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	return &g, nil
}

// ListServerGroups returns all server groups.
func (s *Store) ListServerGroups() ([]ServerGroup, error) {
	rows, err := s.DB.Query(`SELECT id, name, description, sort_order, created_at, updated_at FROM server_groups ORDER BY sort_order ASC, created_at ASC`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := make([]ServerGroup, 0)
	for rows.Next() {
		var g ServerGroup
		if err := rows.Scan(&g.ID, &g.Name, &g.Description, &g.SortOrder, &g.CreatedAt, &g.UpdatedAt); err != nil {
			return nil, err
		}
		out = append(out, g)
	}
	return out, rows.Err()
}

// UpdateServerGroup updates group metadata.
func (s *Store) UpdateServerGroup(g ServerGroup) error {
	if g.UpdatedAt == 0 {
		g.UpdatedAt = nextSyncTS(0)
	}
	_, err := s.DB.Exec(
		`UPDATE server_groups SET name=?, description=?, sort_order=?, updated_at=? WHERE id=?`,
		g.Name, g.Description, g.SortOrder, g.UpdatedAt, g.ID,
	)
	return err
}

// DeleteServerGroup deletes a group by ID and records a sync tombstone.
func (s *Store) DeleteServerGroup(id string) error {
	res, err := s.DB.Exec(`DELETE FROM server_groups WHERE id=?`, id)
	if err != nil {
		return err
	}
	if rows, _ := res.RowsAffected(); rows > 0 {
		_ = s.UpsertTombstone("group", id, nextSyncTS(0))
	}
	return nil
}

func nullableString(s string) sql.NullString {
	if s == "" {
		return sql.NullString{}
	}
	return sql.NullString{String: s, Valid: true}
}

// CreateServer inserts a managed server.
func (s *Store) CreateServer(srv Server) error {
	if srv.UpdatedAt == 0 {
		srv.UpdatedAt = srv.CreatedAt
	}
	tagsBytes, _ := json.Marshal(srv.Tags)
	if len(srv.Tags) == 0 {
		tagsBytes = []byte("[]")
	}
	osType := NormalizeOSType(srv.OSType)
	isLocalInt := 0
	if srv.IsLocal {
		isLocalInt = 1
	}
	_, err := s.DB.Exec(
		`INSERT INTO servers(id, name, group_id, host, port, credential_id, jump_server_id, is_local, os_type, tags_json, poll_interval_sec, status, last_seen_at, os_info, kernel_info, cpu_model, cpu_cores, probe_token_hash, notes, created_at, updated_at)
		 VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)`,
		srv.ID, srv.Name, nullableString(srv.GroupID), srv.Host, srv.Port, nullableString(srv.CredentialID), nullableString(srv.JumpServerID),
		isLocalInt, osType, string(tagsBytes), srv.PollIntervalSec, srv.Status, srv.LastSeenAt, srv.OSInfo, srv.KernelInfo, srv.CPUModel, srv.CPUCores,
		srv.ProbeTokenHash, srv.Notes, srv.CreatedAt, srv.UpdatedAt,
	)
	if err == nil {
		_ = s.DeleteTombstone("server", srv.ID)
	}
	return err
}

func scanServer(scanner interface{ Scan(...any) error }) (*Server, error) {
	var srv Server
	var groupID, credID, jumpID sql.NullString
	var isLocalInt int
	var tagsJSON string
	err := scanner.Scan(
		&srv.ID, &srv.Name, &groupID, &srv.Host, &srv.Port, &credID, &jumpID, &isLocalInt,
		&srv.OSType, &tagsJSON, &srv.PollIntervalSec, &srv.Status, &srv.LastSeenAt, &srv.OSInfo, &srv.KernelInfo,
		&srv.CPUModel, &srv.CPUCores, &srv.ProbeTokenHash, &srv.Notes, &srv.CreatedAt, &srv.UpdatedAt,
	)
	if err != nil {
		return nil, err
	}
	srv.GroupID = groupID.String
	srv.CredentialID = credID.String
	srv.JumpServerID = jumpID.String
	srv.IsLocal = isLocalInt != 0
	srv.OSType = NormalizeOSType(srv.OSType)
	_ = json.Unmarshal([]byte(tagsJSON), &srv.Tags)
	if srv.Tags == nil {
		srv.Tags = []string{}
	}
	return &srv, nil
}

// GetServer fetches a server by ID.
func (s *Store) GetServer(id string) (*Server, error) {
	row := s.DB.QueryRow(
		`SELECT id, name, group_id, host, port, credential_id, jump_server_id, is_local, os_type, tags_json, poll_interval_sec, status, last_seen_at, os_info, kernel_info, cpu_model, cpu_cores, probe_token_hash, notes, created_at, updated_at
		 FROM servers WHERE id=?`, id,
	)
	srv, err := scanServer(row)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, nil
	}
	return srv, err
}

// GetServerByProbeTokenHash looks up a server by probe bearer token hash.
func (s *Store) GetServerByProbeTokenHash(hash string) (*Server, error) {
	if hash == "" {
		return nil, nil
	}
	row := s.DB.QueryRow(
		`SELECT id, name, group_id, host, port, credential_id, jump_server_id, is_local, os_type, tags_json, poll_interval_sec, status, last_seen_at, os_info, kernel_info, cpu_model, cpu_cores, probe_token_hash, notes, created_at, updated_at
		 FROM servers WHERE probe_token_hash=?`, hash,
	)
	srv, err := scanServer(row)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, nil
	}
	return srv, err
}

// ListServers returns all managed servers.
func (s *Store) ListServers() ([]Server, error) {
	rows, err := s.DB.Query(
		`SELECT id, name, group_id, host, port, credential_id, jump_server_id, is_local, os_type, tags_json, poll_interval_sec, status, last_seen_at, os_info, kernel_info, cpu_model, cpu_cores, probe_token_hash, notes, created_at, updated_at
		 FROM servers ORDER BY is_local DESC, created_at ASC`,
	)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := make([]Server, 0)
	for rows.Next() {
		srv, err := scanServer(rows)
		if err != nil {
			return nil, err
		}
		out = append(out, *srv)
	}
	return out, rows.Err()
}

// UpdateServer updates server configuration fields.
func (s *Store) UpdateServer(srv Server) error {
	tagsBytes, _ := json.Marshal(srv.Tags)
	if len(srv.Tags) == 0 {
		tagsBytes = []byte("[]")
	}
	osType := NormalizeOSType(srv.OSType)
	isLocalInt := 0
	if srv.IsLocal {
		isLocalInt = 1
	}
	_, err := s.DB.Exec(
		`UPDATE servers SET name=?, group_id=?, host=?, port=?, credential_id=?, jump_server_id=?, is_local=?, os_type=?, tags_json=?, poll_interval_sec=?, notes=?, probe_token_hash=?, updated_at=? WHERE id=?`,
		srv.Name, nullableString(srv.GroupID), srv.Host, srv.Port, nullableString(srv.CredentialID), nullableString(srv.JumpServerID),
		isLocalInt, osType, string(tagsBytes), srv.PollIntervalSec, srv.Notes, srv.ProbeTokenHash, srv.UpdatedAt, srv.ID,
	)
	return err
}

// UpdateServerStatus updates live status, last_seen_at, and optional hardware/OS metadata.
func (s *Store) UpdateServerStatus(id, status string, lastSeen int64, osInfo, kernelInfo, cpuModel string, cpuCores int) error {
	if osInfo != "" || kernelInfo != "" || cpuModel != "" || cpuCores > 0 {
		_, err := s.DB.Exec(
			`UPDATE servers SET status=?, last_seen_at=?, os_info=CASE WHEN ?<>'' THEN ? ELSE os_info END, kernel_info=CASE WHEN ?<>'' THEN ? ELSE kernel_info END, cpu_model=CASE WHEN ?<>'' THEN ? ELSE cpu_model END, cpu_cores=CASE WHEN ?>0 THEN ? ELSE cpu_cores END WHERE id=?`,
			status, lastSeen, osInfo, osInfo, kernelInfo, kernelInfo, cpuModel, cpuModel, cpuCores, cpuCores, id,
		)
		return err
	}
	_, err := s.DB.Exec(`UPDATE servers SET status=?, last_seen_at=? WHERE id=?`, status, lastSeen, id)
	return err
}

// DeleteServer removes a server and its metrics/alert states and records a sync tombstone.
func (s *Store) DeleteServer(id string) error {
	tx, err := s.DB.Begin()
	if err != nil {
		return err
	}
	defer func() { _ = tx.Rollback() }()
	var deleted bool
	for _, q := range []string{
		`DELETE FROM metrics_raw WHERE server_id=?`,
		`DELETE FROM metrics_5m WHERE server_id=?`,
		`DELETE FROM metrics_1h WHERE server_id=?`,
		`DELETE FROM alert_states WHERE server_id=?`,
		`DELETE FROM server_commands WHERE server_id=?`,
		`DELETE FROM servers WHERE id=?`,
	} {
		res, err := tx.Exec(q, id)
		if err != nil {
			return err
		}
		if q == `DELETE FROM servers WHERE id=?` {
			if rows, _ := res.RowsAffected(); rows > 0 {
				deleted = true
			}
		}
	}
	if err := tx.Commit(); err != nil {
		return err
	}
	if deleted {
		_ = s.UpsertTombstone("server", id, nextSyncTS(0))
	}
	return nil
}
