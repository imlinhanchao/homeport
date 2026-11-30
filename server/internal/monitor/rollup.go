package monitor

import (
	"context"
	"fmt"
	"log"
	"time"

	"server-master/internal/store"
)

// RunRollup performs periodic 3-tier downsampling:
// - metrics_raw retained for 24 hours
// - metrics_5m retained for 7 days
// - metrics_1h retained for 30 days
func RunRollup(ctx context.Context, st *store.Store) {
	// Run an initial pass shortly after startup, then every 5 minutes
	timer := time.NewTimer(15 * time.Second)
	defer timer.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-timer.C:
			if err := ExecuteRollupPass(st, time.Now().Unix()); err != nil {
				log.Printf("metrics rollup error: %v", err)
			}
			timer.Reset(5 * time.Minute)
		}
	}
}

// ExecuteRollupPass runs one rollup & retention cleanup pass at reference timestamp nowSec.
func ExecuteRollupPass(st *store.Store, nowSec int64) error {
	// Roll up recent raw samples from the last 24h into 5-minute buckets
	if err := rollupBucket(st, "metrics_raw", "metrics_5m", 300, nowSec-24*3600); err != nil {
		return fmt.Errorf("rollup 5m: %w", err)
	}
	// Roll up recent 5m rollups from the last 7d into 1-hour buckets
	if err := rollupFromRollup(st, "metrics_5m", "metrics_1h", 3600, nowSec-7*24*3600); err != nil {
		return fmt.Errorf("rollup 1h: %w", err)
	}
	// Prune expired points
	if _, err := st.DB.Exec(`DELETE FROM metrics_raw WHERE ts < ?`, nowSec-24*3600); err != nil {
		return err
	}
	if _, err := st.DB.Exec(`DELETE FROM metrics_5m WHERE ts < ?`, nowSec-7*24*3600); err != nil {
		return err
	}
	if _, err := st.DB.Exec(`DELETE FROM metrics_1h WHERE ts < ?`, nowSec-30*24*3600); err != nil {
		return err
	}
	return nil
}

func rollupBucket(st *store.Store, src, dst string, bucketSec int64, sinceTS int64) error {
	q := fmt.Sprintf(`
		INSERT OR REPLACE INTO %s(
			server_id, ts, load1_avg, load1_max, cpu_avg, cpu_max, mem_avg, mem_max, disk_max,
			disk_read_avg, disk_write_avg, net_rx_avg, net_tx_avg, sample_count
		)
		SELECT
			server_id,
			(ts / %d) * %d AS bucket_ts,
			AVG(load1), MAX(load1),
			AVG(cpu_pct), MAX(cpu_pct),
			AVG(mem_pct), MAX(mem_pct),
			MAX(disk_pct),
			AVG(disk_read_bps), AVG(disk_write_bps),
			AVG(net_rx_bps), AVG(net_tx_bps),
			COUNT(1)
		FROM %s
		WHERE ts >= ?
		GROUP BY server_id, bucket_ts
	`, dst, bucketSec, bucketSec, src)
	_, err := st.DB.Exec(q, sinceTS)
	return err
}

func rollupFromRollup(st *store.Store, src, dst string, bucketSec int64, sinceTS int64) error {
	q := fmt.Sprintf(`
		INSERT OR REPLACE INTO %s(
			server_id, ts, load1_avg, load1_max, cpu_avg, cpu_max, mem_avg, mem_max, disk_max,
			disk_read_avg, disk_write_avg, net_rx_avg, net_tx_avg, sample_count
		)
		SELECT
			server_id,
			(ts / %d) * %d AS bucket_ts,
			AVG(load1_avg), MAX(load1_max),
			AVG(cpu_avg), MAX(cpu_max),
			AVG(mem_avg), MAX(mem_max),
			MAX(disk_max),
			AVG(disk_read_avg), AVG(disk_write_avg),
			AVG(net_rx_avg), AVG(net_tx_avg),
			SUM(sample_count)
		FROM %s
		WHERE ts >= ?
		GROUP BY server_id, bucket_ts
	`, dst, bucketSec, bucketSec, src)
	_, err := st.DB.Exec(q, sinceTS)
	return err
}
