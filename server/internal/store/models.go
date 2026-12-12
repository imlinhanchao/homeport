package store

import (
	"runtime"
	"strings"
)

// User represents an account in Homeport.
type User struct {
	ID            string `json:"id"`
	Username      string `json:"username"`
	PasswordHash  string `json:"-"`
	Role          string `json:"role"`
	TOTPSecretEnc []byte `json:"-"`
	TOTPEnabled   bool   `json:"totp_enabled"`
	CreatedAt     int64  `json:"created_at"`
	UpdatedAt     int64  `json:"updated_at"`
}

// UserSession tracks active refresh tokens per device.
type UserSession struct {
	ID               string `json:"id"`
	UserID           string `json:"user_id"`
	RefreshTokenHash string `json:"-"`
	UserAgent        string `json:"user_agent"`
	IPAddr           string `json:"ip_addr"`
	ExpiresAt        int64  `json:"expires_at"`
	LastUsedAt       int64  `json:"last_used_at"`
	CreatedAt        int64  `json:"created_at"`
}

// CredentialSecret is the decrypted JSON payload inside credentials.secret_enc.
type CredentialSecret struct {
	Password     string `json:"password,omitempty"`
	PrivateKey   string `json:"private_key,omitempty"`
	Passphrase   string `json:"passphrase,omitempty"`
	SudoPassword string `json:"sudo_password,omitempty"`
}

// Credential stores safe metadata for API responses; secrets stay encrypted at rest.
type Credential struct {
	ID              string `json:"id"`
	Name            string `json:"name"`
	AuthType        string `json:"auth_type"`
	Username        string `json:"username"`
	SecretEnc       []byte `json:"-"`
	Description     string `json:"description"`
	HasPassword     bool   `json:"has_password"`
	HasPrivateKey   bool   `json:"has_private_key"`
	HasPassphrase   bool   `json:"has_passphrase"`
	HasSudoPassword bool   `json:"has_sudo_password"`
	CreatedAt       int64  `json:"created_at"`
	UpdatedAt       int64  `json:"updated_at"`
}

// ServerGroup groups managed servers.
type ServerGroup struct {
	ID          string `json:"id"`
	Name        string `json:"name"`
	Description string `json:"description"`
	SortOrder   int    `json:"sort_order"`
	CreatedAt   int64  `json:"created_at"`
	UpdatedAt   int64  `json:"updated_at"`
}

// SyncTombstone records a deleted entity timestamp for LWW two-way sync.
type SyncTombstone struct {
	EntityType string `json:"entity_type"`
	EntityID   string `json:"entity_id"`
	DeletedAt  int64  `json:"deleted_at"`
}

// Server represents a managed host (Linux, macOS, or Windows OpenSSH).
type Server struct {
	ID              string   `json:"id"`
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
	Status          string   `json:"status"`
	LastSeenAt      int64    `json:"last_seen_at"`
	OSInfo          string   `json:"os_info"`
	KernelInfo      string   `json:"kernel_info"`
	CPUModel        string   `json:"cpu_model"`
	CPUCores        int      `json:"cpu_cores"`
	ProbeTokenHash  string   `json:"-"`
	Notes           string   `json:"notes"`
	CreatedAt       int64    `json:"created_at"`
	UpdatedAt       int64    `json:"updated_at"`
}

// NormalizeOSType normalizes a configured os_type to auto, linux, darwin, or windows.
func NormalizeOSType(v string) string {
	switch strings.ToLower(strings.TrimSpace(v)) {
	case "linux":
		return "linux"
	case "darwin", "macos", "mac", "osx":
		return "darwin"
	case "windows", "win", "win32":
		return "windows"
	default:
		return "auto"
	}
}

// EffectiveOSType resolves the runtime OS family from explicit os_type or sampled os_info.
func EffectiveOSType(srv Server) string {
	explicit := NormalizeOSType(srv.OSType)
	if explicit != "auto" {
		return explicit
	}
	if srv.IsLocal {
		return runtime.GOOS
	}
	info := strings.ToLower(srv.OSInfo)
	if strings.Contains(info, "windows") || strings.Contains(info, "microsoft") {
		return "windows"
	}
	if strings.Contains(info, "macos") || strings.Contains(info, "darwin") {
		return "darwin"
	}
	if strings.TrimSpace(info) != "" {
		return "linux"
	}
	return "auto"
}

// DiskMount represents one mounted filesystem usage snapshot.
type DiskMount struct {
	Mount      string  `json:"mount"`
	Filesystem string  `json:"filesystem"`
	TotalBytes uint64  `json:"total_bytes"`
	UsedBytes  uint64  `json:"used_bytes"`
	UsedPct    float64 `json:"used_pct"`
}

// MetricsSample represents one raw metrics point.
type MetricsSample struct {
	ServerID     string      `json:"server_id"`
	TS           int64       `json:"ts"`
	Load1        float64     `json:"load1"`
	Load5        float64     `json:"load5"`
	Load15       float64     `json:"load15"`
	CPUPct       float64     `json:"cpu_pct"`
	MemUsed      uint64      `json:"mem_used"`
	MemTotal     uint64      `json:"mem_total"`
	MemPct       float64     `json:"mem_pct"`
	SwapUsed     uint64      `json:"swap_used"`
	SwapTotal    uint64      `json:"swap_total"`
	DiskUsed     uint64      `json:"disk_used"`
	DiskTotal    uint64      `json:"disk_total"`
	DiskPct      float64     `json:"disk_pct"`
	Disks        []DiskMount `json:"disks"`
	DiskReadBPS  float64     `json:"disk_read_bps"`
	DiskWriteBPS float64     `json:"disk_write_bps"`
	NetRxBPS     float64     `json:"net_rx_bps"`
	NetTxBPS     float64     `json:"net_tx_bps"`
	NetRxTotal   uint64      `json:"net_rx_total"`
	NetTxTotal   uint64      `json:"net_tx_total"`
	UptimeSec    uint64      `json:"uptime_sec"`
}

// MetricsRollup represents a 5m or 1h downsampled history point.
type MetricsRollup struct {
	ServerID     string  `json:"server_id"`
	TS           int64   `json:"ts"`
	Load1Avg     float64 `json:"load1_avg"`
	Load1Max     float64 `json:"load1_max"`
	CPUAvg       float64 `json:"cpu_avg"`
	CPUMax       float64 `json:"cpu_max"`
	MemAvg       float64 `json:"mem_avg"`
	MemMax       float64 `json:"mem_max"`
	DiskMax      float64 `json:"disk_max"`
	DiskReadAvg  float64 `json:"disk_read_avg"`
	DiskWriteAvg float64 `json:"disk_write_avg"`
	NetRxAvg     float64 `json:"net_rx_avg"`
	NetTxAvg     float64 `json:"net_tx_avg"`
	SampleCount  int     `json:"sample_count"`
}

// WebhookConfig is stored encrypted in notification_channels.config_enc.
type WebhookConfig struct {
	URL     string            `json:"url"`
	Secret  string            `json:"secret,omitempty"`
	Headers map[string]string `json:"headers,omitempty"`
}

// NotificationChannel holds webhook channel metadata without exposing secret headers directly unless requested.
type NotificationChannel struct {
	ID        string            `json:"id"`
	Name      string            `json:"name"`
	Type      string            `json:"type"`
	ConfigEnc []byte            `json:"-"`
	URL       string            `json:"url,omitempty"`
	HasSecret bool              `json:"has_secret"`
	Headers   map[string]string `json:"headers,omitempty"`
	Enabled   bool              `json:"enabled"`
	CreatedAt int64             `json:"created_at"`
}

// AlertRule defines alert evaluation criteria.
type AlertRule struct {
	ID          string   `json:"id"`
	Name        string   `json:"name"`
	Enabled     bool     `json:"enabled"`
	ScopeType   string   `json:"scope_type"`
	ScopeID     string   `json:"scope_id"`
	Metric      string   `json:"metric"`
	Operator    string   `json:"operator"`
	Threshold   float64  `json:"threshold"`
	DurationSec int      `json:"duration_sec"`
	CooldownSec int      `json:"cooldown_sec"`
	Severity    string   `json:"severity"`
	ChannelIDs  []string `json:"channel_ids"`
	CreatedAt   int64    `json:"created_at"`
	UpdatedAt   int64    `json:"updated_at"`
}

// AlertState tracks per-(rule, server) breach & cooldown state.
type AlertState struct {
	RuleID         string
	ServerID       string
	FirstBreachAt  int64
	IsFiring       bool
	LastNotifiedAt int64
	ActiveEventID  string
}

// AlertEvent represents a firing or resolved alert incident.
type AlertEvent struct {
	ID         string  `json:"id"`
	RuleID     string  `json:"rule_id"`
	RuleName   string  `json:"rule_name"`
	ServerID   string  `json:"server_id"`
	ServerName string  `json:"server_name"`
	Severity   string  `json:"severity"`
	Metric     string  `json:"metric"`
	Value      float64 `json:"value"`
	Threshold  float64 `json:"threshold"`
	Status     string  `json:"status"`
	Message    string  `json:"message"`
	Acked      bool    `json:"acked"`
	FiredAt    int64   `json:"fired_at"`
	ResolvedAt int64   `json:"resolved_at"`
}

// Snippet is a reusable shell command template.
type Snippet struct {
	ID          string `json:"id"`
	Name        string `json:"name"`
	Category    string `json:"category"`
	Content     string `json:"content"`
	Description string `json:"description"`
	CreatedAt   int64  `json:"created_at"`
	UpdatedAt   int64  `json:"updated_at"`
}

// ServerCommand is a user-saved operational command bound to one managed server.
type ServerCommand struct {
	ID          string `json:"id"`
	ServerID    string `json:"server_id"`
	Name        string `json:"name"`
	Content     string `json:"content"`
	Description string `json:"description"`
	UseSudo     bool   `json:"use_sudo"`
	CreatedAt   int64  `json:"created_at"`
	UpdatedAt   int64  `json:"updated_at"`
}

// LLMProvider stores encrypted AI model provider credentials.
type LLMProvider struct {
	ID           string   `json:"id"`
	Name         string   `json:"name"`
	ProviderType string   `json:"provider_type"`
	BaseURL      string   `json:"base_url"`
	APIKeyEnc    []byte   `json:"-"`
	HasAPIKey    bool     `json:"has_api_key"`
	DefaultModel string   `json:"default_model"`
	Models       []string `json:"models"`
	IsDefault    bool     `json:"is_default"`
	CreatedAt    int64    `json:"created_at"`
	UpdatedAt    int64    `json:"updated_at"`
}

// AgentConversation represents a Linux AI Agent chat session.
type AgentConversation struct {
	ID         string `json:"id"`
	UserID     string `json:"user_id"`
	Title      string `json:"title"`
	ServerID   string `json:"server_id"`
	ProviderID string `json:"provider_id"`
	Model      string `json:"model"`
	SafetyMode string `json:"safety_mode"`
	CreatedAt  int64  `json:"created_at"`
	UpdatedAt  int64  `json:"updated_at"`
}

// AgentMessage represents one message in an Agent conversation.
type AgentMessage struct {
	ID             string `json:"id"`
	ConversationID string `json:"conversation_id"`
	Role           string `json:"role"`
	Content        string `json:"content"`
	ToolCallsJSON  string `json:"tool_calls_json,omitempty"`
	ToolCallID     string `json:"tool_call_id,omitempty"`
	CreatedAt      int64  `json:"created_at"`
}

// AgentApproval tracks a pending/resolved human approval for a write command.
type AgentApproval struct {
	ID             string `json:"id"`
	ConversationID string `json:"conversation_id"`
	CallID         string `json:"call_id"`
	ToolName       string `json:"tool_name"`
	ServerID       string `json:"server_id"`
	Command        string `json:"command"`
	RiskReason     string `json:"risk_reason"`
	Status         string `json:"status"`
	CreatedAt      int64  `json:"created_at"`
	ResolvedAt     int64  `json:"resolved_at"`
}

// MCPToken represents a scoped API token for external MCP clients.
type MCPToken struct {
	ID               string   `json:"id"`
	Name             string   `json:"name"`
	TokenPrefix      string   `json:"token_prefix"`
	TokenHash        string   `json:"-"`
	PermissionLevel  string   `json:"permission_level"`
	AllowAllServers  bool     `json:"allow_all_servers"`
	AllowedGroupIDs  []string `json:"allowed_group_ids"`
	AllowedServerIDs []string `json:"allowed_server_ids"`
	ExpiresAt        int64    `json:"expires_at"`
	LastUsedAt       int64    `json:"last_used_at"`
	CreatedAt        int64    `json:"created_at"`
}

// AuditLog records operations across Shell, SFTP, Built-in Agent, and MCP.
type AuditLog struct {
	ID         string `json:"id"`
	TS         int64  `json:"ts"`
	Source     string `json:"source"`
	ActorName  string `json:"actor_name"`
	ServerID   string `json:"server_id"`
	ServerName string `json:"server_name"`
	Action     string `json:"action"`
	Command    string `json:"command"`
	Status     string `json:"status"`
	Detail     string `json:"detail"`
	DurationMs int64  `json:"duration_ms"`
}
