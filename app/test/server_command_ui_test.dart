import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homeport_app/core/state/app_state.dart';
import 'package:homeport_app/core/storage/local_config_store.dart';
import 'package:homeport_app/core/storage/local_vault_store.dart';
import 'package:homeport_app/core/theme/app_theme.dart';
import 'package:homeport_app/ui/dashboard/dashboard_screen.dart';
import 'package:homeport_app/ui/dashboard/server_commands_card.dart';

const _settle = Duration(milliseconds: 50);

Future<void> _pumpSettled(WidgetTester tester) async {
  await tester.pumpAndSettle(
      _settle, EnginePhase.sendSemanticsUpdate, const Duration(seconds: 5));
}

/// In-memory vault for widget tests: keeps every operation synchronous so the
/// fake clock used by testWidgets never waits on real file I/O.
class _MemoryVaultStore extends LocalVaultStore {
  _MemoryVaultStore()
      : super(
          fileOverride: File(
            '${Directory.systemTemp.path}/homeport_ui_vault_${DateTime.now().microsecondsSinceEpoch}.json',
          ),
        );

  @override
  Future<void> save() async {}
}

Widget _app(AppController controller, Widget home) {
  return ProviderScope(
    overrides: [appProvider.overrideWith((_) => controller)],
    child: MaterialApp(
      theme: AppTheme.dark(),
      home: Scaffold(body: home),
    ),
  );
}

void main() {
  late Directory tmpDir;
  late LocalVaultStore vault;
  late VaultServer server1;
  late VaultServer server2;

  setUp(() async {
    tmpDir = await Directory.systemTemp.createTemp('homeport_command_ui_');
    vault = _MemoryVaultStore();
    await vault.load();
    server1 = await vault.createServer(name: 'edge-01', host: '10.0.0.5');
    server2 = await vault.createServer(name: 'edge-02', host: '10.0.0.6');
  });

  tearDown(() async {
    await tmpDir.delete(recursive: true);
  });

  testWidgets('server commands card adds a manual command', (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final item = server1.toServerItem();
    final controller = AppController(
      autoInit: false,
      initialState: AppState(
        loadingConfig: false,
        config: const AppLocalConfig(autoCheckUpdates: false),
        servers: [item],
      ),
      vaultOverride: vault,
    );

    await tester.pumpWidget(_app(
      controller,
      SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: ServerCommandsCard(server: item, canOperate: true),
      ),
    ));
    await _pumpSettled(tester);

    expect(find.text('常用运维指令'), findsOneWidget);
    expect(find.textContaining('还没有指令'), findsOneWidget);

    await tester.tap(find.byTooltip('添加运维指令'));
    await _pumpSettled(tester);
    expect(find.text('添加运维指令'), findsWidgets);

    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), '查看磁盘');
    await tester.enterText(fields.at(1), 'df -h');
    await tester.enterText(fields.at(2), '空间排查');
    await tester.tap(find.text('保存'));
    await _pumpSettled(tester);

    expect(find.text('查看磁盘'), findsOneWidget);
    expect(find.textContaining('df -h'), findsWidgets);
    expect(vault.serverCommandsFor(server1.id).single['name'], '查看磁盘');
  });

  testWidgets(
      'dashboard multi-select shows export prompt and deletes selected hosts',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final controller = AppController(
      autoInit: false,
      initialState: AppState(
        loadingConfig: false,
        config: const AppLocalConfig(autoCheckUpdates: false),
        servers: [server1.toServerItem(), server2.toServerItem()],
      ),
      vaultOverride: vault,
    );

    await tester.pumpWidget(_app(
      controller,
      DashboardScreen(
          onOpenWorkspace: (_, {openAgent = false, openSftp = false}) {}),
    ));
    await _pumpSettled(tester);

    await tester.tap(find.byTooltip('多选维护'));
    await _pumpSettled(tester);
    expect(find.text('已选 0 台'), findsOneWidget);

    await tester.tap(find.text('edge-01'));
    await _pumpSettled(tester);
    expect(find.text('已选 1 台'), findsOneWidget);

    // Export opens a confirmation sheet with an explicit credential warning.
    await tester.tap(find.text('导出'));
    await _pumpSettled(tester);
    expect(find.text('导出文件（含凭证密钥）'), findsOneWidget);
    expect(find.textContaining('明文密码'), findsOneWidget);
    // Dismiss the export sheet without invoking the file picker.
    Navigator.of(tester.element(find.text('导出文件（含凭证密钥）'))).pop();
    await _pumpSettled(tester);

    await tester.tap(find.text('删除'));
    await _pumpSettled(tester);
    expect(find.text('批量删除主机'), findsOneWidget);
    await tester.tap(find.text('确认删除'));
    await _pumpSettled(tester);

    expect(find.text('edge-01'), findsNothing);
    expect(find.text('edge-02'), findsOneWidget);
    expect(vault.getServer(server1.id), isNull);
    expect(vault.getServer(server2.id), isNotNull);
  });
}
