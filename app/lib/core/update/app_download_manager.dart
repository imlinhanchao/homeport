import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'update_platform_bridge.dart';

enum AppDownloadStatus {
  idle,
  downloading,
  completed,
  failed,
}

@immutable
class AppDownloadState {
  const AppDownloadState({
    this.status = AppDownloadStatus.idle,
    this.receivedBytes = 0,
    this.totalBytes = 0,
    this.progress = 0.0,
    this.savePath,
    this.error,
    this.downloadingVersion,
    this.fileName,
  });

  final AppDownloadStatus status;
  final int receivedBytes;
  final int totalBytes;
  final double progress;
  final String? savePath;
  final String? error;
  final String? downloadingVersion;
  final String? fileName;

  AppDownloadState copyWith({
    AppDownloadStatus? status,
    int? receivedBytes,
    int? totalBytes,
    double? progress,
    String? savePath,
    String? error,
    String? downloadingVersion,
    String? fileName,
  }) {
    return AppDownloadState(
      status: status ?? this.status,
      receivedBytes: receivedBytes ?? this.receivedBytes,
      totalBytes: totalBytes ?? this.totalBytes,
      progress: progress ?? this.progress,
      savePath: savePath ?? this.savePath,
      error: error ?? this.error,
      downloadingVersion: downloadingVersion ?? this.downloadingVersion,
      fileName: fileName ?? this.fileName,
    );
  }
}

class AppDownloadManager extends StateNotifier<AppDownloadState> {
  AppDownloadManager({
    http.Client Function()? clientFactory,
    UpdatePlatformBridge? bridge,
  })  : _clientFactory = clientFactory ?? http.Client.new,
        _bridge = bridge ?? const MethodChannelUpdatePlatformBridge(),
        super(const AppDownloadState());

  final http.Client Function() _clientFactory;
  final UpdatePlatformBridge _bridge;

  http.Client? _activeClient;
  StreamSubscription<List<int>>? _streamSub;
  bool _cancelled = false;

  Future<void> startDownload({
    required String downloadUrl,
    required String version,
    String? fileName,
  }) async {
    if (state.status == AppDownloadStatus.downloading) return;

    _cancelled = false;
    final actualFileName = (fileName != null && fileName.trim().isNotEmpty)
        ? fileName.trim()
        : (downloadUrl.contains('/')
            ? downloadUrl.split('/').last.split('?').first
            : 'homeport-$version.apk');

    final dir = await _bridge.getDownloadDirectory();
    final targetPath = '${dir.path}${Platform.pathSeparator}$actualFileName';
    final tempPath = '$targetPath.downloading';

    state = AppDownloadState(
      status: AppDownloadStatus.downloading,
      receivedBytes: 0,
      totalBytes: 0,
      progress: 0.0,
      savePath: targetPath,
      downloadingVersion: version,
      fileName: actualFileName,
    );

    await _bridge.startOrUpdateNotification(
      title: '正在下载新版本 $version',
      text: '准备下载更新安装包...',
      progress: 0,
      max: 100,
    );

    final client = _clientFactory();
    _activeClient = client;
    IOSink? sink;

    try {
      final tempFile = File(tempPath);
      if (tempFile.existsSync()) {
        try {
          tempFile.deleteSync();
        } catch (_) {}
      }

      final request = http.Request('GET', Uri.parse(downloadUrl));
      request.headers['User-Agent'] = 'Homeport-Updater';
      final response = await client.send(request).timeout(const Duration(seconds: 30));
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw Exception('HTTP ${response.statusCode}');
      }

      final total = response.contentLength ?? 0;
      var received = 0;
      var lastReportedPercent = -1;
      sink = tempFile.openWrite();

      final completer = Completer<void>();
      _streamSub = response.stream.listen(
        (chunk) {
          if (_cancelled) return;
          sink?.add(chunk);
          received += chunk.length;
          if (total > 0) {
            final pct = (received / total).clamp(0.0, 1.0);
            final intPct = (pct * 100).toInt();
            state = state.copyWith(
              receivedBytes: received,
              totalBytes: total,
              progress: pct,
            );
            if (intPct != lastReportedPercent) {
              lastReportedPercent = intPct;
              final mbText =
                  '${(received / (1024 * 1024)).toStringAsFixed(1)}MB / ${(total / (1024 * 1024)).toStringAsFixed(1)}MB';
              _bridge.startOrUpdateNotification(
                title: '正在下载新版本 $version',
                text: '下载进度 $intPct% ($mbText)',
                progress: intPct,
                max: 100,
              );
            }
          } else {
            state = state.copyWith(
              receivedBytes: received,
              totalBytes: 0,
              progress: 0.0,
            );
          }
        },
        onDone: () async {
          await sink?.flush();
          await sink?.close();
          sink = null;
          if (!completer.isCompleted) completer.complete();
        },
        onError: (Object err, StackTrace st) async {
          await sink?.close();
          sink = null;
          if (!completer.isCompleted) completer.completeError(err, st);
        },
        cancelOnError: true,
      );

      await completer.future;
      if (_cancelled) {
        try {
          if (tempFile.existsSync()) tempFile.deleteSync();
        } catch (_) {}
        state = const AppDownloadState();
        return;
      }

      final targetFile = File(targetPath);
      if (targetFile.existsSync()) {
        try {
          targetFile.deleteSync();
        } catch (_) {}
      }
      tempFile.renameSync(targetPath);

      state = state.copyWith(
        status: AppDownloadStatus.completed,
        progress: 1.0,
      );

      await _bridge.startOrUpdateNotification(
        title: '新版本 $version 下载完成',
        text: Platform.isAndroid ? '正在唤起系统安装...' : '已保存至下载目录',
        progress: 100,
        max: 100,
      );
      Future.delayed(const Duration(seconds: 3), () {
        _bridge.stopNotification();
      });

      await installPackage(targetPath);
    } catch (e) {
      await sink?.close();
      if (_cancelled) {
        state = const AppDownloadState();
      } else {
        state = state.copyWith(
          status: AppDownloadStatus.failed,
          error: e.toString(),
        );
        await _bridge.startOrUpdateNotification(
          title: '新版本 $version 下载中断',
          text: '下载失败，请点击重试',
          progress: 0,
          max: 100,
        );
        Future.delayed(const Duration(seconds: 4), () {
          _bridge.stopNotification();
        });
      }
    } finally {
      _streamSub = null;
      _activeClient?.close();
      _activeClient = null;
    }
  }

  Future<void> cancelDownload() async {
    _cancelled = true;
    await _streamSub?.cancel();
    _streamSub = null;
    _activeClient?.close();
    _activeClient = null;
    await _bridge.stopNotification();
    state = const AppDownloadState();
  }

  Future<bool> installPackage(String filePath) {
    return _bridge.installOrOpenPackage(filePath);
  }
}

final appDownloadManagerProvider =
    StateNotifierProvider<AppDownloadManager, AppDownloadState>(
  (ref) => AppDownloadManager(),
);
