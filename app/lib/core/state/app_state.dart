import 'dart:async';
import 'dart:convert';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:web_socket_channel/web_socket_channel.dart';
import '../api/api_client.dart';
import '../api/models.dart';
import '../storage/local_config_store.dart';

class AppState {
  final bool loadingConfig;
  final AppLocalConfig config;
  final UserInfo? user;
  final List<ServerItem> servers;
  final List<Map<String, dynamic>> groups;
  final List<AlertEventItem> alerts;
  final bool wsConnected;

  const AppState({
    this.loadingConfig = true,
    this.config = const AppLocalConfig(),
    this.user,
    this.servers = const [],
    this.groups = const [],
    this.alerts = const [],
    this.wsConnected = false,
  });

  bool get isAuthenticated => user != null && config.accessToken.isNotEmpty;
  bool get isAdmin => user?.role == 'admin';
  bool get canOperate => user?.role == 'admin' || user?.role == 'operator';
  List<AlertEventItem> get activeAlerts => alerts.where((a) => a.status == 'firing').toList();

  AppState copyWith({
    bool? loadingConfig,
    AppLocalConfig? config,
    UserInfo? user,
    bool clearUser = false,
    List<ServerItem>? servers,
    List<Map<String, dynamic>>? groups,
    List<AlertEventItem>? alerts,
    bool? wsConnected,
  }) {
    return AppState(
      loadingConfig: loadingConfig ?? this.loadingConfig,
      config: config ?? this.config,
      user: clearUser ? null : (user ?? this.user),
      servers: servers ?? this.servers,
      groups: groups ?? this.groups,
      alerts: alerts ?? this.alerts,
      wsConnected: wsConnected ?? this.wsConnected,
    );
  }
}

class AppController extends StateNotifier<AppState> {
  AppController({bool autoInit = true, AppState initialState = const AppState()})
      : super(initialState) {
    if (autoInit) {
      _init();
    }
  }

  late ApiClient api = ApiClient(baseUrl: state.config.serverUrl);
  WebSocketChannel? _ws;
  Timer? _reconnectTimer;

  Future<void> _init() async {
    final cfg = await LocalConfigStore.load();
    _setupApi(cfg);
    state = state.copyWith(config: cfg, loadingConfig: false);
    if (cfg.accessToken.isNotEmpty) {
      await restoreSession();
    }
  }

  void _setupApi(AppLocalConfig cfg) {
    api = ApiClient(
      baseUrl: cfg.serverUrl,
      accessToken: cfg.accessToken,
      refreshToken: cfg.refreshToken,
      onTokensUpdated: (acc, ref) async {
        final next = state.config.copyWith(accessToken: acc, refreshToken: ref);
        state = state.copyWith(config: next);
        await LocalConfigStore.save(next);
      },
    );
  }

  Future<void> setServerUrl(String url) async {
    final normalized = api.normalizeBase(url);
    final saved = List<String>.from(state.config.savedServerUrls);
    if (!saved.contains(normalized)) {
      saved.insert(0, normalized);
    }
    final next = state.config.copyWith(serverUrl: normalized, savedServerUrls: saved);
    _setupApi(next);
    state = state.copyWith(config: next);
    await LocalConfigStore.save(next);
  }

  Future<void> setThemePreference(String pref) async {
    final normalized = (pref == 'system' || pref == 'light' || pref == 'dark') ? pref : 'dark';
    final next = state.config.copyWith(themePreference: normalized);
    state = state.copyWith(config: next);
    await LocalConfigStore.save(next);
  }

  Future<void> toggleTheme() async {
    final nextPref = state.config.darkMode ? 'light' : 'dark';
    await setThemePreference(nextPref);
  }

  Future<void> setAutoCheckUpdates(bool enabled) async {
    final next = state.config.copyWith(autoCheckUpdates: enabled);
    state = state.copyWith(config: next);
    await LocalConfigStore.save(next);
  }

  Future<void> setUpdateMirrorMode(String mode) async {
    final next = state.config.copyWith(updateMirrorMode: mode);
    state = state.copyWith(config: next);
    await LocalConfigStore.save(next);
  }

  Future<void> setCustomUpdateMirrorPrefix(String prefix) async {
    final next = state.config.copyWith(customUpdateMirrorPrefix: prefix);
    state = state.copyWith(config: next);
    await LocalConfigStore.save(next);
  }

  Future<void> setSkippedUpdateVersion(String version) async {
    final next = state.config.copyWith(skippedUpdateVersion: version);
    state = state.copyWith(config: next);
    await LocalConfigStore.save(next);
  }

  Future<bool> restoreSession() async {
    try {
      final me = await api.request('GET', '/api/v1/auth/me') as Map<String, dynamic>;
      state = state.copyWith(user: UserInfo.fromJson(me));
      await refreshAll();
      connectWS();
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> completeAuth(String access, String refresh, Map<String, dynamic> userJson) async {
    final next = state.config.copyWith(accessToken: access, refreshToken: refresh);
    _setupApi(next);
    state = state.copyWith(config: next, user: UserInfo.fromJson(userJson));
    await LocalConfigStore.save(next);
    await refreshAll();
    connectWS();
  }

  Future<void> refreshAll() async {
    try {
      final srvsRaw = await api.request('GET', '/api/v1/servers') as List;
      final grpsRaw = await api.request('GET', '/api/v1/server-groups') as List;
      final alertsRaw = await api.request('GET', '/api/v1/alerts?status=all') as List;
      state = state.copyWith(
        servers: srvsRaw.map((e) => ServerItem.fromJson(e as Map<String, dynamic>)).toList(),
        groups: grpsRaw.cast<Map<String, dynamic>>(),
        alerts: alertsRaw.map((e) => AlertEventItem.fromJson(e as Map<String, dynamic>)).toList(),
      );
    } catch (_) {}
  }

  void connectWS() {
    if (state.config.accessToken.isEmpty) return;
    _ws?.sink.close();
    try {
      final channel = WebSocketChannel.connect(api.buildWsUri('/api/v1/ws/events'));
      _ws = channel;
      state = state.copyWith(wsConnected: true);
      channel.stream.listen(
        (event) {
          try {
            final msg = jsonDecode(event.toString()) as Map<String, dynamic>;
            if (msg['type'] == 'server_metrics' && msg['data'] != null) {
              final d = msg['data'] as Map<String, dynamic>;
              final sid = d['server_id'] as String?;
              final st = d['status'] as String?;
              final sample = d['sample'] != null ? MetricsSample.fromJson(d['sample'] as Map<String, dynamic>) : null;
              final updated = state.servers
                  .map((s) => s.id == sid ? s.copyWith(status: st, latestMetrics: sample) : s)
                  .toList();
              state = state.copyWith(servers: updated);
            } else if (msg['type'] == 'alert_event' && msg['data'] != null) {
              final ev = AlertEventItem.fromJson(msg['data'] as Map<String, dynamic>);
              final list = List<AlertEventItem>.from(state.alerts);
              final idx = list.indexWhere((a) => a.id == ev.id);
              if (idx >= 0) {
                list[idx] = ev;
              } else {
                list.insert(0, ev);
              }
              state = state.copyWith(alerts: list);
            }
          } catch (_) {}
        },
        onDone: _scheduleWSReconnect,
        onError: (_) => _scheduleWSReconnect(),
      );
    } catch (_) {
      _scheduleWSReconnect();
    }
  }

  void _scheduleWSReconnect() {
    state = state.copyWith(wsConnected: false);
    _reconnectTimer?.cancel();
    if (state.isAuthenticated) {
      _reconnectTimer = Timer(const Duration(seconds: 4), connectWS);
    }
  }

  Future<void> logout() async {
    _reconnectTimer?.cancel();
    _ws?.sink.close();
    _ws = null;
    try {
      if (state.config.refreshToken.isNotEmpty) {
        await api.request('POST', '/api/v1/auth/logout', body: {'refresh_token': state.config.refreshToken});
      }
    } catch (_) {}
    final next = state.config.copyWith(accessToken: '', refreshToken: '');
    _setupApi(next);
    state = state.copyWith(config: next, clearUser: true, wsConnected: false, servers: [], alerts: []);
    await LocalConfigStore.save(next);
  }

  @override
  void dispose() {
    _reconnectTimer?.cancel();
    _ws?.sink.close();
    super.dispose();
  }
}

final appProvider = StateNotifierProvider<AppController, AppState>((ref) => AppController());
