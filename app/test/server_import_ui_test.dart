// ignore_for_file: depend_on_referenced_packages
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cross_file/cross_file.dart';
import 'package:file_picker/file_picker.dart';
import 'package:file_picker_platform_interface/file_picker_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homeport_app/core/export/server_config_export.dart';
import 'package:homeport_app/core/state/app_state.dart';
import 'package:homeport_app/core/storage/local_config_store.dart';
import 'package:homeport_app/core/storage/local_vault_store.dart';
import 'package:homeport_app/core/theme/app_theme.dart';
import 'package:homeport_app/ui/dashboard/dashboard_screen.dart';
import 'package:homeport_app/ui/dashboard/import_server_config_sheet.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

class _MemoryVaultStore extends LocalVaultStore {
  _MemoryVaultStore()
      : super(
          fileOverride: File(
            '${Directory.systemTemp.path}/homeport_import_ui_${DateTime.now().microsecondsSinceEpoch}.json',
          ),
        );

  @override
  Future<void> save() async {}
}

final class _FakePlatformFile extends PlatformFile {
  @override
  final String name;
  @override
  final Uri uri;
  final Uint8List _data;

  _FakePlatformFile({
    required this.name,
    required this.uri,
    required Uint8List data,
  }) : _data = data;

  @override
  int? lengthSync() => _data.length;

  @override
  Future<int?> length() async => _data.length;

  @override
  Future<Uint8List> readAsBytes() async => _data;

  @override
  Stream<Uint8List> readAsByteStream() => Stream.value(_data);

  @override
  XFile get xFile => XFile.fromData(_data, name: name);
}

class _FakeFilePickerPlatform extends FilePickerPlatform
    with MockPlatformInterfaceMixin {
  PlatformFile? nextPickedFile;

  @override
  Future<PlatformFile?> pickFile({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    AndroidOptions androidOptions = const AndroidOptions(),
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    return nextPickedFile;
  }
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
  late _MemoryVaultStore source;
  late _MemoryVaultStore target;
  late String exportJson;
  late AppController controller;

  setUp(() async {
    source = _MemoryVaultStore();
    await source.load();
    final group = await source.createGroup(name: '生产环境');
    final cred = await source.createCredential(
      name: 'prod-ssh',
      authType: 'password',
      username: 'ops',
      secret: const CredentialSecret(
        password: 'super-secret-pw',
        sudoPassword: 'sudo-pw',
      ),
    );
    final server = await source.createServer(
      name: 'edge-01',
      groupId: group.id,
      host: '10.0.0.5',
      credentialId: cred.id,
    );
    await source.createServerCommand(
      serverId: server.id,
      name: '查看磁盘',
      content: 'df -h',
    );
    exportJson = (await ServerConfigExporter.build(
      servers: [server.toServerItem()],
      vault: source,
      exportedBy: 'admin',
    ))
        .json;

    target = _MemoryVaultStore();
    await target.load();
    controller = AppController(
      autoInit: false,
      initialState: AppState(
        loadingConfig: false,
        config: const AppLocalConfig(autoCheckUpdates: false),
        servers: target.servers.map((s) => s.toServerItem()).toList(),
      ),
      vaultOverride: target,
    );
  });

  testWidgets('import sheet previews and imports an exported file',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final picker = _FakeFilePickerPlatform()
      ..nextPickedFile = _FakePlatformFile(
        name: 'homeport-servers-export.json',
        uri: Uri.parse('content://export.json'),
        data: Uint8List.fromList(utf8.encode(exportJson)),
      );
    FilePickerPlatform.instance = picker;

    await tester.pumpWidget(_app(
      controller,
      const ImportServerConfigSheet(),
    ));
    await tester.pumpAndSettle();

    expect(find.text('选择 JSON 配置文件'), findsOneWidget);
    await tester.tap(find.text('选择 JSON 配置文件'));
    await tester.pumpAndSettle();

    expect(find.text('导入预览'), findsOneWidget);
    expect(find.text('homeport-servers-export.json'), findsOneWidget);
    expect(find.textContaining('新增 1 台'), findsOneWidget);

    await tester.ensureVisible(find.text('开始导入'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('开始导入'));
    await tester.pumpAndSettle();

    expect(find.text('导入完成'), findsOneWidget);
    expect(find.text('新增主机'), findsOneWidget);
    expect(find.text('1 台 · 跳过 0 台'), findsOneWidget);
    expect(target.servers, hasLength(1));
    expect(target.servers.single.name, 'edge-01');
    expect(target.credentials, hasLength(1));
    expect(
      target.decryptCredentialSecret(target.credentials.single).password,
      'super-secret-pw',
    );
    expect(target.serverCommandsFor(target.servers.single.id), hasLength(1));

    await tester.tap(find.text('完成'));
    await tester.pumpAndSettle();
    expect(find.text('选择 JSON 配置文件'), findsNothing);
  });

  testWidgets('dashboard exposes the import entry point', (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(_app(
      controller,
      DashboardScreen(
          onOpenWorkspace: (_, {openAgent = false, openSftp = false}) {}),
    ));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('导入服务器配置'));
    await tester.pumpAndSettle();
    expect(find.text('选择 JSON 配置文件'), findsOneWidget);
  });
}
