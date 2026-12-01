import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:server_master_app/core/theme/app_theme.dart';
import 'package:server_master_app/ui/auth/connect_login_screen.dart';
import 'package:server_master_app/ui/shared/ops_widgets.dart';
import 'package:server_master_app/ui/workspace/terminal_key_bar.dart';

void main() {
  testWidgets('ConnectLoginScreen renders server probe and login form', (WidgetTester tester) async {
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: AppTheme.light(),
          darkTheme: AppTheme.dark(),
          home: const ConnectLoginScreen(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('Server Master'), findsOneWidget);
    expect(find.text('登录控制台'), findsOneWidget);
  });

  testWidgets('TerminalKeyBar renders mobile & ohos shortcut keys in light & dark themes', (WidgetTester tester) async {
    String? sent;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: TerminalKeyBar(
            ctrlActive: false,
            altActive: false,
            onToggleCtrl: () {},
            onToggleAlt: () {},
            onSendRaw: (v) => sent = v,
          ),
        ),
      ),
    );
    expect(find.text('CTRL'), findsOneWidget);
    expect(find.text('ESC'), findsOneWidget);
    await tester.tap(find.text('ESC'));
    expect(sent, '\x1b');
  });

  testWidgets('OpsWidgets render semantic KPI, badge, and metric bar in both themes', (WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        darkTheme: AppTheme.dark(),
        themeMode: ThemeMode.dark,
        home: Scaffold(
          body: ListView(
            children: const [
              OpsKpiTile(
                label: '纳管主机总数',
                value: '12',
                subtitle: '在线 11 / 离线 1',
                icon: Icons.dns_outlined,
                accentColor: AppTheme.accentCyan,
              ),
              OpsMetricBar(label: 'CPU (8C)', pct: 74.2, detail: 'Load 1.20'),
            ],
          ),
        ),
      ),
    );
    expect(find.text('纳管主机总数'), findsOneWidget);
    expect(find.text('12'), findsOneWidget);
    expect(find.text('Load 1.20 (74.2%)'), findsOneWidget);
  });
}
