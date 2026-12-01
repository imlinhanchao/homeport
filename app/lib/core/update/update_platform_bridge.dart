import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

const String _envAppVersion = String.fromEnvironment('APP_VERSION', defaultValue: '');

abstract class UpdatePlatformBridge {
  Future<String> getAppVersion();
  Future<Directory> getDownloadDirectory();
  Future<bool> installOrOpenPackage(String filePath);
  Future<bool> openExternalUrl(String url);
  Future<void> startOrUpdateNotification({
    required String title,
    required String text,
    int progress = 0,
    int max = 100,
  });
  Future<void> stopNotification();
}

class MethodChannelUpdatePlatformBridge implements UpdatePlatformBridge {
  const MethodChannelUpdatePlatformBridge();

  static const MethodChannel _channel = MethodChannel('org.hancel.homeport/app_update');

  @override
  Future<String> getAppVersion() async {
    if (!kIsWeb && Platform.isAndroid) {
      try {
        final v = await _channel.invokeMethod<String>('getAppVersion');
        if (v != null && v.trim().isNotEmpty) {
          return v.trim();
        }
      } catch (_) {}
    }
    if (_envAppVersion.trim().isNotEmpty) {
      return _envAppVersion.trim();
    }
    return '1.0.0';
  }

  @override
  Future<Directory> getDownloadDirectory() async {
    if (!kIsWeb && Platform.isAndroid) {
      try {
        final path = await _channel.invokeMethod<String>('getDownloadDir');
        if (path != null && path.trim().isNotEmpty) {
          final dir = Directory(path);
          await dir.create(recursive: true);
          return dir;
        }
      } catch (_) {}
    }
    final dir = Directory('${Directory.systemTemp.path}${Platform.pathSeparator}homeport_updates');
    await dir.create(recursive: true);
    return dir;
  }

  @override
  Future<bool> installOrOpenPackage(String filePath) async {
    if (kIsWeb) return false;
    if (Platform.isAndroid) {
      try {
        final ok = await _channel.invokeMethod<bool>('installApk', {'path': filePath});
        return ok == true;
      } catch (_) {
        return false;
      }
    }
    try {
      if (Platform.isLinux) {
        final res = await Process.run('xdg-open', [File(filePath).parent.path]);
        return res.exitCode == 0;
      }
      if (Platform.isMacOS) {
        final res = await Process.run('open', ['-R', filePath]);
        return res.exitCode == 0;
      }
      if (Platform.isWindows) {
        final res = await Process.run('explorer', ['/select,$filePath']);
        return res.exitCode == 0;
      }
    } catch (_) {}
    return false;
  }

  @override
  Future<bool> openExternalUrl(String url) async {
    if (kIsWeb) return false;
    if (Platform.isAndroid) {
      try {
        final ok = await _channel.invokeMethod<bool>('openUrl', {'url': url});
        return ok == true;
      } catch (_) {
        return false;
      }
    }
    try {
      if (Platform.isLinux) {
        final res = await Process.run('xdg-open', [url]);
        return res.exitCode == 0;
      }
      if (Platform.isMacOS) {
        final res = await Process.run('open', [url]);
        return res.exitCode == 0;
      }
      if (Platform.isWindows) {
        final res = await Process.run('cmd', ['/c', 'start', '', url]);
        return res.exitCode == 0;
      }
    } catch (_) {}
    return false;
  }

  @override
  Future<void> startOrUpdateNotification({
    required String title,
    required String text,
    int progress = 0,
    int max = 100,
  }) async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<void>('startOrUpdateNotification', {
        'title': title,
        'text': text,
        'progress': progress,
        'max': max,
      });
    } catch (_) {}
  }

  @override
  Future<void> stopNotification() async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<void>('stopNotification');
    } catch (_) {}
  }
}

class NoopUpdatePlatformBridge implements UpdatePlatformBridge {
  final String version;
  final Directory? downloadDir;

  const NoopUpdatePlatformBridge({
    this.version = '1.0.0',
    this.downloadDir,
  });

  @override
  Future<String> getAppVersion() async => version;

  @override
  Future<Directory> getDownloadDirectory() async {
    if (downloadDir != null) return downloadDir!;
    final dir = Directory('${Directory.systemTemp.path}/homeport_updates_test');
    await dir.create(recursive: true);
    return dir;
  }

  @override
  Future<bool> installOrOpenPackage(String filePath) async => true;

  @override
  Future<bool> openExternalUrl(String url) async => true;

  @override
  Future<void> startOrUpdateNotification({
    required String title,
    required String text,
    int progress = 0,
    int max = 100,
  }) async {}

  @override
  Future<void> stopNotification() async {}
}
