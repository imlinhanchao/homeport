import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:server_master_app/core/agent/command_safety.dart';
import 'package:server_master_app/core/api/models.dart';
import 'package:server_master_app/core/ssh/direct_metrics_collector.dart';
import 'package:server_master_app/core/state/app_state.dart';
import 'package:server_master_app/core/storage/local_config_store.dart';
import 'package:server_master_app/core/storage/local_vault_store.dart';
import 'package:server_master_app/core/theme/app_theme.dart';
import 'package:server_master_app/main.dart';
import 'package:server_master_app/ui/alerts/alerts_screen.dart';
import 'package:server_master_app/ui/auth/master_password_screen.dart';
import 'package:server_master_app/ui/shell/adaptive_shell.dart';

void main() {
  group('VaultCipher & LocalVaultStore', () {
    test('encrypts credentials and API keys on disk by default and supports Master Password lock/unlock', () async {
      final tmpDir = await Directory.systemTemp.createTemp('homeport_vault_test_');
      addTearDown(() => tmpDir.delete(recursive: true));
      final vaultFile = File('${tmpDir.path}/vault.json');

      final store1 = LocalVaultStore(fileOverride: vaultFile);
      await store1.load();
      expect(store1.isMasterPasswordEnabled, false);
      expect(store1.isLocked, false);
      expect(store1.alertRules.length, 4);
      expect(store1.snippets.isNotEmpty, true);

      final cred = await store1.createCredential(
        name: 'prod-ssh',
        authType: 'password',
        username: 'ops',
        secret: const CredentialSecret(password: 'super-secret-pw-999'),
      );
      final prov = await store1.createLlmProvider(
        name: 'OpenAI',
        providerType: 'openai_compatible',
        baseUrl: 'https://api.openai.com/v1',
        apiKey: 'sk-plain-api-key-12345',
        defaultModel: 'gpt-4o-mini',
        isDefault: true,
      );
      final srv = await store1.createServer(
        name: 'edge-01',
        host: '10.10.0.5',
        port: 22,
        credentialId: cred.id,
      );

      final rawDisk = await vaultFile.readAsString();
      expect(rawDisk.contains('super-secret-pw-999'), false);
      expect(rawDisk.contains('sk-plain-api-key-12345'), false);

      // Re-open without master password -> automatically unlocked
      final store2 = LocalVaultStore(fileOverride: vaultFile);
      await store2.load();
      expect(store2.isLocked, false);
      expect(store2.decryptCredentialSecret(store2.getCredential(cred.id)!).password, 'super-secret-pw-999');
      expect(store2.decryptProviderApiKey(store2.getLlmProvider(prov.id)!), 'sk-plain-api-key-12345');

      // Enable Master Password, lock, reload -> must require unlock
      await store2.enableMasterPassword('MasterPass!2026');
      expect(store2.isMasterPasswordEnabled, true);

      final store3 = LocalVaultStore(fileOverride: vaultFile);
      await store3.load();
      expect(store3.isMasterPasswordEnabled, true);
      expect(store3.isLocked, true);
      expect(await store3.unlockWithPassword('wrong-password'), false);
      expect(store3.isLocked, true);
      expect(await store3.unlockWithPassword('MasterPass!2026'), true);
      expect(store3.isLocked, false);
      expect(store3.decryptCredentialSecret(store3.getCredential(cred.id)!).password, 'super-secret-pw-999');

      // Delete server records tombstone
      await store3.deleteServer(srv.id);
      expect(store3.tombstones.any((t) => t.entityType == 'server' && t.entityId == srv.id), true);

      // Disable master password
      expect(await store3.disableMasterPassword('wrong'), false);
      expect(await store3.disableMasterPassword('MasterPass!2026'), true);
      expect(store3.isMasterPasswordEnabled, false);
    });
  });

  group('DirectMetricsCollector', () {
    test('parses Linux probe with instant STAT2 CPU delta, Darwin, and Windows outputs', () {
      const linuxOut = '''
===OSTYPE===
Linux
===LOAD===
0.52 0.40 0.35 1/200 1234
===UPTIME===
86400.5 172800.0
===STAT===
cpu  1000 0 200 8800 0 0 0 0 0 0
===STAT2===
cpu  1020 0 210 8870 0 0 0 0 0 0
===MEM===
MemTotal:       16384000 kB
MemAvailable:    8192000 kB
===DISK===
/dev/sda1       107374182400 42949672960 64424509440  40% /
===NET===
  eth0: 10000 10 0 0 0 0 0 0 20000 20 0 0 0 0 0 0
===INFO===
6.8.0-generic
8
AMD EPYC 7763
Ubuntu 24.04 LTS
''';
      final parsedLinux = DirectMetricsCollector.parseCompositeOutput('s1', 1700000000, linuxOut, null);
      expect(parsedLinux.sample.cpuPct, 30.0);
      expect(parsedLinux.sample.memPct, 50.0);
      expect(parsedLinux.sample.diskPct, 40.0);
      expect(parsedLinux.sample.load1, 0.52);
      expect(parsedLinux.cpuCores, 8);
      expect(parsedLinux.osInfo, 'Ubuntu 24.04 LTS');

      const darwinOut = '''
===OSTYPE===
Darwin
===LOAD===
1.25 1.10 0.95
===UPTIME_DARWIN===
{ sec = 1700000000, usec = 0 }
1700003600
===CPU_DARWIN===
CPU usage: 12.50% user, 7.50% sys, 80.00% idle
===MEM_DARWIN===
17179869184
Mach Virtual Memory Statistics: (page size of 16384 bytes)
Pages active: 262144.
Pages wired down: 131072.
Pages occupied by compressor: 0.
===DISK_DARWIN===
/dev/disk3s1  104857600  52428800  52428800  50%  /
===NET_DARWIN===
en0 1500 <Link#4> aa:bb:cc:dd:ee:ff 1000 0 0 500000 0 200 0 250000 0 0
===INFO===
24.1.0
10
Apple M3 Pro
macOS 15.1 (arm64)
''';
      final parsedDarwin = DirectMetricsCollector.parseCompositeOutput('s2', 1700003600, darwinOut, null);
      expect(parsedDarwin.sample.cpuPct, 20.0);
      expect(parsedDarwin.sample.uptimeSec, 3600);
      expect(parsedDarwin.sample.diskPct, 50.0);
      expect(parsedDarwin.cpuModel, 'Apple M3 Pro');

      const winOut = '''
===OSTYPE===
Windows
===WIN_SYS===
24.5|2|7200|17179869184|8589934592|0|0
===WIN_DISK===
C:|NTFS|100000000000|25000000000
===WIN_NET===
102400|204800
===INFO===
10.0.22631
16
Intel Xeon
Microsoft Windows 11 Pro (64-bit)
''';
      final parsedWin = DirectMetricsCollector.parseCompositeOutput('s3', 1700005000, winOut, null);
      expect(parsedWin.sample.cpuPct, 24.5);
      expect(parsedWin.sample.memPct, 50.0);
      expect(parsedWin.sample.diskPct, 75.0);
      expect(parsedWin.osInfo, contains('Windows 11'));
    });

    test('evaluateLocalAlerts fires and resolves threshold breaches', () {
      final rules = [
        {
          'id': 'r-cpu',
          'name': 'CPU High',
          'enabled': true,
          'scope_type': 'global',
          'scope_id': '',
          'metric': 'cpu_pct',
          'operator': '>',
          'threshold': 85.0,
          'severity': 'warning',
        },
        {
          'id': 'r-off',
          'name': 'SSH Offline',
          'enabled': true,
          'scope_type': 'global',
          'scope_id': '',
          'metric': 'offline',
          'operator': '==',
          'threshold': 1.0,
          'severity': 'critical',
        },
      ];

      final hotServer = ServerItem(
        id: 's1',
        name: 'node-1',
        groupId: '',
        host: '10.0.0.1',
        port: 22,
        credentialId: 'c1',
        jumpServerId: '',
        pollIntervalSec: 15,
        status: 'online',
        osInfo: 'Ubuntu',
        kernelInfo: '6.8',
        cpuModel: 'x86',
        cpuCores: 4,
        latestMetrics: MetricsSample(
          serverId: 's1',
          ts: 1700000000,
          load1: 1.0,
          load5: 1.0,
          load15: 1.0,
          cpuPct: 92.5,
          memUsed: 100,
          memTotal: 1000,
          memPct: 10.0,
          diskUsed: 100,
          diskTotal: 1000,
          diskPct: 10.0,
          netRxBps: 0,
          netTxBps: 0,
          uptimeSec: 100,
          disks: const [],
        ),
      );

      final res1 = DirectMetricsCollector.evaluateLocalAlerts([hotServer], rules, const []);
      expect(res1.changed, true);
      expect(res1.events.length, 1);
      expect(res1.events.first.status, 'firing');
      expect(res1.events.first.metric, 'cpu_pct');

      // Now CPU drops below threshold -> resolves
      final coolServer = hotServer.copyWith(
        latestMetrics: MetricsSample(
          serverId: 's1',
          ts: 1700000015,
          load1: 0.2,
          load5: 0.2,
          load15: 0.2,
          cpuPct: 15.0,
          memUsed: 100,
          memTotal: 1000,
          memPct: 10.0,
          diskUsed: 100,
          diskTotal: 1000,
          diskPct: 10.0,
          netRxBps: 0,
          netTxBps: 0,
          uptimeSec: 115,
          disks: const [],
        ),
      );
      final res2 = DirectMetricsCollector.evaluateLocalAlerts([coolServer], rules, res1.events);
      expect(res2.changed, true);
      expect(res2.events.first.status, 'resolved');
    });
  });

  group('CommandSafety', () {
    test('classifies readonly, write, sensitive files, and blocked commands', () {
      expect(CommandSafety.classifyCommand('df -h').level, RiskLevel.readonly);
      expect(CommandSafety.classifyCommand('ps aux | grep nginx').level, RiskLevel.readonly);
      expect(CommandSafety.classifyCommand('systemctl status nginx').level, RiskLevel.readonly);
      expect(CommandSafety.classifyCommand('systemctl restart nginx').level, RiskLevel.write);
      expect(CommandSafety.classifyCommand('echo hi > /tmp/a').level, RiskLevel.write);
      expect(CommandSafety.classifyCommand('cat /etc/shadow').level, RiskLevel.write);
      expect(CommandSafety.classifyCommand('rm -rf /').level, RiskLevel.blocked);
      expect(CommandSafety.classifyCommand('mkfs.ext4 /dev/sdb').level, RiskLevel.blocked);
    });
  });

  group('Standalone-first UI & Navigation', () {
    testWidgets('ServerMasterApp boots directly into AdaptiveShell in standalone mode', (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appProvider.overrideWith((_) => AppController(
                  autoInit: false,
                  initialState: const AppState(
                    loadingConfig: false,
                    config: AppLocalConfig(autoCheckUpdates: false),
                  ),
                )),
          ],
          child: const ServerMasterApp(),
        ),
      );
      await tester.pump();
      expect(find.byType(AdaptiveShell), findsOneWidget);
    });

    testWidgets('ServerMasterApp shows MasterPasswordUnlockScreen when vault is locked', (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appProvider.overrideWith((_) => AppController(
                  autoInit: false,
                  initialState: const AppState(
                    loadingConfig: false,
                    masterPasswordEnabled: true,
                    vaultLocked: true,
                    config: AppLocalConfig(autoCheckUpdates: false),
                  ),
                )),
          ],
          child: const ServerMasterApp(),
        ),
      );
      await tester.pump();
      expect(find.byType(MasterPasswordUnlockScreen), findsOneWidget);
      expect(find.text('解锁本地凭证库'), findsOneWidget);
    });

    testWidgets('AdaptiveShell standalone mobile layout swaps Alerts and Settings and hides WS reconnect banner', (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final standaloneState = AppState(
        loadingConfig: false,
        config: const AppLocalConfig(autoCheckUpdates: false),
        alerts: [
          AlertEventItem(
            id: 'a1',
            ruleId: 'r-cpu',
            ruleName: 'CPU High',
            serverId: 's1',
            serverName: 'node-1',
            severity: 'warning',
            metric: 'cpu_pct',
            status: 'firing',
            message: 'CPU > 90%',
            acked: false,
            firedAt: 1700000000,
          ),
        ],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appProvider.overrideWith((_) => AppController(autoInit: false, initialState: standaloneState)),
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
      expect(find.text('设置'), findsOneWidget);
      expect(find.text('告警'), findsNothing);
      expect(find.text('实时通道重连中，正在自动恢复...'), findsNothing);

      // Top bar Alerts bell opens AlertsScreen
      await tester.tap(find.byTooltip('告警中心').first);
      await tester.pumpAndSettle();
      expect(find.byType(AlertsScreen), findsOneWidget);
    });
  });
}
