import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homeport_app/core/api/api_client.dart';
import 'package:homeport_app/core/api/models.dart';
import 'package:homeport_app/core/state/app_state.dart';
import 'package:homeport_app/core/storage/local_config_store.dart';
import 'package:homeport_app/core/storage/local_vault_store.dart';
import 'package:homeport_app/main.dart';
import 'package:homeport_app/ui/shell/adaptive_shell.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

String _makeJwt({
  required String uid,
  required String usr,
  required String role,
  required int expEpochSec,
}) {
  final header = base64Url.encode(utf8.encode(jsonEncode({'alg': 'HS256', 'typ': 'JWT'}))).replaceAll('=', '');
  final payload = base64Url
      .encode(utf8.encode(jsonEncode({'uid': uid, 'usr': usr, 'role': role, 'pur': 'access', 'exp': expEpochSec})))
      .replaceAll('=', '');
  return '$header.$payload.sig';
}

class _FakeWebSocketSink implements WebSocketSink {
  _FakeWebSocketSink(this._onClose);

  final Future<void> Function() _onClose;
  final Completer<void> _doneCompleter = Completer<void>();
  bool closed = false;

  @override
  void add(dynamic data) {}

  @override
  void addError(Object error, [StackTrace? stackTrace]) {}

  @override
  Future addStream(Stream stream) async {
    await for (final _ in stream) {}
  }

  @override
  Future close([int? closeCode, String? closeReason]) async {
    closed = true;
    await _onClose();
    if (!_doneCompleter.isCompleted) {
      _doneCompleter.complete();
    }
  }

  @override
  Future get done => _doneCompleter.future;
}

class _FakeWebSocketChannel implements WebSocketChannel {
  _FakeWebSocketChannel({
    Future<void>? readyFuture,
    bool closeStreamOnSinkClose = true,
  })  : _ready = readyFuture ?? Future<void>.value(),
        _closeStreamOnSinkClose = closeStreamOnSinkClose {
    _sink = _FakeWebSocketSink(() async {
      if (_closeStreamOnSinkClose && !_incoming.isClosed) {
        await _incoming.close();
      }
    });
  }

  final Future<void> _ready;
  final bool _closeStreamOnSinkClose;
  final StreamController<dynamic> _incoming = StreamController<dynamic>.broadcast();
  late final _FakeWebSocketSink _sink;

  @override
  int? get closeCode => null;

  @override
  String? get closeReason => null;

  @override
  String? get protocol => null;

  @override
  Future<void> get ready => _ready;

  @override
  WebSocketSink get sink => _sink;

  @override
  Stream get stream => _incoming.stream;

  bool get isClosed => _sink.closed;

  Future<void> simulateRemoteClose() async {
    if (!_incoming.isClosed) {
      await _incoming.close();
    }
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeApiClient extends ApiClient {
  _FakeApiClient({
    required super.baseUrl,
    super.accessToken,
    super.refreshToken,
  });

  Future<dynamic> Function(String method, String path)? onRequest;
  Future<RefreshResult> Function()? onRefresh;
  final List<String> requests = [];

  @override
  Future<dynamic> request(
    String method,
    String path, {
    Object? body,
    bool retryAuth = true,
    Duration? timeout,
  }) async {
    requests.add('$method $path');
    final handler = onRequest;
    if (handler != null) {
      return handler(method, path);
    }
    if (path == '/api/v1/auth/me') {
      return {
        'id': 'u1',
        'username': 'admin',
        'role': 'admin',
        'totp_enabled': false,
      };
    }
    if (path == '/api/v1/servers' || path == '/api/v1/server-groups' || path == '/api/v1/alerts?status=all') {
      return <dynamic>[];
    }
    return <String, dynamic>{};
  }

  @override
  Future<RefreshResult> refreshAccessTokenWithStatus({
    Duration timeout = const Duration(seconds: 8),
  }) async {
    if (onRefresh != null) {
      return onRefresh!();
    }
    return RefreshResult.refreshed;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmpDir;
  late LocalVaultStore vault;

  setUp(() async {
    tmpDir = await Directory.systemTemp.createTemp('homeport_bg_resume_');
    vault = LocalVaultStore(fileOverride: File('${tmpDir.path}/vault.json'));
    await vault.load();
  });

  tearDown(() async {
    if (await tmpDir.exists()) {
      await tmpDir.delete(recursive: true);
    }
  });

  group('Background resume & cold-start session hydration', () {
    testWidgets('background pause -> resume keeps online mode without flashing standalone or offline banner',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final token = _makeJwt(uid: 'u1', usr: 'admin', role: 'admin', expEpochSec: nowSec + 3600);
      final savedConfigs = <AppLocalConfig>[];
      final initialCfg = AppLocalConfig(
        serverUrl: 'http://10.0.0.2:8080',
        accessToken: token,
        refreshToken: 'rt-1',
        cachedUser: UserInfo(id: 'u1', username: 'admin', role: 'admin', totpEnabled: false),
        autoCheckUpdates: false,
      );

      final fakeApi = _FakeApiClient(baseUrl: initialCfg.serverUrl);
      final channels = <_FakeWebSocketChannel>[];

      final ctrl = AppController(
        vaultOverride: vault,
        apiOverride: fakeApi,
        configLoader: () async => initialCfg,
        configSaver: (cfg) async => savedConfigs.add(cfg),
        wsChannelFactory: (_) {
          final ch = _FakeWebSocketChannel();
          channels.add(ch);
          return ch;
        },
        wsReconnectDelay: const Duration(milliseconds: 50),
      );
      ctrl.syncHandler = (_, __) async => '';

      final states = <AppState>[];
      final sub = ctrl.addListener((s) => states.add(s));
      addTearDown(sub);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appProvider.overrideWith((_) => ctrl),
          ],
          child: const HomeportApp(),
        ),
      );

      await tester.pump();
      await tester.pump(const Duration(milliseconds: 20));
      await tester.pump(const Duration(milliseconds: 20));

      expect(find.byType(AdaptiveShell), findsOneWidget);
      expect(ctrl.state.isStandalone, isFalse);
      expect(ctrl.state.wsConnected, isTrue);
      expect(ctrl.state.isRemoteOffline, isFalse);
      expect(channels.length, 1);

      states.clear();

      // Simulate app entering background -> WS closes while backgrounded
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump(const Duration(milliseconds: 20));

      expect(channels.first.isClosed, isTrue);
      expect(ctrl.state.isStandalone, isFalse);
      expect(ctrl.state.isRemoteOffline, isFalse);
      expect(find.text('远端母港不可达，已自动切换本地直连模式'), findsNothing);
      expect(find.text('单机'), findsNothing);
      expect(find.text('本地降级'), findsNothing);

      // Simulate typical Flutter 3.13+ resume sequence: hidden -> inactive -> resumed
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 20));

      expect(channels.length, 2);
      expect(ctrl.state.isStandalone, isFalse);
      expect(ctrl.state.wsConnected, isTrue);
      expect(ctrl.state.isRemoteOffline, isFalse);
      expect(find.text('远端母港不可达，已自动切换本地直连模式'), findsNothing);
      expect(find.text('单机'), findsNothing);
      expect(find.text('本地降级'), findsNothing);

      // Throughout the entire lifecycle transition, neither standalone nor offline state ever flashed.
      expect(states.any((s) => s.isStandalone), isFalse);
      expect(states.any((s) => s.isRemoteOffline), isFalse);
    });

    testWidgets('background resume shows offline banner when server is genuinely unreachable and recovers on reconnect',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final token = _makeJwt(uid: 'u1', usr: 'admin', role: 'admin', expEpochSec: nowSec + 3600);
      final initialCfg = AppLocalConfig(
        serverUrl: 'http://10.0.0.2:8080',
        accessToken: token,
        refreshToken: 'rt-1',
        cachedUser: UserInfo(id: 'u1', username: 'admin', role: 'admin', totpEnabled: false),
        autoCheckUpdates: false,
      );

      final fakeApi = _FakeApiClient(baseUrl: initialCfg.serverUrl);
      var failWs = false;
      var wsAttempts = 0;

      final ctrl = AppController(
        vaultOverride: vault,
        apiOverride: fakeApi,
        configLoader: () async => initialCfg,
        configSaver: (_) async {},
        wsChannelFactory: (_) {
          wsAttempts++;
          if (failWs) {
            return _FakeWebSocketChannel(
              readyFuture: Future<void>.error(const SocketException('Connection refused')),
            );
          }
          return _FakeWebSocketChannel();
        },
        wsReconnectDelay: const Duration(milliseconds: 40),
      );
      ctrl.syncHandler = (_, __) async => '';

      await tester.pumpWidget(
        ProviderScope(
          overrides: [appProvider.overrideWith((_) => ctrl)],
          child: const HomeportApp(),
        ),
      );

      await tester.pump();
      await tester.pump(const Duration(milliseconds: 20));
      expect(ctrl.state.wsConnected, isTrue);

      // Pause then make server unreachable on resume
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      failWs = true;

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 10));

      expect(ctrl.state.isStandalone, isFalse);
      expect(ctrl.state.isRemoteOffline, isTrue);
      expect(ctrl.state.useRemoteServer, isFalse);
      expect(find.text('远端母港不可达，已自动切换本地直连模式'), findsOneWidget);

      // Server comes back before next reconnect tick
      failWs = false;
      await tester.pump(const Duration(milliseconds: 60));
      await tester.pump(const Duration(milliseconds: 10));

      expect(wsAttempts, greaterThanOrEqualTo(3));
      expect(ctrl.state.wsConnected, isTrue);
      expect(ctrl.state.isRemoteOffline, isFalse);
      expect(ctrl.state.useRemoteServer, isTrue);
      expect(find.text('远端母港不可达，已自动切换本地直连模式'), findsNothing);
    });

    test('cold start with cachedUser avoids standalone flash while /auth/me is pending', () async {
      final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final token = _makeJwt(uid: 'u1', usr: 'admin', role: 'admin', expEpochSec: nowSec + 3600);
      final meCompleter = Completer<Map<String, dynamic>>();

      final fakeApi = _FakeApiClient(baseUrl: 'http://10.0.0.2:8080')
        ..onRequest = (method, path) async {
          if (path == '/api/v1/auth/me') {
            return meCompleter.future;
          }
          return <dynamic>[];
        };

      final initialCfg = AppLocalConfig(
        serverUrl: 'http://10.0.0.2:8080',
        accessToken: token,
        refreshToken: 'rt-1',
        cachedUser: UserInfo(id: 'u1', username: 'admin', role: 'admin', totpEnabled: true),
        autoCheckUpdates: false,
      );

      final ctrl = AppController(
        vaultOverride: vault,
        apiOverride: fakeApi,
        configLoader: () async => initialCfg,
        configSaver: (_) async {},
        wsChannelFactory: (_) => _FakeWebSocketChannel(),
      );
      ctrl.syncHandler = (_, __) async => '';
      addTearDown(ctrl.dispose);

      final loadedStates = <AppState>[];
      final sub = ctrl.addListener((s) {
        if (!s.loadingConfig) {
          loadedStates.add(s);
        }
      });
      addTearDown(sub);

      // Wait for config + vault load to finish while /auth/me is still pending
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(ctrl.state.loadingConfig, isFalse);
      expect(ctrl.state.isStandalone, isFalse);
      expect(ctrl.state.isRemoteOffline, isFalse);
      expect(ctrl.state.user?.username, 'admin');
      expect(loadedStates.any((s) => s.isStandalone), isFalse);
      expect(loadedStates.any((s) => s.isRemoteOffline), isFalse);

      meCompleter.complete({
        'id': 'u1',
        'username': 'admin',
        'role': 'admin',
        'totp_enabled': true,
      });
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(ctrl.state.isStandalone, isFalse);
      expect(ctrl.state.wsConnected, isTrue);
      expect(ctrl.state.isRemoteOffline, isFalse);
    });

    test('cold start migrates legacy JWT-only config without cachedUser and persists user after /auth/me', () async {
      final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final token = _makeJwt(uid: 'u9', usr: 'legacy-admin', role: 'admin', expEpochSec: nowSec + 3600);
      final meCompleter = Completer<Map<String, dynamic>>();
      final saved = <AppLocalConfig>[];

      final fakeApi = _FakeApiClient(baseUrl: 'http://10.0.0.2:8080')
        ..onRequest = (method, path) async {
          if (path == '/api/v1/auth/me') {
            return meCompleter.future;
          }
          return <dynamic>[];
        };

      final legacyCfg = AppLocalConfig(
        serverUrl: 'http://10.0.0.2:8080',
        accessToken: token,
        refreshToken: 'rt-legacy',
        cachedUser: null,
        autoCheckUpdates: false,
      );

      final ctrl = AppController(
        vaultOverride: vault,
        apiOverride: fakeApi,
        configLoader: () async => legacyCfg,
        configSaver: (c) async => saved.add(c),
        wsChannelFactory: (_) => _FakeWebSocketChannel(),
      );
      ctrl.syncHandler = (_, __) async => '';
      addTearDown(ctrl.dispose);

      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(ctrl.state.loadingConfig, isFalse);
      expect(ctrl.state.isStandalone, isFalse);
      expect(ctrl.state.isRemoteOffline, isFalse);
      expect(ctrl.state.user?.username, 'legacy-admin');

      meCompleter.complete({
        'id': 'u9',
        'username': 'legacy-admin',
        'role': 'admin',
        'totp_enabled': true,
      });
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(ctrl.state.wsConnected, isTrue);
      expect(saved.isNotEmpty, isTrue);
      expect(saved.last.cachedUser?.username, 'legacy-admin');
      expect(saved.last.cachedUser?.totpEnabled, isTrue);
    });

    test('revoked session (401) clears cached credentials and transitions to standalone mode', () async {
      final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final token = _makeJwt(uid: 'u1', usr: 'admin', role: 'admin', expEpochSec: nowSec + 3600);
      final saved = <AppLocalConfig>[];

      final fakeApi = _FakeApiClient(baseUrl: 'http://10.0.0.2:8080')
        ..onRequest = (method, path) async {
          if (path == '/api/v1/auth/me') {
            throw ApiException('invalid or expired token', 401);
          }
          return <dynamic>[];
        };

      final initialCfg = AppLocalConfig(
        serverUrl: 'http://10.0.0.2:8080',
        accessToken: token,
        refreshToken: 'rt-revoked',
        cachedUser: UserInfo(id: 'u1', username: 'admin', role: 'admin', totpEnabled: false),
        autoCheckUpdates: false,
      );

      final ctrl = AppController(
        vaultOverride: vault,
        apiOverride: fakeApi,
        configLoader: () async => initialCfg,
        configSaver: (c) async => saved.add(c),
        wsChannelFactory: (_) => _FakeWebSocketChannel(),
      );
      addTearDown(ctrl.dispose);

      await Future<void>.delayed(const Duration(milliseconds: 30));

      expect(ctrl.state.isStandalone, isTrue);
      expect(ctrl.state.user, isNull);
      expect(ctrl.state.config.accessToken, isEmpty);
      expect(ctrl.state.config.cachedUser, isNull);
      expect(saved.isNotEmpty, isTrue);
      expect(saved.last.accessToken, isEmpty);
      expect(saved.last.cachedUser, isNull);
    });

    test('stale WS onDone firing after a newer WS connects does not flip state offline', () async {
      final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final token = _makeJwt(uid: 'u1', usr: 'admin', role: 'admin', expEpochSec: nowSec + 3600);
      final initialCfg = AppLocalConfig(
        serverUrl: 'http://10.0.0.2:8080',
        accessToken: token,
        refreshToken: 'rt-1',
        cachedUser: UserInfo(id: 'u1', username: 'admin', role: 'admin', totpEnabled: false),
        autoCheckUpdates: false,
      );

      final fakeApi = _FakeApiClient(baseUrl: initialCfg.serverUrl);
      final channels = <_FakeWebSocketChannel>[];

      final ctrl = AppController(
        vaultOverride: vault,
        apiOverride: fakeApi,
        configLoader: () async => initialCfg,
        configSaver: (_) async {},
        wsChannelFactory: (_) {
          // Keep stream open on sink.close() so we can manually fire stale onDone later
          final ch = _FakeWebSocketChannel(closeStreamOnSinkClose: false);
          channels.add(ch);
          return ch;
        },
      );
      ctrl.syncHandler = (_, __) async => '';
      addTearDown(ctrl.dispose);

      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(channels.length, 1);
      expect(ctrl.state.wsConnected, isTrue);

      // Trigger a fresh reconnect while channel #1 has not emitted onDone yet
      ctrl.connectWS();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(channels.length, 2);
      expect(ctrl.state.wsConnected, isTrue);

      // Now channel #1 emits a late onDone
      await channels[0].simulateRemoteClose();
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(ctrl.state.wsConnected, isTrue);
      expect(ctrl.state.serverOnline, isTrue);
      expect(ctrl.state.isRemoteOffline, isFalse);
    });

    test('proactively refreshes expiring JWT before opening WS on resume', () async {
      final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final expiringToken = _makeJwt(uid: 'u1', usr: 'admin', role: 'admin', expEpochSec: nowSec + 10);
      final freshToken = _makeJwt(uid: 'u1', usr: 'admin', role: 'admin', expEpochSec: nowSec + 7200);
      final initialCfg = AppLocalConfig(
        serverUrl: 'http://10.0.0.2:8080',
        accessToken: expiringToken,
        refreshToken: 'rt-1',
        cachedUser: UserInfo(id: 'u1', username: 'admin', role: 'admin', totpEnabled: false),
        autoCheckUpdates: false,
      );

      var refreshCalls = 0;
      late _FakeApiClient fakeApi;
      fakeApi = _FakeApiClient(
        baseUrl: initialCfg.serverUrl,
        accessToken: expiringToken,
        refreshToken: 'rt-1',
      )..onRefresh = () async {
          refreshCalls++;
          fakeApi.accessToken = freshToken;
          fakeApi.refreshToken = 'rt-2';
          return RefreshResult.refreshed;
        };

      final openedUris = <Uri>[];
      final ctrl = AppController(
        vaultOverride: vault,
        apiOverride: fakeApi,
        configLoader: () async => initialCfg,
        configSaver: (_) async {},
        wsChannelFactory: (uri) {
          openedUris.add(uri);
          return _FakeWebSocketChannel();
        },
      );
      ctrl.syncHandler = (_, __) async => '';
      addTearDown(ctrl.dispose);

      await Future<void>.delayed(const Duration(milliseconds: 30));

      expect(refreshCalls, 1);
      expect(openedUris.last.queryParameters['token'], freshToken);
      expect(ctrl.state.wsConnected, isTrue);
      expect(ctrl.state.isRemoteOffline, isFalse);
    });
  });
}
