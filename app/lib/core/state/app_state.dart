import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:web_socket_channel/web_socket_channel.dart';
import '../agent/local_agent_runner.dart';
import '../agent/quick_command_service.dart';
import '../api/api_client.dart';
import '../api/models.dart';
import '../ops/ops_gateway.dart';
import '../ssh/direct_metrics_collector.dart';
import '../ssh/direct_sftp_service.dart';
import '../ssh/direct_ssh_pool.dart';
import '../storage/local_config_store.dart';
import '../storage/local_vault_store.dart';
import '../sync/sync_service.dart';

class AppState {
  final bool loadingConfig;
  final AppLocalConfig config;
  final UserInfo? user;
  final List<ServerItem> servers;
  final List<Map<String, dynamic>> groups;
  final List<AlertEventItem> alerts;
  final bool wsConnected;
  final bool serverOnline;
  final bool reconnecting;
  final bool masterPasswordEnabled;
  final bool vaultLocked;
  final bool syncing;
  final String syncNotice;

  const AppState({
    this.loadingConfig = true,
    this.config = const AppLocalConfig(),
    this.user,
    this.servers = const [],
    this.groups = const [],
    this.alerts = const [],
    this.wsConnected = false,
    this.serverOnline = false,
    this.reconnecting = false,
    this.masterPasswordEnabled = false,
    this.vaultLocked = false,
    this.syncing = false,
    this.syncNotice = '',
  });

  bool get isServerAuthenticated => user != null && config.accessToken.isNotEmpty;
  bool get isAuthenticated => isServerAuthenticated;
  bool get isStandalone => !isServerAuthenticated;
  bool get useRemoteServer => isServerAuthenticated && (wsConnected || serverOnline);
  bool get isRemoteOffline => isServerAuthenticated && !wsConnected && !serverOnline && !reconnecting;
  bool get isAdmin => isStandalone || user?.role == 'admin';
  bool get canOperate => isStandalone || user?.role == 'admin' || user?.role == 'operator';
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
    bool? serverOnline,
    bool? reconnecting,
    bool? masterPasswordEnabled,
    bool? vaultLocked,
    bool? syncing,
    String? syncNotice,
  }) {
    return AppState(
      loadingConfig: loadingConfig ?? this.loadingConfig,
      config: config ?? this.config,
      user: clearUser ? null : (user ?? this.user),
      servers: servers ?? this.servers,
      groups: groups ?? this.groups,
      alerts: alerts ?? this.alerts,
      wsConnected: wsConnected ?? this.wsConnected,
      serverOnline: serverOnline ?? this.serverOnline,
      reconnecting: reconnecting ?? this.reconnecting,
      masterPasswordEnabled: masterPasswordEnabled ?? this.masterPasswordEnabled,
      vaultLocked: vaultLocked ?? this.vaultLocked,
      syncing: syncing ?? this.syncing,
      syncNotice: syncNotice ?? this.syncNotice,
    );
  }
}

class AppController extends StateNotifier<AppState> {
  AppController({
    bool autoInit = true,
    AppState initialState = const AppState(),
    LocalVaultStore? vaultOverride,
    WebSocketChannel Function(Uri uri)? wsChannelFactory,
    Future<AppLocalConfig> Function()? configLoader,
    Future<void> Function(AppLocalConfig)? configSaver,
    ApiClient? apiOverride,
    Duration wsReconnectDelay = const Duration(seconds: 4),
    Duration wsReadyTimeout = const Duration(seconds: 5),
    Duration sessionTimeout = const Duration(seconds: 8),
  })  : vault = vaultOverride ?? LocalVaultStore(),
        _wsChannelFactory = wsChannelFactory ?? WebSocketChannel.connect,
        _configLoader = configLoader ?? LocalConfigStore.load,
        _configSaver = configSaver ?? LocalConfigStore.save,
        _apiOverride = apiOverride,
        _wsReconnectDelay = wsReconnectDelay,
        _wsReadyTimeout = wsReadyTimeout,
        _sessionTimeout = sessionTimeout,
        super(initialState) {
    sshPool = DirectSshPool(vault);
    metricsCollector = DirectMetricsCollector(pool: sshPool, vault: vault);
    sftpService = DirectSftpService(sshPool);
    agentRunner = LocalAgentRunner(
      vault: vault,
      sshPool: sshPool,
      metricsCollector: metricsCollector,
      sftpService: sftpService,
    );
    quickCommandService = LocalQuickCommandService(
      vault: vault,
      sshPool: sshPool,
      llmClient: agentRunner.llmClient,
    );
    ops = OpsGateway(
      getApi: () => api,
      isRemotePreferred: () => state.useRemoteServer,
      vault: vault,
      sshPool: sshPool,
      metricsCollector: metricsCollector,
      sftpService: sftpService,
      onStateReload: () async {
        if (state.useRemoteServer) {
          await refreshAll();
        } else {
          await _loadVaultIntoState();
        }
      },
      onServerUnreachable: markServerUnreachable,
      onRemoteMutated: () async {
        await syncNow();
      },
    )
      ..localAgentChat = agentRunner.chat
      ..localAgentApproval = agentRunner.resolveApproval
      ..localQuickCommand = quickCommandService.suggestQuickCommand
      ..localQuickExecute = quickCommandService.executeQuickCommand
      ..localQuickExplain = quickCommandService.explainQuickOutput
      ..localLlmTest = (id) async {
        final p = vault.getLlmProvider(id);
        if (p == null) return {'ok': false, 'error': '未找到模型渠道'};
        return agentRunner.llmClient.testProvider(p, vault.decryptProviderApiKey(p));
      };
    syncHandler = SyncService.syncWithServer;
    if (autoInit) {
      _init();
    }
  }

  final LocalVaultStore vault;
  final WebSocketChannel Function(Uri uri) _wsChannelFactory;
  final Future<AppLocalConfig> Function() _configLoader;
  final Future<void> Function(AppLocalConfig) _configSaver;
  final ApiClient? _apiOverride;
  final Duration _wsReconnectDelay;
  final Duration _wsReadyTimeout;
  final Duration _sessionTimeout;

  late final DirectSshPool sshPool;
  late final DirectMetricsCollector metricsCollector;
  late final DirectSftpService sftpService;
  late final LocalAgentRunner agentRunner;
  late final LocalQuickCommandService quickCommandService;
  late final OpsGateway ops;

  Future<String> Function(ApiClient api, LocalVaultStore vault)? syncHandler;

  late ApiClient api = _apiOverride ?? ApiClient(baseUrl: state.config.serverUrl);
  WebSocketChannel? _ws;
  Timer? _reconnectTimer;
  bool _startupCheckRunning = false;
  bool _isBackgrounded = false;
  int _wsAttemptSeq = 0;
  bool _sessionVerified = false;

  UserInfo? _hydrateCachedUser(AppLocalConfig cfg) {
    if (cfg.accessToken.isEmpty) return null;
    if (cfg.cachedUser != null) return cfg.cachedUser;
    final payload = ApiClient.decodeJwtPayload(cfg.accessToken);
    if (payload == null) return null;
    final uid = payload['uid'] as String? ?? '';
    final usr = payload['usr'] as String? ?? '';
    final role = payload['role'] as String? ?? 'viewer';
    if (uid.isEmpty && usr.isEmpty) return null;
    return UserInfo(id: uid, username: usr, role: role, totpEnabled: false);
  }

  bool _sameUser(UserInfo? a, UserInfo? b) {
    if (identical(a, b)) return true;
    if (a == null || b == null) return false;
    return a.id == b.id && a.username == b.username && a.role == b.role && a.totpEnabled == b.totpEnabled;
  }

  Future<void> _init() async {
    final cfg = await _configLoader();
    if (!mounted) return;
    _setupApi(cfg);
    await vault.load();
    if (!mounted) return;
    final hydratedUser = _hydrateCachedUser(cfg);

    if (vault.isLocked) {
      state = state.copyWith(
        config: cfg,
        user: hydratedUser,
        serverOnline: hydratedUser != null,
        reconnecting: hydratedUser != null,
        loadingConfig: false,
        masterPasswordEnabled: vault.isMasterPasswordEnabled,
        vaultLocked: true,
      );
      return;
    }

    await _loadVaultIntoState(
      configOverride: cfg,
      loadingDone: true,
      userOverride: hydratedUser,
      serverOnlineOverride: hydratedUser != null,
      reconnectingOverride: hydratedUser != null,
    );
    if (!mounted) return;
    await _postUnlockResume();
  }

  Future<void> _postUnlockResume() async {
    if (!mounted) return;
    if (state.config.accessToken.isNotEmpty) {
      final ok = await restoreSession(preserveOnline: state.serverOnline);
      if (!mounted) return;
      if (!ok) {
        unawaited(runStartupAlertCheck());
      }
    } else {
      unawaited(runStartupAlertCheck());
    }
  }

  Future<void> _loadVaultIntoState({
    AppLocalConfig? configOverride,
    bool? loadingDone,
    UserInfo? userOverride,
    bool? serverOnlineOverride,
    bool? reconnectingOverride,
    bool onlyIfOffline = false,
  }) async {
    await vault.load();
    if (!mounted) return;
    if (onlyIfOffline && state.useRemoteServer) return;
    final effectiveCfg = configOverride ?? state.config;
    final effectiveUser = userOverride ?? state.user;
    final effectiveOnline = serverOnlineOverride ?? state.serverOnline;
    final effectiveRemote =
        effectiveUser != null && effectiveCfg.accessToken.isNotEmpty && (state.wsConnected || effectiveOnline);
    final visibleServers = vault.servers
        .where((s) => effectiveRemote || !s.isLocal)
        .map((s) => s.toServerItem())
        .toList();
    state = state.copyWith(
      config: effectiveCfg,
      user: effectiveUser,
      serverOnline: effectiveOnline,
      reconnecting: reconnectingOverride ?? state.reconnecting,
      loadingConfig: loadingDone == true ? false : state.loadingConfig,
      masterPasswordEnabled: vault.isMasterPasswordEnabled,
      vaultLocked: vault.isLocked,
      servers: visibleServers,
      groups: vault.groups.map((g) => g.toJson()).toList(),
      alerts: List<AlertEventItem>.from(vault.alertEvents),
    );
  }

  void _setupApi(AppLocalConfig cfg) {
    final override = _apiOverride;
    if (override != null) {
      override
        ..baseUrl = cfg.serverUrl
        ..accessToken = cfg.accessToken
        ..refreshToken = cfg.refreshToken;
      api = override;
      return;
    }
    api = ApiClient(
      baseUrl: cfg.serverUrl,
      accessToken: cfg.accessToken,
      refreshToken: cfg.refreshToken,
      onTokensUpdated: (acc, ref) async {
        final next = state.config.copyWith(accessToken: acc, refreshToken: ref);
        state = state.copyWith(config: next);
        await _configSaver(next);
      },
    );
  }

  void markServerUnreachable() {
    if (_isBackgrounded) return;
    if (!state.serverOnline && !state.wsConnected && !state.reconnecting) return;
    final seq = ++_wsAttemptSeq;
    _detachAndCloseWs();
    _markOfflineAndScheduleRetry(seq);
  }

  void clearSyncNotice() {
    if (state.syncNotice.isNotEmpty) {
      state = state.copyWith(syncNotice: '');
    }
  }

  // --- Lifecycle controls ---

  void onAppPaused() {
    if (_isBackgrounded) return;
    _isBackgrounded = true;
    _wsAttemptSeq++;
    _reconnectTimer?.cancel();
    _detachAndCloseWs();
  }

  void onAppResumed() {
    final wasBackgrounded = _isBackgrounded;
    _isBackgrounded = false;
    if (!state.isServerAuthenticated || vault.isLocked) return;
    if (!wasBackgrounded && _ws != null && state.wsConnected) return;
    final preserveOnline = state.serverOnline || state.wsConnected;
    if (!_sessionVerified) {
      unawaited(restoreSession(preserveOnline: preserveOnline));
      return;
    }
    unawaited(_reconnectNow(preserveOnline: preserveOnline, refreshAfter: true));
  }

  void _detachAndCloseWs() {
    final old = _ws;
    _ws = null;
    if (old != null) {
      unawaited(old.sink.close().catchError((_) {}));
    }
  }

  // --- Master password controls ---

  Future<bool> unlockVault(String password) async {
    final ok = await vault.unlockWithPassword(password);
    if (!ok || !mounted) return false;
    final hydratedUser = state.user ?? _hydrateCachedUser(state.config);
    final preserve = hydratedUser != null && (state.serverOnline || !_sessionVerified);
    await _loadVaultIntoState(
      userOverride: hydratedUser,
      serverOnlineOverride: preserve ? true : null,
      reconnectingOverride: preserve && !_sessionVerified ? true : null,
    );
    if (!mounted) return true;
    await _postUnlockResume();
    return true;
  }

  Future<void> enableMasterPassword(String password) async {
    await vault.enableMasterPassword(password);
    state = state.copyWith(masterPasswordEnabled: true, vaultLocked: false);
  }

  Future<bool> changeMasterPassword(String oldPassword, String newPassword) async {
    return vault.changeMasterPassword(oldPassword, newPassword);
  }

  Future<bool> disableMasterPassword(String password) async {
    final ok = await vault.disableMasterPassword(password);
    if (ok) {
      state = state.copyWith(masterPasswordEnabled: false, vaultLocked: false);
    }
    return ok;
  }

  void lockVault() {
    if (!vault.isMasterPasswordEnabled) return;
    vault.lock();
    sshPool.closeAll();
    state = state.copyWith(
      vaultLocked: true,
      servers: const [],
      groups: const [],
      alerts: const [],
    );
  }

  // --- Startup & manual foreground alert check ---

  Future<void> runStartupAlertCheck() async {
    if (_startupCheckRunning || vault.isLocked) return;
    _startupCheckRunning = true;
    try {
      await vault.load();
      final targets = vault.servers.where((s) => !s.isLocal).toList();
      if (targets.isEmpty) return;

      await Future.wait(
        targets.map((s) => metricsCollector.collectOnce(s.id).catchError((_) => null)),
      );
      await ops.runLocalAlertCheck();
      if (!state.useRemoteServer) {
        await _loadVaultIntoState(onlyIfOffline: true);
      }
    } finally {
      _startupCheckRunning = false;
    }
  }

  // --- Preferences ---

  Future<void> setServerUrl(String url) async {
    final normalized = api.normalizeBase(url);
    final saved = List<String>.from(state.config.savedServerUrls);
    if (!saved.contains(normalized)) {
      saved.insert(0, normalized);
    }
    final next = state.config.copyWith(serverUrl: normalized, savedServerUrls: saved);
    _setupApi(next);
    state = state.copyWith(config: next);
    await _configSaver(next);
  }

  Future<void> setThemePreference(String pref) async {
    final normalized = (pref == 'system' || pref == 'light' || pref == 'dark') ? pref : 'dark';
    final next = state.config.copyWith(themePreference: normalized);
    state = state.copyWith(config: next);
    await _configSaver(next);
  }

  Future<void> toggleTheme() async {
    final nextPref = state.config.darkMode ? 'light' : 'dark';
    await setThemePreference(nextPref);
  }

  Future<void> setAutoCheckUpdates(bool enabled) async {
    final next = state.config.copyWith(autoCheckUpdates: enabled);
    state = state.copyWith(config: next);
    await _configSaver(next);
  }

  Future<void> setUpdateMirrorMode(String mode) async {
    final next = state.config.copyWith(updateMirrorMode: mode);
    state = state.copyWith(config: next);
    await _configSaver(next);
  }

  Future<void> setCustomUpdateMirrorPrefix(String prefix) async {
    final next = state.config.copyWith(customUpdateMirrorPrefix: prefix);
    state = state.copyWith(config: next);
    await _configSaver(next);
  }

  Future<void> setSkippedUpdateVersion(String version) async {
    final next = state.config.copyWith(skippedUpdateVersion: version);
    state = state.copyWith(config: next);
    await _configSaver(next);
  }

  // --- Remote server session & sync ---

  Future<bool> restoreSession({bool preserveOnline = false}) async {
    if (state.config.accessToken.isEmpty) return false;
    final seq = ++_wsAttemptSeq;
    _reconnectTimer?.cancel();
    if (preserveOnline || state.serverOnline || state.wsConnected) {
      state = state.copyWith(reconnecting: true);
    }

    try {
      final me = await api.request('GET', '/api/v1/auth/me', timeout: _sessionTimeout) as Map<String, dynamic>;
      if (!mounted || seq != _wsAttemptSeq) return false;
      final user = UserInfo.fromJson(me);
      _sessionVerified = true;

      var nextCfg = state.config;
      if (!_sameUser(state.config.cachedUser, user)) {
        nextCfg = state.config.copyWith(cachedUser: user);
        await _configSaver(nextCfg);
        if (!mounted || seq != _wsAttemptSeq) return false;
      }

      state = state.copyWith(
        config: nextCfg,
        user: user,
        serverOnline: true,
      );
      await syncNow();
      await refreshAll();
      if (!mounted || seq != _wsAttemptSeq) return true;
      if (!_isBackgrounded) {
        await _reconnectNow(preserveOnline: true, refreshAfter: false);
      }
      return true;
    } catch (e) {
      if (!mounted || seq != _wsAttemptSeq || _isBackgrounded) return false;
      if (e is ApiException && e.statusCode == 401) {
        await _handleSessionRevoked();
        return false;
      }
      state = state.copyWith(serverOnline: false, wsConnected: false, reconnecting: false);
      await _loadVaultIntoState(onlyIfOffline: true);
      if (state.isServerAuthenticated) {
        _scheduleReconnectTimer();
      }
      return false;
    }
  }

  Future<void> _handleSessionRevoked() async {
    _wsAttemptSeq++;
    _reconnectTimer?.cancel();
    _detachAndCloseWs();
    _sessionVerified = false;
    final next = state.config.copyWith(
      accessToken: '',
      refreshToken: '',
      clearCachedUser: true,
    );
    _setupApi(next);
    state = state.copyWith(
      config: next,
      clearUser: true,
      wsConnected: false,
      serverOnline: false,
      reconnecting: false,
    );
    await _configSaver(next);
    await _loadVaultIntoState(onlyIfOffline: true);
  }

  Future<void> completeAuth(String access, String refresh, Map<String, dynamic> userJson) async {
    final user = UserInfo.fromJson(userJson);
    final next = state.config.copyWith(
      accessToken: access,
      refreshToken: refresh,
      cachedUser: user,
    );
    _sessionVerified = true;
    _setupApi(next);
    state = state.copyWith(
      config: next,
      user: user,
      serverOnline: true,
      reconnecting: true,
    );
    await _configSaver(next);
    await syncNow();
    await refreshAll();
    connectWS();
  }

  Future<void> syncNow() async {
    if (!mounted || !state.useRemoteServer || state.user?.role != 'admin' || vault.isLocked) {
      return;
    }
    final handler = syncHandler;
    if (handler == null || state.syncing) return;
    state = state.copyWith(syncing: true);
    try {
      final notice = await handler(api, vault);
      if (!mounted) return;
      state = state.copyWith(
        syncing: false,
        syncNotice: notice.isNotEmpty ? notice : state.syncNotice,
      );
    } catch (_) {
      if (mounted) {
        state = state.copyWith(syncing: false);
      }
    }
  }

  /// Refreshes visible state after a bulk config import without the heavier
  /// startup alert sweep used by manual pull-to-refresh.
  Future<void> reloadAfterImport() async {
    if (state.useRemoteServer) {
      await refreshAll();
    } else {
      await _loadVaultIntoState();
    }
  }

  Future<void> refreshAll() async {
    if (!state.useRemoteServer) {
      await runStartupAlertCheck();
      await _loadVaultIntoState(onlyIfOffline: true);
      return;
    }
    try {
      final srvsRaw = await api.request('GET', '/api/v1/servers') as List;
      final grpsRaw = await api.request('GET', '/api/v1/server-groups') as List;
      final alertsRaw = await api.request('GET', '/api/v1/alerts?status=all') as List;
      if (!mounted) return;
      state = state.copyWith(
        serverOnline: true,
        servers: srvsRaw.map((e) => ServerItem.fromJson(e as Map<String, dynamic>)).toList(),
        groups: grpsRaw.cast<Map<String, dynamic>>(),
        alerts: alertsRaw.map((e) => AlertEventItem.fromJson(e as Map<String, dynamic>)).toList(),
      );
    } catch (e) {
      if (e is ApiException && e.statusCode == 401) {
        await _handleSessionRevoked();
        return;
      }
      if (e is! ApiException && !_isBackgrounded) {
        markServerUnreachable();
        await _loadVaultIntoState(onlyIfOffline: true);
      }
    }
  }

  void connectWS() {
    if (state.config.accessToken.isEmpty || _isBackgrounded) return;
    unawaited(_reconnectNow(
      preserveOnline: state.serverOnline || state.wsConnected,
      refreshAfter: false,
    ));
  }

  Future<void> _reconnectNow({
    required bool preserveOnline,
    required bool refreshAfter,
  }) async {
    if (!mounted || _isBackgrounded || state.config.accessToken.isEmpty) return;
    final seq = ++_wsAttemptSeq;
    _reconnectTimer?.cancel();
    _detachAndCloseWs();

    if (preserveOnline) {
      state = state.copyWith(reconnecting: true);
    }

    if (api.isAccessTokenExpiringSoon() && api.refreshToken.isNotEmpty) {
      final refreshRes = await api.refreshAccessTokenWithStatus(timeout: _sessionTimeout);
      if (!mounted || _isBackgrounded || seq != _wsAttemptSeq) return;
      if (refreshRes == RefreshResult.rejected) {
        await _handleSessionRevoked();
        return;
      }
      if (refreshRes == RefreshResult.networkError) {
        _markOfflineAndScheduleRetry(seq);
        return;
      }
    }

    await _tryOpenWsChannel(seq, refreshAfter: refreshAfter);
  }

  bool _isNetworkWsError(Object error) {
    final inner = error is WebSocketChannelException ? (error.inner ?? error) : error;
    return inner is TimeoutException ||
        inner is SocketException ||
        inner is HandshakeException;
  }

  Future<void> _tryOpenWsChannel(
    int seq, {
    required bool refreshAfter,
    bool allowRefreshRetry = true,
  }) async {
    if (!mounted || _isBackgrounded || seq != _wsAttemptSeq || state.config.accessToken.isEmpty) {
      return;
    }

    WebSocketChannel channel;
    try {
      channel = _wsChannelFactory(api.buildWsUri('/api/v1/ws/events'));
    } catch (_) {
      _markOfflineAndScheduleRetry(seq);
      return;
    }

    try {
      await channel.ready.timeout(_wsReadyTimeout);
    } catch (e) {
      unawaited(channel.ready.catchError((_) {}));
      unawaited(channel.sink.close().catchError((_) {}));
      if (!mounted || _isBackgrounded || seq != _wsAttemptSeq) return;

      if (!_isNetworkWsError(e) && allowRefreshRetry && api.refreshToken.isNotEmpty) {
        final refreshRes = await api.refreshAccessTokenWithStatus(timeout: _sessionTimeout);
        if (!mounted || _isBackgrounded || seq != _wsAttemptSeq) return;
        if (refreshRes == RefreshResult.rejected) {
          await _handleSessionRevoked();
          return;
        }
        if (refreshRes == RefreshResult.refreshed) {
          await _tryOpenWsChannel(
            seq,
            refreshAfter: refreshAfter,
            allowRefreshRetry: false,
          );
          return;
        }
      }

      _markOfflineAndScheduleRetry(seq);
      return;
    }

    if (!mounted || _isBackgrounded || seq != _wsAttemptSeq || !state.isServerAuthenticated) {
      unawaited(channel.sink.close().catchError((_) {}));
      return;
    }

    final wasOffline = !state.serverOnline;
    _ws = channel;
    state = state.copyWith(wsConnected: true, serverOnline: true, reconnecting: false);

    channel.stream.listen(
      (event) {
        if (!mounted || seq != _wsAttemptSeq || _ws != channel) return;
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
      onDone: () => _handleWsDisconnected(seq, channel),
      onError: (_) => _handleWsDisconnected(seq, channel),
    );

    if (wasOffline || refreshAfter) {
      unawaited(() async {
        if (wasOffline) await syncNow();
        await refreshAll();
      }());
    }
  }

  void _handleWsDisconnected(int seq, WebSocketChannel channel) {
    if (!mounted || seq != _wsAttemptSeq || _ws != channel) return;
    _ws = null;
    if (_isBackgrounded || !state.isServerAuthenticated) return;
    if (state.wsConnected || state.serverOnline) {
      unawaited(_reconnectNow(preserveOnline: true, refreshAfter: false));
    } else {
      _markOfflineAndScheduleRetry(seq);
    }
  }

  void _markOfflineAndScheduleRetry(int seq) {
    if (!mounted || seq != _wsAttemptSeq || _isBackgrounded) return;
    final wasRemote = state.useRemoteServer;
    state = state.copyWith(wsConnected: false, serverOnline: false, reconnecting: false);
    if (wasRemote) {
      unawaited(_loadVaultIntoState(onlyIfOffline: true));
    }
    _scheduleReconnectTimer();
  }

  void _scheduleReconnectTimer() {
    _reconnectTimer?.cancel();
    if (!_isBackgrounded && state.isServerAuthenticated) {
      _reconnectTimer = Timer(_wsReconnectDelay, () {
        if (!mounted || _isBackgrounded || !state.isServerAuthenticated) return;
        if (!_sessionVerified) {
          unawaited(restoreSession());
        } else {
          unawaited(_reconnectNow(preserveOnline: false, refreshAfter: true));
        }
      });
    }
  }

  Future<void> logout() async {
    _wsAttemptSeq++;
    _reconnectTimer?.cancel();
    _detachAndCloseWs();
    _sessionVerified = false;
    try {
      if (state.config.refreshToken.isNotEmpty) {
        await api.request('POST', '/api/v1/auth/logout', body: {'refresh_token': state.config.refreshToken});
      }
    } catch (_) {}
    final next = state.config.copyWith(
      accessToken: '',
      refreshToken: '',
      clearCachedUser: true,
    );
    _setupApi(next);
    state = state.copyWith(
      config: next,
      clearUser: true,
      wsConnected: false,
      serverOnline: false,
      reconnecting: false,
    );
    await _configSaver(next);
    await _loadVaultIntoState();
  }

  @override
  void dispose() {
    _wsAttemptSeq++;
    _reconnectTimer?.cancel();
    _detachAndCloseWs();
    sshPool.closeAll();
    super.dispose();
  }
}

final appProvider = StateNotifierProvider<AppController, AppState>((ref) => AppController());
