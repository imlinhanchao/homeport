import 'dart:convert';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import '../api/api_client.dart';
import '../state/app_state.dart';
import '../storage/local_config_store.dart';
import 'update_models.dart';
import 'update_platform_bridge.dart';

class UpdateService {
  UpdateService({
    http.Client? client,
    UpdatePlatformBridge? bridge,
  })  : _client = client ?? http.Client(),
        _bridge = bridge ?? const MethodChannelUpdatePlatformBridge();

  final http.Client _client;
  final UpdatePlatformBridge _bridge;

  static const String defaultRepo = 'imlinhanchao/homeport';

  UpdatePlatformBridge get bridge => _bridge;

  /// 探测用户 IP 所属国家代码（返回两位大写字母，如 "CN", "US"；探测失败返回 null）
  Future<String?> detectCountryCode() async {
    const apis = [
      'https://api.country.is/',
      'https://ipwho.is/',
    ];

    for (final url in apis) {
      try {
        final res = await _client
            .get(Uri.parse(url))
            .timeout(const Duration(seconds: 6));
        if (res.statusCode == 200 && res.body.isNotEmpty) {
          final decoded = jsonDecode(res.body);
          if (decoded is Map<String, dynamic>) {
            final country = (decoded['country'] ?? decoded['country_code'] ?? '').toString();
            final clean = country.trim().toUpperCase();
            if (clean.length == 2) {
              return clean;
            }
          }
        }
      } catch (_) {}
    }
    return null;
  }

  /// 获取配置仓库名（优先从后端获取，失败回退默认仓库）
  Future<String> resolveRepo({ApiClient? backendApi}) async {
    if (backendApi != null) {
      try {
        final cfg = await backendApi.request('GET', '/api/v1/releases/config');
        if (cfg is Map<String, dynamic>) {
          final repo = (cfg['github_repo'] as String? ?? '').trim();
          if (repo.isNotEmpty) return repo;
        }
      } catch (_) {}
    }
    return defaultRepo;
  }

  /// 获取最新 Release 原始 JSON（优先 GitHub API，失败回退至后端代理）
  Future<({Map<String, dynamic>? raw, String repo})> fetchLatestReleaseRaw({
    ApiClient? backendApi,
    String? explicitRepo,
    bool forceRefresh = false,
  }) async {
    final repo = (explicitRepo != null && explicitRepo.trim().isNotEmpty)
        ? explicitRepo.trim()
        : await resolveRepo(backendApi: backendApi);

    const headers = {
      'Accept': 'application/vnd.github+json',
      'User-Agent': 'Homeport-UpdateChecker',
    };

    try {
      final res = await _client
          .get(
            Uri.parse('https://api.github.com/repos/$repo/releases/latest'),
            headers: headers,
          )
          .timeout(const Duration(seconds: 10));
      if (res.statusCode == 200 && res.body.isNotEmpty) {
        final decoded = jsonDecode(res.body);
        if (decoded is Map<String, dynamic>) {
          return (raw: decoded, repo: repo);
        }
      }
    } catch (_) {}

    // Fallback: GitHub releases 列表首条非草稿
    try {
      final listRes = await _client
          .get(
            Uri.parse('https://api.github.com/repos/$repo/releases?per_page=10'),
            headers: headers,
          )
          .timeout(const Duration(seconds: 10));
      if (listRes.statusCode == 200 && listRes.body.isNotEmpty) {
        final decoded = jsonDecode(listRes.body);
        if (decoded is List) {
          for (final item in decoded) {
            if (item is Map<String, dynamic> && item['draft'] != true) {
              return (raw: item, repo: repo);
            }
          }
        }
      }
    } catch (_) {}

    // Fallback: Homeport 后端代理
    if (backendApi != null) {
      try {
        final suffix = forceRefresh ? '?refresh=1' : '';
        final rel = await backendApi.request('GET', '/api/v1/releases/latest$suffix');
        if (rel is Map<String, dynamic> && rel['tag_name'] != null) {
          return (raw: rel, repo: repo);
        }
      } catch (_) {}
    }

    return (raw: null, repo: repo);
  }

  /// 检查更新核心方法
  Future<AppUpdateInfo> checkForUpdates({
    required AppLocalConfig config,
    String? currentVersionOverride,
    ApiClient? backendApi,
    String? explicitRepo,
    String? explicitCountryCode,
    bool forceRefresh = false,
  }) async {
    final currentVersion = (currentVersionOverride != null && currentVersionOverride.trim().isNotEmpty)
        ? currentVersionOverride.trim()
        : await _bridge.getAppVersion();

    final fetched = await fetchLatestReleaseRaw(
      backendApi: backendApi,
      explicitRepo: explicitRepo,
      forceRefresh: forceRefresh,
    );
    final raw = fetched.raw;
    final repo = fetched.repo;
    final defaultReleasesWeb = 'https://github.com/$repo/releases';

    if (raw == null) {
      throw Exception('仓库 $repo 暂未发布 Release 或网络不可达');
    }

    final tagName = (raw['tag_name'] as String? ?? '').trim();
    final releaseTitle = (raw['name'] as String? ?? tagName).trim();
    final releaseNotes = (raw['body'] as String? ?? '').trim();
    final publishedAt = (raw['published_at'] as String? ?? '').trim();
    final htmlUrl = (raw['html_url'] as String? ?? defaultReleasesWeb).trim();

    final rawAssets = raw['assets'] as List<dynamic>? ?? const <dynamic>[];
    final allAssets = <ReleaseAssetInfo>[];
    for (final a in rawAssets) {
      if (a is Map<String, dynamic>) {
        allAssets.add(ReleaseAssetInfo.fromJson(a));
      }
    }

    final recommended = pickRecommendedAsset(allAssets);

    final latestVersionClean =
        tagName.startsWith('v') || tagName.startsWith('V') ? tagName.substring(1) : tagName;
    final currentVersionClean =
        currentVersion.startsWith('v') || currentVersion.startsWith('V')
            ? currentVersion.substring(1)
            : currentVersion;

    final hasUpdate = latestVersionClean.isNotEmpty &&
        compareSemanticVersions(latestVersionClean, currentVersionClean) > 0;

    final mirrorMode = UpdateMirrorMode.fromId(config.updateMirrorMode);
    String? detectedCountry;
    if (mirrorMode == UpdateMirrorMode.auto) {
      detectedCountry = explicitCountryCode ?? await detectCountryCode();
    }

    final effectiveUrl = resolveDownloadUrl(
      rawUrl: recommended?.browserDownloadUrl ?? htmlUrl,
      mode: mirrorMode,
      detectedCountryCode: detectedCountry,
      customPrefix: config.customUpdateMirrorPrefix,
      fallbackWebUrl: defaultReleasesWeb,
    );

    return AppUpdateInfo(
      currentVersion: currentVersion,
      latestVersion: tagName.isNotEmpty ? tagName : latestVersionClean,
      hasUpdate: hasUpdate,
      releaseTitle: releaseTitle,
      releaseNotes: releaseNotes,
      publishedAt: publishedAt,
      htmlUrl: htmlUrl,
      recommendedAsset: recommended,
      allAssets: allAssets,
      detectedCountryCode: detectedCountry,
      appliedMirrorId: _computeAppliedMirrorId(mirrorMode, detectedCountry),
      effectiveDownloadUrl: effectiveUrl,
    );
  }

  static String _computeAppliedMirrorId(
    UpdateMirrorMode mode,
    String? detectedCountry,
  ) {
    if (mode == UpdateMirrorMode.auto) {
      final isCn = (detectedCountry ?? '').toUpperCase() == 'CN';
      return isCn ? 'auto_cn (ghfast)' : 'auto_global (github)';
    }
    return mode.id;
  }

  /// 解析最终下载 URL
  static String resolveDownloadUrl({
    required String rawUrl,
    required UpdateMirrorMode mode,
    String? detectedCountryCode,
    String? customPrefix,
    String fallbackWebUrl = 'https://github.com/$defaultRepo/releases',
  }) {
    if (rawUrl.isEmpty) return fallbackWebUrl;

    if (!rawUrl.startsWith('https://github.com/') ||
        !rawUrl.contains('/releases/download/')) {
      return rawUrl;
    }

    switch (mode) {
      case UpdateMirrorMode.auto:
        final isCn = (detectedCountryCode ?? '').toUpperCase() == 'CN';
        if (isCn) {
          return 'https://ghfast.top/$rawUrl';
        }
        return rawUrl;
      case UpdateMirrorMode.ghfast:
        return 'https://ghfast.top/$rawUrl';
      case UpdateMirrorMode.ghProxy:
        return 'https://gh-proxy.com/$rawUrl';
      case UpdateMirrorMode.github:
        return rawUrl;
      case UpdateMirrorMode.custom:
        final prefix = (customPrefix ?? '').trim();
        if (prefix.isEmpty) return rawUrl;
        final normalized = prefix.endsWith('/') ? prefix : '$prefix/';
        return '$normalized$rawUrl';
    }
  }
}

class UpdateStateNotifier extends StateNotifier<AsyncValue<AppUpdateInfo?>> {
  UpdateStateNotifier(this._updateService, this._ref)
      : super(const AsyncValue.data(null));

  final UpdateService _updateService;
  final Ref _ref;

  Future<AppUpdateInfo?> check({
    bool forceRefresh = false,
    String? explicitCountryCode,
  }) async {
    state = const AsyncValue.loading();
    try {
      final appState = _ref.read(appProvider);
      final api = appState.isAuthenticated ? _ref.read(appProvider.notifier).api : null;
      final info = await _updateService.checkForUpdates(
        config: appState.config,
        backendApi: api,
        explicitCountryCode: explicitCountryCode,
        forceRefresh: forceRefresh,
      );
      state = AsyncValue.data(info);
      return info;
    } catch (e, st) {
      state = AsyncValue.error(e, st);
      rethrow;
    }
  }
}

final updateServiceProvider = Provider<UpdateService>((ref) => UpdateService());

final updateStateProvider =
    StateNotifierProvider<UpdateStateNotifier, AsyncValue<AppUpdateInfo?>>(
  (ref) => UpdateStateNotifier(ref.watch(updateServiceProvider), ref),
);
