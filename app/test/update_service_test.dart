import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:homeport_app/core/state/app_state.dart';
import 'package:homeport_app/core/storage/local_config_store.dart';
import 'package:homeport_app/core/theme/app_theme.dart';
import 'package:homeport_app/core/update/app_download_manager.dart';
import 'package:homeport_app/core/update/update_models.dart';
import 'package:homeport_app/core/update/update_platform_bridge.dart';
import 'package:homeport_app/core/update/update_service.dart';
import 'package:homeport_app/ui/settings/settings_subpages.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Semantic Version Comparison', () {
    test('compareSemanticVersions parses and compares properly', () {
      expect(compareSemanticVersions('1.0.2', '1.0.1'), 1);
      expect(compareSemanticVersions('v1.0.0', '1.0.1'), -1);
      expect(compareSemanticVersions('v1.0.1+42', '1.0.1'), 0);
      expect(compareSemanticVersions('2.0.0', '1.9.9'), 1);
      expect(compareSemanticVersions('1.0.1-beta', '1.0.1'), 0);
    });
  });

  group('Release Asset Matching', () {
    final assets = [
      const ReleaseAssetInfo(
        name: 'SHA256SUMS.txt',
        size: 1024,
        browserDownloadUrl: 'https://github.com/imlinhanchao/homeport/releases/download/v1.1.0/SHA256SUMS.txt',
      ),
      const ReleaseAssetInfo(
        name: 'homeport-server-v1.1.0-linux-amd64.tar.gz',
        size: 12000000,
        browserDownloadUrl: 'https://github.com/imlinhanchao/homeport/releases/download/v1.1.0/homeport-server-v1.1.0-linux-amd64.tar.gz',
      ),
      const ReleaseAssetInfo(
        name: 'homeport-android-v1.1.0.apk',
        size: 35000000,
        browserDownloadUrl: 'https://github.com/imlinhanchao/homeport/releases/download/v1.1.0/homeport-android-v1.1.0.apk',
      ),
      const ReleaseAssetInfo(
        name: 'homeport-harmonyos-unsigned-v1.1.0.hap',
        size: 32000000,
        browserDownloadUrl: 'https://github.com/imlinhanchao/homeport/releases/download/v1.1.0/homeport-harmonyos-unsigned-v1.1.0.hap',
      ),
      const ReleaseAssetInfo(
        name: 'homeport-linux-x64-v1.1.0.tar.gz',
        size: 28000000,
        browserDownloadUrl: 'https://github.com/imlinhanchao/homeport/releases/download/v1.1.0/homeport-linux-x64-v1.1.0.tar.gz',
      ),
      const ReleaseAssetInfo(
        name: 'homeport-macos-v1.1.0.zip',
        size: 31000000,
        browserDownloadUrl: 'https://github.com/imlinhanchao/homeport/releases/download/v1.1.0/homeport-macos-v1.1.0.zip',
      ),
      const ReleaseAssetInfo(
        name: 'homeport-windows-x64-v1.1.0.zip',
        size: 29000000,
        browserDownloadUrl: 'https://github.com/imlinhanchao/homeport/releases/download/v1.1.0/homeport-windows-x64-v1.1.0.zip',
      ),
    ];

    test('picks platform client package and ignores server binaries and checksums', () {
      expect(pickRecommendedAsset(assets, isAndroid: true, isHarmonyOs: false, isLinux: false, isMacos: false, isWindows: false)?.name,
          'homeport-android-v1.1.0.apk');
      expect(pickRecommendedAsset(assets, isAndroid: false, isHarmonyOs: true, isLinux: false, isMacos: false, isWindows: false)?.name,
          'homeport-harmonyos-unsigned-v1.1.0.hap');
      expect(pickRecommendedAsset(assets, isAndroid: false, isHarmonyOs: false, isLinux: true, isMacos: false, isWindows: false)?.name,
          'homeport-linux-x64-v1.1.0.tar.gz');
      expect(pickRecommendedAsset(assets, isAndroid: false, isHarmonyOs: false, isLinux: false, isMacos: true, isWindows: false)?.name,
          'homeport-macos-v1.1.0.zip');
      expect(pickRecommendedAsset(assets, isAndroid: false, isHarmonyOs: false, isLinux: false, isMacos: false, isWindows: true)?.name,
          'homeport-windows-x64-v1.1.0.zip');
    });
  });

  group('Update Download URL Resolution', () {
    const rawAsset = 'https://github.com/imlinhanchao/homeport/releases/download/v1.1.0/homeport-android-v1.1.0.apk';

    test('Auto mode resolves CN to ghfast and global to direct GitHub', () {
      expect(
        UpdateService.resolveDownloadUrl(rawUrl: rawAsset, mode: UpdateMirrorMode.auto, detectedCountryCode: 'CN'),
        'https://ghfast.top/$rawAsset',
      );
      expect(
        UpdateService.resolveDownloadUrl(rawUrl: rawAsset, mode: UpdateMirrorMode.auto, detectedCountryCode: 'US'),
        rawAsset,
      );
    });

    test('Explicit mirror modes resolve properly', () {
      expect(
        UpdateService.resolveDownloadUrl(rawUrl: rawAsset, mode: UpdateMirrorMode.ghfast),
        'https://ghfast.top/$rawAsset',
      );
      expect(
        UpdateService.resolveDownloadUrl(rawUrl: rawAsset, mode: UpdateMirrorMode.ghProxy),
        'https://gh-proxy.com/$rawAsset',
      );
      expect(
        UpdateService.resolveDownloadUrl(rawUrl: rawAsset, mode: UpdateMirrorMode.github),
        rawAsset,
      );
      expect(
        UpdateService.resolveDownloadUrl(
          rawUrl: rawAsset,
          mode: UpdateMirrorMode.custom,
          customPrefix: 'https://mirror.example.com',
        ),
        'https://mirror.example.com/$rawAsset',
      );
    });
  });

  group('UpdateService & AppDownloadManager Tests', () {
    test('checkForUpdates detects newer version and applies CN mirror', () async {
      final mockClient = MockClient((req) async {
        if (req.url.path.endsWith('/releases/latest')) {
          return http.Response(
            jsonEncode({
              'tag_name': 'v1.2.0',
              'name': 'Homeport v1.2.0',
              'body': '### 新特性\n- 自动更新支持',
              'html_url': 'https://github.com/imlinhanchao/homeport/releases/tag/v1.2.0',
              'assets': [
                {
                  'name': 'homeport-android-v1.2.0.apk',
                  'size': 36700160,
                  'browser_download_url':
                      'https://github.com/imlinhanchao/homeport/releases/download/v1.2.0/homeport-android-v1.2.0.apk',
                },
              ],
            }),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        if (req.url.host.contains('country.is')) {
          return http.Response(
            '{"ip":"1.1.1.1","country":"CN"}',
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        return http.Response('{}', 404);
      });

      final service = UpdateService(
        client: mockClient,
        bridge: const NoopUpdatePlatformBridge(version: '1.0.0'),
      );
      final info = await service.checkForUpdates(
        config: const AppLocalConfig(updateMirrorMode: 'auto'),
      );

      expect(info.currentVersion, '1.0.0');
      expect(info.latestVersion, 'v1.2.0');
      expect(info.hasUpdate, isTrue);
      expect(info.detectedCountryCode, 'CN');
      expect(info.effectiveDownloadUrl, startsWith('https://ghfast.top/'));
    });

    test('AppDownloadManager streams file to disk and completes', () async {
      final tmpDir = await Directory.systemTemp.createTemp('homeport_dl_test_');
      addTearDown(() async {
        if (tmpDir.existsSync()) {
          await tmpDir.delete(recursive: true);
        }
      });

      final payload = List<int>.generate(2048, (i) => i % 256);
      final manager = AppDownloadManager(
        clientFactory: () => MockClient.streaming((req, bodyStream) async {
          return http.StreamedResponse(
            Stream.value(payload),
            200,
            contentLength: payload.length,
          );
        }),
        bridge: NoopUpdatePlatformBridge(version: '1.0.0', downloadDir: tmpDir),
      );

      await manager.startDownload(
        downloadUrl: 'https://example.com/homeport-android-v1.2.0.apk',
        version: 'v1.2.0',
        fileName: 'homeport-android-v1.2.0.apk',
      );

      expect(manager.state.status, AppDownloadStatus.completed);
      expect(manager.state.progress, 1.0);
      final downloaded = File('${tmpDir.path}/homeport-android-v1.2.0.apk');
      expect(downloaded.existsSync(), isTrue);
      expect(downloaded.readAsBytesSync(), payload);
    });
  });

  group('UpdateSettingsScreen & UpdateSheet Widget Tests', () {
    testWidgets('shows update sheet with Markdown release notes and allows skipping version', (tester) async {
      final mockClient = MockClient((req) async {
        if (req.url.path.endsWith('/releases/latest')) {
          return http.Response(
            jsonEncode({
              'tag_name': 'v1.5.0',
              'name': 'Homeport v1.5.0',
              'body': '### 更新内容\n- **应用内自动更新**上线\n- 修复若干体验问题',
              'html_url': 'https://github.com/imlinhanchao/homeport/releases/tag/v1.5.0',
              'assets': [
                {
                  'name': 'homeport-android-v1.5.0.apk',
                  'size': 31457280,
                  'browser_download_url':
                      'https://github.com/imlinhanchao/homeport/releases/download/v1.5.0/homeport-android-v1.5.0.apk',
                },
              ],
            }),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        if (req.url.host.contains('country.is')) {
          return http.Response(
            '{"ip":"1.1.1.1","country":"CN"}',
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        return http.Response('{}', 404);
      });

      final appController = AppController(
        autoInit: false,
        initialState: const AppState(
          loadingConfig: false,
          config: AppLocalConfig(autoCheckUpdates: true, updateMirrorMode: 'auto'),
        ),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appProvider.overrideWith((_) => appController),
            updateServiceProvider.overrideWithValue(
              UpdateService(
                client: mockClient,
                bridge: const NoopUpdatePlatformBridge(version: '1.0.0'),
              ),
            ),
          ],
          child: MaterialApp(
            theme: AppTheme.dark(),
            home: const UpdateSettingsScreen(),
          ),
        ),
      );

      await tester.pumpAndSettle();
      expect(find.text('软件更新与镜像设置'), findsOneWidget);
      expect(find.text('当前版本：v1.0.0'), findsOneWidget);

      await tester.tap(find.byKey(const Key('check_update_now_button')));
      await tester.pumpAndSettle();

      expect(find.text('发现新版本 v1.5.0'), findsOneWidget);
      expect(find.textContaining('应用内自动更新', findRichText: true), findsOneWidget);
      expect(find.byKey(const Key('update_sheet_download_button')), findsOneWidget);

      await tester.tap(find.byKey(const Key('update_sheet_skip_button')));
      await tester.pumpAndSettle();

      expect(appController.state.config.skippedUpdateVersion, 'v1.5.0');
    });
  });
}
