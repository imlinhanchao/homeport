package alert

import (
	"context"
	"testing"

	"server-master/internal/store"
)

type captureBroadcaster struct {
	events []store.AlertEvent
}

func (c *captureBroadcaster) BroadcastEvent(eventType string, payload any) {
	if ev, ok := payload.(store.AlertEvent); ok {
		c.events = append(c.events, ev)
	}
}

func TestAlertEngineDebounceAndRecovery(t *testing.T) {
	st, err := store.Open(":memory:")
	if err != nil {
		t.Fatalf("store.Open: %v", err)
	}
	defer st.Close()

	_ = st.CreateCredential(store.Credential{
		ID: "cred-1", Name: "c", AuthType: "password", Username: "root", SecretEnc: []byte("x"),
	})
	srv := store.Server{ID: "srv-1", Name: "prod-1", Host: "10.0.0.1", Port: 22, CredentialID: "cred-1", PollIntervalSec: 15}
	if err := st.CreateServer(srv); err != nil {
		t.Fatalf("CreateServer: %v", err)
	}

	rule := store.AlertRule{
		ID:          "rule-cpu",
		Name:        "High CPU",
		Enabled:     true,
		ScopeType:   "global",
		Metric:      "cpu_pct",
		Operator:    ">",
		Threshold:   80,
		DurationSec: 30,
		CooldownSec: 60,
		Severity:    "critical",
	}
	if err := st.CreateAlertRule(rule); err != nil {
		t.Fatalf("CreateAlertRule: %v", err)
	}

	cap := &captureBroadcaster{}
	notif := NewNotifier(st, nil, cap)
	eng := NewEngine(st, notif)
	ctx := context.Background()

	highSample := &store.MetricsSample{ServerID: srv.ID, CPUPct: 92}
	// t=100: first breach -> should NOT fire yet due to duration_sec=30
	if err := eng.Evaluate(ctx, srv, highSample, true, 100); err != nil {
		t.Fatal(err)
	}
	if len(cap.events) != 0 {
		t.Fatalf("expected 0 events before debounce, got %d", len(cap.events))
	}

	// t=135: breach persisted >= 30s -> should fire
	if err := eng.Evaluate(ctx, srv, highSample, true, 135); err != nil {
		t.Fatal(err)
	}
	if len(cap.events) != 1 || cap.events[0].Status != "firing" {
		t.Fatalf("expected 1 firing event, got %+v", cap.events)
	}

	// t=150: still firing within cooldown -> no duplicate notification
	if err := eng.Evaluate(ctx, srv, highSample, true, 150); err != nil {
		t.Fatal(err)
	}
	if len(cap.events) != 1 {
		t.Fatalf("expected cooldown to suppress duplicate notification, got %d", len(cap.events))
	}

	// t=200: metric recovers -> resolved event
	okSample := &store.MetricsSample{ServerID: srv.ID, CPUPct: 40}
	if err := eng.Evaluate(ctx, srv, okSample, true, 200); err != nil {
		t.Fatal(err)
	}
	// Overall disk_pct should evaluate sample.DiskPct (e.g. 82.19%) rather than a single partition (e.g. 96.9%)
	diskRule := store.AlertRule{
		ID:          "rule-disk",
		Name:        "High Disk",
		Enabled:     true,
		ScopeType:   "global",
		Metric:      "disk_pct",
		Operator:    ">",
		Threshold:   90,
		DurationSec: 0,
		CooldownSec: 60,
		Severity:    "critical",
	}
	if err := st.CreateAlertRule(diskRule); err != nil {
		t.Fatalf("CreateAlertRule disk: %v", err)
	}
	mixedDiskSample := &store.MetricsSample{
		ServerID: srv.ID,
		CPUPct:   40,
		DiskPct:  82.19,
		Disks: []store.DiskMount{
			{Mount: "C:", UsedPct: 78.38},
			{Mount: "D:", UsedPct: 96.9},
		},
	}
	if err := eng.Evaluate(ctx, srv, mixedDiskSample, true, 210); err != nil {
		t.Fatal(err)
	}
	if len(cap.events) != 2 {
		t.Fatalf("expected no false firing for aggregate DiskPct=82.19 <= 90, got %+v", cap.events)
	}
}
