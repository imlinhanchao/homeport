package monitor

import (
	"math"
	"strconv"
	"strings"

	"server-master/internal/store"
)

// CompositeProbeCommand runs a single read-only SSH command to snapshot Linux load, CPU, memory, disks, IO, net, and OS metadata.
const CompositeProbeCommand = `LC_ALL=C sh -c '
echo "===LOAD==="; cat /proc/loadavg 2>/dev/null
echo "===UPTIME==="; cat /proc/uptime 2>/dev/null
echo "===STAT==="; head -n 1 /proc/stat 2>/dev/null
echo "===MEM==="; grep -E "^(MemTotal|MemAvailable|MemFree|Buffers|Cached|SwapTotal|SwapFree):" /proc/meminfo 2>/dev/null
echo "===DISK==="; df -B1 -P -x tmpfs -x devtmpfs -x squashfs -x overlay 2>/dev/null | tail -n +2
echo "===DISKIO==="; cat /proc/diskstats 2>/dev/null
echo "===NET==="; tail -n +3 /proc/net/dev 2>/dev/null
echo "===INFO==="
uname -r 2>/dev/null
nproc 2>/dev/null || grep -c ^processor /proc/cpuinfo 2>/dev/null
grep -m1 "model name" /proc/cpuinfo 2>/dev/null | cut -d: -f2-
if [ -f /etc/os-release ]; then . /etc/os-release 2>/dev/null; echo "$PRETTY_NAME"; else uname -s; fi
'`

// RawCounters holds cumulative monotonic kernel counters used to compute delta rates between two samples.
type RawCounters struct {
	TS            int64
	CPUTotal      uint64
	CPUIdle       uint64
	DiskReadSects uint64
	DiskWriteSects uint64
	NetRxBytes    uint64
	NetTxBytes    uint64
}

// ParsedProbe holds parsed metrics, raw delta counters, and host metadata.
type ParsedProbe struct {
	Sample     store.MetricsSample
	Counters   RawCounters
	OSInfo     string
	KernelInfo string
	CPUModel   string
	CPUCores   int
}

// ParseCompositeOutput parses the output of CompositeProbeCommand into a MetricsSample and RawCounters.
func ParseCompositeOutput(serverID string, ts int64, raw string, prev *RawCounters) *ParsedProbe {
	sections := splitSections(raw)
	out := &ParsedProbe{
		Sample: store.MetricsSample{
			ServerID: serverID,
			TS:       ts,
			Disks:    []store.DiskMount{},
		},
		Counters: RawCounters{TS: ts},
	}

	// 1. Loadavg
	if line := firstNonEmptyLine(sections["LOAD"]); line != "" {
		fields := strings.Fields(line)
		if len(fields) >= 3 {
			out.Sample.Load1, _ = strconv.ParseFloat(fields[0], 64)
			out.Sample.Load5, _ = strconv.ParseFloat(fields[1], 64)
			out.Sample.Load15, _ = strconv.ParseFloat(fields[2], 64)
		}
	}

	// 2. Uptime
	if line := firstNonEmptyLine(sections["UPTIME"]); line != "" {
		fields := strings.Fields(line)
		if len(fields) >= 1 {
			if up, err := strconv.ParseFloat(fields[0], 64); err == nil && up >= 0 {
				out.Sample.UptimeSec = uint64(up)
			}
		}
	}

	// 3. CPU /proc/stat
	if line := firstNonEmptyLine(sections["STAT"]); line != "" {
		fields := strings.Fields(line)
		if len(fields) >= 5 && fields[0] == "cpu" {
			var total, idle uint64
			for i := 1; i < len(fields); i++ {
				v, _ := strconv.ParseUint(fields[i], 10, 64)
				total += v
				if i == 4 || i == 5 { // idle + iowait
					idle += v
				}
			}
			out.Counters.CPUTotal = total
			out.Counters.CPUIdle = idle
			if prev != nil && total > prev.CPUTotal {
				dt := total - prev.CPUTotal
				di := uint64(0)
				if idle >= prev.CPUIdle {
					di = idle - prev.CPUIdle
				}
				if dt > 0 {
					pct := (float64(dt-di) / float64(dt)) * 100.0
					out.Sample.CPUPct = round2(clamp(pct, 0, 100))
				}
			}
		}
	}

	// 4. Memory /proc/meminfo (values in kB)
	memVals := map[string]uint64{}
	for _, line := range strings.Split(sections["MEM"], "\n") {
		fields := strings.Fields(line)
		if len(fields) >= 2 {
			k := strings.TrimSuffix(fields[0], ":")
			v, _ := strconv.ParseUint(fields[1], 10, 64)
			memVals[k] = v * 1024
		}
	}
	memTotal := memVals["MemTotal"]
	memAvail := memVals["MemAvailable"]
	if memAvail == 0 && memTotal > 0 {
		memAvail = memVals["MemFree"] + memVals["Buffers"] + memVals["Cached"]
	}
	var memUsed uint64
	if memTotal > memAvail {
		memUsed = memTotal - memAvail
	}
	out.Sample.MemTotal = memTotal
	out.Sample.MemUsed = memUsed
	if memTotal > 0 {
		out.Sample.MemPct = round2(float64(memUsed) / float64(memTotal) * 100.0)
	}
	swapTotal := memVals["SwapTotal"]
	var swapUsed uint64
	if swapTotal > memVals["SwapFree"] {
		swapUsed = swapTotal - memVals["SwapFree"]
	}
	out.Sample.SwapTotal = swapTotal
	out.Sample.SwapUsed = swapUsed

	// 5. Disks (df -B1 -P)
	seenFS := map[string]bool{}
	var diskTotalSum, diskUsedSum uint64
	for _, line := range strings.Split(sections["DISK"], "\n") {
		fields := strings.Fields(line)
		if len(fields) < 6 {
			continue
		}
		fs := fields[0]
		if !strings.HasPrefix(fs, "/") {
			continue
		}
		totalB, err1 := strconv.ParseUint(fields[1], 10, 64)
		usedB, err2 := strconv.ParseUint(fields[2], 10, 64)
		availB, err3 := strconv.ParseUint(fields[3], 10, 64)
		if err1 != nil || err2 != nil || err3 != nil || totalB == 0 {
			continue
		}
		mount := strings.Join(fields[5:], " ")
		usedPct := round2(float64(usedB) / float64(usedB+availB) * 100.0)
		if usedB+availB == 0 {
			usedPct = round2(float64(usedB) / float64(totalB) * 100.0)
		}
		out.Sample.Disks = append(out.Sample.Disks, store.DiskMount{
			Mount:      mount,
			Filesystem: fs,
			TotalBytes: totalB,
			UsedBytes:  usedB,
			UsedPct:    usedPct,
		})
		if !seenFS[fs] {
			seenFS[fs] = true
			diskTotalSum += totalB
			diskUsedSum += usedB
		}
	}
	out.Sample.DiskTotal = diskTotalSum
	out.Sample.DiskUsed = diskUsedSum
	if diskTotalSum > 0 {
		out.Sample.DiskPct = round2(float64(diskUsedSum) / float64(diskTotalSum) * 100.0)
	}

	// 6. Disk IO (/proc/diskstats) - aggregate whole disks (sdX, vdX, nvmeXnY, xvdX) avoiding double counting partitions
	var readSects, writeSects uint64
	for _, line := range strings.Split(sections["DISKIO"], "\n") {
		fields := strings.Fields(line)
		if len(fields) < 14 {
			continue
		}
		dev := fields[2]
		if !isWholeBlockDevice(dev) {
			continue
		}
		rs, _ := strconv.ParseUint(fields[5], 10, 64)
		ws, _ := strconv.ParseUint(fields[9], 10, 64)
		readSects += rs
		writeSects += ws
	}
	out.Counters.DiskReadSects = readSects
	out.Counters.DiskWriteSects = writeSects

	// 7. Network (/proc/net/dev)
	var rxBytes, txBytes uint64
	for _, line := range strings.Split(sections["NET"], "\n") {
		parts := strings.SplitN(line, ":", 2)
		if len(parts) != 2 {
			continue
		}
		iface := strings.TrimSpace(parts[0])
		if iface == "lo" || strings.HasPrefix(iface, "veth") || strings.HasPrefix(iface, "docker") {
			continue
		}
		fields := strings.Fields(parts[1])
		if len(fields) < 9 {
			continue
		}
		rx, _ := strconv.ParseUint(fields[0], 10, 64)
		tx, _ := strconv.ParseUint(fields[8], 10, 64)
		rxBytes += rx
		txBytes += tx
	}
	out.Counters.NetRxBytes = rxBytes
	out.Counters.NetTxBytes = txBytes
	out.Sample.NetRxTotal = rxBytes
	out.Sample.NetTxTotal = txBytes

	if prev != nil && ts > prev.TS {
		dt := float64(ts - prev.TS)
		if readSects >= prev.DiskReadSects {
			out.Sample.DiskReadBPS = round2(float64(readSects-prev.DiskReadSects) * 512.0 / dt)
		}
		if writeSects >= prev.DiskWriteSects {
			out.Sample.DiskWriteBPS = round2(float64(writeSects-prev.DiskWriteSects) * 512.0 / dt)
		}
		if rxBytes >= prev.NetRxBytes {
			out.Sample.NetRxBPS = round2(float64(rxBytes-prev.NetRxBytes) / dt)
		}
		if txBytes >= prev.NetTxBytes {
			out.Sample.NetTxBPS = round2(float64(txBytes-prev.NetTxBytes) / dt)
		}
	}

	// 8. OS / Kernel / CPU Info
	infoLines := splitNonEmptyLines(sections["INFO"])
	if len(infoLines) >= 1 {
		out.KernelInfo = infoLines[0]
	}
	if len(infoLines) >= 2 {
		out.CPUCores, _ = strconv.Atoi(infoLines[1])
	}
	if len(infoLines) >= 3 {
		out.CPUModel = strings.TrimSpace(infoLines[2])
	}
	if len(infoLines) >= 4 {
		out.OSInfo = strings.TrimSpace(infoLines[3])
	}

	return out
}

func splitSections(raw string) map[string]string {
	res := make(map[string]string)
	var cur string
	var sb strings.Builder
	for _, line := range strings.Split(strings.ReplaceAll(raw, "\r\n", "\n"), "\n") {
		trim := strings.TrimSpace(line)
		if strings.HasPrefix(trim, "===") && strings.HasSuffix(trim, "===") && len(trim) > 6 {
			if cur != "" {
				res[cur] = sb.String()
			}
			cur = strings.TrimSuffix(strings.TrimPrefix(trim, "==="), "===")
			sb.Reset()
			continue
		}
		if cur != "" {
			sb.WriteString(line)
			sb.WriteByte('\n')
		}
	}
	if cur != "" {
		res[cur] = sb.String()
	}
	return res
}

func firstNonEmptyLine(s string) string {
	for _, l := range strings.Split(s, "\n") {
		t := strings.TrimSpace(l)
		if t != "" {
			return t
		}
	}
	return ""
}

func splitNonEmptyLines(s string) []string {
	var out []string
	for _, l := range strings.Split(s, "\n") {
		t := strings.TrimSpace(l)
		if t != "" {
			out = append(out, t)
		}
	}
	return out
}

func isWholeBlockDevice(dev string) bool {
	if strings.HasPrefix(dev, "loop") || strings.HasPrefix(dev, "ram") || strings.HasPrefix(dev, "dm-") {
		return false
	}
	if strings.HasPrefix(dev, "nvme") {
		// nvme0n1 is whole disk; nvme0n1p1 is partition
		return !strings.Contains(dev, "p") || strings.IndexByte(dev, 'p') < strings.IndexByte(dev, 'n')
	}
	// sdX, vdX, xvdX, hdX without trailing digits
	last := dev[len(dev)-1]
	return last < '0' || last > '9'
}

func round2(v float64) float64 {
	return math.Round(v*100) / 100
}

func clamp(v, lo, hi float64) float64 {
	if v < lo {
		return lo
	}
	if v > hi {
		return hi
	}
	return v
}
