package alert

import (
	"context"
	"fmt"
	"time"

	"github.com/google/uuid"
	"server-master/internal/store"
)

// Engine evaluates alert rules with scope matching, duration debounce, cooldown, and recovery resolution.
type Engine struct {
	st       *store.Store
	notifier *Notifier
}

// NewEngine creates an alert evaluation Engine.
func NewEngine(st *store.Store, notifier *Notifier) *Engine {
	return &Engine{st: st, notifier: notifier}
}

// Evaluate checks all enabled rules applicable to srv against the current sample and online status at nowSec.
func (e *Engine) Evaluate(ctx context.Context, srv store.Server, sample *store.MetricsSample, online bool, nowSec int64) error {
	rules, err := e.st.ListAlertRules()
	if err != nil {
		return err
	}
	for _, r := range rules {
		if !r.Enabled || !ruleApplies(r, srv) {
			continue
		}
		val, applicable := extractMetric(r.Metric, sample, online)
		if !applicable {
			continue
		}
		breached := evalOperator(val, r.Operator, r.Threshold)
		if r.Metric == "offline" {
			breached = !online
			if breached {
				val = 1
			} else {
				val = 0
			}
		}

		st, err := e.st.GetAlertState(r.ID, srv.ID)
		if err != nil {
			continue
		}

		if breached {
			if st.FirstBreachAt == 0 {
				st.FirstBreachAt = nowSec
			}
			elapsed := nowSec - st.FirstBreachAt
			if !st.IsFiring {
				if elapsed >= int64(r.DurationSec) {
					ev := store.AlertEvent{
						ID:         uuid.NewString(),
						RuleID:     r.ID,
						RuleName:   r.Name,
						ServerID:   srv.ID,
						ServerName: srv.Name,
						Severity:   r.Severity,
						Metric:     r.Metric,
						Value:      val,
						Threshold:  r.Threshold,
						Status:     "firing",
						Message:    formatAlertMessage(r, srv, val, false),
						Acked:      false,
						FiredAt:    nowSec,
					}
					if err := e.st.CreateAlertEvent(ev); err == nil {
						st.IsFiring = true
						st.LastNotifiedAt = nowSec
						st.ActiveEventID = ev.ID
						_ = e.st.UpsertAlertState(*st)
						if e.notifier != nil {
							e.notifier.Dispatch(ctx, ev, r.ChannelIDs)
						}
					}
				} else {
					_ = e.st.UpsertAlertState(*st)
				}
			} else {
				// Already firing: re-notify only if cooldown elapsed
				if r.CooldownSec > 0 && nowSec-st.LastNotifiedAt >= int64(r.CooldownSec) {
					st.LastNotifiedAt = nowSec
					_ = e.st.UpsertAlertState(*st)
					if ev, err := e.st.GetAlertEvent(st.ActiveEventID); err == nil && ev != nil {
						ev.Value = val
						if e.notifier != nil {
							e.notifier.Dispatch(ctx, *ev, r.ChannelIDs)
						}
					}
				}
			}
		} else {
			// Condition cleared
			if st.IsFiring {
				if st.ActiveEventID != "" {
					_ = e.st.ResolveAlertEvent(st.ActiveEventID, nowSec)
					if ev, err := e.st.GetAlertEvent(st.ActiveEventID); err == nil && ev != nil {
						ev.Status = "resolved"
						ev.ResolvedAt = nowSec
						ev.Message = formatAlertMessage(r, srv, val, true)
						if e.notifier != nil {
							e.notifier.Dispatch(ctx, *ev, r.ChannelIDs)
						}
					}
				}
				st.FirstBreachAt = 0
				st.IsFiring = false
				st.LastNotifiedAt = 0
				st.ActiveEventID = ""
				_ = e.st.UpsertAlertState(*st)
			} else if st.FirstBreachAt != 0 {
				st.FirstBreachAt = 0
				_ = e.st.UpsertAlertState(*st)
			}
		}
	}
	return nil
}

// EvaluateNow convenience wrapper using time.Now().Unix().
func (e *Engine) EvaluateNow(ctx context.Context, srv store.Server, sample *store.MetricsSample, online bool) error {
	return e.Evaluate(ctx, srv, sample, online, time.Now().Unix())
}

func ruleApplies(r store.AlertRule, srv store.Server) bool {
	switch r.ScopeType {
	case "global":
		return true
	case "group":
		return r.ScopeID != "" && r.ScopeID == srv.GroupID
	case "server":
		return r.ScopeID != "" && r.ScopeID == srv.ID
	default:
		return false
	}
}

func extractMetric(metric string, sample *store.MetricsSample, online bool) (float64, bool) {
	if metric == "offline" {
		if online {
			return 0, true
		}
		return 1, true
	}
	if !online || sample == nil {
		return 0, false
	}
	switch metric {
	case "load1":
		return sample.Load1, true
	case "load5":
		return sample.Load5, true
	case "cpu_pct":
		return sample.CPUPct, true
	case "mem_pct":
		return sample.MemPct, true
	case "disk_pct":
		maxDisk := sample.DiskPct
		for _, d := range sample.Disks {
			if d.UsedPct > maxDisk {
				maxDisk = d.UsedPct
			}
		}
		return maxDisk, true
	case "net_rx_bps":
		return sample.NetRxBPS, true
	case "net_tx_bps":
		return sample.NetTxBPS, true
	default:
		return 0, false
	}
}

func evalOperator(val float64, op string, threshold float64) bool {
	switch op {
	case ">":
		return val > threshold
	case ">=":
		return val >= threshold
	case "<":
		return val < threshold
	case "<=":
		return val <= threshold
	case "==":
		return val == threshold
	default:
		return false
	}
}

func formatAlertMessage(r store.AlertRule, srv store.Server, val float64, resolved bool) string {
	if resolved {
		if r.Metric == "offline" {
			return fmt.Sprintf("[RESOLVED] Server %s (%s) is back online", srv.Name, srv.Host)
		}
		return fmt.Sprintf("[RESOLVED] %s on %s recovered (current=%.2f, threshold %s %.2f)", r.Metric, srv.Name, val, r.Operator, r.Threshold)
	}
	if r.Metric == "offline" {
		return fmt.Sprintf("[FIRING] Server %s (%s) is unreachable via SSH", srv.Name, srv.Host)
	}
	return fmt.Sprintf("[FIRING] %s on %s is %.2f (threshold %s %.2f)", r.Metric, srv.Name, val, r.Operator, r.Threshold)
}
