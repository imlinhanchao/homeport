import 'dart:convert';
import '../api/models.dart';
import '../storage/local_vault_store.dart';
import 'direct_ssh_pool.dart';

class RawCounters {
  final int ts;
  final int cpuTotal;
  final int cpuIdle;
  final int diskReadSects;
  final int diskWriteSects;
  final int diskReadBytes;
  final int diskWriteBytes;
  final int netRxBytes;
  final int netTxBytes;

  const RawCounters({
    required this.ts,
    this.cpuTotal = 0,
    this.cpuIdle = 0,
    this.diskReadSects = 0,
    this.diskWriteSects = 0,
    this.diskReadBytes = 0,
    this.diskWriteBytes = 0,
    this.netRxBytes = 0,
    this.netTxBytes = 0,
  });
}

class ParsedProbeResult {
  final MetricsSample sample;
  final RawCounters counters;
  final String osInfo;
  final String kernelInfo;
  final String cpuModel;
  final int cpuCores;

  const ParsedProbeResult({
    required this.sample,
    required this.counters,
    this.osInfo = '',
    this.kernelInfo = '',
    this.cpuModel = '',
    this.cpuCores = 0,
  });
}

class AlertEvaluationResult {
  final List<AlertEventItem> events;
  final bool changed;

  const AlertEvaluationResult({required this.events, required this.changed});
}

/// Pure-Dart foreground SSH metrics collector + local threshold alert evaluator.
class DirectMetricsCollector {
  final DirectSshPool pool;
  final LocalVaultStore vault;

  final Map<String, RawCounters> _prevCounters = {};
  final Map<String, List<Map<String, dynamic>>> recentPoints = {};

  DirectMetricsCollector({required this.pool, required this.vault});

  static String compositeProbeCommand({bool includeInstantCpuDelta = false}) {
    final statBlock = includeInstantCpuDelta
        ? 'echo "===STAT==="; head -n 1 /proc/stat 2>/dev/null; sleep 0.2; echo "===STAT2==="; head -n 1 /proc/stat 2>/dev/null'
        : 'echo "===STAT==="; head -n 1 /proc/stat 2>/dev/null';
    return '''LC_ALL=C sh -c '
OS=\$(uname -s 2>/dev/null)
echo "===OSTYPE==="
echo "\$OS"
if [ "\$OS" = "Darwin" ]; then
  echo "===LOAD==="; sysctl -n vm.loadavg 2>/dev/null | tr -d "{}"
  echo "===UPTIME_DARWIN==="; sysctl -n kern.boottime 2>/dev/null; date +%s
  echo "===CPU_DARWIN==="; top -l 1 -n 0 2>/dev/null | grep "CPU usage:" | head -n 1
  echo "===MEM_DARWIN==="; sysctl -n hw.memsize 2>/dev/null; vm_stat 2>/dev/null; sysctl -n vm.swapusage 2>/dev/null
  echo "===DISK_DARWIN==="; df -k -P 2>/dev/null | tail -n +2
  echo "===DISKIO_DARWIN==="; ioreg -c IOBlockStorageDriver -r -w 0 2>/dev/null | grep "\\"Statistics\\""
  echo "===NET_DARWIN==="; netstat -ibn 2>/dev/null
  echo "===INFO==="
  uname -r 2>/dev/null
  sysctl -n hw.logicalcpu 2>/dev/null || getconf _NPROCESSORS_ONLN 2>/dev/null
  sysctl -n machdep.cpu.brand_string 2>/dev/null || uname -m 2>/dev/null
  printf "macOS %s (%s)\\n" "\$(sw_vers -productVersion 2>/dev/null)" "\$(uname -m 2>/dev/null)"
else
  echo "===LOAD==="; cat /proc/loadavg 2>/dev/null
  echo "===UPTIME==="; cat /proc/uptime 2>/dev/null
  $statBlock
  echo "===MEM==="; grep -E "^(MemTotal|MemAvailable|MemFree|Buffers|Cached|SwapTotal|SwapFree):" /proc/meminfo 2>/dev/null
  echo "===DISK==="; df -B1 -P -x tmpfs -x devtmpfs -x squashfs -x overlay 2>/dev/null | tail -n +2
  echo "===DISKIO==="; cat /proc/diskstats 2>/dev/null
  echo "===NET==="; tail -n +3 /proc/net/dev 2>/dev/null
  echo "===INFO==="
  uname -r 2>/dev/null
  nproc 2>/dev/null || grep -c ^processor /proc/cpuinfo 2>/dev/null
  grep -m1 "model name" /proc/cpuinfo 2>/dev/null | cut -d: -f2-
  if [ -f /etc/os-release ]; then . /etc/os-release 2>/dev/null; echo "\$PRETTY_NAME"; else uname -s; fi
fi
' ''';
  }

  static const String _windowsProbeScript = r'''$ProgressPreference='SilentlyContinue'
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
Write-Output '===WIN_SYS==='
Write-Output ("{0}|{1}|{2}|{3}|{4}|0|0" -f $load, $qlen, $uptime, $memTotal, $memFree)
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
Write-Output '0|0'
Write-Output '===INFO==='
Write-Output $os.Version
Write-Output ([int]$cores)
Write-Output ($cpu | Select-Object -First 1 -ExpandProperty Name)
Write-Output ("{0} ({1})" -f $os.Caption.Trim(), $os.OSArchitecture)
''';

  static String windowsProbeCommand() {
    final units = _windowsProbeScript.codeUnits;
    final bytes = <int>[];
    for (final u in units) {
      bytes.add(u & 0xFF);
      bytes.add((u >> 8) & 0xFF);
    }
    return 'powershell -NoProfile -NonInteractive -EncodedCommand ${base64Encode(bytes)}';
  }

  Future<MetricsSample?> collectOnce(String serverId) async {
    final srv = vault.getServer(serverId);
    if (srv == null || srv.isLocal) return null;

    final osKind = detectServerOS(srv.toServerItem());
    final hasExplicitOs = srv.osType.toLowerCase() != 'auto' && srv.osType.isNotEmpty;
    final prev = _prevCounters[serverId];
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;

    ({int exitCode, String output})? res;
    try {
      if (hasExplicitOs && osKind == 'windows') {
        res = await pool.runCommand(serverId, windowsProbeCommand(), timeout: const Duration(seconds: 15));
      } else {
        res = await pool.runCommand(
          serverId,
          compositeProbeCommand(includeInstantCpuDelta: prev == null),
          timeout: const Duration(seconds: 12),
        );
        if (!hasExplicitOs && (res.exitCode != 0 || !res.output.contains('===OSTYPE==='))) {
          final winRes = await pool.runCommand(
            serverId,
            windowsProbeCommand(),
            timeout: const Duration(seconds: 15),
          );
          if (winRes.exitCode == 0 && winRes.output.contains('===OSTYPE===')) {
            res = winRes;
          }
        }
      }
    } catch (_) {
      res = null;
    }

    if (res == null || res.exitCode != 0 || !res.output.contains('===OSTYPE===')) {
      await vault.updateServerRuntime(serverId, status: 'offline');
      return null;
    }

    final parsed = parseCompositeOutput(serverId, now, res.output, prev);
    _prevCounters[serverId] = parsed.counters;

    final pts = recentPoints.putIfAbsent(serverId, () => []);
    pts.add(parsed.sample.toJson());
    if (pts.length > 60) {
      pts.removeRange(0, pts.length - 60);
    }

    await vault.updateServerRuntime(
      serverId,
      status: 'online',
      lastSeenAt: now,
      osInfo: parsed.osInfo,
      kernelInfo: parsed.kernelInfo,
      cpuModel: parsed.cpuModel,
      cpuCores: parsed.cpuCores,
      latestMetrics: parsed.sample,
    );

    return parsed.sample;
  }

  static ParsedProbeResult parseCompositeOutput(
    String serverId,
    int ts,
    String raw,
    RawCounters? prev,
  ) {
    final sections = _splitSections(raw);
    final osType = (sections['OSTYPE'] ?? '').trim().toLowerCase();
    if (osType == 'darwin') {
      return _parseDarwin(serverId, ts, sections, prev);
    }
    if (osType == 'windows' || (sections['WIN_SYS'] ?? '').isNotEmpty) {
      return _parseWindows(serverId, ts, sections, prev);
    }
    return _parseLinux(serverId, ts, sections, prev);
  }

  static ParsedProbeResult _parseLinux(
    String serverId,
    int ts,
    Map<String, String> sections,
    RawCounters? prev,
  ) {
    var load1 = 0.0, load5 = 0.0, load15 = 0.0;
    final loadLine = _firstNonEmpty(sections['LOAD'] ?? '');
    if (loadLine.isNotEmpty) {
      final f = loadLine.split(RegExp(r'\s+'));
      if (f.length >= 3) {
        load1 = double.tryParse(f[0]) ?? 0;
        load5 = double.tryParse(f[1]) ?? 0;
        load15 = double.tryParse(f[2]) ?? 0;
      }
    }

    var uptimeSec = 0;
    final upLine = _firstNonEmpty(sections['UPTIME'] ?? '');
    if (upLine.isNotEmpty) {
      final f = upLine.split(RegExp(r'\s+'));
      if (f.isNotEmpty) {
        uptimeSec = (double.tryParse(f[0]) ?? 0).floor().clamp(0, 1 << 60);
      }
    }

    final stat1 = _parseCpuStat(_firstNonEmpty(sections['STAT'] ?? ''));
    final stat2 = _parseCpuStat(_firstNonEmpty(sections['STAT2'] ?? ''));
    var cpuPct = 0.0;
    var finalTotal = stat1.total;
    var finalIdle = stat1.idle;

    if (stat2.total > stat1.total) {
      finalTotal = stat2.total;
      finalIdle = stat2.idle;
      final dt = stat2.total - stat1.total;
      final di = (stat2.idle >= stat1.idle) ? (stat2.idle - stat1.idle) : 0;
      if (dt > 0) {
        cpuPct = _round2(((dt - di) / dt * 100.0).clamp(0.0, 100.0));
      }
    } else if (prev != null && stat1.total > prev.cpuTotal) {
      final dt = stat1.total - prev.cpuTotal;
      final di = (stat1.idle >= prev.cpuIdle) ? (stat1.idle - prev.cpuIdle) : 0;
      if (dt > 0) {
        cpuPct = _round2(((dt - di) / dt * 100.0).clamp(0.0, 100.0));
      }
    }

    final memVals = <String, int>{};
    for (final line in (sections['MEM'] ?? '').split('\n')) {
      final f = line.trim().split(RegExp(r'\s+'));
      if (f.length >= 2) {
        final k = f[0].replaceAll(':', '');
        final v = int.tryParse(f[1]) ?? 0;
        memVals[k] = v * 1024;
      }
    }
    final memTotal = memVals['MemTotal'] ?? 0;
    var memAvail = memVals['MemAvailable'] ?? 0;
    if (memAvail == 0 && memTotal > 0) {
      memAvail = (memVals['MemFree'] ?? 0) +
          (memVals['Buffers'] ?? 0) +
          (memVals['Cached'] ?? 0);
    }
    final memUsed = memTotal > memAvail ? memTotal - memAvail : 0;
    final memPct = memTotal > 0 ? _round2(memUsed / memTotal * 100.0) : 0.0;

    final disks = <DiskMount>[];
    final diskByFs = <String, int>{};
    var diskTotalSum = 0;
    var diskUsedSum = 0;
    for (final line in (sections['DISK'] ?? '').split('\n')) {
      final f = line.trim().split(RegExp(r'\s+'));
      if (f.length < 6) continue;
      final fs = f[0];
      if (!fs.startsWith('/') ||
          fs.startsWith('/dev/loop') ||
          fs.startsWith('/dev/ram')) {
        continue;
      }
      final totalB = int.tryParse(f[1]);
      final usedB = int.tryParse(f[2]);
      final availB = int.tryParse(f[3]);
      if (totalB == null || usedB == null || availB == null || totalB == 0) {
        continue;
      }
      final mount = f.sublist(5).join(' ');
      if (_shouldSkipLinuxMount(mount)) continue;
      final usedPct = (usedB + availB) > 0
          ? _round2(usedB / (usedB + availB) * 100.0)
          : _round2(usedB / totalB * 100.0);
      final entry = DiskMount(
        mount: mount,
        filesystem: fs,
        totalBytes: totalB,
        usedBytes: usedB,
        usedPct: usedPct,
      );
      final existingIdx = diskByFs[fs];
      if (existingIdx != null) {
        if (mount.length < disks[existingIdx].mount.length) {
          disks[existingIdx] = entry;
        }
        continue;
      }
      diskByFs[fs] = disks.length;
      disks.add(entry);
      diskTotalSum += totalB;
      diskUsedSum += usedB;
    }
    final diskPct =
        diskTotalSum > 0 ? _round2(diskUsedSum / diskTotalSum * 100.0) : 0.0;

    var rxBytes = 0;
    var txBytes = 0;
    for (final line in (sections['NET'] ?? '').split('\n')) {
      final colon = line.indexOf(':');
      if (colon < 0) continue;
      final iface = line.substring(0, colon).trim();
      if (iface == 'lo' ||
          iface.startsWith('veth') ||
          iface.startsWith('docker')) {
        continue;
      }
      final f = line.substring(colon + 1).trim().split(RegExp(r'\s+'));
      if (f.length < 9) continue;
      rxBytes += int.tryParse(f[0]) ?? 0;
      txBytes += int.tryParse(f[8]) ?? 0;
    }

    var netRxBps = 0.0;
    var netTxBps = 0.0;
    if (prev != null && ts > prev.ts) {
      final dt = (ts - prev.ts).toDouble();
      if (rxBytes >= prev.netRxBytes) {
        netRxBps = _round2((rxBytes - prev.netRxBytes) / dt);
      }
      if (txBytes >= prev.netTxBytes) {
        netTxBps = _round2((txBytes - prev.netTxBytes) / dt);
      }
    }

    final info = _parseCommonInfo(sections['INFO'] ?? '');
    return ParsedProbeResult(
      sample: MetricsSample(
        serverId: serverId,
        ts: ts,
        load1: load1,
        load5: load5,
        load15: load15,
        cpuPct: cpuPct,
        memUsed: memUsed,
        memTotal: memTotal,
        memPct: memPct,
        diskUsed: diskUsedSum,
        diskTotal: diskTotalSum,
        diskPct: diskPct,
        netRxBps: netRxBps,
        netTxBps: netTxBps,
        uptimeSec: uptimeSec,
        disks: disks,
      ),
      counters: RawCounters(
        ts: ts,
        cpuTotal: finalTotal,
        cpuIdle: finalIdle,
        netRxBytes: rxBytes,
        netTxBytes: txBytes,
      ),
      kernelInfo: info.kernelInfo,
      cpuCores: info.cpuCores,
      cpuModel: info.cpuModel,
      osInfo: info.osInfo,
    );
  }

  static ParsedProbeResult _parseDarwin(
    String serverId,
    int ts,
    Map<String, String> sections,
    RawCounters? prev,
  ) {
    var load1 = 0.0, load5 = 0.0, load15 = 0.0;
    final loadLine = _firstNonEmpty(sections['LOAD'] ?? '');
    if (loadLine.isNotEmpty) {
      final f = loadLine.split(RegExp(r'\s+'));
      if (f.length >= 3) {
        load1 = double.tryParse(f[0]) ?? 0;
        load5 = double.tryParse(f[1]) ?? 0;
        load15 = double.tryParse(f[2]) ?? 0;
      }
    }

    var uptimeSec = 0;
    final upLines = _nonEmptyLines(sections['UPTIME_DARWIN'] ?? '');
    if (upLines.length >= 2) {
      final m = RegExp(r'sec\s*=\s*(\d+)').firstMatch(upLines[0]);
      if (m != null) {
        final bootSec = int.tryParse(m.group(1)!) ?? 0;
        final nowSec = int.tryParse(upLines[1]) ?? 0;
        if (nowSec >= bootSec) uptimeSec = nowSec - bootSec;
      }
    }

    var cpuPct = 0.0;
    final cpuLine = _firstNonEmpty(sections['CPU_DARWIN'] ?? '');
    final idleMatch = RegExp(r'([\d.]+)%\s*idle').firstMatch(cpuLine);
    if (idleMatch != null) {
      final idle = double.tryParse(idleMatch.group(1)!) ?? 100.0;
      cpuPct = _round2((100.0 - idle).clamp(0.0, 100.0));
    }

    var memTotal = 0;
    var pageSize = 4096;
    final vmStats = <String, int>{};
    final memLines = _nonEmptyLines(sections['MEM_DARWIN'] ?? '');
    for (var i = 0; i < memLines.length; i++) {
      final line = memLines[i];
      if (i == 0) {
        final parsed = int.tryParse(line);
        if (parsed != null) {
          memTotal = parsed;
          continue;
        }
      }
      final psMatch = RegExp(r'page size of (\d+) bytes').firstMatch(line);
      if (psMatch != null) {
        pageSize = int.tryParse(psMatch.group(1)!) ?? 4096;
        continue;
      }
      final colon = line.indexOf(':');
      if (colon > 0) {
        final k = line.substring(0, colon).trim();
        final vStr = line.substring(colon + 1).trim().replaceAll('.', '');
        final v = int.tryParse(vStr);
        if (v != null) vmStats[k] = v;
      }
    }
    var memUsed = ((vmStats['Pages active'] ?? 0) +
            (vmStats['Pages wired down'] ?? 0) +
            (vmStats['Pages occupied by compressor'] ?? 0)) *
        pageSize;
    if (memTotal > 0 && memUsed > memTotal) memUsed = memTotal;
    final memPct = memTotal > 0 ? _round2(memUsed / memTotal * 100.0) : 0.0;

    final disks = <DiskMount>[];
    final seenMount = <String>{};
    final seenContainer = <String>{};
    var diskTotalSum = 0;
    var diskUsedSum = 0;
    for (final line in (sections['DISK_DARWIN'] ?? '').split('\n')) {
      final f = line.trim().split(RegExp(r'\s+'));
      if (f.length < 6) continue;
      final fs = f[0];
      if (!fs.startsWith('/dev/')) continue;
      final totalKb = int.tryParse(f[1]);
      final usedKb = int.tryParse(f[2]);
      if (totalKb == null || usedKb == null || totalKb == 0) continue;
      final mount = f.sublist(5).join(' ');
      if (_shouldSkipDarwinMount(mount) || seenMount.contains(mount)) continue;
      seenMount.add(mount);
      final totalB = totalKb * 1024;
      final usedB = usedKb * 1024;
      disks.add(DiskMount(
        mount: mount,
        filesystem: fs,
        totalBytes: totalB,
        usedBytes: usedB,
        usedPct: _round2(usedB / totalB * 100.0),
      ));
      final containerMatch = RegExp(r'^(/dev/disk\d+)s\d+').firstMatch(fs);
      final containerKey = containerMatch?.group(1) ?? fs;
      if (seenContainer.add(containerKey)) {
        diskTotalSum += totalB;
        diskUsedSum += usedB;
      }
    }
    final diskPct =
        diskTotalSum > 0 ? _round2(diskUsedSum / diskTotalSum * 100.0) : 0.0;

    var rxBytes = 0;
    var txBytes = 0;
    final seenIface = <String>{};
    for (final line in (sections['NET_DARWIN'] ?? '').split('\n')) {
      if (!line.contains('<Link#')) continue;
      final f = line.trim().split(RegExp(r'\s+'));
      if (f.length < 10) continue;
      final iface = f[0];
      if (iface.startsWith('lo') || !seenIface.add(iface)) continue;
      final rx = int.tryParse(f[f.length - 5]);
      final tx = int.tryParse(f[f.length - 2]);
      if (rx != null && tx != null) {
        rxBytes += rx;
        txBytes += tx;
      }
    }
    var netRxBps = 0.0;
    var netTxBps = 0.0;
    if (prev != null && ts > prev.ts) {
      final dt = (ts - prev.ts).toDouble();
      if (rxBytes >= prev.netRxBytes) {
        netRxBps = _round2((rxBytes - prev.netRxBytes) / dt);
      }
      if (txBytes >= prev.netTxBytes) {
        netTxBps = _round2((txBytes - prev.netTxBytes) / dt);
      }
    }

    final info = _parseCommonInfo(sections['INFO'] ?? '');
    return ParsedProbeResult(
      sample: MetricsSample(
        serverId: serverId,
        ts: ts,
        load1: load1,
        load5: load5,
        load15: load15,
        cpuPct: cpuPct,
        memUsed: memUsed,
        memTotal: memTotal,
        memPct: memPct,
        diskUsed: diskUsedSum,
        diskTotal: diskTotalSum,
        diskPct: diskPct,
        netRxBps: netRxBps,
        netTxBps: netTxBps,
        uptimeSec: uptimeSec,
        disks: disks,
      ),
      counters: RawCounters(ts: ts, netRxBytes: rxBytes, netTxBytes: txBytes),
      kernelInfo: info.kernelInfo,
      cpuCores: info.cpuCores,
      cpuModel: info.cpuModel,
      osInfo: info.osInfo,
    );
  }

  static ParsedProbeResult _parseWindows(
    String serverId,
    int ts,
    Map<String, String> sections,
    RawCounters? prev,
  ) {
    var cpuPct = 0.0, qLen = 0.0, memPct = 0.0;
    var uptimeSec = 0, memTotal = 0, memUsed = 0;

    final sysLine = _firstNonEmpty(sections['WIN_SYS'] ?? '');
    if (sysLine.isNotEmpty) {
      final p = sysLine.split('|');
      if (p.length >= 5) {
        cpuPct = _round2((double.tryParse(p[0].trim()) ?? 0).clamp(0.0, 100.0));
        qLen = _round2(double.tryParse(p[1].trim()) ?? 0);
        uptimeSec = int.tryParse(p[2].trim()) ?? 0;
        memTotal = int.tryParse(p[3].trim()) ?? 0;
        final memFree = int.tryParse(p[4].trim()) ?? 0;
        memUsed = memTotal > memFree ? memTotal - memFree : 0;
        memPct = memTotal > 0 ? _round2(memUsed / memTotal * 100.0) : 0.0;
      }
    }

    final disks = <DiskMount>[];
    var diskTotalSum = 0;
    var diskUsedSum = 0;
    for (final line in _nonEmptyLines(sections['WIN_DISK'] ?? '')) {
      final p = line.split('|');
      if (p.length < 4) continue;
      final totalB = int.tryParse(p[2].trim()) ?? 0;
      final freeB = int.tryParse(p[3].trim()) ?? 0;
      if (totalB <= 0) continue;
      final usedB = totalB > freeB ? totalB - freeB : 0;
      disks.add(DiskMount(
        mount: p[0].trim(),
        filesystem: p[1].trim(),
        totalBytes: totalB,
        usedBytes: usedB,
        usedPct: _round2(usedB / totalB * 100.0),
      ));
      diskTotalSum += totalB;
      diskUsedSum += usedB;
    }
    final diskPct =
        diskTotalSum > 0 ? _round2(diskUsedSum / diskTotalSum * 100.0) : 0.0;

    var rx = 0, tx = 0;
    final netLine = _firstNonEmpty(sections['WIN_NET'] ?? '');
    if (netLine.isNotEmpty) {
      final p = netLine.split('|');
      if (p.length >= 2) {
        rx = int.tryParse(p[0].trim()) ?? 0;
        tx = int.tryParse(p[1].trim()) ?? 0;
      }
    }
    var netRxBps = 0.0, netTxBps = 0.0;
    if (prev != null && ts > prev.ts) {
      final dt = (ts - prev.ts).toDouble();
      if (rx >= prev.netRxBytes) netRxBps = _round2((rx - prev.netRxBytes) / dt);
      if (tx >= prev.netTxBytes) netTxBps = _round2((tx - prev.netTxBytes) / dt);
    }

    final info = _parseCommonInfo(sections['INFO'] ?? '');
    return ParsedProbeResult(
      sample: MetricsSample(
        serverId: serverId,
        ts: ts,
        load1: qLen,
        load5: qLen,
        load15: qLen,
        cpuPct: cpuPct,
        memUsed: memUsed,
        memTotal: memTotal,
        memPct: memPct,
        diskUsed: diskUsedSum,
        diskTotal: diskTotalSum,
        diskPct: diskPct,
        netRxBps: netRxBps,
        netTxBps: netTxBps,
        uptimeSec: uptimeSec,
        disks: disks,
      ),
      counters: RawCounters(ts: ts, netRxBytes: rx, netTxBytes: tx),
      kernelInfo: info.kernelInfo,
      cpuCores: info.cpuCores,
      cpuModel: info.cpuModel,
      osInfo: info.osInfo,
    );
  }

  /// Evaluates local threshold rules against current server statuses & latest metrics snapshots.
  static AlertEvaluationResult evaluateLocalAlerts(
    List<ServerItem> servers,
    List<Map<String, dynamic>> rules,
    List<AlertEventItem> existingEvents,
  ) {
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final nextEvents = List<AlertEventItem>.from(existingEvents);
    var changed = false;

    for (final rule in rules) {
      if (rule['enabled'] != true) continue;
      final ruleId = rule['id'] as String? ?? '';
      final ruleName = rule['name'] as String? ?? 'Local Alert';
      final scopeType = rule['scope_type'] as String? ?? 'global';
      final scopeId = rule['scope_id'] as String? ?? '';
      final metric = rule['metric'] as String? ?? '';
      final op = rule['operator'] as String? ?? '>';
      final threshold = (rule['threshold'] as num?)?.toDouble() ?? 0.0;
      final severity = rule['severity'] as String? ?? 'warning';

      for (final srv in servers) {
        if (srv.isLocal) continue;
        if (scopeType == 'group' && srv.groupId != scopeId) continue;
        if (scopeType == 'server' && srv.id != scopeId) continue;

        final val = _extractMetricValue(srv, metric);
        if (val == null) continue;

        final breached = _compareMetric(val, op, threshold);
        final activeIdx = nextEvents.indexWhere(
          (e) =>
              e.status == 'firing' &&
              e.serverId == srv.id &&
              (e.ruleId == ruleId || (e.ruleId.isEmpty && e.ruleName == ruleName)),
        );

        if (breached) {
          final msg = metric == 'offline'
              ? '${srv.name} (${srv.host}) SSH 连接不可达'
              : '${srv.name} $metric=${val.toStringAsFixed(1)} ($op ${threshold.toStringAsFixed(1)})';
          if (activeIdx >= 0) {
            if (nextEvents[activeIdx].message != msg) {
              nextEvents[activeIdx] = nextEvents[activeIdx].copyWith(message: msg);
              changed = true;
            }
          } else {
            nextEvents.insert(
              0,
              AlertEventItem(
                id: LocalVaultStore.newId(),
                ruleId: ruleId,
                ruleName: ruleName,
                serverId: srv.id,
                serverName: srv.name,
                severity: severity,
                metric: metric,
                status: 'firing',
                message: msg,
                acked: false,
                firedAt: now,
              ),
            );
            changed = true;
          }
        } else if (activeIdx >= 0) {
          nextEvents[activeIdx] = nextEvents[activeIdx].copyWith(status: 'resolved');
          changed = true;
        }
      }
    }

    if (nextEvents.length > 200) {
      nextEvents.removeRange(200, nextEvents.length);
    }
    return AlertEvaluationResult(events: nextEvents, changed: changed);
  }

  static double? _extractMetricValue(ServerItem srv, String metric) {
    if (metric == 'offline') {
      if (srv.status == 'offline') return 1.0;
      if (srv.status == 'online') return 0.0;
      return null;
    }
    final m = srv.latestMetrics;
    if (m == null) return null;
    return switch (metric) {
      'cpu_pct' => m.cpuPct,
      'mem_pct' => m.memPct,
      'disk_pct' => m.diskPct,
      'load1' => m.load1,
      'load5' => m.load5,
      'net_rx_bps' => m.netRxBps,
      'net_tx_bps' => m.netTxBps,
      _ => null,
    };
  }

  static bool _compareMetric(double val, String op, double threshold) {
    return switch (op) {
      '>' => val > threshold,
      '>=' => val >= threshold,
      '<' => val < threshold,
      '<=' => val <= threshold,
      '==' => (val - threshold).abs() < 0.0001,
      _ => false,
    };
  }

  static ({int total, int idle}) _parseCpuStat(String line) {
    if (line.isEmpty) return (total: 0, idle: 0);
    final f = line.split(RegExp(r'\s+'));
    if (f.length < 5 || f[0] != 'cpu') return (total: 0, idle: 0);
    var total = 0;
    var idle = 0;
    for (var i = 1; i < f.length; i++) {
      final v = int.tryParse(f[i]) ?? 0;
      total += v;
      if (i == 4 || i == 5) idle += v;
    }
    return (total: total, idle: idle);
  }

  static ({String kernelInfo, int cpuCores, String cpuModel, String osInfo})
      _parseCommonInfo(String infoRaw) {
    final lines = _nonEmptyLines(infoRaw);
    return (
      kernelInfo: lines.isNotEmpty ? lines[0] : '',
      cpuCores: lines.length >= 2 ? (int.tryParse(lines[1]) ?? 0) : 0,
      cpuModel: lines.length >= 3 ? lines[2].trim() : '',
      osInfo: lines.length >= 4 ? lines[3].trim() : '',
    );
  }

  static Map<String, String> _splitSections(String raw) {
    final res = <String, String>{};
    var cur = '';
    final sb = StringBuffer();
    for (final line in raw.replaceAll('\r\n', '\n').split('\n')) {
      final trim = line.trim();
      if (trim.startsWith('===') && trim.endsWith('===') && trim.length > 6) {
        if (cur.isNotEmpty) res[cur] = sb.toString();
        cur = trim.substring(3, trim.length - 3);
        sb.clear();
        continue;
      }
      if (cur.isNotEmpty) {
        sb.writeln(line);
      }
    }
    if (cur.isNotEmpty) res[cur] = sb.toString();
    return res;
  }

  static String _firstNonEmpty(String s) {
    for (final l in s.split('\n')) {
      final t = l.trim();
      if (t.isNotEmpty) return t;
    }
    return '';
  }

  static List<String> _nonEmptyLines(String s) {
    final out = <String>[];
    for (final l in s.split('\n')) {
      final t = l.trim();
      if (t.isNotEmpty) out.add(t);
    }
    return out;
  }

  static bool _shouldSkipLinuxMount(String mount) {
    return mount.startsWith('/snap/') ||
        mount.startsWith('/var/lib/docker/') ||
        mount.startsWith('/run/') ||
        mount.startsWith('/tmp/') ||
        mount.contains('/@appdata/ContainerManager/');
  }

  static bool _shouldSkipDarwinMount(String mount) {
    for (final prefix in const [
      '/System/Volumes/',
      '/private/',
      '/Library/Developer/',
      '/Volumes/Recovery',
      '/Volumes/Preboot',
      '/Volumes/VM',
      '/Volumes/Update',
      '/Volumes/xarts',
      '/Volumes/iSCPreboot',
      '/Volumes/Hardware',
      '/dev/',
    ]) {
      if (mount.startsWith(prefix)) return true;
    }
    return mount == '/dev';
  }

  static double _round2(double v) => (v * 100).roundToDouble() / 100.0;
}
