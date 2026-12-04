import 'dart:convert';
import 'dart:io';
import '../api/models.dart';

class AppLocalConfig {
  final String serverUrl;
  final List<String> savedServerUrls;
  final String accessToken;
  final String refreshToken;
  final UserInfo? cachedUser;
  final String themePreference;
  final bool autoCheckUpdates;
  final String updateMirrorMode;
  final String customUpdateMirrorPrefix;
  final String skippedUpdateVersion;

  const AppLocalConfig({
    this.serverUrl = 'http://127.0.0.1:8080',
    this.savedServerUrls = const ['http://127.0.0.1:8080'],
    this.accessToken = '',
    this.refreshToken = '',
    this.cachedUser,
    this.themePreference = 'dark',
    this.autoCheckUpdates = true,
    this.updateMirrorMode = 'auto',
    this.customUpdateMirrorPrefix = '',
    this.skippedUpdateVersion = '',
  });

  bool get darkMode => themePreference != 'light';

  AppLocalConfig copyWith({
    String? serverUrl,
    List<String>? savedServerUrls,
    String? accessToken,
    String? refreshToken,
    UserInfo? cachedUser,
    bool clearCachedUser = false,
    String? themePreference,
    bool? autoCheckUpdates,
    String? updateMirrorMode,
    String? customUpdateMirrorPrefix,
    String? skippedUpdateVersion,
  }) {
    return AppLocalConfig(
      serverUrl: serverUrl ?? this.serverUrl,
      savedServerUrls: savedServerUrls ?? this.savedServerUrls,
      accessToken: accessToken ?? this.accessToken,
      refreshToken: refreshToken ?? this.refreshToken,
      cachedUser: clearCachedUser ? null : (cachedUser ?? this.cachedUser),
      themePreference: themePreference ?? this.themePreference,
      autoCheckUpdates: autoCheckUpdates ?? this.autoCheckUpdates,
      updateMirrorMode: updateMirrorMode ?? this.updateMirrorMode,
      customUpdateMirrorPrefix: customUpdateMirrorPrefix ?? this.customUpdateMirrorPrefix,
      skippedUpdateVersion: skippedUpdateVersion ?? this.skippedUpdateVersion,
    );
  }

  Map<String, dynamic> toJson() => {
        'server_url': serverUrl,
        'saved_server_urls': savedServerUrls,
        'access_token': accessToken,
        'refresh_token': refreshToken,
        if (cachedUser != null) 'cached_user': cachedUser!.toJson(),
        'theme_preference': themePreference,
        'dark_mode': darkMode,
        'auto_check_updates': autoCheckUpdates,
        'update_mirror_mode': updateMirrorMode,
        'custom_update_mirror_prefix': customUpdateMirrorPrefix,
        'skipped_update_version': skippedUpdateVersion,
      };

  factory AppLocalConfig.fromJson(Map<String, dynamic> json) {
    final saved = (json['saved_server_urls'] as List?)?.cast<String>() ??
        const ['http://127.0.0.1:8080'];
    final rawPref = json['theme_preference'] as String?;
    final String pref;
    if (rawPref == 'system' || rawPref == 'dark' || rawPref == 'light') {
      pref = rawPref!;
    } else {
      final legacyDark = (json['dark_mode'] as bool?) ?? true;
      pref = legacyDark ? 'dark' : 'light';
    }
    final rawCachedUser = json['cached_user'];
    UserInfo? cachedUser;
    if (rawCachedUser is Map) {
      cachedUser = UserInfo.fromJson(Map<String, dynamic>.from(rawCachedUser));
    }
    return AppLocalConfig(
      serverUrl: (json['server_url'] as String?) ?? 'http://127.0.0.1:8080',
      savedServerUrls: saved.isEmpty ? const ['http://127.0.0.1:8080'] : saved,
      accessToken: (json['access_token'] as String?) ?? '',
      refreshToken: (json['refresh_token'] as String?) ?? '',
      cachedUser: cachedUser,
      themePreference: pref,
      autoCheckUpdates: (json['auto_check_updates'] as bool?) ?? true,
      updateMirrorMode: (json['update_mirror_mode'] as String?) ?? 'auto',
      customUpdateMirrorPrefix: (json['custom_update_mirror_prefix'] as String?) ?? '',
      skippedUpdateVersion: (json['skipped_update_version'] as String?) ?? '',
    );
  }
}

/// Pure-Dart cross-platform config persistence (supports HarmonyOS NEXT, Linux, macOS, Windows, Android, iOS).
class LocalConfigStore {
  static File? _cachedFile;
  static Directory? _cachedDir;

  static Future<Directory> resolveStorageDir() async {
    if (_cachedDir != null) return _cachedDir!;

    // 1. HarmonyOS NEXT Stage sandbox files directory
    final ohosDir = Directory('/data/storage/el2/base/files');
    if (await ohosDir.exists()) {
      _cachedDir = ohosDir;
      return _cachedDir!;
    }

    // 2. Desktop XDG / HOME / APPDATA
    final home = Platform.environment['HOME'];
    final appData = Platform.environment['APPDATA'];
    if (Platform.isWindows && appData != null && appData.isNotEmpty) {
      final dir = Directory('$appData\\homeport');
      await dir.create(recursive: true);
      _cachedDir = dir;
      return _cachedDir!;
    }
    if (home != null && home.isNotEmpty) {
      final dir = Directory('$home/.config/homeport');
      await dir.create(recursive: true);
      _cachedDir = dir;
      return _cachedDir!;
    }

    // 3. Android / iOS app sandbox fallback when HOME is unset
    try {
      final appFiles = Directory('${Directory.systemTemp.parent.path}/files');
      if (await appFiles.exists()) {
        final dir = Directory('${appFiles.path}/homeport');
        await dir.create(recursive: true);
        _cachedDir = dir;
        return _cachedDir!;
      }
    } catch (_) {
      // Ignore inaccessible parent directory and fall back to systemTemp
    }

    // 4. Fallback system temp
    final tmpDir = Directory('${Directory.systemTemp.path}/homeport');
    await tmpDir.create(recursive: true);
    _cachedDir = tmpDir;
    return _cachedDir!;
  }

  static Future<File> _resolveFile() async {
    if (_cachedFile != null) return _cachedFile!;
    final dir = await resolveStorageDir();
    final sep = Platform.isWindows ? '\\' : '/';
    if (dir.path == '/data/storage/el2/base/files') {
      _cachedFile = File('${dir.path}${sep}homeport_config.json');
    } else {
      _cachedFile = File('${dir.path}${sep}config.json');
    }
    return _cachedFile!;
  }

  static Future<AppLocalConfig> load() async {
    try {
      final f = await _resolveFile();
      if (!await f.exists()) return const AppLocalConfig();
      final text = await f.readAsString();
      if (text.trim().isEmpty) return const AppLocalConfig();
      return AppLocalConfig.fromJson(jsonDecode(text) as Map<String, dynamic>);
    } catch (_) {
      return const AppLocalConfig();
    }
  }

  static Future<void> save(AppLocalConfig cfg) async {
    try {
      final f = await _resolveFile();
      await f.writeAsString(jsonEncode(cfg.toJson()));
    } catch (_) {
      // Ignore read-only test sandbox errors
    }
  }
}
