import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:server_master_app/core/platform/screen_wakelock.dart';
import 'package:server_master_app/core/state/app_state.dart';
import 'package:server_master_app/core/state/terminal_sessions_state.dart';
import 'package:server_master_app/core/storage/local_config_store.dart';
import 'package:server_master_app/core/theme/app_theme.dart';
import 'package:server_master_app/ui/workspace/terminal_session_screen.dart';

class _FakeTerminalSessionsController extends TerminalSessionsController {
  _FakeTerminalSessionsController(super.ref, TerminalSessionsState initial) {
    state = initial;
  }

  String? reconnectedKey;

  @override
  void reconnect(String key) {
    reconnectedKey = key;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('org.hancel.homeport/wakelock');

  setUp(() {
    ScreenWakelock.resetForTest();
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    ScreenWakelock.resetForTest();
  });

  test('ScreenWakelock reference counting enables on 0->1 and disables on 1->0', () async {
    final calls = <bool>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'setKeepScreenOn') {
        final args = call.arguments as Map;
        calls.add(args['enabled'] == true);
      }
      return null;
    });

    await ScreenWakelock.acquire();
    await ScreenWakelock.acquire();
    expect(ScreenWakelock.refCount, 2);
    expect(calls, [true]);

    await ScreenWakelock.release();
    expect(ScreenWakelock.refCount, 1);
    expect(calls, [true]);

    await ScreenWakelock.release();
    expect(ScreenWakelock.refCount, 0);
    expect(calls, [true, false]);

    // Extra release should not underflow or emit extra calls
    await ScreenWakelock.release();
    expect(ScreenWakelock.refCount, 0);
    expect(calls, [true, false]);
  });

  testWidgets('TerminalSessionScreen acquires/releases wakelock and shows prominent reconnect when disconnected',
      (tester) async {
    final wakelockCalls = <bool>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'setKeepScreenOn') {
        final args = call.arguments as Map;
        wakelockCalls.add(args['enabled'] == true);
      }
      return null;
    });

    final disconnectedEntry = TerminalSessionEntry(
      key: 'k1',
      serverId: 's1',
      label: 'prod-node-01',
      connected: false,
    );
    late _FakeTerminalSessionsController fakeCtrl;

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appProvider.overrideWith(
            (_) => AppController(
              autoInit: false,
              initialState: const AppState(
                loadingConfig: false,
                config: AppLocalConfig(autoCheckUpdates: false),
              ),
            ),
          ),
          terminalSessionsProvider.overrideWith((ref) {
            fakeCtrl = _FakeTerminalSessionsController(
              ref,
              TerminalSessionsState(sessions: [disconnectedEntry], activeKey: 'k1'),
            );
            return fakeCtrl;
          }),
        ],
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: const TerminalSessionScreen(),
        ),
      ),
    );
    await tester.pump();

    expect(wakelockCalls, [true]);
    expect(find.text('连接已断开'), findsOneWidget);
    expect(find.byKey(const Key('terminal_reconnect_button')), findsOneWidget);

    await tester.tap(find.byKey(const Key('terminal_reconnect_button')));
    await tester.pump();
    expect(fakeCtrl.reconnectedKey, 'k1');

    // Unmount releases wakelock
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    expect(wakelockCalls, [true, false]);
  });

  testWidgets('TerminalSessionScreen hides reconnect banner while connected', (tester) async {
    final connectedEntry = TerminalSessionEntry(
      key: 'k2',
      serverId: 's1',
      label: 'prod-node-01',
      connected: true,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appProvider.overrideWith(
            (_) => AppController(
              autoInit: false,
              initialState: const AppState(
                loadingConfig: false,
                config: AppLocalConfig(autoCheckUpdates: false),
              ),
            ),
          ),
          terminalSessionsProvider.overrideWith(
            (ref) => _FakeTerminalSessionsController(
              ref,
              TerminalSessionsState(sessions: [connectedEntry], activeKey: 'k2'),
            ),
          ),
        ],
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: const TerminalSessionScreen(),
        ),
      ),
    );
    await tester.pump();

    expect(find.byKey(const Key('terminal_reconnect_button')), findsNothing);
    expect(find.text('连接已断开'), findsNothing);
  });
}
