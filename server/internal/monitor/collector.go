package monitor

import (
	"context"
	"strings"
	"sync"
	"time"

	"server-master/internal/sshpool"
	"server-master/internal/store"
)

// SampleHandler is invoked whenever a metrics sample is collected or a server status changes.
type SampleHandler func(srv store.Server, sample *store.MetricsSample, online bool)

// Collector periodically polls managed servers (Linux, macOS, Windows) over SSH without requiring any remote agent install.
type Collector struct {
	st        *store.Store
	pool      *sshpool.Pool
	onSample  SampleHandler
	mu        sync.Mutex
	prevState map[string]*RawCounters
	lastPoll  map[string]time.Time
	inFlight  map[string]bool
}

// NewCollector creates a Collector.
func NewCollector(st *store.Store, pool *sshpool.Pool, onSample SampleHandler) *Collector {
	return &Collector{
		st:        st,
		pool:      pool,
		onSample:  onSample,
		prevState: make(map[string]*RawCounters),
		lastPoll:  make(map[string]time.Time),
		inFlight:  make(map[string]bool),
	}
}

// Start runs the polling loop until ctx is canceled.
func (c *Collector) Start(ctx context.Context) {
	ticker := time.NewTicker(3 * time.Second)
	defer ticker.Stop()

	c.tick(ctx)
	for {
		select {
		case <-ctx.Done():
			return
		case <-ticker.C:
			c.tick(ctx)
		}
	}
}

func (c *Collector) tick(ctx context.Context) {
	servers, err := c.st.ListServers()
	if err != nil {
		return
	}
	now := time.Now()
	for _, srv := range servers {
		interval := time.Duration(srv.PollIntervalSec) * time.Second
		if interval < 5*time.Second {
			interval = 15 * time.Second
		}
		c.mu.Lock()
		last := c.lastPoll[srv.ID]
		busy := c.inFlight[srv.ID]
		if busy || (!last.IsZero() && now.Sub(last) < interval) {
			c.mu.Unlock()
			continue
		}
		c.inFlight[srv.ID] = true
		c.lastPoll[srv.ID] = now
		c.mu.Unlock()

		go func(s store.Server) {
			defer func() {
				c.mu.Lock()
				delete(c.inFlight, s.ID)
				c.mu.Unlock()
			}()
			_, _ = c.CollectOnce(ctx, s)
		}(srv)
	}
}

// CollectOnce executes one SSH probe against a server, persists the sample, and triggers alert/WS callbacks.
func (c *Collector) CollectOnce(ctx context.Context, srv store.Server) (*store.MetricsSample, error) {
	osKind := store.EffectiveOSType(srv)
	var res *sshpool.ExecResult
	var err error
	if osKind == "windows" {
		res, err = c.pool.RunCommand(ctx, srv.ID, WindowsProbeCommand(), 15*time.Second, false)
	} else {
		res, err = c.pool.RunCommand(ctx, srv.ID, CompositeProbeCommand, 12*time.Second, false)
		if osKind == "auto" && (err != nil || res == nil || res.ExitCode != 0 || !strings.Contains(res.Output, "===OSTYPE===")) {
			// Fallback to Windows PowerShell probe when POSIX sh is unavailable (e.g. Windows OpenSSH).
			if winRes, winErr := c.pool.RunCommand(ctx, srv.ID, WindowsProbeCommand(), 15*time.Second, false); winErr == nil && winRes != nil && winRes.ExitCode == 0 {
				res = winRes
				err = nil
			}
		}
	}
	now := time.Now().Unix()
	if err != nil || res == nil || res.ExitCode != 0 {
		_ = c.st.UpdateServerStatus(srv.ID, "offline", srv.LastSeenAt, "", "", "", 0)
		srv.Status = "offline"
		if c.onSample != nil {
			c.onSample(srv, nil, false)
		}
		if err != nil {
			return nil, err
		}
		return nil, context.DeadlineExceeded
	}

	c.mu.Lock()
	prev := c.prevState[srv.ID]
	c.mu.Unlock()

	parsed := ParseCompositeOutput(srv.ID, now, res.Output, prev)

	c.mu.Lock()
	c.prevState[srv.ID] = &parsed.Counters
	c.mu.Unlock()

	_ = c.st.InsertMetricsRaw(parsed.Sample)
	_ = c.st.UpdateServerStatus(srv.ID, "online", now, parsed.OSInfo, parsed.KernelInfo, parsed.CPUModel, parsed.CPUCores)
	srv.Status = "online"
	srv.LastSeenAt = now
	if parsed.OSInfo != "" {
		srv.OSInfo = parsed.OSInfo
	}
	if parsed.KernelInfo != "" {
		srv.KernelInfo = parsed.KernelInfo
	}
	if parsed.CPUModel != "" {
		srv.CPUModel = parsed.CPUModel
	}
	if parsed.CPUCores > 0 {
		srv.CPUCores = parsed.CPUCores
	}

	if c.onSample != nil {
		c.onSample(srv, &parsed.Sample, true)
	}
	return &parsed.Sample, nil
}

// IngestProbeSample accepts a pushed sample from an optional future probe endpoint.
func (c *Collector) IngestProbeSample(srv store.Server, sample store.MetricsSample) error {
	if sample.TS == 0 {
		sample.TS = time.Now().Unix()
	}
	sample.ServerID = srv.ID
	if err := c.st.InsertMetricsRaw(sample); err != nil {
		return err
	}
	_ = c.st.UpdateServerStatus(srv.ID, "online", sample.TS, srv.OSInfo, srv.KernelInfo, srv.CPUModel, srv.CPUCores)
	srv.Status = "online"
	srv.LastSeenAt = sample.TS
	if c.onSample != nil {
		c.onSample(srv, &sample, true)
	}
	return nil
}
