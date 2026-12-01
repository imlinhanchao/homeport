import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/state/app_state.dart';
import '../../core/theme/app_theme.dart';
import '../shared/ops_widgets.dart';

class ConnectLoginScreen extends ConsumerStatefulWidget {
  const ConnectLoginScreen({super.key});

  @override
  ConsumerState<ConnectLoginScreen> createState() => _ConnectLoginScreenState();
}

class _ConnectLoginScreenState extends ConsumerState<ConnectLoginScreen> {
  final _urlCtrl = TextEditingController();
  final _userCtrl = TextEditingController(text: 'admin');
  final _passCtrl = TextEditingController();
  final _confirmCtrl = TextEditingController();
  final _totpCtrl = TextEditingController();

  bool _checking = false;
  bool? _initialized;
  String _mfaTicket = '';
  bool _submitting = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _urlCtrl.text = ref.read(appProvider).config.serverUrl;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _probeServer();
    });
  }

  Future<void> _probeServer() async {
    setState(() {
      _checking = true;
      _error = null;
    });
    try {
      await ref.read(appProvider.notifier).setServerUrl(_urlCtrl.text);
      final res = await ref.read(appProvider.notifier).api.request('GET', '/api/v1/setup/status') as Map<String, dynamic>;
      if (!mounted) return;
      setState(() {
        _initialized = res['initialized'] as bool? ?? true;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _initialized = null;
        _error = '无法连接服务端: $e';
      });
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  Future<void> _submit() async {
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      final ctrl = ref.read(appProvider.notifier);
      await ctrl.setServerUrl(_urlCtrl.text);

      if (_initialized == false) {
        if (_passCtrl.text != _confirmCtrl.text) {
          throw Exception('两次输入密码不一致');
        }
        final res = await ctrl.api.request('POST', '/api/v1/setup/init', body: {
          'username': _userCtrl.text.trim(),
          'password': _passCtrl.text,
        }) as Map<String, dynamic>;
        await ctrl.completeAuth(
          res['access_token'] as String,
          res['refresh_token'] as String,
          res['user'] as Map<String, dynamic>,
        );
        return;
      }

      final payload = _mfaTicket.isNotEmpty
          ? {'mfa_ticket': _mfaTicket, 'totp_code': _totpCtrl.text.trim()}
          : {'username': _userCtrl.text.trim(), 'password': _passCtrl.text};
      final res = await ctrl.api.request('POST', '/api/v1/auth/login', body: payload) as Map<String, dynamic>;
      if (res['mfa_required'] == true) {
        setState(() => _mfaTicket = res['mfa_ticket'] as String? ?? '');
        return;
      }
      await ctrl.completeAuth(
        res['access_token'] as String,
        res['refresh_token'] as String,
        res['user'] as Map<String, dynamic>,
      );
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = ref.watch(appProvider);
    final savedUrls = app.config.savedServerUrls;
    final c = OpsColors.of(context);

    return Scaffold(
      body: SafeArea(
        child: Stack(
          children: [
            Positioned(
              top: 12,
              right: 16,
              child: IconButton.outlined(
                tooltip: app.config.darkMode ? '切换亮色主题' : '切换暗色主题',
                onPressed: () => ref.read(appProvider.notifier).toggleTheme(),
                icon: Icon(app.config.darkMode ? Icons.light_mode_outlined : Icons.dark_mode_outlined),
              ),
            ),
            Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(24),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 460),
                  child: Card(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              Container(
                                width: 44,
                                height: 44,
                                decoration: BoxDecoration(
                                  color: c.accentSoft,
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Icon(Icons.dns_rounded, color: c.accent),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text('Server Master', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: c.textPrimary)),
                                    Text('统一自托管运维控制中心', style: TextStyle(fontSize: 13, color: c.textSecondary)),
                                  ],
                                ),
                              ),
                              if (_initialized == true)
                                OpsStatusBadge(label: '已就绪', color: c.ok, backgroundColor: c.okSoft)
                              else if (_initialized == false)
                                OpsStatusBadge(label: '待初始化', color: c.warn, backgroundColor: c.warnSoft),
                            ],
                          ),
                          const SizedBox(height: 16),
                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: [
                              OpsStatusBadge(label: 'SSH 监控', color: c.accent, backgroundColor: c.accentSoft),
                              OpsStatusBadge(label: '持久化终端', color: c.textSecondary, backgroundColor: c.bgSubtle),
                              OpsStatusBadge(label: 'Linux AI Agent', color: c.textSecondary, backgroundColor: c.bgSubtle),
                            ],
                          ),
                          const SizedBox(height: 20),
                          Row(
                            children: [
                              Expanded(
                                child: TextField(
                                  controller: _urlCtrl,
                                  decoration: const InputDecoration(
                                    labelText: '服务端地址',
                                    hintText: 'http://192.168.1.10:8080',
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              SizedBox(
                                height: 48,
                                child: OutlinedButton(
                                  onPressed: _checking ? null : _probeServer,
                                  child: _checking
                                      ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                                      : const Text('探测'),
                                ),
                              ),
                            ],
                          ),
                          if (savedUrls.length > 1) ...[
                            const SizedBox(height: 10),
                            Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              children: savedUrls
                                  .take(3)
                                  .map((u) => ActionChip(
                                        label: Text(u, style: const TextStyle(fontSize: 12)),
                                        onPressed: () {
                                          _urlCtrl.text = u;
                                          _probeServer();
                                        },
                                      ))
                                  .toList(),
                            ),
                          ],
                          const SizedBox(height: 16),
                          if (_error != null)
                            Container(
                              margin: const EdgeInsets.only(bottom: 14),
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: c.critSoft,
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(color: c.crit.withValues(alpha: 0.4)),
                              ),
                              child: Text(_error!, style: TextStyle(color: c.crit, fontSize: 13)),
                            ),
                          if (_initialized == false)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 12),
                              child: Text('首次运行：请创建超级管理员账号', style: TextStyle(fontWeight: FontWeight.w600, color: c.warn)),
                            ),
                          if (_mfaTicket.isEmpty) ...[
                            TextField(
                              controller: _userCtrl,
                              decoration: const InputDecoration(labelText: '用户名'),
                            ),
                            const SizedBox(height: 12),
                            TextField(
                              controller: _passCtrl,
                              obscureText: true,
                              decoration: const InputDecoration(labelText: '密码'),
                            ),
                            if (_initialized == false) ...[
                              const SizedBox(height: 12),
                              TextField(
                                controller: _confirmCtrl,
                                obscureText: true,
                                decoration: const InputDecoration(labelText: '确认密码'),
                              ),
                            ],
                          ] else ...[
                            Text('请输入 6 位 TOTP 两步验证码：', style: TextStyle(color: c.textSecondary, fontSize: 14)),
                            const SizedBox(height: 8),
                            TextField(
                              controller: _totpCtrl,
                              maxLength: 6,
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(labelText: 'TOTP 动态口令'),
                            ),
                          ],
                          const SizedBox(height: 20),
                          FilledButton(
                            onPressed: _submitting ? null : _submit,
                            child: Text(
                              _submitting
                                  ? '处理中...'
                                  : _initialized == false
                                      ? '初始化并登录'
                                      : (_mfaTicket.isNotEmpty ? '验证登录' : '登录控制台'),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
