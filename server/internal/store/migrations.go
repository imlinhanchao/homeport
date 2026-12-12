package store

import (
	"context"
	"os"
	"runtime"
	"time"

	"github.com/google/uuid"
)

const schemaSQL = `
CREATE TABLE IF NOT EXISTS system_settings (
	key TEXT PRIMARY KEY,
	value TEXT NOT NULL,
	updated_at INTEGER NOT NULL
);

CREATE TABLE IF NOT EXISTS users (
	id TEXT PRIMARY KEY,
	username TEXT UNIQUE NOT NULL,
	password_hash TEXT NOT NULL,
	role TEXT NOT NULL CHECK(role IN ('admin','operator','viewer')),
	totp_secret_enc BLOB,
	totp_enabled INTEGER NOT NULL DEFAULT 0,
	created_at INTEGER NOT NULL,
	updated_at INTEGER NOT NULL
);

CREATE TABLE IF NOT EXISTS user_sessions (
	id TEXT PRIMARY KEY,
	user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
	refresh_token_hash TEXT UNIQUE NOT NULL,
	user_agent TEXT NOT NULL DEFAULT '',
	ip_addr TEXT NOT NULL DEFAULT '',
	expires_at INTEGER NOT NULL,
	last_used_at INTEGER NOT NULL,
	created_at INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_user_sessions_user ON user_sessions(user_id);

CREATE TABLE IF NOT EXISTS credentials (
	id TEXT PRIMARY KEY,
	name TEXT NOT NULL,
	auth_type TEXT NOT NULL CHECK(auth_type IN ('password','private_key')),
	username TEXT NOT NULL,
	secret_enc BLOB NOT NULL,
	description TEXT NOT NULL DEFAULT '',
	created_at INTEGER NOT NULL,
	updated_at INTEGER NOT NULL
);

CREATE TABLE IF NOT EXISTS server_groups (
	id TEXT PRIMARY KEY,
	name TEXT UNIQUE NOT NULL,
	description TEXT NOT NULL DEFAULT '',
	sort_order INTEGER NOT NULL DEFAULT 0,
	created_at INTEGER NOT NULL,
	updated_at INTEGER NOT NULL DEFAULT 0
);

CREATE TABLE IF NOT EXISTS servers (
	id TEXT PRIMARY KEY,
	name TEXT NOT NULL,
	group_id TEXT REFERENCES server_groups(id) ON DELETE SET NULL,
	host TEXT NOT NULL,
	port INTEGER NOT NULL DEFAULT 22,
	credential_id TEXT REFERENCES credentials(id) ON DELETE RESTRICT,
	jump_server_id TEXT REFERENCES servers(id) ON DELETE SET NULL,
	is_local INTEGER NOT NULL DEFAULT 0,
	os_type TEXT NOT NULL DEFAULT 'auto',
	tags_json TEXT NOT NULL DEFAULT '[]',
	poll_interval_sec INTEGER NOT NULL DEFAULT 15,
	status TEXT NOT NULL DEFAULT 'unknown',
	last_seen_at INTEGER NOT NULL DEFAULT 0,
	os_info TEXT NOT NULL DEFAULT '',
	kernel_info TEXT NOT NULL DEFAULT '',
	cpu_model TEXT NOT NULL DEFAULT '',
	cpu_cores INTEGER NOT NULL DEFAULT 0,
	probe_token_hash TEXT NOT NULL DEFAULT '',
	notes TEXT NOT NULL DEFAULT '',
	created_at INTEGER NOT NULL,
	updated_at INTEGER NOT NULL
);

CREATE TABLE IF NOT EXISTS metrics_raw (
	server_id TEXT NOT NULL,
	ts INTEGER NOT NULL,
	load1 REAL NOT NULL DEFAULT 0,
	load5 REAL NOT NULL DEFAULT 0,
	load15 REAL NOT NULL DEFAULT 0,
	cpu_pct REAL NOT NULL DEFAULT 0,
	mem_used INTEGER NOT NULL DEFAULT 0,
	mem_total INTEGER NOT NULL DEFAULT 0,
	mem_pct REAL NOT NULL DEFAULT 0,
	swap_used INTEGER NOT NULL DEFAULT 0,
	swap_total INTEGER NOT NULL DEFAULT 0,
	disk_used INTEGER NOT NULL DEFAULT 0,
	disk_total INTEGER NOT NULL DEFAULT 0,
	disk_pct REAL NOT NULL DEFAULT 0,
	disks_json TEXT NOT NULL DEFAULT '[]',
	disk_read_bps REAL NOT NULL DEFAULT 0,
	disk_write_bps REAL NOT NULL DEFAULT 0,
	net_rx_bps REAL NOT NULL DEFAULT 0,
	net_tx_bps REAL NOT NULL DEFAULT 0,
	net_rx_total INTEGER NOT NULL DEFAULT 0,
	net_tx_total INTEGER NOT NULL DEFAULT 0,
	uptime_sec INTEGER NOT NULL DEFAULT 0,
	PRIMARY KEY (server_id, ts)
);
CREATE INDEX IF NOT EXISTS idx_metrics_raw_ts ON metrics_raw(ts);

CREATE TABLE IF NOT EXISTS metrics_5m (
	server_id TEXT NOT NULL,
	ts INTEGER NOT NULL,
	load1_avg REAL NOT NULL DEFAULT 0,
	load1_max REAL NOT NULL DEFAULT 0,
	cpu_avg REAL NOT NULL DEFAULT 0,
	cpu_max REAL NOT NULL DEFAULT 0,
	mem_avg REAL NOT NULL DEFAULT 0,
	mem_max REAL NOT NULL DEFAULT 0,
	disk_max REAL NOT NULL DEFAULT 0,
	disk_read_avg REAL NOT NULL DEFAULT 0,
	disk_write_avg REAL NOT NULL DEFAULT 0,
	net_rx_avg REAL NOT NULL DEFAULT 0,
	net_tx_avg REAL NOT NULL DEFAULT 0,
	sample_count INTEGER NOT NULL DEFAULT 0,
	PRIMARY KEY (server_id, ts)
);
CREATE INDEX IF NOT EXISTS idx_metrics_5m_ts ON metrics_5m(ts);

CREATE TABLE IF NOT EXISTS metrics_1h (
	server_id TEXT NOT NULL,
	ts INTEGER NOT NULL,
	load1_avg REAL NOT NULL DEFAULT 0,
	load1_max REAL NOT NULL DEFAULT 0,
	cpu_avg REAL NOT NULL DEFAULT 0,
	cpu_max REAL NOT NULL DEFAULT 0,
	mem_avg REAL NOT NULL DEFAULT 0,
	mem_max REAL NOT NULL DEFAULT 0,
	disk_max REAL NOT NULL DEFAULT 0,
	disk_read_avg REAL NOT NULL DEFAULT 0,
	disk_write_avg REAL NOT NULL DEFAULT 0,
	net_rx_avg REAL NOT NULL DEFAULT 0,
	net_tx_avg REAL NOT NULL DEFAULT 0,
	sample_count INTEGER NOT NULL DEFAULT 0,
	PRIMARY KEY (server_id, ts)
);
CREATE INDEX IF NOT EXISTS idx_metrics_1h_ts ON metrics_1h(ts);

CREATE TABLE IF NOT EXISTS notification_channels (
	id TEXT PRIMARY KEY,
	name TEXT NOT NULL,
	type TEXT NOT NULL DEFAULT 'webhook',
	config_enc BLOB NOT NULL,
	enabled INTEGER NOT NULL DEFAULT 1,
	created_at INTEGER NOT NULL
);

CREATE TABLE IF NOT EXISTS alert_rules (
	id TEXT PRIMARY KEY,
	name TEXT NOT NULL,
	enabled INTEGER NOT NULL DEFAULT 1,
	scope_type TEXT NOT NULL CHECK(scope_type IN ('global','group','server')),
	scope_id TEXT NOT NULL DEFAULT '',
	metric TEXT NOT NULL CHECK(metric IN ('load1','load5','cpu_pct','mem_pct','disk_pct','net_rx_bps','net_tx_bps','offline')),
	operator TEXT NOT NULL CHECK(operator IN ('>','>=','<','<=','==')),
	threshold REAL NOT NULL,
	duration_sec INTEGER NOT NULL DEFAULT 60,
	cooldown_sec INTEGER NOT NULL DEFAULT 300,
	severity TEXT NOT NULL DEFAULT 'warning',
	channel_ids_json TEXT NOT NULL DEFAULT '[]',
	created_at INTEGER NOT NULL,
	updated_at INTEGER NOT NULL
);

CREATE TABLE IF NOT EXISTS alert_states (
	rule_id TEXT NOT NULL,
	server_id TEXT NOT NULL,
	first_breach_at INTEGER NOT NULL DEFAULT 0,
	is_firing INTEGER NOT NULL DEFAULT 0,
	last_notified_at INTEGER NOT NULL DEFAULT 0,
	active_event_id TEXT NOT NULL DEFAULT '',
	PRIMARY KEY (rule_id, server_id)
);

CREATE TABLE IF NOT EXISTS alert_events (
	id TEXT PRIMARY KEY,
	rule_id TEXT NOT NULL DEFAULT '',
	rule_name TEXT NOT NULL,
	server_id TEXT NOT NULL,
	server_name TEXT NOT NULL,
	severity TEXT NOT NULL,
	metric TEXT NOT NULL,
	value REAL NOT NULL DEFAULT 0,
	threshold REAL NOT NULL DEFAULT 0,
	status TEXT NOT NULL CHECK(status IN ('firing','resolved')),
	message TEXT NOT NULL,
	acked INTEGER NOT NULL DEFAULT 0,
	fired_at INTEGER NOT NULL,
	resolved_at INTEGER NOT NULL DEFAULT 0
);
CREATE INDEX IF NOT EXISTS idx_alert_events_status ON alert_events(status, fired_at DESC);

CREATE TABLE IF NOT EXISTS snippets (
	id TEXT PRIMARY KEY,
	name TEXT NOT NULL,
	category TEXT NOT NULL DEFAULT 'general',
	content TEXT NOT NULL,
	description TEXT NOT NULL DEFAULT '',
	created_at INTEGER NOT NULL,
	updated_at INTEGER NOT NULL
);

CREATE TABLE IF NOT EXISTS server_commands (
	id TEXT PRIMARY KEY,
	server_id TEXT NOT NULL,
	name TEXT NOT NULL,
	content TEXT NOT NULL,
	description TEXT NOT NULL DEFAULT '',
	use_sudo INTEGER NOT NULL DEFAULT 0,
	created_at INTEGER NOT NULL,
	updated_at INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_server_commands_server ON server_commands(server_id, created_at ASC);

CREATE TABLE IF NOT EXISTS llm_providers (
	id TEXT PRIMARY KEY,
	name TEXT NOT NULL,
	provider_type TEXT NOT NULL CHECK(provider_type IN ('openai_compatible','anthropic','gemini','opencode','cursor')),
	base_url TEXT NOT NULL,
	api_key_enc BLOB NOT NULL,
	default_model TEXT NOT NULL,
	models_json TEXT NOT NULL DEFAULT '[]',
	is_default INTEGER NOT NULL DEFAULT 0,
	created_at INTEGER NOT NULL,
	updated_at INTEGER NOT NULL
);

CREATE TABLE IF NOT EXISTS agent_conversations (
	id TEXT PRIMARY KEY,
	user_id TEXT NOT NULL,
	title TEXT NOT NULL,
	server_id TEXT NOT NULL DEFAULT '',
	provider_id TEXT NOT NULL DEFAULT '',
	model TEXT NOT NULL DEFAULT '',
	safety_mode TEXT NOT NULL DEFAULT 'smart' CHECK(safety_mode IN ('smart','strict','auto')),
	created_at INTEGER NOT NULL,
	updated_at INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_agent_conv_user ON agent_conversations(user_id, updated_at DESC);

CREATE TABLE IF NOT EXISTS agent_messages (
	id TEXT PRIMARY KEY,
	conversation_id TEXT NOT NULL REFERENCES agent_conversations(id) ON DELETE CASCADE,
	role TEXT NOT NULL,
	content TEXT NOT NULL,
	tool_calls_json TEXT NOT NULL DEFAULT '',
	tool_call_id TEXT NOT NULL DEFAULT '',
	created_at INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_agent_msg_conv ON agent_messages(conversation_id, created_at ASC);

CREATE TABLE IF NOT EXISTS agent_approvals (
	id TEXT PRIMARY KEY,
	conversation_id TEXT NOT NULL REFERENCES agent_conversations(id) ON DELETE CASCADE,
	call_id TEXT NOT NULL,
	tool_name TEXT NOT NULL,
	server_id TEXT NOT NULL,
	command TEXT NOT NULL,
	risk_reason TEXT NOT NULL DEFAULT '',
	status TEXT NOT NULL DEFAULT 'pending' CHECK(status IN ('pending','approved','rejected')),
	created_at INTEGER NOT NULL,
	resolved_at INTEGER NOT NULL DEFAULT 0
);

CREATE TABLE IF NOT EXISTS mcp_tokens (
	id TEXT PRIMARY KEY,
	name TEXT NOT NULL,
	token_prefix TEXT NOT NULL,
	token_hash TEXT UNIQUE NOT NULL,
	permission_level TEXT NOT NULL CHECK(permission_level IN ('metrics_readonly','diag_readonly','ops_readwrite')),
	allow_all_servers INTEGER NOT NULL DEFAULT 1,
	allowed_group_ids_json TEXT NOT NULL DEFAULT '[]',
	allowed_server_ids_json TEXT NOT NULL DEFAULT '[]',
	expires_at INTEGER NOT NULL DEFAULT 0,
	last_used_at INTEGER NOT NULL DEFAULT 0,
	created_at INTEGER NOT NULL
);

CREATE TABLE IF NOT EXISTS audit_logs (
	id TEXT PRIMARY KEY,
	ts INTEGER NOT NULL,
	source TEXT NOT NULL,
	actor_name TEXT NOT NULL,
	server_id TEXT NOT NULL DEFAULT '',
	server_name TEXT NOT NULL DEFAULT '',
	action TEXT NOT NULL,
	command TEXT NOT NULL DEFAULT '',
	status TEXT NOT NULL,
	detail TEXT NOT NULL DEFAULT '',
	duration_ms INTEGER NOT NULL DEFAULT 0
);
CREATE INDEX IF NOT EXISTS idx_audit_logs_ts ON audit_logs(ts DESC);
CREATE INDEX IF NOT EXISTS idx_audit_logs_server ON audit_logs(server_id, ts DESC);

CREATE TABLE IF NOT EXISTS sync_tombstones (
	entity_type TEXT NOT NULL,
	entity_id TEXT NOT NULL,
	deleted_at INTEGER NOT NULL,
	PRIMARY KEY (entity_type, entity_id)
);
`

// Migrate runs idempotent schema creation and default seed data.
func (s *Store) Migrate() error {
	if _, err := s.DB.Exec(schemaSQL); err != nil {
		return err
	}
	if err := s.migrateServersOSType(); err != nil {
		return err
	}
	if err := s.migrateServersLocalSupport(); err != nil {
		return err
	}
	if err := s.migrateLLMProvidersConstraint(); err != nil {
		return err
	}
	if err := s.migrateSyncSupport(); err != nil {
		return err
	}
	return s.seedDefaultSnippets()
}

func (s *Store) migrateServersOSType() error {
	var ddl string
	err := s.DB.QueryRow(`SELECT sql FROM sqlite_master WHERE type='table' AND name='servers'`).Scan(&ddl)
	if err != nil {
		return nil
	}
	if containsSubstring(ddl, "os_type") {
		return nil
	}
	_, err = s.DB.Exec(`ALTER TABLE servers ADD COLUMN os_type TEXT NOT NULL DEFAULT 'auto'`)
	return err
}

func (s *Store) migrateServersLocalSupport() error {
	var ddl string
	err := s.DB.QueryRow(`SELECT sql FROM sqlite_master WHERE type='table' AND name='servers'`).Scan(&ddl)
	if err != nil {
		return nil
	}
	hasIsLocal := containsSubstring(ddl, "is_local")
	hasNotNullCred := containsSubstring(ddl, "credential_id TEXT NOT NULL")
	if hasIsLocal && !hasNotNullCred {
		return nil
	}

	ctx := context.Background()
	conn, err := s.DB.Conn(ctx)
	if err != nil {
		return err
	}
	defer conn.Close()

	if _, err := conn.ExecContext(ctx, `PRAGMA foreign_keys = OFF`); err != nil {
		return err
	}
	defer func() {
		_, _ = conn.ExecContext(ctx, `PRAGMA foreign_keys = ON`)
	}()

	tx, err := conn.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer func() { _ = tx.Rollback() }()

	isLocalExpr := "0"
	if hasIsLocal {
		isLocalExpr = "COALESCE(is_local, 0)"
	}

	stmts := []string{
		`CREATE TABLE servers_new (
			id TEXT PRIMARY KEY,
			name TEXT NOT NULL,
			group_id TEXT REFERENCES server_groups(id) ON DELETE SET NULL,
			host TEXT NOT NULL,
			port INTEGER NOT NULL DEFAULT 22,
			credential_id TEXT REFERENCES credentials(id) ON DELETE RESTRICT,
			jump_server_id TEXT REFERENCES servers(id) ON DELETE SET NULL,
			is_local INTEGER NOT NULL DEFAULT 0,
			os_type TEXT NOT NULL DEFAULT 'auto',
			tags_json TEXT NOT NULL DEFAULT '[]',
			poll_interval_sec INTEGER NOT NULL DEFAULT 15,
			status TEXT NOT NULL DEFAULT 'unknown',
			last_seen_at INTEGER NOT NULL DEFAULT 0,
			os_info TEXT NOT NULL DEFAULT '',
			kernel_info TEXT NOT NULL DEFAULT '',
			cpu_model TEXT NOT NULL DEFAULT '',
			cpu_cores INTEGER NOT NULL DEFAULT 0,
			probe_token_hash TEXT NOT NULL DEFAULT '',
			notes TEXT NOT NULL DEFAULT '',
			created_at INTEGER NOT NULL,
			updated_at INTEGER NOT NULL
		)`,
		`INSERT INTO servers_new (id, name, group_id, host, port, credential_id, jump_server_id, is_local, os_type, tags_json, poll_interval_sec, status, last_seen_at, os_info, kernel_info, cpu_model, cpu_cores, probe_token_hash, notes, created_at, updated_at)
		 SELECT id, name, group_id, host, port, NULLIF(credential_id, ''), jump_server_id, ` + isLocalExpr + `, COALESCE(NULLIF(os_type, ''), 'auto'), tags_json, poll_interval_sec, status, last_seen_at, os_info, kernel_info, cpu_model, cpu_cores, probe_token_hash, notes, created_at, updated_at FROM servers`,
		`DROP TABLE servers`,
		`ALTER TABLE servers_new RENAME TO servers`,
	}
	for _, q := range stmts {
		if _, err := tx.ExecContext(ctx, q); err != nil {
			return err
		}
	}
	return tx.Commit()
}

// EnsureDefaultLocalServer seeds the local backend host server once on startup if no local server exists yet.
func (s *Store) EnsureDefaultLocalServer() error {
	seeded, err := s.GetSetting("local_server_seeded")
	if err == nil && seeded == "1" {
		return nil
	}
	srvs, err := s.ListServers()
	if err != nil {
		return err
	}
	for _, srv := range srvs {
		if srv.IsLocal {
			return s.SetSetting("local_server_seeded", "1")
		}
	}
	hostname, err := os.Hostname()
	if err != nil || hostname == "" {
		hostname = "local"
	}
	now := time.Now().Unix()
	localSrv := Server{
		ID:              uuid.NewString(),
		Name:            "本机 (" + hostname + ")",
		Host:            "127.0.0.1",
		Port:            0,
		IsLocal:         true,
		OSType:          runtime.GOOS,
		Tags:            []string{"local"},
		PollIntervalSec: 15,
		Status:          "unknown",
		Notes:           "Homeport 后端所在宿主机（本机直管，免 SSH 凭证）",
		CreatedAt:       now,
		UpdatedAt:       now,
	}
	if err := s.CreateServer(localSrv); err != nil {
		return err
	}
	return s.SetSetting("local_server_seeded", "1")
}

func (s *Store) migrateLLMProvidersConstraint() error {
	var ddl string
	err := s.DB.QueryRow(`SELECT sql FROM sqlite_master WHERE type='table' AND name='llm_providers'`).Scan(&ddl)
	if err != nil {
		return nil
	}
	if containsSubstring(ddl, "'opencode'") && containsSubstring(ddl, "'cursor'") {
		return nil
	}
	tx, err := s.DB.Begin()
	if err != nil {
		return err
	}
	defer func() { _ = tx.Rollback() }()
	stmts := []string{
		`CREATE TABLE llm_providers_new (
			id TEXT PRIMARY KEY,
			name TEXT NOT NULL,
			provider_type TEXT NOT NULL CHECK(provider_type IN ('openai_compatible','anthropic','gemini','opencode','cursor')),
			base_url TEXT NOT NULL,
			api_key_enc BLOB NOT NULL,
			default_model TEXT NOT NULL,
			models_json TEXT NOT NULL DEFAULT '[]',
			is_default INTEGER NOT NULL DEFAULT 0,
			created_at INTEGER NOT NULL,
			updated_at INTEGER NOT NULL
		)`,
		`INSERT INTO llm_providers_new SELECT id, name, provider_type, base_url, api_key_enc, default_model, models_json, is_default, created_at, updated_at FROM llm_providers`,
		`DROP TABLE llm_providers`,
		`ALTER TABLE llm_providers_new RENAME TO llm_providers`,
	}
	for _, q := range stmts {
		if _, err := tx.Exec(q); err != nil {
			return err
		}
	}
	return tx.Commit()
}

func containsSubstring(s, sub string) bool {
	if len(sub) == 0 {
		return true
	}
	for i := 0; i+len(sub) <= len(s); i++ {
		if s[i:i+len(sub)] == sub {
			return true
		}
	}
	return false
}

func (s *Store) seedDefaultSnippets() error {
	now := time.Now().Unix()
	defaults := []Snippet{
		{
			ID:          "snip-top-mem",
			Name:        "Top Memory Processes",
			Category:    "diagnostics",
			Content:     "ps aux --sort=-%mem | head -n 15",
			Description: "List top 15 processes sorted by memory usage",
			CreatedAt:   now,
			UpdatedAt:   now,
		},
		{
			ID:          "snip-top-cpu",
			Name:        "Top CPU Processes",
			Category:    "diagnostics",
			Content:     "ps aux --sort=-%cpu | head -n 15",
			Description: "List top 15 processes sorted by CPU usage",
			CreatedAt:   now,
			UpdatedAt:   now,
		},
		{
			ID:          "snip-disk-inodes",
			Name:        "Disk & Inode Usage",
			Category:    "storage",
			Content:     "df -hT && echo '---' && df -i",
			Description: "Inspect filesystem space and inode exhaustion",
			CreatedAt:   now,
			UpdatedAt:   now,
		},
		{
			ID:          "snip-ports",
			Name:        "Listening Ports",
			Category:    "network",
			Content:     "ss -tulnp",
			Description: "Show listening TCP/UDP sockets and owning processes",
			CreatedAt:   now,
			UpdatedAt:   now,
		},
		{
			ID:          "snip-failed-units",
			Name:        "Failed Systemd Units",
			Category:    "system",
			Content:     "systemctl --failed --no-pager",
			Description: "Inspect failed systemd services",
			CreatedAt:   now,
			UpdatedAt:   now,
		},
		{
			ID:          "snip-mac-top",
			Name:        "[macOS] Top Memory Processes",
			Category:    "macos",
			Content:     "ps aux -m | head -n 15",
			Description: "List top processes by memory usage on macOS",
			CreatedAt:   now,
			UpdatedAt:   now,
		},
		{
			ID:          "snip-mac-ports",
			Name:        "[macOS] Listening TCP Ports",
			Category:    "macos",
			Content:     "lsof -iTCP -sTCP:LISTEN -n -P",
			Description: "Show listening TCP sockets on macOS",
			CreatedAt:   now,
			UpdatedAt:   now,
		},
		{
			ID:          "snip-mac-disk",
			Name:        "[macOS] Disk & APFS Usage",
			Category:    "macos",
			Content:     "df -h && diskutil apfs list",
			Description: "Inspect mounted volumes and APFS containers on macOS",
			CreatedAt:   now,
			UpdatedAt:   now,
		},
		{
			ID:          "snip-win-top",
			Name:        "[Windows] Top Memory Processes",
			Category:    "windows",
			Content:     `powershell -NoProfile -Command "Get-Process | Sort-Object WS -Descending | Select-Object -First 15 Name,Id,CPU,@{N='MemMB';E={[math]::Round($_.WS/1MB,1)}} | Format-Table -AutoSize"`,
			Description: "List top 15 processes by WorkingSet memory on Windows",
			CreatedAt:   now,
			UpdatedAt:   now,
		},
		{
			ID:          "snip-win-ports",
			Name:        "[Windows] Listening TCP Ports",
			Category:    "windows",
			Content:     `powershell -NoProfile -Command "Get-NetTCPConnection -State Listen | Select-Object LocalAddress,LocalPort,OwningProcess | Sort-Object LocalPort | Format-Table -AutoSize"`,
			Description: "Show listening TCP sockets on Windows",
			CreatedAt:   now,
			UpdatedAt:   now,
		},
		{
			ID:          "snip-win-services",
			Name:        "[Windows] Stopped Auto Services",
			Category:    "windows",
			Content:     `powershell -NoProfile -Command "Get-CimInstance Win32_Service -Filter \"StartMode='Auto' AND State!='Running'\" | Select-Object Name,DisplayName,State | Format-Table -AutoSize"`,
			Description: "Inspect automatic Windows services that are not running",
			CreatedAt:   now,
			UpdatedAt:   now,
		},
	}
	for _, sn := range defaults {
		if _, err := s.DB.Exec(
			`INSERT OR IGNORE INTO snippets(id, name, category, content, description, created_at, updated_at) VALUES(?,?,?,?,?,?,?)`,
			sn.ID, sn.Name, sn.Category, sn.Content, sn.Description, sn.CreatedAt, sn.UpdatedAt,
		); err != nil {
			return err
		}
	}
	return nil
}

func (s *Store) migrateSyncSupport() error {
	var ddl string
	err := s.DB.QueryRow(`SELECT sql FROM sqlite_master WHERE type='table' AND name='server_groups'`).Scan(&ddl)
	if err == nil && !containsSubstring(ddl, "updated_at") {
		if _, err := s.DB.Exec(`ALTER TABLE server_groups ADD COLUMN updated_at INTEGER NOT NULL DEFAULT 0`); err != nil {
			return err
		}
	}
	_, err = s.DB.Exec(`UPDATE server_groups SET updated_at = created_at WHERE updated_at = 0`)
	return err
}
