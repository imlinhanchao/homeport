package store

import (
	"database/sql"
	"encoding/json"
	"errors"
)

// CreateSnippet inserts a command snippet.
func (s *Store) CreateSnippet(sn Snippet) error {
	_, err := s.DB.Exec(
		`INSERT INTO snippets(id, name, category, content, description, created_at, updated_at) VALUES(?,?,?,?,?,?,?)`,
		sn.ID, sn.Name, sn.Category, sn.Content, sn.Description, sn.CreatedAt, sn.UpdatedAt,
	)
	return err
}

// ListSnippets returns all saved snippets.
func (s *Store) ListSnippets() ([]Snippet, error) {
	rows, err := s.DB.Query(`SELECT id, name, category, content, description, created_at, updated_at FROM snippets ORDER BY category ASC, name ASC`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := make([]Snippet, 0)
	for rows.Next() {
		var sn Snippet
		if err := rows.Scan(&sn.ID, &sn.Name, &sn.Category, &sn.Content, &sn.Description, &sn.CreatedAt, &sn.UpdatedAt); err != nil {
			return nil, err
		}
		out = append(out, sn)
	}
	return out, rows.Err()
}

// GetSnippet returns a snippet by ID.
func (s *Store) GetSnippet(id string) (*Snippet, error) {
	var sn Snippet
	err := s.DB.QueryRow(`SELECT id, name, category, content, description, created_at, updated_at FROM snippets WHERE id=?`, id).
		Scan(&sn.ID, &sn.Name, &sn.Category, &sn.Content, &sn.Description, &sn.CreatedAt, &sn.UpdatedAt)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	return &sn, nil
}

// UpdateSnippet updates an existing snippet.
func (s *Store) UpdateSnippet(sn Snippet) error {
	_, err := s.DB.Exec(`UPDATE snippets SET name=?, category=?, content=?, description=?, updated_at=? WHERE id=?`,
		sn.Name, sn.Category, sn.Content, sn.Description, sn.UpdatedAt, sn.ID)
	return err
}

// DeleteSnippet deletes a snippet.
func (s *Store) DeleteSnippet(id string) error {
	_, err := s.DB.Exec(`DELETE FROM snippets WHERE id=?`, id)
	return err
}

// CreateLLMProvider inserts an LLM provider.
func (s *Store) CreateLLMProvider(p LLMProvider) error {
	if p.IsDefault {
		_, _ = s.DB.Exec(`UPDATE llm_providers SET is_default=0`)
	}
	if p.APIKeyEnc == nil {
		p.APIKeyEnc = []byte{}
	}
	modelsBytes, _ := json.Marshal(p.Models)
	if len(p.Models) == 0 {
		modelsBytes = []byte("[]")
	}
	_, err := s.DB.Exec(
		`INSERT INTO llm_providers(id, name, provider_type, base_url, api_key_enc, default_model, models_json, is_default, created_at, updated_at)
		 VALUES(?,?,?,?,?,?,?,?,?,?)`,
		p.ID, p.Name, p.ProviderType, p.BaseURL, p.APIKeyEnc, p.DefaultModel, string(modelsBytes), boolToInt(p.IsDefault), p.CreatedAt, p.UpdatedAt,
	)
	return err
}

// ListLLMProviders returns all LLM providers.
func (s *Store) ListLLMProviders() ([]LLMProvider, error) {
	rows, err := s.DB.Query(`SELECT id, name, provider_type, base_url, api_key_enc, default_model, models_json, is_default, created_at, updated_at FROM llm_providers ORDER BY is_default DESC, created_at ASC`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := make([]LLMProvider, 0)
	for rows.Next() {
		var p LLMProvider
		var modelsJSON string
		var isDef int
		if err := rows.Scan(&p.ID, &p.Name, &p.ProviderType, &p.BaseURL, &p.APIKeyEnc, &p.DefaultModel, &modelsJSON, &isDef, &p.CreatedAt, &p.UpdatedAt); err != nil {
			return nil, err
		}
		p.IsDefault = isDef == 1
		p.HasAPIKey = len(p.APIKeyEnc) > 0
		_ = json.Unmarshal([]byte(modelsJSON), &p.Models)
		if p.Models == nil {
			p.Models = []string{}
		}
		out = append(out, p)
	}
	return out, rows.Err()
}

// GetLLMProvider fetches one LLM provider.
func (s *Store) GetLLMProvider(id string) (*LLMProvider, error) {
	var p LLMProvider
	var modelsJSON string
	var isDef int
	err := s.DB.QueryRow(
		`SELECT id, name, provider_type, base_url, api_key_enc, default_model, models_json, is_default, created_at, updated_at
		 FROM llm_providers WHERE id=?`, id,
	).Scan(&p.ID, &p.Name, &p.ProviderType, &p.BaseURL, &p.APIKeyEnc, &p.DefaultModel, &modelsJSON, &isDef, &p.CreatedAt, &p.UpdatedAt)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	p.IsDefault = isDef == 1
	p.HasAPIKey = len(p.APIKeyEnc) > 0
	_ = json.Unmarshal([]byte(modelsJSON), &p.Models)
	if p.Models == nil {
		p.Models = []string{}
	}
	return &p, nil
}

// GetDefaultLLMProvider returns the default provider or the first configured provider.
func (s *Store) GetDefaultLLMProvider() (*LLMProvider, error) {
	list, err := s.ListLLMProviders()
	if err != nil || len(list) == 0 {
		return nil, err
	}
	return &list[0], nil
}

// UpdateLLMProvider updates an LLM provider.
func (s *Store) UpdateLLMProvider(p LLMProvider) error {
	if p.IsDefault {
		_, _ = s.DB.Exec(`UPDATE llm_providers SET is_default=0 WHERE id<>?`, p.ID)
	}
	if p.APIKeyEnc == nil {
		p.APIKeyEnc = []byte{}
	}
	modelsBytes, _ := json.Marshal(p.Models)
	if len(p.Models) == 0 {
		modelsBytes = []byte("[]")
	}
	_, err := s.DB.Exec(
		`UPDATE llm_providers SET name=?, provider_type=?, base_url=?, api_key_enc=?, default_model=?, models_json=?, is_default=?, updated_at=? WHERE id=?`,
		p.Name, p.ProviderType, p.BaseURL, p.APIKeyEnc, p.DefaultModel, string(modelsBytes), boolToInt(p.IsDefault), p.UpdatedAt, p.ID,
	)
	return err
}

// DeleteLLMProvider removes an LLM provider.
func (s *Store) DeleteLLMProvider(id string) error {
	_, err := s.DB.Exec(`DELETE FROM llm_providers WHERE id=?`, id)
	return err
}

// CreateConversation creates an agent conversation.
func (s *Store) CreateConversation(c AgentConversation) error {
	_, err := s.DB.Exec(
		`INSERT INTO agent_conversations(id, user_id, title, server_id, provider_id, model, safety_mode, created_at, updated_at)
		 VALUES(?,?,?,?,?,?,?,?,?)`,
		c.ID, c.UserID, c.Title, c.ServerID, c.ProviderID, c.Model, c.SafetyMode, c.CreatedAt, c.UpdatedAt,
	)
	return err
}

// ListConversations lists conversations for a user.
func (s *Store) ListConversations(userID string) ([]AgentConversation, error) {
	rows, err := s.DB.Query(
		`SELECT id, user_id, title, server_id, provider_id, model, safety_mode, created_at, updated_at
		 FROM agent_conversations WHERE user_id=? ORDER BY updated_at DESC LIMIT 100`, userID,
	)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := make([]AgentConversation, 0)
	for rows.Next() {
		var c AgentConversation
		if err := rows.Scan(&c.ID, &c.UserID, &c.Title, &c.ServerID, &c.ProviderID, &c.Model, &c.SafetyMode, &c.CreatedAt, &c.UpdatedAt); err != nil {
			return nil, err
		}
		out = append(out, c)
	}
	return out, rows.Err()
}

// GetConversation gets a conversation by ID.
func (s *Store) GetConversation(id string) (*AgentConversation, error) {
	var c AgentConversation
	err := s.DB.QueryRow(
		`SELECT id, user_id, title, server_id, provider_id, model, safety_mode, created_at, updated_at
		 FROM agent_conversations WHERE id=?`, id,
	).Scan(&c.ID, &c.UserID, &c.Title, &c.ServerID, &c.ProviderID, &c.Model, &c.SafetyMode, &c.CreatedAt, &c.UpdatedAt)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	return &c, nil
}

// UpdateConversation updates conversation metadata.
func (s *Store) UpdateConversation(c AgentConversation) error {
	_, err := s.DB.Exec(
		`UPDATE agent_conversations SET title=?, server_id=?, provider_id=?, model=?, safety_mode=?, updated_at=? WHERE id=?`,
		c.Title, c.ServerID, c.ProviderID, c.Model, c.SafetyMode, c.UpdatedAt, c.ID,
	)
	return err
}

// DeleteConversation deletes a conversation and its messages.
func (s *Store) DeleteConversation(id string) error {
	_, err := s.DB.Exec(`DELETE FROM agent_conversations WHERE id=?`, id)
	return err
}

// AppendAgentMessage adds a message to a conversation.
func (s *Store) AppendAgentMessage(m AgentMessage) error {
	_, err := s.DB.Exec(
		`INSERT INTO agent_messages(id, conversation_id, role, content, tool_calls_json, tool_call_id, created_at)
		 VALUES(?,?,?,?,?,?,?)`,
		m.ID, m.ConversationID, m.Role, m.Content, m.ToolCallsJSON, m.ToolCallID, m.CreatedAt,
	)
	return err
}

// ListAgentMessages lists messages of a conversation chronologically.
func (s *Store) ListAgentMessages(convID string) ([]AgentMessage, error) {
	rows, err := s.DB.Query(
		`SELECT id, conversation_id, role, content, tool_calls_json, tool_call_id, created_at
		 FROM agent_messages WHERE conversation_id=? ORDER BY created_at ASC`, convID,
	)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := make([]AgentMessage, 0)
	for rows.Next() {
		var m AgentMessage
		if err := rows.Scan(&m.ID, &m.ConversationID, &m.Role, &m.Content, &m.ToolCallsJSON, &m.ToolCallID, &m.CreatedAt); err != nil {
			return nil, err
		}
		out = append(out, m)
	}
	return out, rows.Err()
}

// CreateAgentApproval saves a pending approval request.
func (s *Store) CreateAgentApproval(a AgentApproval) error {
	_, err := s.DB.Exec(
		`INSERT INTO agent_approvals(id, conversation_id, call_id, tool_name, server_id, command, risk_reason, status, created_at, resolved_at)
		 VALUES(?,?,?,?,?,?,?,?,?,?)`,
		a.ID, a.ConversationID, a.CallID, a.ToolName, a.ServerID, a.Command, a.RiskReason, a.Status, a.CreatedAt, a.ResolvedAt,
	)
	return err
}

// GetAgentApproval fetches an approval record.
func (s *Store) GetAgentApproval(id string) (*AgentApproval, error) {
	var a AgentApproval
	err := s.DB.QueryRow(
		`SELECT id, conversation_id, call_id, tool_name, server_id, command, risk_reason, status, created_at, resolved_at
		 FROM agent_approvals WHERE id=?`, id,
	).Scan(&a.ID, &a.ConversationID, &a.CallID, &a.ToolName, &a.ServerID, &a.Command, &a.RiskReason, &a.Status, &a.CreatedAt, &a.ResolvedAt)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	return &a, nil
}

// ResolveAgentApproval updates status and final command for an approval.
func (s *Store) ResolveAgentApproval(id, status, command string, resolvedAt int64) error {
	_, err := s.DB.Exec(
		`UPDATE agent_approvals SET status=?, command=?, resolved_at=? WHERE id=?`,
		status, command, resolvedAt, id,
	)
	return err
}

// ListPendingApprovals returns pending approvals for a conversation.
func (s *Store) ListPendingApprovals(convID string) ([]AgentApproval, error) {
	rows, err := s.DB.Query(
		`SELECT id, conversation_id, call_id, tool_name, server_id, command, risk_reason, status, created_at, resolved_at
		 FROM agent_approvals WHERE conversation_id=? AND status='pending' ORDER BY created_at ASC`, convID,
	)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := make([]AgentApproval, 0)
	for rows.Next() {
		var a AgentApproval
		if err := rows.Scan(&a.ID, &a.ConversationID, &a.CallID, &a.ToolName, &a.ServerID, &a.Command, &a.RiskReason, &a.Status, &a.CreatedAt, &a.ResolvedAt); err != nil {
			return nil, err
		}
		out = append(out, a)
	}
	return out, rows.Err()
}

// CreateMCPToken inserts an MCP token.
func (s *Store) CreateMCPToken(t MCPToken) error {
	grpBytes, _ := json.Marshal(t.AllowedGroupIDs)
	srvBytes, _ := json.Marshal(t.AllowedServerIDs)
	if len(t.AllowedGroupIDs) == 0 {
		grpBytes = []byte("[]")
	}
	if len(t.AllowedServerIDs) == 0 {
		srvBytes = []byte("[]")
	}
	_, err := s.DB.Exec(
		`INSERT INTO mcp_tokens(id, name, token_prefix, token_hash, permission_level, allow_all_servers, allowed_group_ids_json, allowed_server_ids_json, expires_at, last_used_at, created_at)
		 VALUES(?,?,?,?,?,?,?,?,?,?,?)`,
		t.ID, t.Name, t.TokenPrefix, t.TokenHash, t.PermissionLevel, boolToInt(t.AllowAllServers), string(grpBytes), string(srvBytes), t.ExpiresAt, t.LastUsedAt, t.CreatedAt,
	)
	return err
}

// ListMCPTokens returns all MCP tokens without hashes.
func (s *Store) ListMCPTokens() ([]MCPToken, error) {
	rows, err := s.DB.Query(
		`SELECT id, name, token_prefix, token_hash, permission_level, allow_all_servers, allowed_group_ids_json, allowed_server_ids_json, expires_at, last_used_at, created_at
		 FROM mcp_tokens ORDER BY created_at DESC`,
	)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := make([]MCPToken, 0)
	for rows.Next() {
		var t MCPToken
		var allowAll int
		var grpJSON, srvJSON string
		if err := rows.Scan(&t.ID, &t.Name, &t.TokenPrefix, &t.TokenHash, &t.PermissionLevel, &allowAll, &grpJSON, &srvJSON, &t.ExpiresAt, &t.LastUsedAt, &t.CreatedAt); err != nil {
			return nil, err
		}
		t.AllowAllServers = allowAll == 1
		_ = json.Unmarshal([]byte(grpJSON), &t.AllowedGroupIDs)
		_ = json.Unmarshal([]byte(srvJSON), &t.AllowedServerIDs)
		if t.AllowedGroupIDs == nil {
			t.AllowedGroupIDs = []string{}
		}
		if t.AllowedServerIDs == nil {
			t.AllowedServerIDs = []string{}
		}
		out = append(out, t)
	}
	return out, rows.Err()
}

// GetMCPTokenByHash finds an MCP token by SHA-256 hash.
func (s *Store) GetMCPTokenByHash(hash string) (*MCPToken, error) {
	var t MCPToken
	var allowAll int
	var grpJSON, srvJSON string
	err := s.DB.QueryRow(
		`SELECT id, name, token_prefix, token_hash, permission_level, allow_all_servers, allowed_group_ids_json, allowed_server_ids_json, expires_at, last_used_at, created_at
		 FROM mcp_tokens WHERE token_hash=?`, hash,
	).Scan(&t.ID, &t.Name, &t.TokenPrefix, &t.TokenHash, &t.PermissionLevel, &allowAll, &grpJSON, &srvJSON, &t.ExpiresAt, &t.LastUsedAt, &t.CreatedAt)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	t.AllowAllServers = allowAll == 1
	_ = json.Unmarshal([]byte(grpJSON), &t.AllowedGroupIDs)
	_ = json.Unmarshal([]byte(srvJSON), &t.AllowedServerIDs)
	return &t, nil
}

// TouchMCPToken updates last_used_at.
func (s *Store) TouchMCPToken(id string, now int64) error {
	_, err := s.DB.Exec(`UPDATE mcp_tokens SET last_used_at=? WHERE id=?`, now, id)
	return err
}

// DeleteMCPToken revokes an MCP token.
func (s *Store) DeleteMCPToken(id string) error {
	_, err := s.DB.Exec(`DELETE FROM mcp_tokens WHERE id=?`, id)
	return err
}

// InsertAuditLog records an audit event.
func (s *Store) InsertAuditLog(a AuditLog) error {
	_, err := s.DB.Exec(
		`INSERT INTO audit_logs(id, ts, source, actor_name, server_id, server_name, action, command, status, detail, duration_ms)
		 VALUES(?,?,?,?,?,?,?,?,?,?,?)`,
		a.ID, a.TS, a.Source, a.ActorName, a.ServerID, a.ServerName, a.Action, a.Command, a.Status, a.Detail, a.DurationMs,
	)
	return err
}

// ListAuditLogs queries audit logs with optional filters.
func (s *Store) ListAuditLogs(source, serverID string, limit, offset int) ([]AuditLog, error) {
	if limit <= 0 || limit > 500 {
		limit = 100
	}
	if offset < 0 {
		offset = 0
	}
	query := `SELECT id, ts, source, actor_name, server_id, server_name, action, command, status, detail, duration_ms FROM audit_logs WHERE 1=1`
	var args []any
	if source != "" {
		query += ` AND source=?`
		args = append(args, source)
	}
	if serverID != "" {
		query += ` AND server_id=?`
		args = append(args, serverID)
	}
	query += ` ORDER BY ts DESC LIMIT ? OFFSET ?`
	args = append(args, limit, offset)
	rows, err := s.DB.Query(query, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := make([]AuditLog, 0)
	for rows.Next() {
		var a AuditLog
		if err := rows.Scan(&a.ID, &a.TS, &a.Source, &a.ActorName, &a.ServerID, &a.ServerName, &a.Action, &a.Command, &a.Status, &a.Detail, &a.DurationMs); err != nil {
			return nil, err
		}
		out = append(out, a)
	}
	return out, rows.Err()
}
