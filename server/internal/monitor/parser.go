package monitor

import (
	"encoding/base64"
	"encoding/binary"
	"math"
	"regexp"
	"strconv"
	"strings"
	"unicode/utf16"

	"server-master/internal/store"
)

// CompositeProbeCommand runs a single read-only SSH command supporting both Linux (/proc) and macOS (Darwin).
const CompositeProbeCommand = `LC_ALL=C sh -c '
OS=$(uname -s 2>/dev/null)
echo "===OSTYPE==="
echo "$OS"
if [ "$OS" = "Darwin" ]; then
  echo "===LOAD==="; sysctl -n vm.loadavg 2>/dev/null | tr -d "{}"
  echo "===UPTIME_DARWIN==="; sysctl -n kern.boottime 2>/dev/null; date +%s
  echo "===CPU_DARWIN==="; top -l 1 -n 0 2>/dev/null | grep "CPU usage:" | head -n 1
  echo "===MEM_DARWIN==="; sysctl -n hw.memsize 2>/dev/null; vm_stat 2>/dev/null; sysctl -n vm.swapusage 2>/dev/null
  echo "===DISK_DARWIN==="; df -k -P 2>/dev/null | tail -n +2
  echo "===PURGE_DARWIN==="; /usr/bin/osascript -l JavaScript -e "ObjC.import(\"Foundation\"); var v=Ref(); \$.NSURL.fileURLWithPath(\"/\").getResourceValueForKeyError(v, \$.NSURLVolumeAvailableCapacityForImportantUsageKey, null); v[0] ? ObjC.unwrap(v[0]) : \"\"" 2>/dev/null || true
  echo "===DISKIO_DARWIN==="; ioreg -c IOBlockStorageDriver -r -w 0 2>/dev/null | grep "\"Statistics\""
  echo "===NET_DARWIN==="; netstat -ibn 2>/dev/null
  echo "===INFO==="
  uname -r 2>/dev/null
  sysctl -n hw.logicalcpu 2>/dev/null || getconf _NPROCESSORS_ONLN 2>/dev/null
  sysctl -n machdep.cpu.brand_string 2>/dev/null || uname -m 2>/dev/null
  printf "macOS %s (%s)\n" "$(sw_vers -productVersion 2>/dev/null)" "$(uname -m 2>/dev/null)"
else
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
fi
'`

const windowsProbeScript = `$ProgressPreference='SilentlyContinue'
[Console]::OutputEncoding=[System.Text.Encoding]::UTF8
Write-Output '===OSTYPE==='
Write-Output 'Windows'
$os = Get-CimInstance Win32_OperatingSystem
$cpu = @(Get-CimInstance Win32_Processor)
$cores = ($cpu | Measure-Object -Property NumberOfLogicalProcessors -Sum).Sum
$load = ($cpu | Measure-Object -Property LoadPercentage -Average).Average
if ($null -eq $load) { $load = 0 }
$perfSys = Get-CimInstance Win32_PerfRawData_PerfOS_System -ErrorAction SilentlyContinue
$qlen = if ($perfSys) { [double]$perfSys.ProcessorQueueLength } else { 0 }
$uptime = [uint64]((Get-Date) - $os.LastBootUpTime).TotalSeconds
$memTotal = [uint64]$os.TotalVisibleMemorySize * 1024
$memFree = [uint64]$os.FreePhysicalMemory * 1024
$pf = @(Get-CimInstance Win32_PageFileUsage -ErrorAction SilentlyContinue)
$swapTotal = 0; $swapUsed = 0
foreach ($p in $pf) {
  $swapTotal += [uint64]$p.AllocatedBaseSize * 1048576
  $swapUsed += [uint64]$p.CurrentUsage * 1048576
}
$swapFree = if ($swapTotal -gt $swapUsed) { $swapTotal - $swapUsed } else { 0 }
Write-Output '===WIN_SYS==='
Write-Output ("{0}|{1}|{2}|{3}|{4}|{5}|{6}" -f $load, $qlen, $uptime, $memTotal, $memFree, $swapTotal, $swapFree)
Write-Output '===WIN_DISK==='
Get-CimInstance Win32_LogicalDisk -Filter "DriveType=3" | ForEach-Object {
  if ($_.Size -gt 0) {
    Write-Output ("{0}|{1}|{2}|{3}" -f $_.DeviceID, $_.FileSystem, [uint64]$_.Size, [uint64]$_.FreeSpace)
  }
}
Write-Output '===WIN_NET==='
$rx = 0; $tx = 0
Get-CimInstance Win32_PerfRawData_Tcpip_NetworkInterface -ErrorAction SilentlyContinue | ForEach-Object {
  if ($_.Name -notmatch 'Loopback|isatap|Teredo') {
    $rx += [uint64]$_.BytesReceivedPersec
    $tx += [uint64]$_.BytesSentPersec
  }
}
Write-Output ("{0}|{1}" -f $rx, $tx)
Write-Output '===WIN_DISKIO==='
$dr = 0; $dw = 0
Get-CimInstance Win32_PerfRawData_PerfDisk_PhysicalDisk -Filter "Name='_Total'" -ErrorAction SilentlyContinue | ForEach-Object {
  $dr += [uint64]$_.DiskReadBytesPersec
  $dw += [uint64]$_.DiskWriteBytesPersec
}
Write-Output ("{0}|{1}" -f $dr, $dw)
Write-Output '===INFO==='
Write-Output $os.Version
Write-Output ([int]$cores)
Write-Output ($cpu | Select-Object -First 1 -ExpandProperty Name)
Write-Output ("{0} ({1})" -f $os.Caption.Trim(), $os.OSArchitecture)
`

var encodedWindowsProbeCmd = buildWindowsProbeCmd()

func buildWindowsProbeCmd() string {
	u16 := utf16.Encode([]rune(windowsProbeScript))
	buf := make([]byte, len(u16)*2)
	for i, v := range u16 {
		binary.LittleEndian.PutUint16(buf[i*2:], v)
	}
	return "powershell -NoProfile -NonInteractive -EncodedCommand " + base64.StdEncoding.EncodeToString(buf)
}

// WindowsProbeCommand returns the PowerShell -EncodedCommand probe for Windows OpenSSH hosts.
func WindowsProbeCommand() string {
	return encodedWindowsProbeCmd
}

// RawCounters holds cumulative monotonic kernel counters used to compute delta rates between two samples.
type RawCounters struct {
	TS             int64
	CPUTotal       uint64
	CPUIdle        uint64
	DiskReadSects  uint64
	DiskWriteSects uint64
	DiskReadBytes  uint64
	DiskWriteBytes uint64
	NetRxBytes     uint64
	NetTxBytes     uint64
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

// ParseCompositeOutput parses Linux, macOS (Darwin), or Windows probe output into a MetricsSample and RawCounters.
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

	osType := strings.ToLower(strings.TrimSpace(sections["OSTYPE"]))
	switch {
	case osType == "darwin":
		parseDarwinProbe(sections, ts, prev, out)
	case osType == "windows" || sections["WIN_SYS"] != "":
		parseWindowsProbe(sections, ts, prev, out)
	default:
		parseLinuxProbe(sections, ts, prev, out)
	}
	return out
}

func parseLinuxProbe(sections map[string]string, ts int64, prev *RawCounters, out *ParsedProbe) {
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

	// 5. Disks (df -B1 -P) - skip loop/ram/ephemeral mounts and deduplicate bind mounts by device
	diskByFS := map[string]int{}
	var diskTotalSum, diskUsedSum uint64
	for _, line := range strings.Split(sections["DISK"], "\n") {
		fields := strings.Fields(line)
		if len(fields) < 6 {
			continue
		}
		fs := fields[0]
		if !strings.HasPrefix(fs, "/") || strings.HasPrefix(fs, "/dev/loop") || strings.HasPrefix(fs, "/dev/ram") {
			continue
		}
		totalB, err1 := strconv.ParseUint(fields[1], 10, 64)
		usedB, err2 := strconv.ParseUint(fields[2], 10, 64)
		availB, err3 := strconv.ParseUint(fields[3], 10, 64)
		if err1 != nil || err2 != nil || err3 != nil || totalB == 0 {
			continue
		}
		mount := strings.Join(fields[5:], " ")
		if shouldSkipLinuxMount(mount) {
			continue
		}
		usedPct := round2(float64(usedB) / float64(usedB+availB) * 100.0)
		if usedB+availB == 0 {
			usedPct = round2(float64(usedB) / float64(totalB) * 100.0)
		}
		entry := store.DiskMount{
			Mount:      mount,
			Filesystem: fs,
			TotalBytes: totalB,
			UsedBytes:  usedB,
			UsedPct:    usedPct,
		}
		if idx, exists := diskByFS[fs]; exists {
			if len(mount) < len(out.Sample.Disks[idx].Mount) {
				out.Sample.Disks[idx] = entry
			}
			continue
		}
		diskByFS[fs] = len(out.Sample.Disks)
		out.Sample.Disks = append(out.Sample.Disks, entry)
		diskTotalSum += totalB
		diskUsedSum += usedB
	}
	out.Sample.DiskTotal = diskTotalSum
	out.Sample.DiskUsed = diskUsedSum
	if diskTotalSum > 0 {
		out.Sample.DiskPct = round2(float64(diskUsedSum) / float64(diskTotalSum) * 100.0)
	}

	// 6. Disk IO (/proc/diskstats)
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

	parseCommonInfo(sections["INFO"], out)
}

var (
	reDarwinBootTime  = regexp.MustCompile(`sec\s*=\s*(\d+)`)
	reDarwinCPUIdle   = regexp.MustCompile(`([\d.]+)%\s*idle`)
	reDarwinPageSize  = regexp.MustCompile(`page size of (\d+) bytes`)
	reDarwinSwapTotal = regexp.MustCompile(`total\s*=\s*([\d.]+)([KMGTP])?`)
	reDarwinSwapUsed  = regexp.MustCompile(`used\s*=\s*([\d.]+)([KMGTP])?`)
	reIORegRead       = regexp.MustCompile(`"Bytes \(Read\)"=(\d+)`)
	reIORegWrite      = regexp.MustCompile(`"Bytes \(Write\)"=(\d+)`)
	reAPFSContainer   = regexp.MustCompile(`^(/dev/disk\d+)s\d+`)
)

func shouldSkipLinuxMount(mount string) bool {
	return strings.HasPrefix(mount, "/snap/") ||
		strings.HasPrefix(mount, "/var/lib/docker/") ||
		strings.HasPrefix(mount, "/run/") ||
		strings.HasPrefix(mount, "/tmp/") ||
		strings.Contains(mount, "/@appdata/ContainerManager/")
}

func shouldSkipDarwinMount(mount string) bool {
	for _, prefix := range []string{
		"/System/Volumes/",
		"/private/",
		"/Library/Developer/",
		"/Volumes/Recovery",
		"/Volumes/Preboot",
		"/Volumes/VM",
		"/Volumes/Update",
		"/Volumes/xarts",
		"/Volumes/iSCPreboot",
		"/Volumes/Hardware",
		"/dev/",
	} {
		if strings.HasPrefix(mount, prefix) {
			return true
		}
	}
	return mount == "/dev"
}

func parseDarwinProbe(sections map[string]string, ts int64, prev *RawCounters, out *ParsedProbe) {
	// 1. Loadavg (sysctl -n vm.loadavg)
	if line := firstNonEmptyLine(sections["LOAD"]); line != "" {
		fields := strings.Fields(line)
		if len(fields) >= 3 {
			out.Sample.Load1, _ = strconv.ParseFloat(fields[0], 64)
			out.Sample.Load5, _ = strconv.ParseFloat(fields[1], 64)
			out.Sample.Load15, _ = strconv.ParseFloat(fields[2], 64)
		}
	}

	// 2. Uptime (kern.boottime + date +%s)
	upLines := splitNonEmptyLines(sections["UPTIME_DARWIN"])
	if len(upLines) >= 2 {
		if m := reDarwinBootTime.FindStringSubmatch(upLines[0]); len(m) == 2 {
			bootSec, err1 := strconv.ParseInt(m[1], 10, 64)
			nowSec, err2 := strconv.ParseInt(upLines[1], 10, 64)
			if err1 == nil && err2 == nil && nowSec >= bootSec {
				out.Sample.UptimeSec = uint64(nowSec - bootSec)
			}
		}
	}

	// 3. CPU (top -l 1 -n 0)
	if line := firstNonEmptyLine(sections["CPU_DARWIN"]); line != "" {
		if m := reDarwinCPUIdle.FindStringSubmatch(line); len(m) == 2 {
			idle, err := strconv.ParseFloat(m[1], 64)
			if err == nil {
				out.Sample.CPUPct = round2(clamp(100.0-idle, 0, 100))
			}
		}
	}

	// 4. Memory (hw.memsize + vm_stat + vm.swapusage)
	var memTotal, pageSize uint64 = 0, 4096
	vmStats := map[string]uint64{}
	for i, line := range splitNonEmptyLines(sections["MEM_DARWIN"]) {
		if i == 0 {
			if v, err := strconv.ParseUint(line, 10, 64); err == nil {
				memTotal = v
				continue
			}
		}
		if m := reDarwinPageSize.FindStringSubmatch(line); len(m) == 2 {
			if ps, err := strconv.ParseUint(m[1], 10, 64); err == nil && ps > 0 {
				pageSize = ps
			}
			continue
		}
		if strings.Contains(line, "vm.swapusage") || strings.Contains(line, "total =") {
			if m := reDarwinSwapTotal.FindStringSubmatch(line); len(m) >= 2 {
				out.Sample.SwapTotal = parseSizeUnit(m[1], m[2])
			}
			if m := reDarwinSwapUsed.FindStringSubmatch(line); len(m) >= 2 {
				out.Sample.SwapUsed = parseSizeUnit(m[1], m[2])
			}
			continue
		}
		if colon := strings.IndexByte(line, ':'); colon > 0 {
			k := strings.TrimSpace(line[:colon])
			vStr := strings.TrimSuffix(strings.TrimSpace(line[colon+1:]), ".")
			if v, err := strconv.ParseUint(vStr, 10, 64); err == nil {
				vmStats[k] = v
			}
		}
	}
	memUsed := (vmStats["Pages active"] + vmStats["Pages wired down"] + vmStats["Pages occupied by compressor"]) * pageSize
	if memTotal > 0 && memUsed > memTotal {
		memUsed = memTotal
	}
	out.Sample.MemTotal = memTotal
	out.Sample.MemUsed = memUsed
	if memTotal > 0 {
		out.Sample.MemPct = round2(float64(memUsed) / float64(memTotal) * 100.0)
	}

	// 5. Disks (df -k -P, skip APFS internal/simulator mounts, include purgeable capacity, deduplicate APFS container)
	var darwinImportantAvail uint64
	if line := firstNonEmptyLine(sections["PURGE_DARWIN"]); line != "" {
		if v, err := strconv.ParseUint(strings.TrimSpace(line), 10, 64); err == nil {
			darwinImportantAvail = v
		}
	}
	seenMount := map[string]bool{}
	seenContainer := map[string]bool{}
	var diskTotalSum, diskUsedSum uint64
	for _, line := range strings.Split(sections["DISK_DARWIN"], "\n") {
		fields := strings.Fields(line)
		if len(fields) < 6 {
			continue
		}
		fs := fields[0]
		if !strings.HasPrefix(fs, "/dev/") {
			continue
		}
		totalKB, err1 := strconv.ParseUint(fields[1], 10, 64)
		usedKB, err2 := strconv.ParseUint(fields[2], 10, 64)
		availKB, err3 := strconv.ParseUint(fields[3], 10, 64)
		if err1 != nil || err2 != nil || err3 != nil || totalKB == 0 {
			continue
		}
		mount := strings.Join(fields[5:], " ")
		if shouldSkipDarwinMount(mount) || seenMount[mount] {
			continue
		}
		seenMount[mount] = true

		totalB := totalKB * 1024
		usedB := usedKB * 1024
		availB := availKB * 1024
		if mount == "/" {
			if darwinImportantAvail > availB && darwinImportantAvail <= totalB {
				availB = darwinImportantAvail
			}
			if availB <= totalB && totalB-availB > usedB {
				usedB = totalB - availB
			} else if darwinImportantAvail > 0 && darwinImportantAvail <= totalB {
				usedB = totalB - darwinImportantAvail
			}
		}
		usedPct := round2(float64(usedB) / float64(totalB) * 100.0)
		out.Sample.Disks = append(out.Sample.Disks, store.DiskMount{
			Mount:      mount,
			Filesystem: fs,
			TotalBytes: totalB,
			UsedBytes:  usedB,
			UsedPct:    usedPct,
		})

		containerKey := fs
		if m := reAPFSContainer.FindStringSubmatch(fs); len(m) == 2 {
			containerKey = m[1]
		}
		if !seenContainer[containerKey] {
			seenContainer[containerKey] = true
			diskTotalSum += totalB
			diskUsedSum += usedB
		}
	}
	out.Sample.DiskTotal = diskTotalSum
	out.Sample.DiskUsed = diskUsedSum
	if diskTotalSum > 0 {
		out.Sample.DiskPct = round2(float64(diskUsedSum) / float64(diskTotalSum) * 100.0)
	}

	// 6. Disk IO (ioreg IOBlockStorageDriver)
	var readBytes, writeBytes uint64
	for _, line := range strings.Split(sections["DISKIO_DARWIN"], "\n") {
		if m := reIORegRead.FindStringSubmatch(line); len(m) == 2 {
			v, _ := strconv.ParseUint(m[1], 10, 64)
			readBytes += v
		}
		if m := reIORegWrite.FindStringSubmatch(line); len(m) == 2 {
			v, _ := strconv.ParseUint(m[1], 10, 64)
			writeBytes += v
		}
	}
	out.Counters.DiskReadBytes = readBytes
	out.Counters.DiskWriteBytes = writeBytes

	// 7. Network (netstat -ibn) - use <Link#> rows, index Ibytes (len-5) and Obytes (len-2)
	var rxBytes, txBytes uint64
	seenIface := map[string]bool{}
	for _, line := range strings.Split(sections["NET_DARWIN"], "\n") {
		if !strings.Contains(line, "<Link#") {
			continue
		}
		fields := strings.Fields(line)
		if len(fields) < 10 {
			continue
		}
		iface := fields[0]
		if strings.HasPrefix(iface, "lo") || seenIface[iface] {
			continue
		}
		rx, err1 := strconv.ParseUint(fields[len(fields)-5], 10, 64)
		tx, err2 := strconv.ParseUint(fields[len(fields)-2], 10, 64)
		if err1 != nil || err2 != nil {
			continue
		}
		seenIface[iface] = true
		rxBytes += rx
		txBytes += tx
	}
	out.Counters.NetRxBytes = rxBytes
	out.Counters.NetTxBytes = txBytes
	out.Sample.NetRxTotal = rxBytes
	out.Sample.NetTxTotal = txBytes

	computeByteRates(ts, prev, out)
	parseCommonInfo(sections["INFO"], out)
}

func parseWindowsProbe(sections map[string]string, ts int64, prev *RawCounters, out *ParsedProbe) {
	// 1. WIN_SYS: cpuLoad|procQueueLen|uptimeSec|memTotalBytes|memFreeBytes|swapTotalBytes|swapFreeBytes
	if line := firstNonEmptyLine(sections["WIN_SYS"]); line != "" {
		parts := strings.Split(line, "|")
		if len(parts) >= 7 {
			cpuPct, _ := strconv.ParseFloat(strings.TrimSpace(parts[0]), 64)
			qLen, _ := strconv.ParseFloat(strings.TrimSpace(parts[1]), 64)
			upSec, _ := strconv.ParseUint(strings.TrimSpace(parts[2]), 10, 64)
			memTotal, _ := strconv.ParseUint(strings.TrimSpace(parts[3]), 10, 64)
			memFree, _ := strconv.ParseUint(strings.TrimSpace(parts[4]), 10, 64)
			swapTotal, _ := strconv.ParseUint(strings.TrimSpace(parts[5]), 10, 64)
			swapFree, _ := strconv.ParseUint(strings.TrimSpace(parts[6]), 10, 64)

			out.Sample.CPUPct = round2(clamp(cpuPct, 0, 100))
			out.Sample.Load1 = round2(qLen)
			out.Sample.Load5 = round2(qLen)
			out.Sample.Load15 = round2(qLen)
			out.Sample.UptimeSec = upSec
			out.Sample.MemTotal = memTotal
			if memTotal > memFree {
				out.Sample.MemUsed = memTotal - memFree
			}
			if memTotal > 0 {
				out.Sample.MemPct = round2(float64(out.Sample.MemUsed) / float64(memTotal) * 100.0)
			}
			out.Sample.SwapTotal = swapTotal
			if swapTotal > swapFree {
				out.Sample.SwapUsed = swapTotal - swapFree
			}
		}
	}

	// 2. WIN_DISK: DeviceID|FileSystem|Size|FreeSpace
	var diskTotalSum, diskUsedSum uint64
	for _, line := range splitNonEmptyLines(sections["WIN_DISK"]) {
		parts := strings.Split(line, "|")
		if len(parts) < 4 {
			continue
		}
		drive := strings.TrimSpace(parts[0])
		fs := strings.TrimSpace(parts[1])
		totalB, err1 := strconv.ParseUint(strings.TrimSpace(parts[2]), 10, 64)
		freeB, err2 := strconv.ParseUint(strings.TrimSpace(parts[3]), 10, 64)
		if err1 != nil || err2 != nil || totalB == 0 {
			continue
		}
		var usedB uint64
		if totalB > freeB {
			usedB = totalB - freeB
		}
		out.Sample.Disks = append(out.Sample.Disks, store.DiskMount{
			Mount:      drive,
			Filesystem: fs,
			TotalBytes: totalB,
			UsedBytes:  usedB,
			UsedPct:    round2(float64(usedB) / float64(totalB) * 100.0),
		})
		diskTotalSum += totalB
		diskUsedSum += usedB
	}
	out.Sample.DiskTotal = diskTotalSum
	out.Sample.DiskUsed = diskUsedSum
	if diskTotalSum > 0 {
		out.Sample.DiskPct = round2(float64(diskUsedSum) / float64(diskTotalSum) * 100.0)
	}

	// 3. WIN_NET: rxBytes|txBytes
	if line := firstNonEmptyLine(sections["WIN_NET"]); line != "" {
		parts := strings.Split(line, "|")
		if len(parts) >= 2 {
			rx, _ := strconv.ParseUint(strings.TrimSpace(parts[0]), 10, 64)
			tx, _ := strconv.ParseUint(strings.TrimSpace(parts[1]), 10, 64)
			out.Counters.NetRxBytes = rx
			out.Counters.NetTxBytes = tx
			out.Sample.NetRxTotal = rx
			out.Sample.NetTxTotal = tx
		}
	}

	// 4. WIN_DISKIO: readBytes|writeBytes
	if line := firstNonEmptyLine(sections["WIN_DISKIO"]); line != "" {
		parts := strings.Split(line, "|")
		if len(parts) >= 2 {
			dr, _ := strconv.ParseUint(strings.TrimSpace(parts[0]), 10, 64)
			dw, _ := strconv.ParseUint(strings.TrimSpace(parts[1]), 10, 64)
			out.Counters.DiskReadBytes = dr
			out.Counters.DiskWriteBytes = dw
		}
	}

	computeByteRates(ts, prev, out)
	parseCommonInfo(sections["INFO"], out)
}

func computeByteRates(ts int64, prev *RawCounters, out *ParsedProbe) {
	if prev == nil || ts <= prev.TS {
		return
	}
	dt := float64(ts - prev.TS)
	if out.Counters.DiskReadBytes >= prev.DiskReadBytes {
		out.Sample.DiskReadBPS = round2(float64(out.Counters.DiskReadBytes-prev.DiskReadBytes) / dt)
	}
	if out.Counters.DiskWriteBytes >= prev.DiskWriteBytes {
		out.Sample.DiskWriteBPS = round2(float64(out.Counters.DiskWriteBytes-prev.DiskWriteBytes) / dt)
	}
	if out.Counters.NetRxBytes >= prev.NetRxBytes {
		out.Sample.NetRxBPS = round2(float64(out.Counters.NetRxBytes-prev.NetRxBytes) / dt)
	}
	if out.Counters.NetTxBytes >= prev.NetTxBytes {
		out.Sample.NetTxBPS = round2(float64(out.Counters.NetTxBytes-prev.NetTxBytes) / dt)
	}
}

func parseCommonInfo(infoRaw string, out *ParsedProbe) {
	infoLines := splitNonEmptyLines(infoRaw)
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
}

func parseSizeUnit(numStr, unit string) uint64 {
	val, err := strconv.ParseFloat(numStr, 64)
	if err != nil || val <= 0 {
		return 0
	}
	mult := 1.0
	switch strings.ToUpper(unit) {
	case "K":
		mult = 1024
	case "M":
		mult = 1024 * 1024
	case "G":
		mult = 1024 * 1024 * 1024
	case "T":
		mult = 1024 * 1024 * 1024 * 1024
	case "P":
		mult = 1024 * 1024 * 1024 * 1024 * 1024
	}
	return uint64(val * mult)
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
		return !strings.Contains(dev, "p") || strings.IndexByte(dev, 'p') < strings.IndexByte(dev, 'n')
	}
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
