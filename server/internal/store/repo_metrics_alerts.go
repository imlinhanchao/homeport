package store

import (
	"database/sql"
	"encoding/json"
	"errors"
	"fmt"
)

// InsertMetricsRaw writes a raw metrics sample.
func (s *Store) InsertMetricsRaw(m MetricsSample) error {
	disksBytes, _ := json.Marshal(m.Disks)
	if len(m.Disks) == 0 {
		disksBytes = []byte("[]")
	}
	_, err := s.DB.Exec(
		`INSERT OR REPLACE INTO metrics_raw(
			server_id, ts, load1, load5, load15, cpu_pct, mem_used, mem_total, mem_pct,
			swap_used, swap_total, disk_used, disk_total, disk_pct, disks_json,
			disk_read_bps, disk_write_bps, net_rx_bps, net_tx_bps, net_rx_total, net_tx_total, uptime_sec
		) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)`,
		m.ServerID, m.TS, m.Load1, m.Load5, m.Load15, m.CPUPct, m.MemUsed, m.MemTotal, m.MemPct,
		m.SwapUsed, m.SwapTotal, m.DiskUsed, m.DiskTotal, m.DiskPct, string(disksBytes),
		m.DiskReadBPS, m.DiskWriteBPS, m.NetRxBPS, m.NetTxBPS, m.NetRxTotal, m.NetTxTotal, m.UptimeSec,
	)
	return err
}

// GetLatestMetrics returns the most recent raw sample for a server.
func (s *Store) GetLatestMetrics(serverID string) (*MetricsSample, error) {
	var m MetricsSample
	var disksJSON string
	err := s.DB.QueryRow(
		`SELECT server_id, ts, load1, load5, load15, cpu_pct, mem_used, mem_total, mem_pct,
		        swap_used, swap_total, disk_used, disk_total, disk_pct, disks_json,
		        disk_read_bps, disk_write_bps, net_rx_bps, net_tx_bps, net_rx_total, net_tx_total, uptime_sec
		 FROM metrics_raw WHERE server_id=? ORDER BY ts DESC LIMIT 1`, serverID,
	).Scan(
		&m.ServerID, &m.TS, &m.Load1, &m.Load5, &m.Load15, &m.CPUPct, &m.MemUsed, &m.MemTotal, &m.MemPct,
		&m.SwapUsed, &m.SwapTotal, &m.DiskUsed, &m.DiskTotal, &m.DiskPct, &disksJSON,
		&m.DiskReadBPS, &m.DiskWriteBPS, &m.NetRxBPS, &m.NetTxBPS, &m.NetRxTotal, &m.NetTxTotal, &m.UptimeSec,
	)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	_ = json.Unmarshal([]byte(disksJSON), &m.Disks)
	if m.Disks == nil {
		m.Disks = []DiskMount{}
	}
	return &m, nil
}

// QueryMetricsRaw returns raw samples since fromTS ascending.
func (s *Store) QueryMetricsRaw(serverID string, fromTS, toTS int64) ([]MetricsSample, error) {
	rows, err := s.DB.Query(
		`SELECT server_id, ts, load1, load5, load15, cpu_pct, mem_used, mem_total, mem_pct,
		        swap_used, swap_total, disk_used, disk_total, disk_pct, disks_json,
		        disk_read_bps, disk_write_bps, net_rx_bps, net_tx_bps, net_rx_total, net_tx_total, uptime_sec
		 FROM metrics_raw WHERE server_id=? AND ts>=? AND ts<=? ORDER BY ts ASC`,
		serverID, fromTS, toTS,
	)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := make([]MetricsSample, 0)
	for rows.Next() {
		var m MetricsSample
		var disksJSON string
		if err := rows.Scan(
			&m.ServerID, &m.TS, &m.Load1, &m.Load5, &m.Load15, &m.CPUPct, &m.MemUsed, &m.MemTotal, &m.MemPct,
			&m.SwapUsed, &m.SwapTotal, &m.DiskUsed, &m.DiskTotal, &m.DiskPct, &disksJSON,
			&m.DiskReadBPS, &m.DiskWriteBPS, &m.NetRxBPS, &m.NetTxBPS, &m.NetRxTotal, &m.NetTxTotal, &m.UptimeSec,
		); err != nil {
			return nil, err
		}
		_ = json.Unmarshal([]byte(disksJSON), &m.Disks)
		out = append(out, m)
	}
	return out, rows.Err()
}

// QueryMetricsRollup queries metrics_5m or metrics_1h ascending.
func (s *Store) QueryMetricsRollup(table, serverID string, fromTS, toTS int64) ([]MetricsRollup, error) {
	if table != "metrics_5m" && table != "metrics_1h" {
		return nil, fmt.Errorf("invalid rollup table: %s", table)
	}
	rows, err := s.DB.Query(
		fmt.Sprintf(
			`SELECT server_id, ts, load1_avg, load1_max, cpu_avg, cpu_max, mem_avg, mem_max, disk_max,
			        disk_read_avg, disk_write_avg, net_rx_avg, net_tx_avg, sample_count
			 FROM %s WHERE server_id=? AND ts>=? AND ts<=? ORDER BY ts ASC`, table),
		serverID, fromTS, toTS,
	)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := make([]MetricsRollup, 0)
	for rows.Next() {
		var r MetricsRollup
		if err := rows.Scan(
			&r.ServerID, &r.TS, &r.Load1Avg, &r.Load1Max, &r.CPUAvg, &r.CPUMax,
			&r.MemAvg, &r.MemMax, &r.DiskMax, &r.DiskReadAvg, &r.DiskWriteAvg,
			&r.NetRxAvg, &r.NetTxAvg, &r.SampleCount,
		); err != nil {
			return nil, err
		}
		out = append(out, r)
	}
	return out, rows.Err()
}

// CreateNotificationChannel inserts a notification channel.
func (s *Store) CreateNotificationChannel(ch NotificationChannel) error {
	_, err := s.DB.Exec(
		`INSERT INTO notification_channels(id, name, type, config_enc, enabled, created_at) VALUES(?,?,?,?,?,?)`,
		ch.ID, ch.Name, ch.Type, ch.ConfigEnc, boolToInt(ch.Enabled), ch.CreatedAt,
	)
	return err
}

// ListNotificationChannels returns all notification channels.
func (s *Store) ListNotificationChannels() ([]NotificationChannel, error) {
	rows, err := s.DB.Query(`SELECT id, name, type, config_enc, enabled, created_at FROM notification_channels ORDER BY created_at DESC`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := make([]NotificationChannel, 0)
	for rows.Next() {
		var ch NotificationChannel
		var enabled int
		if err := rows.Scan(&ch.ID, &ch.Name, &ch.Type, &ch.ConfigEnc, &enabled, &ch.CreatedAt); err != nil {
			return nil, err
		}
		ch.Enabled = enabled == 1
		out = append(out, ch)
	}
	return out, rows.Err()
}

// GetNotificationChannel fetches one notification channel.
func (s *Store) GetNotificationChannel(id string) (*NotificationChannel, error) {
	var ch NotificationChannel
	var enabled int
	err := s.DB.QueryRow(`SELECT id, name, type, config_enc, enabled, created_at FROM notification_channels WHERE id=?`, id).
		Scan(&ch.ID, &ch.Name, &ch.Type, &ch.ConfigEnc, &enabled, &ch.CreatedAt)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	ch.Enabled = enabled == 1
	return &ch, nil
}

// UpdateNotificationChannel updates a notification channel.
func (s *Store) UpdateNotificationChannel(ch NotificationChannel) error {
	_, err := s.DB.Exec(
		`UPDATE notification_channels SET name=?, type=?, config_enc=?, enabled=? WHERE id=?`,
		ch.Name, ch.Type, ch.ConfigEnc, boolToInt(ch.Enabled), ch.ID,
	)
	return err
}

// DeleteNotificationChannel deletes a notification channel.
func (s *Store) DeleteNotificationChannel(id string) error {
	_, err := s.DB.Exec(`DELETE FROM notification_channels WHERE id=?`, id)
	return err
}

// CreateAlertRule inserts an alert rule.
func (s *Store) CreateAlertRule(r AlertRule) error {
	chBytes, _ := json.Marshal(r.ChannelIDs)
	if len(r.ChannelIDs) == 0 {
		chBytes = []byte("[]")
	}
	_, err := s.DB.Exec(
		`INSERT INTO alert_rules(id, name, enabled, scope_type, scope_id, metric, operator, threshold, duration_sec, cooldown_sec, severity, channel_ids_json, created_at, updated_at)
		 VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?)`,
		r.ID, r.Name, boolToInt(r.Enabled), r.ScopeType, r.ScopeID, r.Metric, r.Operator, r.Threshold,
		r.DurationSec, r.CooldownSec, r.Severity, string(chBytes), r.CreatedAt, r.UpdatedAt,
	)
	return err
}

// ListAlertRules returns all alert rules.
func (s *Store) ListAlertRules() ([]AlertRule, error) {
	rows, err := s.DB.Query(
		`SELECT id, name, enabled, scope_type, scope_id, metric, operator, threshold, duration_sec, cooldown_sec, severity, channel_ids_json, created_at, updated_at
		 FROM alert_rules ORDER BY created_at DESC`,
	)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := make([]AlertRule, 0)
	for rows.Next() {
		var r AlertRule
		var enabled int
		var chJSON string
		if err := rows.Scan(
			&r.ID, &r.Name, &enabled, &r.ScopeType, &r.ScopeID, &r.Metric, &r.Operator, &r.Threshold,
			&r.DurationSec, &r.CooldownSec, &r.Severity, &chJSON, &r.CreatedAt, &r.UpdatedAt,
		); err != nil {
			return nil, err
		}
		r.Enabled = enabled == 1
		_ = json.Unmarshal([]byte(chJSON), &r.ChannelIDs)
		if r.ChannelIDs == nil {
			r.ChannelIDs = []string{}
		}
		out = append(out, r)
	}
	return out, rows.Err()
}

// UpdateAlertRule updates an alert rule.
func (s *Store) UpdateAlertRule(r AlertRule) error {
	chBytes, _ := json.Marshal(r.ChannelIDs)
	if len(r.ChannelIDs) == 0 {
		chBytes = []byte("[]")
	}
	_, err := s.DB.Exec(
		`UPDATE alert_rules SET name=?, enabled=?, scope_type=?, scope_id=?, metric=?, operator=?, threshold=?, duration_sec=?, cooldown_sec=?, severity=?, channel_ids_json=?, updated_at=? WHERE id=?`,
		r.Name, boolToInt(r.Enabled), r.ScopeType, r.ScopeID, r.Metric, r.Operator, r.Threshold,
		r.DurationSec, r.CooldownSec, r.Severity, string(chBytes), r.UpdatedAt, r.ID,
	)
	return err
}

// DeleteAlertRule removes a rule and its state.
func (s *Store) DeleteAlertRule(id string) error {
	_, _ = s.DB.Exec(`DELETE FROM alert_states WHERE rule_id=?`, id)
	_, err := s.DB.Exec(`DELETE FROM alert_rules WHERE id=?`, id)
	return err
}

// GetAlertState returns the evaluation state for (ruleID, serverID).
func (s *Store) GetAlertState(ruleID, serverID string) (*AlertState, error) {
	var st AlertState
	var firing int
	err := s.DB.QueryRow(
		`SELECT rule_id, server_id, first_breach_at, is_firing, last_notified_at, active_event_id
		 FROM alert_states WHERE rule_id=? AND server_id=?`, ruleID, serverID,
	).Scan(&st.RuleID, &st.ServerID, &st.FirstBreachAt, &firing, &st.LastNotifiedAt, &st.ActiveEventID)
	if errors.Is(err, sql.ErrNoRows) {
		return &AlertState{RuleID: ruleID, ServerID: serverID}, nil
	}
	if err != nil {
		return nil, err
	}
	st.IsFiring = firing == 1
	return &st, nil
}

// UpsertAlertState saves an alert evaluation state.
func (s *Store) UpsertAlertState(st AlertState) error {
	_, err := s.DB.Exec(
		`INSERT INTO alert_states(rule_id, server_id, first_breach_at, is_firing, last_notified_at, active_event_id)
		 VALUES(?,?,?,?,?,?)
		 ON CONFLICT(rule_id, server_id) DO UPDATE SET
			first_breach_at=excluded.first_breach_at,
			is_firing=excluded.is_firing,
			last_notified_at=excluded.last_notified_at,
			active_event_id=excluded.active_event_id`,
		st.RuleID, st.ServerID, st.FirstBreachAt, boolToInt(st.IsFiring), st.LastNotifiedAt, st.ActiveEventID,
	)
	return err
}

// CreateAlertEvent inserts a firing alert event.
func (s *Store) CreateAlertEvent(ev AlertEvent) error {
	_, err := s.DB.Exec(
		`INSERT INTO alert_events(id, rule_id, rule_name, server_id, server_name, severity, metric, value, threshold, status, message, acked, fired_at, resolved_at)
		 VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?)`,
		ev.ID, ev.RuleID, ev.RuleName, ev.ServerID, ev.ServerName, ev.Severity, ev.Metric, ev.Value, ev.Threshold,
		ev.Status, ev.Message, boolToInt(ev.Acked), ev.FiredAt, ev.ResolvedAt,
	)
	return err
}

// ResolveAlertEvent marks an active event resolved.
func (s *Store) ResolveAlertEvent(id string, resolvedAt int64) error {
	_, err := s.DB.Exec(`UPDATE alert_events SET status='resolved', resolved_at=? WHERE id=?`, resolvedAt, id)
	return err
}

// GetAlertEvent fetches an alert event by ID.
func (s *Store) GetAlertEvent(id string) (*AlertEvent, error) {
	var ev AlertEvent
	var acked int
	err := s.DB.QueryRow(
		`SELECT id, rule_id, rule_name, server_id, server_name, severity, metric, value, threshold, status, message, acked, fired_at, resolved_at
		 FROM alert_events WHERE id=?`, id,
	).Scan(&ev.ID, &ev.RuleID, &ev.RuleName, &ev.ServerID, &ev.ServerName, &ev.Severity, &ev.Metric, &ev.Value, &ev.Threshold, &ev.Status, &ev.Message, &acked, &ev.FiredAt, &ev.ResolvedAt)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	ev.Acked = acked == 1
	return &ev, nil
}

// ListAlertEvents returns alert events filtered by status ("all", "firing", "resolved").
func (s *Store) ListAlertEvents(status string, limit int) ([]AlertEvent, error) {
	if limit <= 0 || limit > 500 {
		limit = 100
	}
	query := `SELECT id, rule_id, rule_name, server_id, server_name, severity, metric, value, threshold, status, message, acked, fired_at, resolved_at FROM alert_events`
	var args []any
	if status == "firing" || status == "resolved" {
		query += ` WHERE status=?`
		args = append(args, status)
	}
	query += ` ORDER BY fired_at DESC LIMIT ?`
	args = append(args, limit)
	rows, err := s.DB.Query(query, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := make([]AlertEvent, 0)
	for rows.Next() {
		var ev AlertEvent
		var acked int
		if err := rows.Scan(&ev.ID, &ev.RuleID, &ev.RuleName, &ev.ServerID, &ev.ServerName, &ev.Severity, &ev.Metric, &ev.Value, &ev.Threshold, &ev.Status, &ev.Message, &acked, &ev.FiredAt, &ev.ResolvedAt); err != nil {
			return nil, err
		}
		ev.Acked = acked == 1
		out = append(out, ev)
	}
	return out, rows.Err()
}

// AckAlertEvent marks an event acknowledged.
func (s *Store) AckAlertEvent(id string) error {
	_, err := s.DB.Exec(`UPDATE alert_events SET acked=1 WHERE id=?`, id)
	return err
}

// AckAllAlertEvents marks all active events acknowledged.
func (s *Store) AckAllAlertEvents() error {
	_, err := s.DB.Exec(`UPDATE alert_events SET acked=1 WHERE acked=0`)
	return err
}
