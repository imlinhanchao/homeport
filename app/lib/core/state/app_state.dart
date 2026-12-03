import 'dart:async';
import 'dart:convert';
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
    this.masterPasswordEnabled = false,
    this.vaultLocked = false,
    this.syncing = false,
    this.syncNotice = '',
  });

  bool get isServerAuthenticated => user != null && config.accessToken.isNotEmpty;
  bool get isAuthenticated => isServerAuthenticated;
  bool get isStandalone => !isServerAuthenticated;
  bool get useRemoteServer => isServerAuthenticated && (wsConnected || serverOnline);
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
  })  : vault = vaultOverride ?? LocalVaultStore(),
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
  late final DirectSshPool sshPool;
  late final DirectMetricsCollector metricsCollector;
  late final DirectSftpService sftpService;
  late final LocalAgentRunner agentRunner;
  late final LocalQuickCommandService quickCommandService;
  late final OpsGateway ops;

  Future<String> Function(ApiClient api, LocalVaultStore vault)? syncHandler;

  late ApiClient api = ApiClient(baseUrl: state.config.serverUrl);
  WebSocketChannel? _ws;
  Timer? _reconnectTimer;
  bool _startupCheckRunning = false;

  Future<void> _init() async {
    final cfg = await LocalConfigStore.load();
    _setupApi(cfg);
    await vault.load();

    if (vault.isLocked) {
      state = state.copyWith(
        config: cfg,
        loadingConfig: false,
        masterPasswordEnabled: vault.isMasterPasswordEnabled,
        vaultLocked: true,
      );
      return;
    }

    await _loadVaultIntoState(configOverride: cfg, loadingDone: true);
    await _postUnlockResume();
  }

  Future<void> _postUnlockResume() async {
    if (state.config.accessToken.isNotEmpty) {
      final ok = await restoreSession();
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
  }) async {
    await vault.load();
    final visibleServers = vault.servers
        .where((s) => state.useRemoteServer || !s.isLocal)
        .map((s) => s.toServerItem())
        .toList();
    state = state.copyWith(
      config: configOverride ?? state.config,
      loadingConfig: loadingDone == true ? false : state.loadingConfig,
      masterPasswordEnabled: vault.isMasterPasswordEnabled,
      vaultLocked: vault.isLocked,
      servers: visibleServers,
      groups: vault.groups.map((g) => g.toJson()).toList(),
      alerts: List<AlertEventItem>.from(vault.alertEvents),
    );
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

  void markServerUnreachable() {
    if (!state.serverOnline && !state.wsConnected) return;
    state = state.copyWith(serverOnline: false, wsConnected: false);
    _scheduleWSReconnect();
  }

  void clearSyncNotice() {
    if (state.syncNotice.isNotEmpty) {
      state = state.copyWith(syncNotice: '');
    }
  }

  // --- Master password controls ---

  Future<bool> unlockVault(String password) async {
    final ok = await vault.unlockWithPassword(password);
    if (!ok) return false;
    await _loadVaultIntoState();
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
        await _loadVaultIntoState();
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

  // --- Remote server session & sync ---

  Future<bool> restoreSession() async {
    try {
      final me = await api.request('GET', '/api/v1/auth/me') as Map<String, dynamic>;
      state = state.copyWith(user: UserInfo.fromJson(me), serverOnline: true);
      await syncNow();
      await refreshAll();
      connectWS();
      return true;
    } catch (_) {
      state = state.copyWith(serverOnline: false, wsConnected: false);
      if (state.config.accessToken.isNotEmpty) {
        _scheduleWSReconnect();
      }
      return false;
    }
  }

  Future<void> completeAuth(String access, String refresh, Map<String, dynamic> userJson) async {
    final next = state.config.copyWith(accessToken: access, refreshToken: refresh);
    _setupApi(next);
    state = state.copyWith(
      config: next,
      user: UserInfo.fromJson(userJson),
      serverOnline: true,
    );
    await LocalConfigStore.save(next);
    await syncNow();
    await refreshAll();
    connectWS();
  }

  Future<void> syncNow() async {
    if (!state.useRemoteServer || state.user?.role != 'admin' || vault.isLocked) {
      return;
    }
    final handler = syncHandler;
    if (handler == null || state.syncing) return;
    state = state.copyWith(syncing: true);
    try {
      final notice = await handler(api, vault);
      state = state.copyWith(
        syncing: false,
        syncNotice: notice.isNotEmpty ? notice : state.syncNotice,
      );
    } catch (_) {
      state = state.copyWith(syncing: false);
    }
  }

  Future<void> refreshAll() async {
    if (!state.useRemoteServer) {
      await runStartupAlertCheck();
      await _loadVaultIntoState();
      return;
    }
    try {
      final srvsRaw = await api.request('GET', '/api/v1/servers') as List;
      final grpsRaw = await api.request('GET', '/api/v1/server-groups') as List;
      final alertsRaw = await api.request('GET', '/api/v1/alerts?status=all') as List;
      state = state.copyWith(
        serverOnline: true,
        servers: srvsRaw.map((e) => ServerItem.fromJson(e as Map<String, dynamic>)).toList(),
        groups: grpsRaw.cast<Map<String, dynamic>>(),
        alerts: alertsRaw.map((e) => AlertEventItem.fromJson(e as Map<String, dynamic>)).toList(),
      );
    } catch (e) {
      if (e is! ApiException) {
        markServerUnreachable();
        await _loadVaultIntoState();
      }
    }
  }

  void connectWS() {
    if (state.config.accessToken.isEmpty) return;
    _ws?.sink.close();
    try {
      final channel = WebSocketChannel.connect(api.buildWsUri('/api/v1/ws/events'));
      _ws = channel;
      final wasOffline = !state.serverOnline;
      state = state.copyWith(wsConnected: true, serverOnline: true);
      if (wasOffline) {
        unawaited(() async {
          await syncNow();
          await refreshAll();
        }());
      }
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
    state = state.copyWith(wsConnected: false, serverOnline: false);
    _reconnectTimer?.cancel();
    if (state.isServerAuthenticated) {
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
    state = state.copyWith(
      config: next,
      clearUser: true,
      wsConnected: false,
      serverOnline: false,
    );
    await LocalConfigStore.save(next);
    await _loadVaultIntoState();
  }

  @override
  void dispose() {
    _reconnectTimer?.cancel();
    _ws?.sink.close();
    sshPool.closeAll();
    super.dispose();
  }
}

final appProvider = StateNotifierProvider<AppController, AppState>((ref) => AppController());
