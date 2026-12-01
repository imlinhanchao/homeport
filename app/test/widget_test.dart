import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:server_master_app/core/api/models.dart';
import 'package:server_master_app/core/state/app_state.dart';
import 'package:server_master_app/core/storage/local_config_store.dart';
import 'package:server_master_app/core/theme/app_theme.dart';
import 'package:server_master_app/ui/auth/connect_login_screen.dart';
import 'package:server_master_app/ui/shared/lightweight_markdown.dart';
import 'package:server_master_app/ui/shared/ops_widgets.dart';
import 'package:server_master_app/ui/shell/adaptive_shell.dart';
import 'package:server_master_app/ui/workspace/terminal_key_bar.dart';

AppState _seededAuthState() {
  return AppState(
    loadingConfig: false,
    config: const AppLocalConfig(
      serverUrl: 'http://127.0.0.1:8080',
      accessToken: 'test-token',
      themePreference: 'dark',
      autoCheckUpdates: false,
    ),
    user: UserInfo(id: 'u1', username: 'admin', role: 'admin', totpEnabled: true),
    servers: [
      ServerItem(
        id: 's1',
        name: 'prod-tokyo-01',
        groupId: '',
        host: '10.0.1.12',
        port: 22,
        credentialId: 'c1',
        jumpServerId: '',
        pollIntervalSec: 15,
        status: 'online',
        osInfo: 'Ubuntu 24.04',
        kernelInfo: '6.8.0',
        cpuModel: 'EPYC',
        cpuCores: 8,
        latestMetrics: MetricsSample(
          serverId: 's1',
          ts: 1700000000,
          load1: 0.42,
          load5: 0.35,
          load15: 0.30,
          cpuPct: 24.5,
          memUsed: 4 * 1024 * 1024 * 1024,
          memTotal: 16 * 1024 * 1024 * 1024,
          memPct: 25.0,
          diskUsed: 40 * 1024 * 1024 * 1024,
          diskTotal: 100 * 1024 * 1024 * 1024,
          diskPct: 40.0,
          netRxBps: 102400,
          netTxBps: 51200,
          uptimeSec: 86400 * 5,
          disks: const [],
        ),
      ),
    ],
    alerts: [
      AlertEventItem(
        id: 'a1',
        ruleName: 'CPU High',
        serverId: 's1',
        serverName: 'prod-tokyo-01',
        severity: 'warning',
        metric: 'cpu_pct',
        status: 'firing',
        message: 'CPU > 85%',
        acked: false,
        firedAt: 1700000000,
      ),
    ],
    wsConnected: true,
  );
}

void main() {
  test('AppLocalConfig supports 3-state themePreference and migrates legacy dark_mode', () {
    const def = AppLocalConfig();
    expect(def.themePreference, 'dark');
    expect(def.darkMode, true);

    final sys = AppLocalConfig.fromJson(const {'theme_preference': 'system'});
    expect(sys.themePreference, 'system');

    final legacyLight = AppLocalConfig.fromJson(const {'dark_mode': false});
    expect(legacyLight.themePreference, 'light');
    expect(legacyLight.darkMode, false);

    final legacyDark = AppLocalConfig.fromJson(const {'dark_mode': true});
    expect(legacyDark.themePreference, 'dark');
  });

  testWidgets('ConnectLoginScreen renders full-screen native probe and login form', (WidgetTester tester) async {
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
    expect(find.text('Homeport'), findsOneWidget);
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
            onShowSnippets: () {},
          ),
        ),
      ),
    );
    expect(find.text('CTRL'), findsOneWidget);
    expect(find.text('ESC'), findsOneWidget);
    expect(find.text('命令'), findsOneWidget);
    await tester.tap(find.text('ESC'));
    expect(sent, '\x1b');
  });

  testWidgets('OpsWidgets and MobileGroupedSection render in dark theme', (WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        darkTheme: AppTheme.dark(),
        themeMode: ThemeMode.dark,
        home: Scaffold(
          body: ListView(
            children: [
              const OpsKpiTile(
                label: '纳管主机总数',
                value: '12',
                subtitle: '在线 11 / 离线 1',
                icon: Icons.dns_outlined,
                accentColor: AppTheme.brandAmber,
              ),
              const OpsMetricBar(label: 'CPU (8C)', pct: 74.2, detail: 'Load 1.20'),
              MobileGroupedSection(
                header: '偏好设置',
                children: [
                  MobileGroupedRow(
                    icon: Icons.palette_outlined,
                    title: '外观主题',
                    valueText: '深色模式',
                    showChevron: true,
                    onTap: () {},
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    expect(find.text('纳管主机总数'), findsOneWidget);
    expect(find.text('12'), findsOneWidget);
    expect(find.text('Load 1.20 (74.2%)'), findsOneWidget);
    expect(find.text('外观主题'), findsOneWidget);
  });

  testWidgets('LightweightMarkdown parses blocks and invokes insert callback for shell code', (WidgetTester tester) async {
    String? inserted;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: Scaffold(
          body: SingleChildScrollView(
            child: LightweightMarkdown(
              data: '# 排查结果\n查看占用：\n```bash\ntop -b -n 1\n```',
              onInsertCode: (code) => inserted = code,
            ),
          ),
        ),
      ),
    );
    expect(find.text('排查结果'), findsOneWidget);
    expect(find.text('top -b -n 1'), findsOneWidget);
    await tester.tap(find.text('填入终端'));
    expect(inserted, 'top -b -n 1');
  });

  testWidgets('AdaptiveShell renders 4 mobile bottom tabs at 390x844 and sidebar at 1280x800', (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appProvider.overrideWith((_) => AppController(autoInit: false, initialState: _seededAuthState())),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          darkTheme: AppTheme.dark(),
          themeMode: ThemeMode.dark,
          home: const AdaptiveShell(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.text('主机'), findsWidgets);
    expect(find.text('终端'), findsOneWidget);
    expect(find.text('助手'), findsOneWidget);
    expect(find.text('告警'), findsOneWidget);
    expect(find.text('prod-tokyo-01'), findsOneWidget);

    // Switch to 1280x800 desktop layout
    await tester.binding.setSurfaceSize(const Size(1280, 800));
    await tester.pump();
    expect(find.byType(NavigationBar), findsNothing);
    expect(find.text('设置与系统'), findsOneWidget);
  });
}
