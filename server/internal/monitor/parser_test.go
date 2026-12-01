package monitor

import (
	"os/exec"
	"runtime"
	"strings"
	"testing"
)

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
/dev/loop0 28296192 27000000 1296192 96% /tmp/SynologyAuthService
/dev/sdb1 214748364800 21474836480 193273528320 10% /data/@appdata/ContainerManager/all_shares/docker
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
	// Verify CompositeProbeCommand executes cleanly under local sh without quoting errors
	if runtime.GOOS == "linux" {
		out, err := exec.Command("sh", "-c", CompositeProbeCommand).CombinedOutput()
		if err != nil {
			t.Fatalf("CompositeProbeCommand sh execution failed: %v\n%s", err, string(out))
		}
		pLocal := ParseCompositeOutput("local", 2000, string(out), nil)
		if len(pLocal.Sample.Disks) == 0 || pLocal.Sample.MemTotal == 0 {
			t.Fatalf("expected non-empty local disk and mem metrics, got %+v", pLocal.Sample)
		}
	}
}

func TestParseDarwinCompositeOutput(t *testing.T) {
	raw1 := `===OSTYPE===
Darwin
===LOAD===
1.75 1.40 1.25
===UPTIME_DARWIN===
{ sec = 1700000000, usec = 0 } Tue Nov 14 22:13:20 2023
1700086400
===CPU_DARWIN===
CPU usage: 12.50% user, 7.50% sys, 80.00% idle
===MEM_DARWIN===
17179869184
Mach Virtual Memory Statistics: (page size of 16384 bytes)
Pages free:                                12000.
Pages active:                             300000.
Pages inactive:                           200000.
Pages speculative:                          5000.
Pages throttled:                               0.
Pages wired down:                         150000.
Pages occupied by compressor:              74288.
vm.swapusage: total = 2048.00M  used = 512.00M  free = 1536.00M  (encrypted)
===DISK_DARWIN===
/dev/disk3s1s1 482797652 10000000 200000000 5% /
/dev/disk3s5   482797652 250000000 200000000 56% /System/Volumes/Data
/dev/disk3s3   482797652 1486180 200000000 1% /Volumes/Recovery
/dev/disk5s1   18622464 18074320 548144 98% /private/var/run/com.apple.security.cryptexd/mnt/com.apple.iPhoneOS.SimulatorRuntime
===PURGE_DARWIN===
300000000000
===DISKIO_DARWIN===
    "Statistics" = {"Bytes (Read)"=1048576,"Bytes (Write)"=2097152}
===NET_DARWIN===
en0   1500  <Link#1>   aa:bb:cc:dd:ee:ff    100     0   500000    200     0   250000     0
lo0   16384 <Link#2>                         999     0   999999    999     0   999999     0
===INFO===
24.1.0
10
Apple M3 Pro
macOS 15.1 (arm64)
`
	p1 := ParseCompositeOutput("mac-1", 1000, raw1, nil)
	if p1.Sample.CPUPct != 20.0 {
		t.Fatalf("expected 20%% cpu on darwin, got %v", p1.Sample.CPUPct)
	}
	if p1.Sample.Load1 != 1.75 || p1.Sample.UptimeSec != 86400 {
		t.Fatalf("unexpected load/uptime: %+v", p1.Sample)
	}
	if p1.Sample.MemPct != 50.0 {
		t.Fatalf("expected 50%% mem on 16GB/16384B page mac, got %v (used=%d total=%d)", p1.Sample.MemPct, p1.Sample.MemUsed, p1.Sample.MemTotal)
	}
	if len(p1.Sample.Disks) != 1 || p1.Sample.Disks[0].Mount != "/" {
		t.Fatalf("expected 1 APFS root volume excluding /System/Volumes/*, /Volumes/Recovery, and Simulator cryptex mounts, got %+v", p1.Sample.Disks)
	}
	if p1.Sample.DiskPct < 39.0 || p1.Sample.DiskPct > 40.0 {
		t.Fatalf("expected purgeable-adjusted APFS usage ~39.32%%, got %v", p1.Sample.DiskPct)
	}
	if p1.OSInfo != "macOS 15.1 (arm64)" || p1.CPUCores != 10 {
		t.Fatalf("unexpected macOS info: os=%q cores=%d", p1.OSInfo, p1.CPUCores)
	}

	raw2 := strings.ReplaceAll(raw1, `1048576,"Bytes (Write)"=2097152`, `1150976,"Bytes (Write)"=2301952`)
	raw2 = strings.ReplaceAll(raw2, `500000    200     0   250000`, `550000    200     0   280000`)
	p2 := ParseCompositeOutput("mac-1", 1010, raw2, &p1.Counters)
	if p2.Sample.NetRxBPS != 5000.0 || p2.Sample.NetTxBPS != 3000.0 {
		t.Fatalf("unexpected darwin net bps: rx=%v tx=%v", p2.Sample.NetRxBPS, p2.Sample.NetTxBPS)
	}
	if p2.Sample.DiskReadBPS != 10240.0 || p2.Sample.DiskWriteBPS != 20480.0 {
		t.Fatalf("unexpected darwin disk bps: r=%v w=%v", p2.Sample.DiskReadBPS, p2.Sample.DiskWriteBPS)
	}
}

func TestParseWindowsCompositeOutput(t *testing.T) {
	if cmd := WindowsProbeCommand(); !strings.HasPrefix(cmd, "powershell -NoProfile -NonInteractive -EncodedCommand ") {
		t.Fatalf("unexpected WindowsProbeCommand prefix: %s", cmd)
	}

	raw1 := `===OSTYPE===
Windows
===WIN_SYS===
32.5|2|43200|17179869184|8589934592|2147483648|1073741824
===WIN_DISK===
C:|NTFS|214748364800|107374182400
D:|NTFS|429496729600|322122547200
===WIN_NET===
1000000|500000
===WIN_DISKIO===
2000000|1000000
===INFO===
10.0.22631
16
AMD Ryzen 7 7840HS
Microsoft Windows 11 Pro (64-bit)
`
	p1 := ParseCompositeOutput("win-1", 2000, raw1, nil)
	if p1.Sample.CPUPct != 32.5 || p1.Sample.MemPct != 50.0 || p1.Sample.UptimeSec != 43200 {
		t.Fatalf("unexpected windows sys sample: %+v", p1.Sample)
	}
	if len(p1.Sample.Disks) != 2 || p1.Sample.Disks[0].Mount != "C:" {
		t.Fatalf("unexpected windows disks: %+v", p1.Sample.Disks)
	}
	if p1.OSInfo != "Microsoft Windows 11 Pro (64-bit)" || p1.CPUCores != 16 {
		t.Fatalf("unexpected windows info: os=%q cores=%d", p1.OSInfo, p1.CPUCores)
	}

	raw2 := strings.ReplaceAll(raw1, "1000000|500000", "1100000|550000")
	raw2 = strings.ReplaceAll(raw2, "2000000|1000000", "2204800|1102400")
	p2 := ParseCompositeOutput("win-1", 2010, raw2, &p1.Counters)
	if p2.Sample.NetRxBPS != 10000.0 || p2.Sample.NetTxBPS != 5000.0 {
		t.Fatalf("unexpected windows net bps: rx=%v tx=%v", p2.Sample.NetRxBPS, p2.Sample.NetTxBPS)
	}
	if p2.Sample.DiskReadBPS != 20480.0 || p2.Sample.DiskWriteBPS != 10240.0 {
		t.Fatalf("unexpected windows disk bps: r=%v w=%v", p2.Sample.DiskReadBPS, p2.Sample.DiskWriteBPS)
	}
}
