import 'dart:io' show Platform;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/state/app_state.dart';
import '../../core/theme/app_theme.dart';
import '../../core/update/app_download_manager.dart';
import '../../core/update/update_models.dart';
import '../../core/update/update_platform_bridge.dart';
import '../../core/update/update_service.dart';
import '../shared/lightweight_markdown.dart';

Future<void> openExternalUpdateUrl(
  BuildContext context,
  UpdatePlatformBridge bridge,
  String url,
) async {
  final messenger = ScaffoldMessenger.of(context);
  final trimmed = url.trim();
  if (trimmed.isEmpty) {
    messenger.showSnackBar(const SnackBar(content: Text('无效的下载链接')));
    return;
  }
  final ok = await bridge.openExternalUrl(trimmed);
  if (!ok) {
    await Clipboard.setData(ClipboardData(text: trimmed));
    if (context.mounted) {
      messenger.showSnackBar(
        const SnackBar(content: Text('无法直接拉起浏览器，已将下载链接复制到剪贴板')),
      );
    }
  }
}

String _buildMirrorSummary(UpdateMirrorMode mode, String? countryCode) {
  if (mode == UpdateMirrorMode.auto) {
    final code = countryCode?.trim().toUpperCase();
    if (code != null && code.isNotEmpty) {
      final routeLabel = code == 'CN' ? '国内加速' : '直连';
      return '自动探测 · IP 归属 $code（$routeLabel）';
    }
    return '自动探测';
  }
  return '下载通道：${mode.label}';
}

void showUpdateResultSheet(
  BuildContext context, {
  required AppUpdateInfo info,
}) {
  showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (sheetCtx) => _UpdateResultSheet(
      info: info,
      sheetContext: sheetCtx,
    ),
  );
}

class _UpdateResultSheet extends ConsumerStatefulWidget {
  const _UpdateResultSheet({
    required this.info,
    required this.sheetContext,
  });

  final AppUpdateInfo info;
  final BuildContext sheetContext;

  @override
  ConsumerState<_UpdateResultSheet> createState() => _UpdateResultSheetState();
}

class _UpdateResultSheetState extends ConsumerState<_UpdateResultSheet> {
  final _notesScrollCtrl = ScrollController();

  @override
  void dispose() {
    _notesScrollCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final info = widget.info;
    final sheetCtx = widget.sheetContext;
    final c = OpsColors.of(context);
    final config = ref.watch(appProvider).config;
    final mirrorMode = UpdateMirrorMode.fromId(config.updateMirrorMode);
    final bridge = ref.read(updateServiceProvider).bridge;

    final effectiveDownloadUrl = UpdateService.resolveDownloadUrl(
      rawUrl: info.recommendedAsset?.browserDownloadUrl ?? info.htmlUrl,
      mode: mirrorMode,
      detectedCountryCode: info.detectedCountryCode,
      customPrefix: config.customUpdateMirrorPrefix,
      fallbackWebUrl: info.htmlUrl,
    );

    final downloadState = ref.watch(appDownloadManagerProvider);
    final isDownloading = downloadState.status == AppDownloadStatus.downloading;
    final isCompleted =
        downloadState.status == AppDownloadStatus.completed && downloadState.savePath != null;
    final isFailed = downloadState.status == AppDownloadStatus.failed;
    final isAndroid = !kIsWeb && Platform.isAndroid;

    final displayLatest = formatVersionTag(info.latestVersion);
    final displayCurrent = formatVersionTag(info.currentVersion);
    final asset = info.recommendedAsset;
    final sizeLabel = asset != null ? formatUpdateFileSize(asset.size) : '';
    final maxHeight = MediaQuery.sizeOf(context).height * 0.85;

    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight, maxWidth: 480),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Header
              Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: (info.hasUpdate ? c.brand : c.ok).withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(
                      info.hasUpdate ? Icons.system_update_rounded : Icons.check_circle_outline_rounded,
                      color: info.hasUpdate ? c.brand : c.ok,
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          info.hasUpdate ? '发现新版本 $displayLatest' : '当前已是最新版本',
                          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: c.textPrimary),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 2),
                        if (info.hasUpdate)
                          Row(
                            children: [
                              Text(displayCurrent, style: TextStyle(fontSize: 12.5, color: c.textMuted)),
                              Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 5),
                                child: Icon(Icons.arrow_forward_rounded, size: 13, color: c.textMuted),
                              ),
                              Flexible(
                                child: Text(
                                  displayLatest,
                                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: c.brand),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          )
                        else
                          Text('当前版本 $displayCurrent', style: TextStyle(fontSize: 12.5, color: c.textMuted)),
                      ],
                    ),
                  ),
                  IconButton(
                    key: const Key('update_sheet_close_button'),
                    icon: Icon(Icons.close_rounded, color: c.textMuted),
                    onPressed: () => Navigator.of(sheetCtx).pop(),
                  ),
                ],
              ),
              const SizedBox(height: 14),

              // Body
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (info.hasUpdate) ...[
                        if (asset != null) ...[
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                            decoration: BoxDecoration(
                              color: c.bgElevated,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Row(
                              children: [
                                Icon(Icons.inventory_2_outlined, size: 17, color: c.brand),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    asset.name,
                                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500, color: c.textPrimary),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                if (sizeLabel.isNotEmpty) ...[
                                  const SizedBox(width: 8),
                                  Text(
                                    sizeLabel,
                                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: c.brand),
                                  ),
                                ],
                              ],
                            ),
                          ),
                          const SizedBox(height: 8),
                        ],
                        Row(
                          children: [
                            Icon(Icons.public_rounded, size: 14, color: c.textMuted),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                _buildMirrorSummary(mirrorMode, info.detectedCountryCode),
                                style: TextStyle(fontSize: 12, color: c.textSecondary),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                        if (isDownloading || isCompleted || isFailed) ...[
                          const SizedBox(height: 12),
                          _buildDownloadStatusCard(c, downloadState, isDownloading, isCompleted, isAndroid),
                        ],
                        if (info.releaseNotes.isNotEmpty) ...[
                          const SizedBox(height: 14),
                          Text(
                            '更新内容',
                            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: c.textSecondary),
                          ),
                          const SizedBox(height: 8),
                          Container(
                            constraints: BoxConstraints(
                              maxHeight: (MediaQuery.sizeOf(context).height * 0.30).clamp(150.0, 260.0),
                            ),
                            decoration: BoxDecoration(
                              color: c.bgElevated,
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: Scrollbar(
                              controller: _notesScrollCtrl,
                              thumbVisibility: true,
                              child: SingleChildScrollView(
                                controller: _notesScrollCtrl,
                                padding: const EdgeInsets.all(14),
                                child: LightweightMarkdown(data: info.releaseNotes),
                              ),
                            ),
                          ),
                        ],
                      ] else ...[
                        Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(color: c.bgElevated, borderRadius: BorderRadius.circular(14)),
                          child: Text(
                            '当前版本已是最新发布版，您可以随时前往 GitHub Releases 查看全部历史构建与源码。',
                            style: TextStyle(fontSize: 13, height: 1.5, color: c.textSecondary),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),

              // Footer
              _buildFooter(
                context: context,
                sheetCtx: sheetCtx,
                info: info,
                effectiveDownloadUrl: effectiveDownloadUrl,
                downloadState: downloadState,
                isDownloading: isDownloading,
                isCompleted: isCompleted,
                isFailed: isFailed,
                isAndroid: isAndroid,
                bridge: bridge,
                c: c,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDownloadStatusCard(
    OpsColors c,
    AppDownloadState downloadState,
    bool isDownloading,
    bool isCompleted,
    bool isAndroid,
  ) {
    if (isDownloading) {
      return Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: c.brandSoft,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: c.brand.withValues(alpha: 0.35)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  children: [
                    SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2, color: c.brand),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      '正在后台静默下载...',
                      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: c.textPrimary),
                    ),
                  ],
                ),
                Text(
                  downloadState.totalBytes > 0 ? '${(downloadState.progress * 100).toStringAsFixed(1)}%' : '',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: c.brand),
                ),
              ],
            ),
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: downloadState.totalBytes > 0 ? downloadState.progress : null,
                backgroundColor: c.brand.withValues(alpha: 0.2),
                color: c.brand,
                minHeight: 6,
              ),
            ),
            const SizedBox(height: 6),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  downloadState.totalBytes > 0
                      ? '${formatUpdateFileSize(downloadState.receivedBytes)} / ${formatUpdateFileSize(downloadState.totalBytes)}'
                      : '${formatUpdateFileSize(downloadState.receivedBytes)} 已下载',
                  style: TextStyle(fontSize: 11.5, color: c.textSecondary),
                ),
                if (isAndroid)
                  Text(
                    '通知栏保活中',
                    style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: c.brand),
                  ),
              ],
            ),
          ],
        ),
      );
    }

    if (isCompleted) {
      return Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: c.okSoft,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: c.ok.withValues(alpha: 0.35)),
        ),
        child: Row(
          children: [
            Icon(Icons.check_circle_rounded, color: c.ok, size: 20),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                isAndroid ? '更新包已就绪，正在唤起系统安装...' : '更新包已下载至本地目录',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: c.textPrimary),
              ),
            ),
          ],
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: c.critSoft,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: c.crit.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.error_outline_rounded, color: c.crit, size: 19),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '下载失败，请重试或改用浏览器下载',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: c.crit),
                ),
              ),
            ],
          ),
          if (downloadState.error != null) ...[
            const SizedBox(height: 4),
            Text(
              downloadState.error!,
              style: TextStyle(fontSize: 11.5, color: c.textSecondary),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildFooter({
    required BuildContext context,
    required BuildContext sheetCtx,
    required AppUpdateInfo info,
    required String effectiveDownloadUrl,
    required AppDownloadState downloadState,
    required bool isDownloading,
    required bool isCompleted,
    required bool isFailed,
    required bool isAndroid,
    required UpdatePlatformBridge bridge,
    required OpsColors c,
  }) {
    if (!info.hasUpdate) {
      return Row(
        children: [
          Expanded(
            child: OutlinedButton(
              key: const Key('update_sheet_releases_button'),
              onPressed: () {
                Navigator.of(sheetCtx).pop();
                openExternalUpdateUrl(context, bridge, info.htmlUrl);
              },
              child: const Text('查看 Release'),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: FilledButton(
              onPressed: () => Navigator.of(sheetCtx).pop(),
              child: const Text('知道了'),
            ),
          ),
        ],
      );
    }

    if (isDownloading) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              key: const Key('update_sheet_background_button'),
              icon: const Icon(Icons.notifications_active_outlined, size: 18),
              label: const Text('转入后台下载'),
              onPressed: () {
                Navigator.of(sheetCtx).pop();
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('已转入后台下载，可在通知栏或更新设置页查看进度')),
                );
              },
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: TextButton(
                  key: const Key('update_sheet_cancel_download_button'),
                  onPressed: () => ref.read(appDownloadManagerProvider.notifier).cancelDownload(),
                  child: Text('取消下载', style: TextStyle(color: c.crit)),
                ),
              ),
              Expanded(
                child: TextButton.icon(
                  onPressed: () => openExternalUpdateUrl(context, bridge, effectiveDownloadUrl),
                  icon: Icon(Icons.open_in_new_rounded, size: 15, color: c.textSecondary),
                  label: Text('浏览器打开', style: TextStyle(color: c.textSecondary)),
                ),
              ),
            ],
          ),
        ],
      );
    }

    if (isCompleted) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              key: const Key('update_sheet_install_button'),
              style: FilledButton.styleFrom(backgroundColor: c.ok, foregroundColor: Colors.white),
              icon: Icon(isAndroid ? Icons.install_mobile_rounded : Icons.folder_open_rounded, size: 18),
              label: Text(isAndroid ? '立即安装' : '打开安装包目录'),
              onPressed: () {
                if (downloadState.savePath != null) {
                  ref.read(appDownloadManagerProvider.notifier).installPackage(downloadState.savePath!);
                }
              },
            ),
          ),
          const SizedBox(height: 6),
          TextButton(
            onPressed: () => Navigator.of(sheetCtx).pop(),
            child: Text('稍后安装', style: TextStyle(color: c.textSecondary)),
          ),
        ],
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            key: const Key('update_sheet_download_button'),
            icon: const Icon(Icons.cloud_download_rounded, size: 18),
            label: Text(isFailed ? '重试下载' : '后台下载更新'),
            onPressed: () {
              ref.read(appDownloadManagerProvider.notifier).startDownload(
                    downloadUrl: effectiveDownloadUrl,
                    version: info.latestVersion,
                    fileName: info.recommendedAsset?.name,
                  );
            },
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: TextButton.icon(
                key: const Key('update_sheet_browser_button'),
                icon: Icon(Icons.open_in_new_rounded, size: 15, color: c.textSecondary),
                label: Text('浏览器打开', style: TextStyle(color: c.textSecondary, fontSize: 13)),
                onPressed: () {
                  Navigator.of(sheetCtx).pop();
                  openExternalUpdateUrl(context, bridge, effectiveDownloadUrl);
                },
              ),
            ),
            Expanded(
              child: TextButton(
                key: const Key('update_sheet_skip_button'),
                onPressed: () {
                  ref.read(appProvider.notifier).setSkippedUpdateVersion(info.latestVersion);
                  Navigator.of(sheetCtx).pop();
                },
                child: Text('跳过此版本', style: TextStyle(color: c.textMuted, fontSize: 13)),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
