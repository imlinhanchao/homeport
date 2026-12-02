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
  bool _obscurePass = true;
  bool _obscureConfirm = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _urlCtrl.text = ref.read(appProvider).config.serverUrl;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _probeServer();
    });
  }

  @override
  void dispose() {
    _urlCtrl.dispose();
    _userCtrl.dispose();
    _passCtrl.dispose();
    _confirmCtrl.dispose();
    _totpCtrl.dispose();
    super.dispose();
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

  Future<void> _showSavedUrlsSheet(List<String> savedUrls) async {
    final chosen = await showMobilePickerSheet<String>(
      context: context,
      title: '历史服务端地址',
      currentValue: _urlCtrl.text.trim(),
      options: [
        for (final u in savedUrls)
          MobilePickerOption(
            value: u,
            label: u,
            icon: Icons.dns_outlined,
          ),
      ],
    );
    if (chosen != null && chosen.isNotEmpty) {
      _urlCtrl.text = chosen;
      _probeServer();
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
        if (mounted && Navigator.of(context).canPop()) {
          Navigator.of(context).pop(true);
        }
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
      if (mounted && Navigator.of(context).canPop()) {
        Navigator.of(context).pop(true);
      }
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

    final canPop = Navigator.of(context).canPop();

    return Scaffold(
      appBar: canPop
          ? AppBar(
              title: const Text('连接远端母港 Server'),
            )
          : null,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 28),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(14),
                        child: Image.asset('assets/logo.png', width: 48, height: 48, fit: BoxFit.cover),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Homeport',
                              style: TextStyle(
                                fontSize: 24,
                                fontWeight: FontWeight.w700,
                                letterSpacing: -0.4,
                                color: c.textPrimary,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '母港 · 自托管运维控制中心',
                              style: TextStyle(fontSize: 13.5, color: c.textSecondary),
                            ),
                          ],
                        ),
                      ),
                      if (_initialized == true)
                        OpsStatusBadge(label: '已就绪', color: c.ok, backgroundColor: c.okSoft, icon: Icons.circle)
                      else if (_initialized == false)
                        OpsStatusBadge(label: '首次初始化', color: c.warn, backgroundColor: c.warnSoft),
                    ],
                  ),
                  const SizedBox(height: 32),
                  TextField(
                    controller: _urlCtrl,
                    keyboardType: TextInputType.url,
                    textInputAction: TextInputAction.next,
                    onSubmitted: (_) => _probeServer(),
                    decoration: InputDecoration(
                      labelText: '服务端地址',
                      hintText: 'http://192.168.1.10:8080',
                      prefixIcon: Icon(Icons.link_rounded, size: 20, color: c.textSecondary),
                      suffixIcon: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (savedUrls.length > 1)
                            IconButton(
                              tooltip: '选择历史地址',
                              onPressed: () => _showSavedUrlsSheet(savedUrls),
                              icon: Icon(Icons.history_rounded, size: 20, color: c.textSecondary),
                            ),
                          IconButton(
                            tooltip: '探测连接',
                            onPressed: _checking ? null : _probeServer,
                            icon: _checking
                                ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                                : Icon(Icons.radar_rounded, size: 20, color: c.brand),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  if (_error != null)
                    Container(
                      margin: const EdgeInsets.only(bottom: 14),
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                      decoration: BoxDecoration(
                        color: c.critSoft,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Row(
                        children: [
                          Icon(Icons.error_outline_rounded, size: 18, color: c.crit),
                          const SizedBox(width: 8),
                          Expanded(child: Text(_error!, style: TextStyle(color: c.crit, fontSize: 13))),
                        ],
                      ),
                    ),
                  if (_initialized == false)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 14),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                        decoration: BoxDecoration(
                          color: c.warnSoft,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(
                          '首次运行：请创建超级管理员账号以初始化母港实例',
                          style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: c.warn),
                        ),
                      ),
                    ),
                  if (_mfaTicket.isEmpty) ...[
                    TextField(
                      controller: _userCtrl,
                      textInputAction: TextInputAction.next,
                      decoration: InputDecoration(
                        labelText: '用户名',
                        prefixIcon: Icon(Icons.person_outline_rounded, size: 20, color: c.textSecondary),
                      ),
                    ),
                    const SizedBox(height: 14),
                    TextField(
                      controller: _passCtrl,
                      obscureText: _obscurePass,
                      textInputAction: _initialized == false ? TextInputAction.next : TextInputAction.done,
                      onSubmitted: (_) {
                        if (_initialized != false) _submit();
                      },
                      decoration: InputDecoration(
                        labelText: '密码',
                        prefixIcon: Icon(Icons.lock_outline_rounded, size: 20, color: c.textSecondary),
                        suffixIcon: IconButton(
                          onPressed: () => setState(() => _obscurePass = !_obscurePass),
                          icon: Icon(
                            _obscurePass ? Icons.visibility_outlined : Icons.visibility_off_outlined,
                            size: 20,
                            color: c.textMuted,
                          ),
                        ),
                      ),
                    ),
                    if (_initialized == false) ...[
                      const SizedBox(height: 14),
                      TextField(
                        controller: _confirmCtrl,
                        obscureText: _obscureConfirm,
                        textInputAction: TextInputAction.done,
                        onSubmitted: (_) => _submit(),
                        decoration: InputDecoration(
                          labelText: '确认密码',
                          prefixIcon: Icon(Icons.lock_outline_rounded, size: 20, color: c.textSecondary),
                          suffixIcon: IconButton(
                            onPressed: () => setState(() => _obscureConfirm = !_obscureConfirm),
                            icon: Icon(
                              _obscureConfirm ? Icons.visibility_outlined : Icons.visibility_off_outlined,
                              size: 20,
                              color: c.textMuted,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ] else ...[
                    Text(
                      '两步验证：请输入 6 位 TOTP 动态口令',
                      style: TextStyle(color: c.textSecondary, fontSize: 14),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _totpCtrl,
                      maxLength: 6,
                      keyboardType: TextInputType.number,
                      autofocus: true,
                      onSubmitted: (_) => _submit(),
                      decoration: InputDecoration(
                        labelText: '6 位验证码',
                        prefixIcon: Icon(Icons.security_rounded, size: 20, color: c.brand),
                      ),
                    ),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        onPressed: () => setState(() {
                          _mfaTicket = '';
                          _totpCtrl.clear();
                          _error = null;
                        }),
                        icon: const Icon(Icons.arrow_back_rounded, size: 16),
                        label: const Text('返回账号密码登录'),
                      ),
                    ),
                  ],
                  const SizedBox(height: 24),
                  SizedBox(
                    height: 50,
                    child: FilledButton(
                      onPressed: _submitting ? null : _submit,
                      child: _submitting
                          ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                          : Text(
                              _initialized == false
                                  ? '初始化并登录'
                                  : (_mfaTicket.isNotEmpty ? '验证登录' : '登录控制台'),
                            ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
