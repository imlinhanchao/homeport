import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/state/app_state.dart';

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
      setState(() {
        _initialized = res['initialized'] as bool? ?? true;
      });
    } catch (e) {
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
      setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final savedUrls = ref.watch(appProvider).config.savedServerUrls;
    return Scaffold(
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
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
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Icon(Icons.dns_rounded, color: Theme.of(context).colorScheme.primary),
                        ),
                        const SizedBox(width: 12),
                        const Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('Server Master', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                              Text('连接私有化自托管服务端', style: TextStyle(fontSize: 12, color: Colors.grey)),
                            ],
                          ),
                        ),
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
                              isDense: true,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        FilledButton.tonal(
                          onPressed: _checking ? null : _probeServer,
                          child: _checking
                              ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                              : const Text('探测'),
                        ),
                      ],
                    ),
                    if (savedUrls.length > 1) ...[
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 6,
                        children: savedUrls
                            .take(3)
                            .map((u) => ActionChip(
                                  label: Text(u, style: const TextStyle(fontSize: 11)),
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
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error, fontSize: 12)),
                      ),
                    if (_initialized == false)
                      const Padding(
                        padding: EdgeInsets.only(bottom: 12),
                        child: Text('首次运行：请创建超级管理员账号', style: TextStyle(fontWeight: FontWeight.w600)),
                      ),
                    if (_mfaTicket.isEmpty) ...[
                      TextField(
                        controller: _userCtrl,
                        decoration: const InputDecoration(labelText: '用户名', isDense: true),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: _passCtrl,
                        obscureText: true,
                        decoration: const InputDecoration(labelText: '密码', isDense: true),
                      ),
                      if (_initialized == false) ...[
                        const SizedBox(height: 12),
                        TextField(
                          controller: _confirmCtrl,
                          obscureText: true,
                          decoration: const InputDecoration(labelText: '确认密码', isDense: true),
                        ),
                      ],
                    ] else ...[
                      const Text('请输入 6 位 TOTP 两步验证码：'),
                      const SizedBox(height: 8),
                      TextField(
                        controller: _totpCtrl,
                        maxLength: 6,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(labelText: 'TOTP 动态口令', isDense: true),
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
    );
  }
}
