import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homeport_app/core/api/models.dart';
import 'package:homeport_app/core/state/app_state.dart';
import 'package:homeport_app/core/state/terminal_sessions_state.dart';
import 'package:homeport_app/core/storage/local_config_store.dart';
import 'package:homeport_app/core/storage/local_vault_store.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

class _RecordingWsSink implements WebSocketSink {
  _RecordingWsSink(this._onClose);

  final Future<void> Function() _onClose;
  final Completer<void> _done = Completer<void>();
  final List<dynamic> sent = [];
  bool closed = false;

  @override
  void add(dynamic data) {
    sent.add(data);
  }

  @override
  void addError(Object error, [StackTrace? stackTrace]) {}

  @override
  Future addStream(Stream stream) async {
    await for (final item in stream) {
      sent.add(item);
    }
  }

  @override
  Future close([int? closeCode, String? closeReason]) async {
    closed = true;
    await _onClose();
    if (!_done.isCompleted) {
      _done.complete();
    }
  }

  @override
  Future get done => _done.future;
}

class _FakeTerminalWsChannel implements WebSocketChannel {
  _FakeTerminalWsChannel({Future<void>? readyFuture}) : _ready = readyFuture ?? Future<void>.value() {
    _sink = _RecordingWsSink(() async {
      if (!_incoming.isClosed) {
        await _incoming.close();
      }
    });
  }

  final Future<void> _ready;
  final StreamController<dynamic> _incoming = StreamController<dynamic>.broadcast();
  late final _RecordingWsSink _sink;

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

  List<dynamic> get sent => _sink.sent;

  void emitMessage(dynamic msg) {
    if (!_incoming.isClosed) {
      _incoming.add(msg);
    }
  }

  Future<void> simulateRemoteDrop() async {
    if (!_incoming.isClosed) {
      await _incoming.close();
    }
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmpDir;
  late LocalVaultStore vault;

  setUp(() async {
    tmpDir = await Directory.systemTemp.createTemp('homeport_term_ka_');
    vault = LocalVaultStore(fileOverride: File('${tmpDir.path}/vault.json'));
    await vault.load();
  });

  tearDown(() async {
    if (await tmpDir.exists()) {
      await tmpDir.delete(recursive: true);
    }
  });

  AppState onlineAppState() => AppState(
        loadingConfig: false,
        config: const AppLocalConfig(
          serverUrl: 'http://127.0.0.1:8080',
          accessToken: 'valid-token',
          refreshToken: 'refresh-token',
          autoCheckUpdates: false,
        ),
        user: UserInfo(id: 'u1', username: 'admin', role: 'admin', totpEnabled: false),
        servers: [
          ServerItem(
            id: 's1',
            name: 'prod-01',
            groupId: '',
            host: '10.0.0.10',
            port: 22,
            credentialId: 'c1',
            jumpServerId: '',
            pollIntervalSec: 15,
            status: 'online',
            osInfo: 'Linux',
            kernelInfo: '6.8',
            cpuModel: 'x86_64',
            cpuCores: 4,
          ),
        ],
        wsConnected: true,
        serverOnline: true,
      );

  group('TerminalSessionsController keep-alive and auto-resume', () {
    test('sends periodic JSON ping and ignores pong without printing to terminal', () async {
      final channels = <_FakeTerminalWsChannel>[];

      final container = ProviderContainer(
        overrides: [
          appProvider.overrideWith((_) => AppController(
                autoInit: false,
                initialState: onlineAppState(),
                vaultOverride: vault,
              )),
          terminalSessionsProvider.overrideWith(
            (ref) => TerminalSessionsController(
              ref,
              wsChannelFactory: (_) {
                final ch = _FakeTerminalWsChannel();
                channels.add(ch);
                return ch;
              },
              pingInterval: const Duration(milliseconds: 25),
              reconnectDelay: const Duration(milliseconds: 30),
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      final termCtrl = container.read(terminalSessionsProvider.notifier);
      final key = termCtrl.openTab('s1');
      await Future<void>.delayed(const Duration(milliseconds: 80));

      expect(channels.length, 1);
      final ch = channels.first;
      ch.emitMessage(jsonEncode({'type': 'session', 'session_id': 'sess-1', 'resumed': false}));
      ch.emitMessage(jsonEncode({'type': 'pong'}));
      await Future<void>.delayed(const Duration(milliseconds: 20));

      final pings = ch.sent.whereType<String>().where((s) {
        final decoded = jsonDecode(s);
        return decoded is Map && decoded['type'] == 'ping';
      }).toList();
      expect(pings.length, greaterThanOrEqualTo(2));

      final tab = container.read(terminalSessionsProvider).sessions.firstWhere((s) => s.key == key);
      expect(tab.connected, isTrue);
      expect(tab.recentOutputTail(), isEmpty);
    });

    test('auto-reconnects with session_id on transient drop and marks disconnected after retries exhaust', () async {
      final openedUris = <Uri>[];
      final channels = <_FakeTerminalWsChannel>[];
      var failReady = false;

      final container = ProviderContainer(
        overrides: [
          appProvider.overrideWith((_) => AppController(
                autoInit: false,
                initialState: onlineAppState(),
                vaultOverride: vault,
              )),
          terminalSessionsProvider.overrideWith(
            (ref) => TerminalSessionsController(
              ref,
              wsChannelFactory: (uri) {
                openedUris.add(uri);
                final ch = _FakeTerminalWsChannel(
                  readyFuture: failReady ? Future<void>.error(const SocketException('offline')) : Future<void>.value(),
                );
                channels.add(ch);
                return ch;
              },
              pingInterval: const Duration(seconds: 10),
              reconnectDelay: const Duration(milliseconds: 25),
              maxAutoReconnectAttempts: 2,
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      final termCtrl = container.read(terminalSessionsProvider.notifier);
      final key = termCtrl.openTab('s1');
      await Future<void>.delayed(const Duration(milliseconds: 20));

      channels.first.emitMessage(jsonEncode({'type': 'session', 'session_id': 'sess-42', 'resumed': false}));
      await Future<void>.delayed(const Duration(milliseconds: 10));

      // Drop connection transiently -> auto-reconnects carrying session_id=sess-42 without dropping connected flag
      await channels.first.simulateRemoteDrop();
      await Future<void>.delayed(const Duration(milliseconds: 30));

      expect(openedUris.length, 2);
      expect(openedUris.last.queryParameters['session_id'], 'sess-42');
      var tab = container.read(terminalSessionsProvider).sessions.firstWhere((s) => s.key == key);
      expect(tab.connected, isTrue);

      // Now make server unreachable -> exhausts 2 retries and marks disconnected
      failReady = true;
      await channels.last.simulateRemoteDrop();
      await Future<void>.delayed(const Duration(milliseconds: 120));

      tab = container.read(terminalSessionsProvider).sessions.firstWhere((s) => s.key == key);
      expect(tab.connected, isFalse);
      expect(tab.reconnecting, isFalse);
    });

    test('remote exit stops auto-reconnect and marks tab disconnected', () async {
      final channels = <_FakeTerminalWsChannel>[];

      final container = ProviderContainer(
        overrides: [
          appProvider.overrideWith((_) => AppController(
                autoInit: false,
                initialState: onlineAppState(),
                vaultOverride: vault,
              )),
          terminalSessionsProvider.overrideWith(
            (ref) => TerminalSessionsController(
              ref,
              wsChannelFactory: (_) {
                final ch = _FakeTerminalWsChannel();
                channels.add(ch);
                return ch;
              },
              pingInterval: const Duration(seconds: 10),
              reconnectDelay: const Duration(milliseconds: 20),
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      final termCtrl = container.read(terminalSessionsProvider.notifier);
      final key = termCtrl.openTab('s1');
      await Future<void>.delayed(const Duration(milliseconds: 20));

      channels.first.emitMessage(jsonEncode({'type': 'session', 'session_id': 'sess-exit', 'resumed': false}));
      channels.first.emitMessage(jsonEncode({'type': 'exit', 'code': 0}));
      await channels.first.simulateRemoteDrop();
      await Future<void>.delayed(const Duration(milliseconds: 60));

      expect(channels.length, 1);
      final tab = container.read(terminalSessionsProvider).sessions.firstWhere((s) => s.key == key);
      expect(tab.remoteExited, isTrue);
      expect(tab.connected, isFalse);
    });

    test('background pause + socket drop + resume automatically restores session_id', () async {
      final openedUris = <Uri>[];
      final channels = <_FakeTerminalWsChannel>[];

      final container = ProviderContainer(
        overrides: [
          appProvider.overrideWith((_) => AppController(
                autoInit: false,
                initialState: onlineAppState(),
                vaultOverride: vault,
              )),
          terminalSessionsProvider.overrideWith(
            (ref) => TerminalSessionsController(
              ref,
              wsChannelFactory: (uri) {
                openedUris.add(uri);
                final ch = _FakeTerminalWsChannel();
                channels.add(ch);
                return ch;
              },
              pingInterval: const Duration(seconds: 10),
              reconnectDelay: const Duration(milliseconds: 25),
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      final termCtrl = container.read(terminalSessionsProvider.notifier);
      final key = termCtrl.openTab('s1');
      await Future<void>.delayed(const Duration(milliseconds: 20));

      channels.first.emitMessage(jsonEncode({'type': 'session', 'session_id': 'sess-bg', 'resumed': false}));
      await Future<void>.delayed(const Duration(milliseconds: 10));

      // App goes to background, then OS drops the underlying WS
      termCtrl.onAppPaused();
      await channels.first.simulateRemoteDrop();
      await Future<void>.delayed(const Duration(milliseconds: 40));

      // Should not reconnect while backgrounded, nor flash disconnected
      expect(channels.length, 1);
      var tab = container.read(terminalSessionsProvider).sessions.firstWhere((s) => s.key == key);
      expect(tab.connected, isTrue);

      // App returns to foreground -> resumes with session_id=sess-bg
      termCtrl.onAppResumed();
      await Future<void>.delayed(const Duration(milliseconds: 30));

      expect(channels.length, 2);
      expect(openedUris.last.queryParameters['session_id'], 'sess-bg');
      tab = container.read(terminalSessionsProvider).sessions.firstWhere((s) => s.key == key);
      expect(tab.connected, isTrue);
    });
  });
}
