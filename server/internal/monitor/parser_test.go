package monitor

import "testing"

func TestParseCompositeOutput(t *testing.T) {
	raw1 := `===LOAD===
0.42 0.35 0.28 1/245 12345
===UPTIME===
86400.50 172800.00
===STAT===
cpu  1000 100 500 8400 0 0 0 0 0 0
===MEM===
MemTotal:       16384000 kB
MemFree:         2000000 kB
MemAvailable:    8192000 kB
Buffers:          500000 kB
Cached:          5000000 kB
SwapTotal:       2097152 kB
SwapFree:        1048576 kB
===DISK===
/dev/sda1 107374182400 42949672960 64424509440 40% /
/dev/sdb1 214748364800 21474836480 193273528320 10% /data
===DISKIO===
   8       0 sda 100 0 2000 10 50 0 1000 5 0 0 0
   8       1 sda1 100 0 2000 10 50 0 1000 5 0 0 0
===NET===
    lo: 1000 10 0 0 0 0 0 0 1000 10 0 0 0 0 0 0
  eth0: 100000 100 0 0 0 0 0 0 50000 50 0 0 0 0 0 0
===INFO===
6.8.0-45-generic
8
AMD EPYC 7763 64-Core Processor
Ubuntu 24.04.1 LTS
`

	p1 := ParseCompositeOutput("srv-1", 1000, raw1, nil)
	if p1.Sample.Load1 != 0.42 || p1.Sample.Load5 != 0.35 {
		t.Fatalf("unexpected load: %+v", p1.Sample)
	}
	if p1.Sample.MemPct != 50.0 {
		t.Fatalf("expected 50%% mem, got %v", p1.Sample.MemPct)
	}
	if len(p1.Sample.Disks) != 2 {
		t.Fatalf("expected 2 disk mounts, got %d", len(p1.Sample.Disks))
	}
	if p1.OSInfo != "Ubuntu 24.04.1 LTS" || p1.CPUCores != 8 {
		t.Fatalf("unexpected info: os=%q cores=%d", p1.OSInfo, p1.CPUCores)
	}

	raw2 := `===LOAD===
1.20 0.80 0.50 2/250 12346
===UPTIME===
86410.50 172810.00
===STAT===
cpu  1500 100 700 8700 0 0 0 0 0 0
===MEM===
MemTotal:       16384000 kB
MemAvailable:    4096000 kB
SwapTotal:       2097152 kB
SwapFree:        1048576 kB
===DISK===
/dev/sda1 107374182400 42949672960 64424509440 40% /
===DISKIO===
   8       0 sda 110 0 2100 10 60 0 1200 5 0 0 0
===NET===
  eth0: 110000 110 0 0 0 0 0 0 70000 60 0 0 0 0 0 0
===INFO===
6.8.0-45-generic
8
AMD EPYC 7763 64-Core Processor
Ubuntu 24.04.1 LTS
`
	p2 := ParseCompositeOutput("srv-1", 1010, raw2, &p1.Counters)
	// Total CPU delta = (1500+100+700+8700) - (1000+100+500+8400) = 11000 - 10000 = 1000; idle delta = 8700 - 8400 = 300 -> 70%
	if p2.Sample.CPUPct != 70.0 {
		t.Fatalf("expected 70%% cpu, got %v", p2.Sample.CPUPct)
	}
	if p2.Sample.NetRxBPS != 1000.0 || p2.Sample.NetTxBPS != 2000.0 {
		t.Fatalf("unexpected net bps: rx=%v tx=%v", p2.Sample.NetRxBPS, p2.Sample.NetTxBPS)
	}
	// Disk IO: +100 read sectors * 512 / 10s = 5120 B/s; +200 write sectors * 512 / 10s = 10240 B/s
	if p2.Sample.DiskReadBPS != 5120.0 || p2.Sample.DiskWriteBPS != 10240.0 {
		t.Fatalf("unexpected disk bps: r=%v w=%v", p2.Sample.DiskReadBPS, p2.Sample.DiskWriteBPS)
	}
}
