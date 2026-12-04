import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homeport_app/core/api/models.dart';
import 'package:homeport_app/core/state/app_state.dart';
import 'package:homeport_app/core/storage/local_config_store.dart';
import 'package:homeport_app/core/theme/app_theme.dart';
import 'package:homeport_app/ui/workspace/terminal_metrics_bar.dart';

AppState _stateWithServer({MetricsSample? metrics}) {
  return AppState(
    loadingConfig: false,
    config: const AppLocalConfig(
      serverUrl: 'http://127.0.0.1:8080',
      accessToken: 'test-token',
      themePreference: 'dark',
      autoCheckUpdates: false,
    ),
    user: UserInfo(id: 'u1', username: 'admin', role: 'admin', totpEnabled: false),
    servers: [
      ServerItem(
        id: 's1',
        name: 'prod-01',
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
        latestMetrics: metrics,
      ),
    ],
  );
}

void main() {
  testWidgets('TerminalMetricsBar renders CPU, memory, disk and network info', (WidgetTester tester) async {
    final sample = MetricsSample(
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
      uptimeSec: 86400,
      disks: const [],
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appProvider.overrideWith((_) => AppController(autoInit: false, initialState: _stateWithServer(metrics: sample))),
        ],
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: const Scaffold(
            body: TerminalMetricsBar(serverId: 's1', connected: true),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.byKey(const Key('terminal_metrics_bar')), findsOneWidget);
    expect(find.text('CPU'), findsOneWidget);
    expect(find.text('24.5%'), findsOneWidget);
    expect(find.text('内存'), findsOneWidget);
    expect(find.text('25.0%'), findsOneWidget);
    expect(find.text('磁盘'), findsOneWidget);
    expect(find.text('40.0%'), findsOneWidget);
    expect(find.text('↓100 KB/s'), findsOneWidget);
    expect(find.text('↑50.0 KB/s'), findsOneWidget);
  });

  testWidgets('TerminalMetricsBar shows waiting placeholder when metrics are null', (WidgetTester tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appProvider.overrideWith((_) => AppController(autoInit: false, initialState: _stateWithServer())),
        ],
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: const Scaffold(
            body: TerminalMetricsBar(serverId: 's1', connected: false),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('等待采集系统指标...'), findsOneWidget);
  });
}
