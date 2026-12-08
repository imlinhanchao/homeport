// ignore_for_file: depend_on_referenced_packages
import 'dart:convert';
import 'dart:typed_data';
import 'package:cross_file/cross_file.dart';
import 'package:file_picker/file_picker.dart';
import 'package:file_picker_platform_interface/file_picker_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homeport_app/core/api/models.dart';
import 'package:homeport_app/core/ops/ops_gateway.dart';
import 'package:homeport_app/core/ssh/direct_metrics_collector.dart';
import 'package:homeport_app/core/ssh/direct_sftp_service.dart';
import 'package:homeport_app/core/ssh/direct_ssh_pool.dart';
import 'package:homeport_app/core/state/app_state.dart';
import 'package:homeport_app/core/state/terminal_sessions_state.dart';
import 'package:homeport_app/core/storage/local_config_store.dart';
import 'package:homeport_app/core/storage/local_vault_store.dart';
import 'package:homeport_app/core/theme/app_theme.dart';
import 'package:homeport_app/ui/workspace/sftp_sheet.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

class _FakeOpsGateway extends OpsGateway {
  final List<String> listedPaths = [];
  final Map<String, Map<String, dynamic>> responses = {};
  String? uploadedDir;
  String? uploadedName;
  Uint8List? uploadedBytes;

  _FakeOpsGateway._(
    LocalVaultStore vault,
    DirectSshPool pool,
  ) : super(
          getApi: () => throw UnimplementedError(),
          isRemotePreferred: () => false,
          vault: vault,
          sshPool: pool,
          sftpService: DirectSftpService(pool),
          metricsCollector: DirectMetricsCollector(pool: pool, vault: vault),
          onStateReload: () async {},
          onServerUnreachable: () {},
        );

  factory _FakeOpsGateway() {
    final vault = LocalVaultStore();
    return _FakeOpsGateway._(vault, DirectSshPool(vault));
  }

  @override
  Future<Map<String, dynamic>> sftpList(String serverId, String path) async {
    listedPaths.add(path);
    final res = responses[path];
    if (res == null) {
      throw StateError('No such directory: $path');
    }
    return res;
  }

  @override
  Future<int> sftpUploadBytes(
    String serverId,
    String remoteDir,
    String fileName,
    Uint8List bytes,
  ) async {
    uploadedDir = remoteDir;
    uploadedName = fileName;
    uploadedBytes = bytes;
    return bytes.length;
  }
}

class _FakeAppController extends AppController {
  final _FakeOpsGateway fakeOps;

  _FakeAppController(this.fakeOps, AppState initialState) : super() {
    state = initialState;
  }

  @override
  OpsGateway get ops => fakeOps;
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

class _FakeFilePickerPlatform extends FilePickerPlatform with MockPlatformInterfaceMixin {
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

AppState _testAppState() {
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
      ),
    ],
  );
}

void main() {
  test('TerminalSessionEntry extracts CWD from OSC 7 or shell prompts', () {
    final entry = TerminalSessionEntry(key: 'k1', serverId: 's1', label: 'prod-01');
    entry.terminal.resize(80, 24);
    entry.terminal.write('ubuntu@prod-01:~/deploy/app\$ ');
    expect(entry.resolveCurrentCwd(), '~/deploy/app');

    entry.currentCwd = '/var/www/html';
    expect(entry.resolveCurrentCwd(), '/var/www/html');

    expect(
      TerminalSessionEntry.extractCwdFromPromptLine('root@host:/etc/nginx# '),
      '/etc/nginx',
    );
    expect(
      TerminalSessionEntry.extractCwdFromPromptLine('user@mac /tmp/work % '),
      '/tmp/work',
    );
    expect(
      TerminalSessionEntry.extractCwdFromPromptLine(r'PS C:\Users\ops> '),
      r'C:\Users\ops',
    );
    expect(
      TerminalSessionEntry.extractCwdFromPromptLine('normal output /var/log'),
      '',
    );
  });

  testWidgets('SftpBrowserSheet opens initialPath and expands tilde', (tester) async {
    final ops = _FakeOpsGateway()
      ..responses['.'] = {'path': '/home/ubuntu', 'entries': []}
      ..responses['/home/ubuntu/app'] = {
        'path': '/home/ubuntu/app',
        'entries': [
          {'name': 'docker-compose.yml', 'path': '/home/ubuntu/app/docker-compose.yml', 'size': 512, 'mode': '0644', 'is_dir': false},
        ],
      };

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appProvider.overrideWith((_) => _FakeAppController(ops, _testAppState())),
        ],
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: const Scaffold(
            body: SftpBrowserSheet(serverId: 's1', initialPath: '~/app'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(ops.listedPaths, ['.', '/home/ubuntu/app']);
    expect(find.text('docker-compose.yml'), findsOneWidget);
  });

  testWidgets('SftpBrowserSheet falls back to home when initialPath fails', (tester) async {
    final ops = _FakeOpsGateway()
      ..responses['.'] = {
        'path': '/home/ubuntu',
        'entries': [
          {'name': '.bashrc', 'path': '/home/ubuntu/.bashrc', 'size': 128, 'mode': '0644', 'is_dir': false},
        ],
      };

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appProvider.overrideWith((_) => _FakeAppController(ops, _testAppState())),
        ],
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: const Scaffold(
            body: SftpBrowserSheet(serverId: 's1', initialPath: '/nonexistent/dir'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(ops.listedPaths, ['/nonexistent/dir', '.']);
    expect(find.text('.bashrc'), findsOneWidget);
  });

  testWidgets('SftpBrowserSheet uploads file via system FilePicker', (tester) async {
    final fakePicker = _FakeFilePickerPlatform()
      ..nextPickedFile = _FakePlatformFile(
        name: 'outside.tar.gz',
        uri: Uri.parse('content://com.android.externalstorage.documents/document/outside.tar.gz'),
        data: Uint8List.fromList(utf8.encode('tar-content')),
      );
    FilePickerPlatform.instance = fakePicker;

    final ops = _FakeOpsGateway()
      ..responses['/var/www'] = {'path': '/var/www', 'entries': []};

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appProvider.overrideWith((_) => _FakeAppController(ops, _testAppState())),
        ],
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: const Scaffold(
            body: SftpBrowserSheet(serverId: 's1', initialPath: '/var/www'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('上传文件'));
    await tester.pumpAndSettle();

    expect(ops.uploadedDir, '/var/www');
    expect(ops.uploadedName, 'outside.tar.gz');
    expect(utf8.decode(ops.uploadedBytes!), 'tar-content');
  });

  testWidgets('SftpBrowserSheet filters current directory entries by search query', (tester) async {
    final ops = _FakeOpsGateway()
      ..responses['/etc/nginx'] = {
        'path': '/etc/nginx',
        'entries': [
          {'name': 'conf.d', 'path': '/etc/nginx/conf.d', 'size': 4096, 'mode': '0755', 'is_dir': true},
          {'name': 'nginx.conf', 'path': '/etc/nginx/nginx.conf', 'size': 1024, 'mode': '0644', 'is_dir': false},
          {'name': 'mime.types', 'path': '/etc/nginx/mime.types', 'size': 2048, 'mode': '0644', 'is_dir': false},
        ],
      };

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appProvider.overrideWith((_) => _FakeAppController(ops, _testAppState())),
        ],
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: const Scaffold(
            body: SftpBrowserSheet(serverId: 's1', initialPath: '/etc/nginx'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('conf.d'), findsOneWidget);
    expect(find.text('nginx.conf'), findsOneWidget);
    expect(find.text('mime.types'), findsOneWidget);

    await tester.tap(find.byTooltip('搜索当前目录'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const Key('sftp_search_field')), 'NGINX');
    await tester.pumpAndSettle();

    expect(find.text('nginx.conf'), findsOneWidget);
    expect(find.text('conf.d'), findsNothing);
    expect(find.text('mime.types'), findsNothing);

    await tester.enterText(find.byKey(const Key('sftp_search_field')), 'not-found');
    await tester.pumpAndSettle();
    expect(find.text('未找到匹配项'), findsOneWidget);

    await tester.tap(find.byTooltip('清空搜索'));
    await tester.pumpAndSettle();
    expect(find.text('conf.d'), findsOneWidget);
    expect(find.text('mime.types'), findsOneWidget);
  });
}
