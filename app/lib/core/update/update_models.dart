import 'dart:io' show Platform;
import 'package:flutter/foundation.dart';

/// 升级镜像模式
enum UpdateMirrorMode {
  /// 自动：根据 IP 所属国家/地区自动决定是否走国内加速镜像
  auto('auto', '自动探测（根据 IP 地区）'),

  /// 国内镜像加速
  ghfast('ghfast', 'ghfast.top（国内加速）'),

  /// 国内备用镜像
  ghProxy('ghproxy_com', 'gh-proxy.com（国内加速）'),

  /// GitHub 官方直连
  github('github', 'GitHub 官方直连'),

  /// 自定义加速前缀
  custom('custom', '自定义加速前缀');

  const UpdateMirrorMode(this.id, this.label);
  final String id;
  final String label;

  static UpdateMirrorMode fromId(String? id) {
    for (final mode in UpdateMirrorMode.values) {
      if (mode.id == id) return mode;
    }
    return UpdateMirrorMode.auto;
  }
}

/// 发布版本 Assets 信息
@immutable
class ReleaseAssetInfo {
  const ReleaseAssetInfo({
    required this.name,
    required this.size,
    required this.browserDownloadUrl,
  });

  final String name;
  final int size;
  final String browserDownloadUrl;

  factory ReleaseAssetInfo.fromJson(Map<String, dynamic> json) {
    return ReleaseAssetInfo(
      name: json['name'] as String? ?? '',
      size: (json['size'] as num?)?.toInt() ?? 0,
      browserDownloadUrl: json['browser_download_url'] as String? ?? '',
    );
  }

  Map<String, dynamic> toJson() => {
        'name': name,
        'size': size,
        'browser_download_url': browserDownloadUrl,
      };
}

/// 版本检测结果
@immutable
class AppUpdateInfo {
  const AppUpdateInfo({
    required this.currentVersion,
    required this.latestVersion,
    required this.hasUpdate,
    required this.releaseTitle,
    required this.releaseNotes,
    required this.publishedAt,
    required this.htmlUrl,
    required this.recommendedAsset,
    required this.allAssets,
    this.detectedCountryCode,
    this.appliedMirrorId,
    this.effectiveDownloadUrl,
  });

  final String currentVersion;
  final String latestVersion;
  final bool hasUpdate;
  final String releaseTitle;
  final String releaseNotes;
  final String publishedAt;
  final String htmlUrl;
  final ReleaseAssetInfo? recommendedAsset;
  final List<ReleaseAssetInfo> allAssets;

  /// 探测到的国家/地区代码（如 "CN"）
  final String? detectedCountryCode;

  /// 实际生效的镜像 ID
  final String? appliedMirrorId;

  /// 根据镜像模式与 IP 决定的最终下载 URL
  final String? effectiveDownloadUrl;
}

/// 统一版本号显示格式，确保以 `v` 开头
String formatVersionTag(String version) {
  final trimmed = version.trim();
  if (trimmed.isEmpty) return 'v1.0.0';
  return trimmed.startsWith('v') || trimmed.startsWith('V')
      ? 'v${trimmed.substring(1)}'
      : 'v$trimmed';
}

/// 格式化字节大小
String formatUpdateFileSize(int bytes) {
  if (bytes <= 0) return '';
  final mb = bytes / (1024 * 1024);
  if (mb >= 1024) return '${(mb / 1024).toStringAsFixed(2)} GB';
  if (mb >= 1) return '${mb.toStringAsFixed(1)} MB';
  return '${(bytes / 1024).round()} KB';
}

/// 语义化版本对比：返回 1 (v1 > v2), -1 (v1 < v2), 0 (相等)
int compareSemanticVersions(String v1, String v2) {
  List<int> parse(String raw) {
    var s = raw.trim();
    if (s.startsWith('v') || s.startsWith('V')) {
      s = s.substring(1);
    }
    final plusIdx = s.indexOf('+');
    if (plusIdx != -1) s = s.substring(0, plusIdx);
    final dashIdx = s.indexOf('-');
    if (dashIdx != -1) s = s.substring(0, dashIdx);

    final parts = s.split('.');
    final result = <int>[];
    for (final p in parts) {
      result.add(int.tryParse(p) ?? 0);
    }
    while (result.length < 3) {
      result.add(0);
    }
    return result;
  }

  final p1 = parse(v1);
  final p2 = parse(v2);
  final len = p1.length > p2.length ? p1.length : p2.length;
  for (var i = 0; i < len; i++) {
    final num1 = i < p1.length ? p1[i] : 0;
    final num2 = i < p2.length ? p2[i] : 0;
    if (num1 > num2) return 1;
    if (num1 < num2) return -1;
  }
  return 0;
}

bool _isClientAsset(ReleaseAssetInfo asset) {
  final lower = asset.name.toLowerCase();
  if (lower.contains('homeport-server-') || lower.contains('-server-')) return false;
  if (lower.contains('sha256') || lower.endsWith('.txt') || lower.endsWith('.sha256')) {
    return false;
  }
  return true;
}

/// 根据平台匹配最佳客户端安装包（自动排除服务端二进制与校验文件）
ReleaseAssetInfo? pickRecommendedAsset(
  List<ReleaseAssetInfo> assets, {
  bool? isAndroid,
  bool? isHarmonyOs,
  bool? isWindows,
  bool? isMacos,
  bool? isLinux,
}) {
  if (assets.isEmpty) return null;

  final clientAssets = assets.where(_isClientAsset).toList();
  final candidates = clientAssets.isNotEmpty ? clientAssets : assets;

  final harmony = isHarmonyOs ?? (!kIsWeb && Platform.operatingSystem == 'ohos');
  final android = isAndroid ?? (!kIsWeb && !harmony && Platform.isAndroid);
  final windows = isWindows ?? (!kIsWeb && !harmony && Platform.isWindows);
  final macos = isMacos ?? (!kIsWeb && !harmony && Platform.isMacOS);
  final linux = isLinux ?? (!kIsWeb && !harmony && Platform.isLinux);

  ReleaseAssetInfo? pick(List<RegExp> patterns) {
    for (final reg in patterns) {
      for (final a in candidates) {
        if (reg.hasMatch(a.name)) return a;
      }
    }
    return null;
  }

  ReleaseAssetInfo? matched;
  if (harmony) {
    matched = pick([
      RegExp(r'homeport-harmonyos.*\.hap$', caseSensitive: false),
      RegExp(r'\.hap$', caseSensitive: false),
    ]);
  } else if (android) {
    matched = pick([
      RegExp(r'arm64.*\.apk$', caseSensitive: false),
      RegExp(r'homeport-android.*\.apk$', caseSensitive: false),
      RegExp(r'universal.*\.apk$', caseSensitive: false),
      RegExp(r'\.apk$', caseSensitive: false),
    ]);
  } else if (windows) {
    matched = pick([
      RegExp(r'homeport-windows.*\.zip$', caseSensitive: false),
      RegExp(r'windows.*\.zip$', caseSensitive: false),
      RegExp(r'\.exe$', caseSensitive: false),
    ]);
  } else if (macos) {
    matched = pick([
      RegExp(r'homeport-macos.*\.(zip|dmg)$', caseSensitive: false),
      RegExp(r'macos.*\.(zip|dmg)$', caseSensitive: false),
      RegExp(r'\.dmg$', caseSensitive: false),
    ]);
  } else if (linux) {
    matched = pick([
      RegExp(r'homeport-linux.*\.tar\.gz$', caseSensitive: false),
      RegExp(r'linux.*\.tar\.gz$', caseSensitive: false),
      RegExp(r'\.(AppImage|deb)$', caseSensitive: false),
    ]);
  }

  return matched ??
      pick([
        RegExp(r'\.apk$', caseSensitive: false),
        RegExp(r'\.hap$', caseSensitive: false),
        RegExp(r'\.(zip|tar\.gz|dmg|exe)$', caseSensitive: false),
      ]) ??
      candidates.first;
}
