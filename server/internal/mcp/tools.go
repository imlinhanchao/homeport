package mcp

import (
	"context"
	"encoding/json"
	"strings"
	"time"

	"github.com/google/uuid"
	"server-master/internal/agent"
	"server-master/internal/audit"
	"server-master/internal/sshpool"
	"server-master/internal/store"
)

// ToolDef describes an MCP tool schema.
type ToolDef struct {
	Name        string         `json:"name"`
	Description string         `json:"description"`
	InputSchema map[string]any `json:"inputSchema"`
}

// ToolDispatcher executes MCP tools under a validated MCPToken's scope and server allowlist.
type ToolDispatcher struct {
	st    *store.Store
	pool  *sshpool.Pool
	audit *audit.Logger
}

// NewToolDispatcher creates an MCP ToolDispatcher.
func NewToolDispatcher(st *store.Store, pool *sshpool.Pool, aud *audit.Logger) *ToolDispatcher {
	return &ToolDispatcher{st: st, pool: pool, audit: aud}
}

// ListTools returns the 13 MCP tools (filtered or full; unauthorized calls are enforced on execution and filtered cleanly by permission).
func (d *ToolDispatcher) ListTools(tok *store.MCPToken) []ToolDef {
	all := []struct {
		minScope int
		def      ToolDef
	}{
		{1, ToolDef{
			Name:        "list_servers",
			Description: "List managed servers accessible to this MCP token (never exposes credentials).",
			InputSchema: map[string]any{"type": "object", "properties": map[string]any{"group_id": map[string]any{"type": "string"}}},
		}},
		{1, ToolDef{
			Name:        "get_server_detail",
			Description: "Get metadata and hardware/OS profile of a managed server.",
			InputSchema: map[string]any{"type": "object", "properties": map[string]any{"server_id": map[string]any{"type": "string"}}, "required": []string{"server_id"}},
		}},
		{1, ToolDef{
			Name:        "get_realtime_metrics",
			Description: "Get the latest load, CPU, memory, disk mounts, IO, and network rates for a server.",
			InputSchema: map[string]any{"type": "object", "properties": map[string]any{"server_id": map[string]any{"type": "string"}}, "required": []string{"server_id"}},
		}},
		{1, ToolDef{
			Name:        "query_metrics_history",
			Description: "Query historical metrics for range 1h, 24h, 7d, or 30d.",
			InputSchema: map[string]any{
				"type": "object",
				"properties": map[string]any{
					"server_id": map[string]any{"type": "string"},
					"range":     map[string]any{"type": "string", "enum": []string{"1h", "24h", "7d", "30d"}},
				},
				"required": []string{"server_id"},
			},
		}},
		{1, ToolDef{
			Name:        "list_active_alerts",
			Description: "List firing or recent alert events.",
			InputSchema: map[string]any{
				"type":       "object",
				"properties": map[string]any{"status": map[string]any{"type": "string", "enum": []string{"firing", "resolved", "all"}}},
			},
		}},
		{1, ToolDef{
			Name:        "list_alert_rules",
			Description: "List configured alert rules.",
			InputSchema: map[string]any{"type": "object", "properties": map[string]any{}},
		}},
		{2, ToolDef{
			Name:        "execute_shell_command",
			Description: "Execute a shell or PowerShell command (Linux / macOS / Windows) on an allowed server. diag_readonly tokens are restricted to vetted read-only commands.",
			InputSchema: map[string]any{
				"type": "object",
				"properties": map[string]any{
					"server_id":   map[string]any{"type": "string"},
					"command":     map[string]any{"type": "string"},
					"timeout_sec": map[string]any{"type": "integer"},
					"use_sudo":    map[string]any{"type": "boolean"},
				},
				"required": []string{"server_id", "command"},
			},
		}},
		{2, ToolDef{
			Name:        "sftp_list_dir",
			Description: "List directory entries on an allowed server via SFTP.",
			InputSchema: map[string]any{
				"type":       "object",
				"properties": map[string]any{"server_id": map[string]any{"type": "string"}, "path": map[string]any{"type": "string"}},
				"required":   []string{"server_id"},
			},
		}},
		{2, ToolDef{
			Name:        "sftp_read_file",
			Description: "Read a text file (<=2MB) from an allowed server via SFTP.",
			InputSchema: map[string]any{
				"type":       "object",
				"properties": map[string]any{"server_id": map[string]any{"type": "string"}, "path": map[string]any{"type": "string"}},
				"required":   []string{"server_id", "path"},
			},
		}},
		{3, ToolDef{
			Name:        "manage_server",
			Description: "Create or update a managed server (local host via is_local=true, or remote Linux/macOS/Windows via SSH credential_id).",
			InputSchema: map[string]any{
				"type": "object",
				"properties": map[string]any{
					"action":         map[string]any{"type": "string", "enum": []string{"create", "update"}},
					"server_id":      map[string]any{"type": "string"},
					"name":           map[string]any{"type": "string"},
					"host":           map[string]any{"type": "string"},
					"port":           map[string]any{"type": "integer"},
					"is_local":       map[string]any{"type": "boolean"},
					"os_type":        map[string]any{"type": "string", "enum": []string{"auto", "linux", "darwin", "windows"}},
					"credential_id":  map[string]any{"type": "string"},
					"group_id":       map[string]any{"type": "string"},
					"jump_server_id": map[string]any{"type": "string"},
				},
				"required": []string{"action", "name"},
			},
		}},
		{3, ToolDef{
			Name:        "upsert_alert_rule",
			Description: "Create or update an alert rule.",
			InputSchema: map[string]any{
				"type": "object",
				"properties": map[string]any{
					"id":           map[string]any{"type": "string"},
					"name":         map[string]any{"type": "string"},
					"scope_type":   map[string]any{"type": "string", "enum": []string{"global", "group", "server"}},
					"scope_id":     map[string]any{"type": "string"},
					"metric":       map[string]any{"type": "string"},
					"operator":     map[string]any{"type": "string"},
					"threshold":    map[string]any{"type": "number"},
					"duration_sec": map[string]any{"type": "integer"},
					"severity":     map[string]any{"type": "string"},
				},
				"required": []string{"name", "metric", "operator", "threshold"},
			},
		}},
		{3, ToolDef{
			Name:        "run_snippet",
			Description: "Run a saved command snippet on an allowed server.",
			InputSchema: map[string]any{
				"type":       "object",
				"properties": map[string]any{"server_id": map[string]any{"type": "string"}, "snippet_id": map[string]any{"type": "string"}},
				"required":   []string{"server_id", "snippet_id"},
			},
		}},
		{3, ToolDef{
			Name:        "sftp_write_file",
			Description: "Write text content to a file on an allowed server via SFTP.",
			InputSchema: map[string]any{
				"type":       "object",
				"properties": map[string]any{"server_id": map[string]any{"type": "string"}, "path": map[string]any{"type": "string"}, "content": map[string]any{"type": "string"}},
				"required":   []string{"server_id", "path", "content"},
			},
		}},
	}

	lvl := scopeRank(tok.PermissionLevel)
	out := make([]ToolDef, 0, len(all))
	for _, item := range all {
		if lvl >= item.minScope {
			out = append(out, item.def)
		}
	}
	return out
}

// CallTool validates scope + host allowlist and executes the requested MCP tool.
func (d *ToolDispatcher) CallTool(ctx context.Context, tok *store.MCPToken, name string, args map[string]any) (string, bool) {
	str := func(k string) string {
		v, _ := args[k].(string)
		return strings.TrimSpace(v)
	}
	num := func(k string, def int) int {
		if v, ok := args[k].(float64); ok {
			return int(v)
		}
		return def
	}

	actor := "mcp:" + tok.Name
	lvl := scopeRank(tok.PermissionLevel)

	switch name {
	case "list_servers":
		srvs, err := d.st.ListServers()
		if err != nil {
			return errJSON(err.Error()), true
		}
		gid := str("group_id")
		filtered := make([]store.Server, 0)
		for _, s := range srvs {
			if !isServerAllowed(tok, &s) {
				continue
			}
			if gid != "" && s.GroupID != gid {
				continue
			}
			filtered = append(filtered, s)
		}
		return marshalPretty(filtered), false

	case "get_server_detail":
		srv, errText := d.requireAllowedServer(tok, str("server_id"))
		if errText != "" {
			return errText, true
		}
		return marshalPretty(srv), false

	case "get_realtime_metrics":
		srv, errText := d.requireAllowedServer(tok, str("server_id"))
		if errText != "" {
			return errText, true
		}
		m, err := d.st.GetLatestMetrics(srv.ID)
		if err != nil || m == nil {
			return errJSON("no metrics recorded yet for server"), true
		}
		return marshalPretty(m), false

	case "query_metrics_history":
		srv, errText := d.requireAllowedServer(tok, str("server_id"))
		if errText != "" {
			return errText, true
		}
		rng := str("range")
		if rng == "" {
			rng = "1h"
		}
		now := time.Now().Unix()
		switch rng {
		case "1h":
			pts, err := d.st.QueryMetricsRaw(srv.ID, now-3600, now)
			if err != nil {
				return errJSON(err.Error()), true
			}
			return marshalPretty(pts), false
		case "24h":
			pts, err := d.st.QueryMetricsRaw(srv.ID, now-24*3600, now)
			if err != nil {
				return errJSON(err.Error()), true
			}
			return marshalPretty(pts), false
		case "7d":
			pts, err := d.st.QueryMetricsRollup("metrics_5m", srv.ID, now-7*24*3600, now)
			if err != nil {
				return errJSON(err.Error()), true
			}
			return marshalPretty(pts), false
		case "30d":
			pts, err := d.st.QueryMetricsRollup("metrics_1h", srv.ID, now-30*24*3600, now)
			if err != nil {
				return errJSON(err.Error()), true
			}
			return marshalPretty(pts), false
		default:
			return errJSON("invalid range; expected 1h, 24h, 7d, or 30d"), true
		}

	case "list_active_alerts":
		stFilter := str("status")
		if stFilter == "" {
			stFilter = "firing"
		}
		evs, err := d.st.ListAlertEvents(stFilter, 100)
		if err != nil {
			return errJSON(err.Error()), true
		}
		out := make([]store.AlertEvent, 0)
		for _, ev := range evs {
			srv, _ := d.st.GetServer(ev.ServerID)
			if srv == nil || isServerAllowed(tok, srv) {
				out = append(out, ev)
			}
		}
		return marshalPretty(out), false

	case "list_alert_rules":
		rules, err := d.st.ListAlertRules()
		if err != nil {
			return errJSON(err.Error()), true
		}
		return marshalPretty(rules), false

	case "execute_shell_command":
		if lvl < 2 {
			return errJSON("forbidden: token permission_level must be diag_readonly or ops_readwrite"), true
		}
		srv, errText := d.requireAllowedServer(tok, str("server_id"))
		if errText != "" {
			return errText, true
		}
		cmd := str("command")
		safety := agent.ClassifyCommand(cmd)
		if safety.Level == agent.RiskBlocked {
			d.audit.Record("mcp", actor, srv.ID, srv.Name, "execute_shell_command", cmd, "blocked", safety.Reason, 0)
			return errJSON("command blocked by security policy: " + safety.Reason), true
		}
		if lvl == 2 && safety.Level != agent.RiskReadOnly {
			d.audit.Record("mcp", actor, srv.ID, srv.Name, "execute_shell_command", cmd, "denied", "diag_readonly token only allows read-only commands", 0)
			return errJSON("forbidden: diag_readonly token cannot run mutating command (" + safety.Reason + ")"), true
		}
		useSudo, _ := args["use_sudo"].(bool)
		if useSudo && lvl < 3 {
			return errJSON("forbidden: sudo requires ops_readwrite permission_level"), true
		}
		timeoutSec := num("timeout_sec", 30)
		res, err := d.pool.RunCommand(ctx, srv.ID, cmd, time.Duration(timeoutSec)*time.Second, useSudo)
		if err != nil {
			d.audit.Record("mcp", actor, srv.ID, srv.Name, "execute_shell_command", cmd, "error", err.Error(), 0)
			return errJSON(err.Error()), true
		}
		d.audit.Record("mcp", actor, srv.ID, srv.Name, "execute_shell_command", cmd, "ok", "", res.DurationMs)
		return marshalPretty(res), false

	case "sftp_list_dir":
		if lvl < 2 {
			return errJSON("forbidden: requires diag_readonly or ops_readwrite"), true
		}
		srv, errText := d.requireAllowedServer(tok, str("server_id"))
		if errText != "" {
			return errText, true
		}
		p := str("path")
		resolved, entries, err := d.pool.SFTPList(ctx, srv.ID, p)
		if err != nil {
			return errJSON(err.Error()), true
		}
		d.audit.Record("mcp", actor, srv.ID, srv.Name, "sftp_list_dir", resolved, "ok", "", 0)
		return marshalPretty(map[string]any{"path": resolved, "entries": entries}), false

	case "sftp_read_file":
		if lvl < 2 {
			return errJSON("forbidden: requires diag_readonly or ops_readwrite"), true
		}
		srv, errText := d.requireAllowedServer(tok, str("server_id"))
		if errText != "" {
			return errText, true
		}
		p := str("path")
		lowerP := strings.ToLower(strings.ReplaceAll(p, `\`, "/"))
		if strings.Contains(lowerP, "/etc/shadow") || strings.Contains(lowerP, ".ssh/id_") || strings.Contains(lowerP, "/config/sam") || strings.Contains(lowerP, "ntds.dit") {
			return errJSON("forbidden: cannot read sensitive key/shadow/SAM file"), true
		}
		content, sz, err := d.pool.SFTPReadText(ctx, srv.ID, p)
		if err != nil {
			return errJSON(err.Error()), true
		}
		d.audit.Record("mcp", actor, srv.ID, srv.Name, "sftp_read_file", p, "ok", "", 0)
		return marshalPretty(map[string]any{"path": p, "size": sz, "content": content}), false

	case "sftp_write_file":
		if lvl < 3 {
			return errJSON("forbidden: requires ops_readwrite"), true
		}
		srv, errText := d.requireAllowedServer(tok, str("server_id"))
		if errText != "" {
			return errText, true
		}
		p := str("path")
		content, _ := args["content"].(string)
		if err := d.pool.SFTPWriteText(ctx, srv.ID, p, content); err != nil {
			return errJSON(err.Error()), true
		}
		d.audit.Record("mcp", actor, srv.ID, srv.Name, "sftp_write_file", p, "ok", "", 0)
		return marshalPretty(map[string]any{"ok": true, "path": p}), false

	case "run_snippet":
		if lvl < 3 {
			return errJSON("forbidden: requires ops_readwrite"), true
		}
		srv, errText := d.requireAllowedServer(tok, str("server_id"))
		if errText != "" {
			return errText, true
		}
		sn, err := d.st.GetSnippet(str("snippet_id"))
		if err != nil || sn == nil {
			return errJSON("snippet not found"), true
		}
		if safety := agent.ClassifyCommand(sn.Content); safety.Level == agent.RiskBlocked {
			return errJSON("snippet blocked by security policy: " + safety.Reason), true
		}
		res, err := d.pool.RunCommand(ctx, srv.ID, sn.Content, 45*time.Second, false)
		if err != nil {
			d.audit.Record("mcp", actor, srv.ID, srv.Name, "run_snippet", sn.Content, "error", err.Error(), 0)
			return errJSON(err.Error()), true
		}
		d.audit.Record("mcp", actor, srv.ID, srv.Name, "run_snippet", sn.Content, "ok", sn.Name, res.DurationMs)
		return marshalPretty(res), false

	case "manage_server":
		if lvl < 3 {
			return errJSON("forbidden: requires ops_readwrite"), true
		}
		action := str("action")
		isLocal, hasIsLocal := args["is_local"].(bool)
		credID := str("credential_id")
		hostVal := str("host")
		if isLocal {
			if !tok.AllowAllServers {
				return errJSON("forbidden: managing local host requires allow_all_servers MCP token scope"), true
			}
			if hostVal == "" {
				hostVal = "127.0.0.1"
			}
		} else if action == "create" || (!hasIsLocal && credID != "") {
			if credID != "" {
				if cred, err := d.st.GetCredential(credID); err != nil || cred == nil {
					return errJSON("credential_id not found"), true
				}
			}
		}
		now := time.Now().Unix()
		port := num("port", 22)
		if action == "create" {
			if !isLocal && (hostVal == "" || credID == "") {
				return errJSON("host and credential_id are required unless is_local=true"), true
			}
			if isLocal {
				port = 0
			}
			srv := store.Server{
				ID:              uuid.NewString(),
				Name:            str("name"),
				GroupID:         str("group_id"),
				Host:            hostVal,
				Port:            port,
				CredentialID:    credID,
				JumpServerID:    str("jump_server_id"),
				IsLocal:         isLocal,
				OSType:          store.NormalizeOSType(str("os_type")),
				Tags:            []string{},
				PollIntervalSec: 15,
				Status:          "unknown",
				CreatedAt:       now,
				UpdatedAt:       now,
			}
			if err := d.st.CreateServer(srv); err != nil {
				return errJSON(err.Error()), true
			}
			d.audit.Record("mcp", actor, srv.ID, srv.Name, "manage_server_create", "", "ok", srv.Host, 0)
			return marshalPretty(srv), false
		}
		srv, errText := d.requireAllowedServer(tok, str("server_id"))
		if errText != "" {
			return errText, true
		}
		if hasIsLocal {
			srv.IsLocal = isLocal
		}
		if str("name") != "" {
			srv.Name = str("name")
		}
		if srv.IsLocal {
			if !tok.AllowAllServers {
				return errJSON("forbidden: managing local host requires allow_all_servers MCP token scope"), true
			}
			if hostVal != "" {
				srv.Host = hostVal
			}
			srv.Port = 0
			srv.CredentialID = credID
			srv.JumpServerID = ""
		} else {
			if hostVal != "" {
				srv.Host = hostVal
			}
			srv.Port = port
			if credID != "" {
				if cred, err := d.st.GetCredential(credID); err != nil || cred == nil {
					return errJSON("credential_id not found"), true
				}
				srv.CredentialID = credID
			}
			if srv.CredentialID == "" {
				return errJSON("credential_id is required unless is_local=true"), true
			}
			srv.JumpServerID = str("jump_server_id")
		}
		srv.GroupID = str("group_id")
		if str("os_type") != "" {
			srv.OSType = store.NormalizeOSType(str("os_type"))
		}
		srv.UpdatedAt = now
		if err := d.st.UpdateServer(*srv); err != nil {
			return errJSON(err.Error()), true
		}
		d.pool.Invalidate(srv.ID)
		d.audit.Record("mcp", actor, srv.ID, srv.Name, "manage_server_update", "", "ok", srv.Host, 0)
		return marshalPretty(srv), false

	case "upsert_alert_rule":
		if lvl < 3 {
			return errJSON("forbidden: requires ops_readwrite"), true
		}
		now := time.Now().Unix()
		scopeType := str("scope_type")
		if scopeType == "" {
			scopeType = "global"
		}
		sev := str("severity")
		if sev == "" {
			sev = "warning"
		}
		thr, _ := args["threshold"].(float64)
		dur := num("duration_sec", 60)
		ruleID := str("id")
		if ruleID == "" {
			r := store.AlertRule{
				ID:          uuid.NewString(),
				Name:        str("name"),
				Enabled:     true,
				ScopeType:   scopeType,
				ScopeID:     str("scope_id"),
				Metric:      str("metric"),
				Operator:    str("operator"),
				Threshold:   thr,
				DurationSec: dur,
				CooldownSec: 300,
				Severity:    sev,
				ChannelIDs:  []string{},
				CreatedAt:   now,
				UpdatedAt:   now,
			}
			if err := d.st.CreateAlertRule(r); err != nil {
				return errJSON(err.Error()), true
			}
			d.audit.Record("mcp", actor, "", "", "upsert_alert_rule", r.Name, "ok", "created", 0)
			return marshalPretty(r), false
		}
		r := store.AlertRule{
			ID:          ruleID,
			Name:        str("name"),
			Enabled:     true,
			ScopeType:   scopeType,
			ScopeID:     str("scope_id"),
			Metric:      str("metric"),
			Operator:    str("operator"),
			Threshold:   thr,
			DurationSec: dur,
			CooldownSec: 300,
			Severity:    sev,
			ChannelIDs:  []string{},
			UpdatedAt:   now,
		}
		if err := d.st.UpdateAlertRule(r); err != nil {
			return errJSON(err.Error()), true
		}
		d.audit.Record("mcp", actor, "", "", "upsert_alert_rule", r.Name, "ok", "updated", 0)
		return marshalPretty(r), false

	default:
		return errJSON("unknown tool: " + name), true
	}
}

func (d *ToolDispatcher) requireAllowedServer(tok *store.MCPToken, serverID string) (*store.Server, string) {
	if serverID == "" {
		return nil, errJSON("server_id is required")
	}
	srv, err := d.st.GetServer(serverID)
	if err != nil || srv == nil {
		return nil, errJSON("server not found")
	}
	if !isServerAllowed(tok, srv) {
		return nil, errJSON("forbidden: token does not have access to server " + serverID)
	}
	return srv, ""
}

func isServerAllowed(tok *store.MCPToken, srv *store.Server) bool {
	if tok.AllowAllServers {
		return true
	}
	for _, id := range tok.AllowedServerIDs {
		if id == srv.ID {
			return true
		}
	}
	if srv.GroupID != "" {
		for _, gid := range tok.AllowedGroupIDs {
			if gid == srv.GroupID {
				return true
			}
		}
	}
	return false
}

func scopeRank(level string) int {
	switch level {
	case "ops_readwrite":
		return 3
	case "diag_readonly":
		return 2
	case "metrics_readonly":
		return 1
	default:
		return 0
	}
}

func errJSON(msg string) string {
	b, _ := json.Marshal(map[string]string{"error": msg})
	return string(b)
}

func marshalPretty(v any) string {
	b, _ := json.MarshalIndent(v, "", "  ")
	return string(b)
}
