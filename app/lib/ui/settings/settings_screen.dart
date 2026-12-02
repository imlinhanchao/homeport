import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/state/app_state.dart';
import '../../core/theme/app_theme.dart';
import '../../core/update/update_models.dart';
import '../../core/update/update_service.dart';
import '../auth/connect_login_screen.dart';
import '../auth/master_password_screen.dart';
import '../hosts/credentials_screen.dart';
import '../hosts/groups_screen.dart';
import '../shared/ops_widgets.dart';
import 'settings_subpages.dart';

class SettingsScreen extends ConsumerStatefulWidget {
  final VoidCallback? onOpenAlerts;
  final int activeAlertsCount;

  const SettingsScreen({
    super.key,
    this.onOpenAlerts,
    this.activeAlertsCount = 0,
  });

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  Future<void> _setupTOTP() async {
    final api = ref.read(appProvider.notifier).api;
    try {
      final info = await api.request('POST', '/api/v1/auth/totp/setup') as Map<String, dynamic>;
      final codeCtrl = TextEditingController();
      if (!mounted) return;
      showModalBottomSheet(
        context: context,
        isScrollControlled: true,
        builder: (ctx) => Padding(
          padding: EdgeInsets.fromLTRB(20, 4, 20, MediaQuery.of(ctx).viewInsets.bottom + 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text('绑定两步验证 (TOTP)', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
              const SizedBox(height: 10),
              const Text('请在验证器 App 中添加以下密钥：', style: TextStyle(fontSize: 13.5)),
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: OpsColors.of(ctx).bgElevated,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: SelectableText(
                  info['secret'] as String? ?? '',
                  style: const TextStyle(fontFamily: 'monospace', fontWeight: FontWeight.w700, fontSize: 14),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: codeCtrl,
                maxLength: 6,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: '输入 6 位动态验证码'),
              ),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: () async {
                  await api.request('POST', '/api/v1/auth/totp/enable', body: {'code': codeCtrl.text.trim()});
                  await ref.read(appProvider.notifier).refreshAll();
                  await ref.read(appProvider.notifier).restoreSession();
                  if (ctx.mounted) Navigator.pop(ctx);
                  if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('2FA 已启用')));
                },
                child: const Text('验证并启用'),
              ),
            ],
          ),
        ),
      );
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  Future<void> _disableTOTP() async {
    final c = OpsColors.of(context);
    final ok = await showModalBottomSheet<bool>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('关闭两步验证', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: c.textPrimary)),
              const SizedBox(height: 8),
              Text('关闭后仅使用账号密码登录，是否继续？', style: TextStyle(fontSize: 14, color: c.textSecondary)),
              const SizedBox(height: 18),
              Row(
                children: [
                  Expanded(child: OutlinedButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消'))),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton(
                      style: FilledButton.styleFrom(backgroundColor: c.crit, foregroundColor: Colors.white),
                      onPressed: () => Navigator.pop(ctx, true),
                      child: const Text('确认关闭'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    if (ok != true) return;
    try {
      await ref.read(appProvider.notifier).api.request('POST', '/api/v1/auth/totp/disable');
      await ref.read(appProvider.notifier).restoreSession();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('2FA 已关闭')));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  Future<void> _pickTheme(String currentPref) async {
    final picked = await showMobilePickerSheet<String>(
      context: context,
      title: '外观主题',
      currentValue: currentPref,
      options: const [
        MobilePickerOption(value: 'dark', label: '深色模式', subtitle: '深海母港夜色（默认）', icon: Icons.dark_mode_outlined),
        MobilePickerOption(value: 'light', label: '浅色模式', subtitle: '暖白港雾日间模式', icon: Icons.light_mode_outlined),
        MobilePickerOption(value: 'system', label: '跟随系统', subtitle: '随设备系统外观自动切换', icon: Icons.brightness_auto_outlined),
      ],
    );
    if (picked != null) {
      await ref.read(appProvider.notifier).setThemePreference(picked);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = ref.watch(appProvider);
    final c = OpsColors.of(context);
    final totpEnabled = app.user?.totpEnabled == true;
    final themeLabel = switch (app.config.themePreference) {
      'system' => '跟随系统',
      'light' => '浅色模式',
      _ => '深色模式',
    };
    final username = app.user?.username ?? 'User';
    final letter = username.isEmpty ? 'U' : username.substring(0, 1).toUpperCase();

    return Scaffold(
      appBar: AppBar(
        title: const Text('设置'),
        actions: [
          if (widget.onOpenAlerts != null) ...[
            IconButton(
              tooltip: '告警中心',
              onPressed: widget.onOpenAlerts,
              icon: Badge(
                isLabelVisible: widget.activeAlertsCount > 0,
                label: Text('${widget.activeAlertsCount}'),
                child: const Icon(Icons.notifications_outlined),
              ),
            ),
            const SizedBox(width: 6),
          ],
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          // Profile / Mode summary card
          if (app.isStandalone)
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(color: c.bgSurface, borderRadius: BorderRadius.circular(16)),
              child: Row(
                children: [
                  Container(
                    width: 48,
                    height: 48,
                    decoration: BoxDecoration(color: c.okSoft, shape: BoxShape.circle),
                    alignment: Alignment.center,
                    child: Icon(Icons.laptop_mac_rounded, color: c.ok, size: 24),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                '单机直连模式',
                                style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w700, color: c.textPrimary),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            const SizedBox(width: 8),
                            OpsStatusBadge(
                              label: '本地加密',
                              color: c.ok,
                              backgroundColor: c.okSoft,
                            ),
                          ],
                        ),
                        const SizedBox(height: 3),
                        Text(
                          '直连 SSH/SFTP · 可选连接母港开启同步与历史监控',
                          style: TextStyle(fontSize: 12.5, color: c.textMuted),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.tonal(
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => const ConnectLoginScreen()),
                    ),
                    child: const Text('连接 Server'),
                  ),
                ],
              ),
            )
          else
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(color: c.bgSurface, borderRadius: BorderRadius.circular(16)),
              child: Row(
                children: [
                  Container(
                    width: 48,
                    height: 48,
                    decoration: BoxDecoration(color: c.brandSoft, shape: BoxShape.circle),
                    alignment: Alignment.center,
                    child: Text(letter, style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: c.brand)),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                username,
                                style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w700, color: c.textPrimary),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            const SizedBox(width: 8),
                            OpsStatusBadge(
                              label: app.user?.role ?? 'viewer',
                              color: c.brand,
                              backgroundColor: c.brandSoft,
                            ),
                          ],
                        ),
                        const SizedBox(height: 3),
                        Text(
                          '${app.config.serverUrl}${app.useRemoteServer ? '' : ' (已离线降级)'}',
                          style: TextStyle(fontSize: 12.5, color: c.textMuted),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  if (app.isAdmin && app.useRemoteServer)
                    IconButton(
                      tooltip: '立即双向同步',
                      onPressed: app.syncing
                          ? null
                          : () async {
                              await ref.read(appProvider.notifier).syncNow();
                              await ref.read(appProvider.notifier).refreshAll();
                              if (context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(content: Text('双向同步完成')),
                                );
                              }
                            },
                      icon: app.syncing
                          ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                          : const Icon(Icons.sync_rounded),
                    ),
                  TextButton(
                    onPressed: () {
                      if (Navigator.of(context).canPop()) {
                        Navigator.of(context).pop();
                      }
                      ref.read(appProvider.notifier).logout();
                    },
                    child: Text('断开远端', style: TextStyle(color: c.crit)),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 18),

          MobileGroupedSection(
            header: '偏好与安全',
            children: [
              MobileGroupedRow(
                icon: Icons.palette_outlined,
                iconColor: c.brand,
                title: '外观主题',
                valueText: themeLabel,
                showChevron: true,
                onTap: () => _pickTheme(app.config.themePreference),
              ),
              MobileGroupedRow(
                icon: Icons.lock_outline_rounded,
                iconColor: app.masterPasswordEnabled ? c.ok : c.textSecondary,
                title: '本地主密码锁',
                valueText: app.masterPasswordEnabled ? '已开启' : '未开启',
                showChevron: true,
                onTap: () => app.masterPasswordEnabled
                    ? showManageMasterPasswordSheet(context, ref)
                    : showEnableMasterPasswordSheet(context, ref),
              ),
              if (app.useRemoteServer)
                MobileGroupedRow(
                  icon: Icons.security_rounded,
                  iconColor: totpEnabled ? c.ok : c.warn,
                  title: '两步验证 (2FA)',
                  valueText: totpEnabled ? '已开启' : '未开启',
                  showChevron: true,
                  onTap: totpEnabled ? _disableTOTP : _setupTOTP,
                ),
            ],
          ),
          const SizedBox(height: 18),

          MobileGroupedSection(
            header: '资产与模型配置',
            children: [
              MobileGroupedRow(
                icon: Icons.vpn_key_outlined,
                iconColor: c.brand,
                title: 'SSH 凭证库',
                subtitle: '管理服务器私钥、密码与 Sudo 凭证',
                showChevron: true,
                onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const CredentialsScreen())),
              ),
              MobileGroupedRow(
                icon: Icons.folder_outlined,
                iconColor: c.info,
                title: '服务器分组',
                subtitle: '管理主机集群与环境标签',
                showChevron: true,
                onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const GroupsScreen())),
              ),
              if (app.canOperate)
                MobileGroupedRow(
                  icon: Icons.memory_rounded,
                  iconColor: c.ok,
                  title: 'AI 模型渠道',
                  subtitle: 'OpenAI / Claude / Gemini / OpenCode / Cursor',
                  showChevron: true,
                  onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const LlmProvidersScreen())),
                ),
            ],
          ),

          if (app.useRemoteServer && app.canOperate) ...[
            const SizedBox(height: 18),
            MobileGroupedSection(
              header: '团队与治理',
              children: [
                if (app.isAdmin)
                  MobileGroupedRow(
                    icon: Icons.token_outlined,
                    iconColor: c.brand,
                    title: 'MCP Server Tokens',
                    subtitle: '授权外部 AI IDE 访问纳管集群',
                    showChevron: true,
                    onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const McpTokensScreen())),
                  ),
                if (app.isAdmin)
                  MobileGroupedRow(
                    icon: Icons.people_outline_rounded,
                    iconColor: c.info,
                    title: '成员与角色权限',
                    subtitle: 'admin / operator / viewer',
                    showChevron: true,
                    onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const UsersScreen())),
                  ),
                MobileGroupedRow(
                  icon: Icons.receipt_long_outlined,
                  iconColor: c.textSecondary,
                  title: '全链路审计日志',
                  subtitle: '查看 Shell / SFTP / AI Agent / MCP 操作记录',
                  showChevron: true,
                  onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const AuditLogsScreen())),
                ),
              ],
            ),
          ],

          const SizedBox(height: 18),
          Builder(
            builder: (context) {
              final updateInfo = ref.watch(updateStateProvider).valueOrNull;
              final hasUpdate = updateInfo?.hasUpdate == true;
              return MobileGroupedSection(
                header: '关于与更新',
                children: [
                  MobileGroupedRow(
                    icon: Icons.system_update_outlined,
                    iconColor: c.brand,
                    title: '软件更新与镜像设置',
                    subtitle: hasUpdate
                        ? '发现新版本 ${formatVersionTag(updateInfo!.latestVersion)}'
                        : '检查新版本、配置加速镜像与后台安装',
                    trailing: hasUpdate
                        ? OpsStatusBadge(
                            label: '新版本',
                            color: c.brand,
                            backgroundColor: c.brandSoft,
                          )
                        : null,
                    showChevron: true,
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => const UpdateSettingsScreen()),
                    ),
                  ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}
