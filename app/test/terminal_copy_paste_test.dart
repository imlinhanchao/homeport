import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homeport_app/core/state/app_state.dart';
import 'package:homeport_app/core/state/terminal_sessions_state.dart';
import 'package:homeport_app/core/storage/local_config_store.dart';
import 'package:homeport_app/core/theme/app_theme.dart';
import 'package:homeport_app/ui/workspace/interactive_terminal_view.dart';
import 'package:homeport_app/ui/workspace/terminal_session_screen.dart';
import 'package:xterm/xterm.dart';

class _TestTerminalSessionsController extends TerminalSessionsController {
  _TestTerminalSessionsController(super.ref, TerminalSessionsState initial) {
    state = initial;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  String clipboardText = '';

  setUp(() {
    clipboardText = '';
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        final args = call.arguments as Map;
        clipboardText = args['text'] as String? ?? '';
      } else if (call.method == 'Clipboard.getData') {
        return <String, dynamic>{'text': clipboardText};
      }
      return null;
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
  });

  Widget buildHarness(TerminalSessionEntry entry) {
    return ProviderScope(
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
          (ref) => _TestTerminalSessionsController(
            ref,
            TerminalSessionsState(sessions: [entry], activeKey: entry.key),
          ),
        ),
      ],
      child: MaterialApp(
        theme: AppTheme.dark(),
        home: const TerminalSessionScreen(),
      ),
    );
  }

  testWidgets('Selecting terminal output shows copy buttons and copies selection to clipboard',
      (tester) async {
    final entry = TerminalSessionEntry(
      key: 'k-copy',
      serverId: 's1',
      label: 'node-1',
      connected: true,
    );
    entry.terminal.write('hello homeport terminal\r\n');

    await tester.pumpWidget(buildHarness(entry));
    await tester.pump();

    expect(find.byKey(const Key('terminal_floating_copy_btn')), findsNothing);
    expect(find.byKey(const Key('terminal_keybar_copy_btn')), findsNothing);

    entry.controller.setSelection(
      entry.terminal.buffer.createAnchor(0, 0),
      entry.terminal.buffer.createAnchor(14, 0),
      mode: SelectionMode.line,
    );
    await tester.pump();

    expect(find.byKey(const Key('terminal_floating_copy_btn')), findsOneWidget);
    expect(find.byKey(const Key('terminal_keybar_copy_btn')), findsOneWidget);

    await tester.tap(find.byKey(const Key('terminal_keybar_copy_btn')));
    await tester.pump();

    expect(clipboardText, contains('hello homeport'));
    expect(entry.controller.selection, isNull);
  });

  testWidgets('TerminalKeyBar paste button pastes normal and bracketed clipboard text',
      (tester) async {
    final entry = TerminalSessionEntry(
      key: 'k-paste',
      serverId: 's1',
      label: 'node-1',
      connected: true,
    );
    final outputs = <String>[];
    entry.terminal.onOutput = outputs.add;

    await tester.pumpWidget(buildHarness(entry));
    await tester.pump();

    clipboardText = 'ls -la /var/log';
    await tester.tap(find.byKey(const Key('terminal_keybar_paste_btn')));
    await tester.pump();

    expect(outputs, ['ls -la /var/log']);

    // Enable bracketed paste mode (CSI ? 2004 h)
    outputs.clear();
    entry.terminal.write('\x1b[?2004h');
    clipboardText = 'echo ok';
    await tester.tap(find.byKey(const Key('terminal_keybar_paste_btn')));
    await tester.pump();

    expect(outputs, ['\x1b[200~echo ok\x1b[201~']);
  });

  testWidgets('Secondary tap context menu and Ctrl+Shift+V paste from clipboard',
      (tester) async {
    final entry = TerminalSessionEntry(
      key: 'k-ctx',
      serverId: 's1',
      label: 'node-1',
      connected: true,
    );
    final outputs = <String>[];
    entry.terminal.onOutput = outputs.add;

    await tester.pumpWidget(buildHarness(entry));
    await tester.pump();

    // Right click opens context menu
    final viewFinder = find.byType(InteractiveTerminalView);
    final center = tester.getCenter(viewFinder);
    final gesture = await tester.createGesture(
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryMouseButton,
    );
    await gesture.addPointer(location: center);
    await gesture.down(center);
    await gesture.up();
    await tester.pumpAndSettle();

    expect(find.text('复制'), findsOneWidget);
    expect(find.text('粘贴'), findsWidgets);
    expect(find.text('全选'), findsOneWidget);

    clipboardText = 'uname -a';
    await tester.tap(find.text('粘贴').last);
    await tester.pumpAndSettle();

    expect(outputs, ['uname -a']);

    // Ctrl+Shift+V keyboard shortcut pastes too
    outputs.clear();
    clipboardText = 'uptime';
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.keyV);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.keyV);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();

    expect(outputs, ['uptime']);
  });
}
