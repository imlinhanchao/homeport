import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homeport_app/core/agent/quick_command_service.dart';
import 'package:homeport_app/core/theme/app_theme.dart';
import 'package:homeport_app/ui/workspace/terminal_quick_ai_bar.dart';

void main() {
  group('QuickCommandSanitizer & parseQuickSuggestion', () {
    test('stripTerminalEscapes strips OSC/CSI and keeps printable lines', () {
      const raw =
          'hello \x1b[31mred\x1b[0m \x1b]8;;https://evil.example\x07link\x1b]8;;\x07\r\n\x1b]52;c;SGVsbG8=\x07world\u200b!';
      expect(QuickCommandSanitizer.stripTerminalEscapes(raw), 'hello red link\nworld!');
    });

    test('redactForLlm scrubs private keys, headers, tokens, and explicit secrets', () {
      const raw = '''-----BEGIN OPENSSH PRIVATE KEY-----
b3BlbnNzaC1rZXktdjEAAAAABG5vbmU=
-----END OPENSSH PRIVATE KEY-----
Authorization: Bearer abc.def_123-456
Set-Cookie: session=xyz987
DB_PASSWORD="my-secret-value"
api_key=sk-test-9999
custom=my-own-api-key-123''';

      final got = QuickCommandSanitizer.redactForLlm(
        raw,
        secrets: const ['my-own-api-key-123'],
      );
      for (final secret in const [
        'b3BlbnNzaC1rZXktdjEAAAAABG5vbmU=',
        'abc.def_123-456',
        'session=xyz987',
        'my-secret-value',
        'sk-test-9999',
        'my-own-api-key-123',
      ]) {
        expect(got, isNot(contains(secret)));
      }
      expect(got, contains('[REDACTED_PRIVATE_KEY]'));
      expect(got, contains('[REDACTED]'));
    });

    test('truncateUtf8 preserves valid UTF-8 boundaries', () {
      const text = '内存占用最高的进程';
      final head = QuickCommandSanitizer.truncateUtf8(text, 7);
      expect(head.truncated, isTrue);
      expect(utf8.encode(head.text).length, lessThanOrEqualTo(7));

      final tail = QuickCommandSanitizer.truncateUtf8(text, 7, keepTail: true);
      expect(tail.truncated, isTrue);
      expect(utf8.encode(tail.text).length, lessThanOrEqualTo(7));
    });

    test('validateSingleLineCommand rejects multiline and invisible characters', () {
      expect(QuickCommandSanitizer.validateSingleLineCommand('df -h /'), isNull);
      expect(QuickCommandSanitizer.validateSingleLineCommand('ls\npwd'), isNotNull);
      expect(QuickCommandSanitizer.validateSingleLineCommand('ls\u200b'), isNotNull);
      expect(QuickCommandSanitizer.validateSingleLineCommand('ls\u2800-la'), isNotNull);
      expect(QuickCommandSanitizer.validateSingleLineCommand('   '), isNotNull);
    });

    test('parseQuickSuggestion parses JSON, fenced JSON, and clarification', () {
      final ro = parseQuickSuggestion(
        '{"command":"df -h /","explanation":"查看根分区空间"}',
        apiKey: 'secret-key',
      );
      expect(ro['command'], 'df -h /');
      expect(ro['risk_level'], 'readonly');
      expect(ro['needs_clarification'], isFalse);

      final fenced = parseQuickSuggestion(
        '```json\n{"command":"systemctl restart nginx","explanation":"重启 Nginx"}\n```',
      );
      expect(fenced['command'], 'systemctl restart nginx');
      expect(fenced['risk_level'], 'write');

      final clarify = parseQuickSuggestion(
        '{"command":null,"explanation":"请说明要查看哪一个服务？"}',
      );
      expect(clarify['needs_clarification'], isTrue);
      expect(clarify['command'], '');

      expect(
        () => parseQuickSuggestion(
          '{"command":"echo secret-key","explanation":"test"}',
          apiKey: 'secret-key',
        ),
        throwsStateError,
      );
    });
  });

  group('TerminalQuickAiBar widget tests', () {
    testWidgets('shows loading spinner while thinking, then review card and fill callback',
        (tester) async {
      final completer = Completer<Map<String, dynamic>>();
      String? filled;

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: AppTheme.dark(),
            home: Scaffold(
              body: TerminalQuickAiBar(
                serverId: 's1',
                cwd: '/srv/app',
                connected: true,
                onClose: () {},
                onFillCommand: (cmd) => filled = cmd,
                onSendRaw: (_) {},
                onEscalate: (_) {},
                suggestFn: (_) => completer.future,
              ),
            ),
          ),
        ),
      );

      await tester.enterText(find.byKey(const Key('quick_ai_input_field')), '看看内存');
      await tester.tap(find.byKey(const Key('quick_ai_submit_btn')));
      await tester.pump();

      expect(find.byKey(const Key('quick_ai_loading_spinner')), findsOneWidget);
      expect(find.text('思考中...'), findsOneWidget);

      completer.complete({
        'command': 'free -h',
        'explanation': '查看当前物理内存和交换分区使用量',
        'risk_level': 'readonly',
        'risk_reason': '',
        'needs_clarification': false,
        'provider_id': 'p1',
        'provider_name': 'OpenAI',
        'model': 'gpt-4o-mini',
        'cwd': '/srv/app',
      });
      await tester.pumpAndSettle();

      expect(find.text('只读'), findsOneWidget);
      expect(find.text('free -h'), findsOneWidget);

      await tester.tap(find.byKey(const Key('quick_ai_fill_btn')));
      await tester.pump();
      expect(filled, 'free -h');
    });

    testWidgets('autoTriggered offers send-raw escape hatch and retry-explain does not re-execute',
        (tester) async {
      String? sentRaw;
      var execCount = 0;

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: AppTheme.dark(),
            home: Scaffold(
              body: TerminalQuickAiBar(
                serverId: 's1',
                initialText: '你好',
                autoTriggered: true,
                connected: true,
                onClose: () {},
                onFillCommand: (_) {},
                onSendRaw: (raw) => sentRaw = raw,
                onEscalate: (_) {},
                suggestFn: (_) async => {
                  'command': 'uptime',
                  'explanation': '查看开机时长和负载',
                  'risk_level': 'readonly',
                  'risk_reason': '',
                  'needs_clarification': false,
                },
                executeFn: (_) async {
                  execCount++;
                  return {
                    'command': 'uptime',
                    'output': 'up 10 days, load average: 0.12, 0.15, 0.10',
                    'exit_code': 0,
                    'truncated': false,
                    'duration_ms': 42,
                    'explanation': '',
                    'explain_error': '模型服务超时',
                  };
                },
                explainFn: (_) async => {
                  'explanation': '服务器已连续运行 10 天，当前负载正常。',
                  'provider_id': 'p1',
                  'model': 'gpt-4o-mini',
                },
              ),
            ),
          ),
        ),
      );

      await tester.pump();
      expect(find.byKey(const Key('quick_ai_send_raw_btn')), findsOneWidget);

      // Test send-raw escape hatch
      await tester.tap(find.byKey(const Key('quick_ai_send_raw_btn')));
      await tester.pump();
      expect(sentRaw, '你好');

      // Generate command -> execute -> retry explain only
      await tester.tap(find.byKey(const Key('quick_ai_submit_btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('quick_ai_exec_btn')));
      await tester.pumpAndSettle();

      expect(execCount, 1);
      expect(find.byKey(const Key('quick_ai_retry_explain_btn')), findsOneWidget);

      await tester.tap(find.byKey(const Key('quick_ai_retry_explain_btn')));
      await tester.pumpAndSettle();

      expect(execCount, 1);
      expect(find.text('服务器已连续运行 10 天，当前负载正常。'), findsOneWidget);
    });
  });
}
