class UserInfo {
  final String id;
  final String username;
  final String role;
  final bool totpEnabled;

  UserInfo({
    required this.id,
    required this.username,
    required this.role,
    required this.totpEnabled,
  });

  factory UserInfo.fromJson(Map<String, dynamic> j) => UserInfo(
        id: j['id'] as String? ?? '',
        username: j['username'] as String? ?? '',
        role: j['role'] as String? ?? 'viewer',
        totpEnabled: j['totp_enabled'] as bool? ?? false,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'username': username,
        'role': role,
        'totp_enabled': totpEnabled,
      };
}

class DiskMount {
  final String mount;
  final String filesystem;
  final int totalBytes;
  final int usedBytes;
  final double usedPct;

  DiskMount({
    required this.mount,
    required this.filesystem,
    required this.totalBytes,
    required this.usedBytes,
    required this.usedPct,
  });

  factory DiskMount.fromJson(Map<String, dynamic> j) => DiskMount(
        mount: j['mount'] as String? ?? '/',
        filesystem: j['filesystem'] as String? ?? '',
        totalBytes: (j['total_bytes'] as num?)?.toInt() ?? 0,
        usedBytes: (j['used_bytes'] as num?)?.toInt() ?? 0,
        usedPct: (j['used_pct'] as num?)?.toDouble() ?? 0,
      );

  Map<String, dynamic> toJson() => {
        'mount': mount,
        'filesystem': filesystem,
        'total_bytes': totalBytes,
        'used_bytes': usedBytes,
        'used_pct': usedPct,
      };
}

class MetricsSample {
  final String serverId;
  final int ts;
  final double load1;
  final double load5;
  final double load15;
  final double cpuPct;
  final int memUsed;
  final int memTotal;
  final double memPct;
  final int diskUsed;
  final int diskTotal;
  final double diskPct;
  final double netRxBps;
  final double netTxBps;
  final int uptimeSec;
  final List<DiskMount> disks;

  MetricsSample({
    required this.serverId,
    required this.ts,
    required this.load1,
    required this.load5,
    required this.load15,
    required this.cpuPct,
    required this.memUsed,
    required this.memTotal,
    required this.memPct,
    required this.diskUsed,
    required this.diskTotal,
    required this.diskPct,
    required this.netRxBps,
    required this.netTxBps,
    required this.uptimeSec,
    required this.disks,
  });

  factory MetricsSample.fromJson(Map<String, dynamic> j) => MetricsSample(
        serverId: j['server_id'] as String? ?? '',
        ts: (j['ts'] as num?)?.toInt() ?? 0,
        load1: (j['load1'] as num?)?.toDouble() ?? 0,
        load5: (j['load5'] as num?)?.toDouble() ?? 0,
        load15: (j['load15'] as num?)?.toDouble() ?? 0,
        cpuPct: (j['cpu_pct'] as num?)?.toDouble() ?? 0,
        memUsed: (j['mem_used'] as num?)?.toInt() ?? 0,
        memTotal: (j['mem_total'] as num?)?.toInt() ?? 0,
        memPct: (j['mem_pct'] as num?)?.toDouble() ?? 0,
        diskUsed: (j['disk_used'] as num?)?.toInt() ?? 0,
        diskTotal: (j['disk_total'] as num?)?.toInt() ?? 0,
        diskPct: (j['disk_pct'] as num?)?.toDouble() ?? 0,
        netRxBps: (j['net_rx_bps'] as num?)?.toDouble() ?? 0,
        netTxBps: (j['net_tx_bps'] as num?)?.toDouble() ?? 0,
        uptimeSec: (j['uptime_sec'] as num?)?.toInt() ?? 0,
        disks: ((j['disks'] as List?) ?? [])
            .map((e) => DiskMount.fromJson(e as Map<String, dynamic>))
            .toList(),
      );

  Map<String, dynamic> toJson() => {
        'server_id': serverId,
        'ts': ts,
        'load1': load1,
        'load5': load5,
        'load15': load15,
        'cpu_pct': cpuPct,
        'mem_used': memUsed,
        'mem_total': memTotal,
        'mem_pct': memPct,
        'disk_used': diskUsed,
        'disk_total': diskTotal,
        'disk_pct': diskPct,
        'net_rx_bps': netRxBps,
        'net_tx_bps': netTxBps,
        'uptime_sec': uptimeSec,
        'disks': disks.map((d) => d.toJson()).toList(),
      };
}

class ServerItem {
  final String id;
  final String name;
  final String groupId;
  final String host;
  final int port;
  final String credentialId;
  final String jumpServerId;
  final bool isLocal;
  final String osType;
  final int pollIntervalSec;
  final String status;
  final String osInfo;
  final String kernelInfo;
  final String cpuModel;
  final int cpuCores;
  final MetricsSample? latestMetrics;

  ServerItem({
    required this.id,
    required this.name,
    required this.groupId,
    required this.host,
    required this.port,
    required this.credentialId,
    required this.jumpServerId,
    this.isLocal = false,
    this.osType = 'auto',
    required this.pollIntervalSec,
    required this.status,
    required this.osInfo,
    required this.kernelInfo,
    required this.cpuModel,
    required this.cpuCores,
    this.latestMetrics,
  });

  ServerItem copyWith({
    String? name,
    String? groupId,
    String? host,
    int? port,
    String? credentialId,
    String? jumpServerId,
    bool? isLocal,
    String? osType,
    int? pollIntervalSec,
    String? status,
    String? osInfo,
    String? kernelInfo,
    String? cpuModel,
    int? cpuCores,
    MetricsSample? latestMetrics,
  }) =>
      ServerItem(
        id: id,
        name: name ?? this.name,
        groupId: groupId ?? this.groupId,
        host: host ?? this.host,
        port: port ?? this.port,
        credentialId: credentialId ?? this.credentialId,
        jumpServerId: jumpServerId ?? this.jumpServerId,
        isLocal: isLocal ?? this.isLocal,
        osType: osType ?? this.osType,
        pollIntervalSec: pollIntervalSec ?? this.pollIntervalSec,
        status: status ?? this.status,
        osInfo: osInfo ?? this.osInfo,
        kernelInfo: kernelInfo ?? this.kernelInfo,
        cpuModel: cpuModel ?? this.cpuModel,
        cpuCores: cpuCores ?? this.cpuCores,
        latestMetrics: latestMetrics ?? this.latestMetrics,
      );

  factory ServerItem.fromJson(Map<String, dynamic> j) => ServerItem(
        id: j['id'] as String? ?? '',
        name: j['name'] as String? ?? '',
        groupId: j['group_id'] as String? ?? '',
        host: j['host'] as String? ?? '',
        port: (j['port'] as num?)?.toInt() ?? 22,
        credentialId: j['credential_id'] as String? ?? '',
        jumpServerId: j['jump_server_id'] as String? ?? '',
        isLocal: j['is_local'] == true,
        osType: j['os_type'] as String? ?? 'auto',
        pollIntervalSec: (j['poll_interval_sec'] as num?)?.toInt() ?? 15,
        status: j['status'] as String? ?? 'unknown',
        osInfo: j['os_info'] as String? ?? '',
        kernelInfo: j['kernel_info'] as String? ?? '',
        cpuModel: j['cpu_model'] as String? ?? '',
        cpuCores: (j['cpu_cores'] as num?)?.toInt() ?? 0,
        latestMetrics: j['latest_metrics'] != null
            ? MetricsSample.fromJson(
                j['latest_metrics'] as Map<String, dynamic>)
            : null,
      );
}

String detectServerOS(ServerItem? s) {
  final raw = (s?.osType ?? '').toLowerCase();
  if (raw == 'windows' || raw == 'darwin' || raw == 'linux') return raw;
  final info = (s?.osInfo ?? '').toLowerCase();
  if (info.contains('windows') || info.contains('microsoft')) return 'windows';
  if (info.contains('macos') || info.contains('darwin')) return 'darwin';
  return 'linux';
}

String serverOSLabel(ServerItem? s) {
  final os = detectServerOS(s);
  if (os == 'windows') return 'Windows';
  if (os == 'darwin') return 'macOS';
  return 'Linux';
}

String serverEndpointLabel(ServerItem s) {
  if (s.isLocal) return '本机直管 (Local)';
  return '${s.host}:${s.port}';
}

class ServerCommand {
  final String id;
  final String serverId;
  final String name;
  final String content;
  final String description;
  final bool useSudo;
  final int createdAt;
  final int updatedAt;

  const ServerCommand({
    required this.id,
    required this.serverId,
    required this.name,
    required this.content,
    this.description = '',
    this.useSudo = false,
    required this.createdAt,
    required this.updatedAt,
  });

  factory ServerCommand.fromJson(Map<String, dynamic> j) => ServerCommand(
        id: j['id'] as String? ?? '',
        serverId: j['server_id'] as String? ?? '',
        name: j['name'] as String? ?? '',
        content: j['content'] as String? ?? '',
        description: j['description'] as String? ?? '',
        useSudo: j['use_sudo'] == true,
        createdAt: (j['created_at'] as num?)?.toInt() ?? 0,
        updatedAt: (j['updated_at'] as num?)?.toInt() ?? 0,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'server_id': serverId,
        'name': name,
        'content': content,
        'description': description,
        'use_sudo': useSudo,
        'created_at': createdAt,
        'updated_at': updatedAt,
      };

  ServerCommand copyWith({
    String? name,
    String? content,
    String? description,
    bool? useSudo,
    int? updatedAt,
  }) =>
      ServerCommand(
        id: id,
        serverId: serverId,
        name: name ?? this.name,
        content: content ?? this.content,
        description: description ?? this.description,
        useSudo: useSudo ?? this.useSudo,
        createdAt: createdAt,
        updatedAt: updatedAt ?? this.updatedAt,
      );
}

class ServerCommandRun {
  final String command;
  final String name;
  final String output;
  final int exitCode;
  final bool truncated;
  final int durationMs;

  const ServerCommandRun({
    required this.command,
    this.name = '',
    required this.output,
    required this.exitCode,
    this.truncated = false,
    this.durationMs = 0,
  });

  bool get ok => exitCode == 0;

  factory ServerCommandRun.fromJson(Map<String, dynamic> j) => ServerCommandRun(
        command: j['command'] as String? ?? '',
        name: j['name'] as String? ?? '',
        output: j['output'] as String? ?? '',
        exitCode: (j['exit_code'] as num?)?.toInt() ?? 0,
        truncated: j['truncated'] == true,
        durationMs: (j['duration_ms'] as num?)?.toInt() ?? 0,
      );

  Map<String, dynamic> toJson() => {
        'command': command,
        'name': name,
        'output': output,
        'exit_code': exitCode,
        'truncated': truncated,
        'duration_ms': durationMs,
      };
}

class AlertEventItem {
  final String id;
  final String ruleId;
  final String ruleName;
  final String serverId;
  final String serverName;
  final String severity;
  final String metric;
  final String status;
  final String message;
  final bool acked;
  final int firedAt;

  AlertEventItem({
    required this.id,
    this.ruleId = '',
    required this.ruleName,
    required this.serverId,
    required this.serverName,
    required this.severity,
    required this.metric,
    required this.status,
    required this.message,
    required this.acked,
    required this.firedAt,
  });

  AlertEventItem copyWith({
    String? status,
    String? message,
    bool? acked,
    int? firedAt,
  }) =>
      AlertEventItem(
        id: id,
        ruleId: ruleId,
        ruleName: ruleName,
        serverId: serverId,
        serverName: serverName,
        severity: severity,
        metric: metric,
        status: status ?? this.status,
        message: message ?? this.message,
        acked: acked ?? this.acked,
        firedAt: firedAt ?? this.firedAt,
      );

  factory AlertEventItem.fromJson(Map<String, dynamic> j) => AlertEventItem(
        id: j['id'] as String? ?? '',
        ruleId: j['rule_id'] as String? ?? '',
        ruleName: j['rule_name'] as String? ?? '',
        serverId: j['server_id'] as String? ?? '',
        serverName: j['server_name'] as String? ?? '',
        severity: j['severity'] as String? ?? 'warning',
        metric: j['metric'] as String? ?? '',
        status: j['status'] as String? ?? 'firing',
        message: j['message'] as String? ?? '',
        acked: j['acked'] as bool? ?? false,
        firedAt: (j['fired_at'] as num?)?.toInt() ?? 0,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'rule_id': ruleId,
        'rule_name': ruleName,
        'server_id': serverId,
        'server_name': serverName,
        'severity': severity,
        'metric': metric,
        'status': status,
        'message': message,
        'acked': acked,
        'fired_at': firedAt,
      };
}

String formatBytes(int bytes) {
  if (bytes <= 0) return '0 B';
  const units = ['B', 'KB', 'MB', 'GB', 'TB'];
  var v = bytes.toDouble();
  var idx = 0;
  while (v >= 1024 && idx < units.length - 1) {
    v /= 1024;
    idx++;
  }
  return '${v.toStringAsFixed(v >= 100 || idx == 0 ? 0 : 1)} ${units[idx]}';
}

String formatRate(double bps) {
  if (bps <= 0) return '0 B/s';
  return '${formatBytes(bps.round())}/s';
}

String formatUptime(int sec) {
  if (sec <= 0) return '-';
  final d = sec ~/ 86400;
  final h = (sec % 86400) ~/ 3600;
  final m = (sec % 3600) ~/ 60;
  if (d > 0) return '${d}d ${h}h';
  if (h > 0) return '${h}h ${m}m';
  return '${m}m';
}
