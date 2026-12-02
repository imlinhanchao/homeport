import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/state/app_state.dart';
import '../../core/theme/app_theme.dart';

class MasterPasswordUnlockScreen extends ConsumerStatefulWidget {
  const MasterPasswordUnlockScreen({super.key});

  @override
  ConsumerState<MasterPasswordUnlockScreen> createState() =>
      _MasterPasswordUnlockScreenState();
}

class _MasterPasswordUnlockScreenState
    extends ConsumerState<MasterPasswordUnlockScreen> {
  final _passCtrl = TextEditingController();
  bool _obscure = true;
  bool _submitting = false;
  String? _error;

  @override
  void dispose() {
    _passCtrl.dispose();
    super.dispose();
  }

  Future<void> _unlock() async {
    final pw = _passCtrl.text;
    if (pw.isEmpty) {
      setState(() => _error = '请输入主密码');
      return;
    }
    setState(() {
      _submitting = true;
      _error = null;
    });
    final ok = await ref.read(appProvider.notifier).unlockVault(pw);
    if (!mounted) return;
    setState(() => _submitting = false);
    if (!ok) {
      setState(() => _error = '主密码错误，请重试');
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = OpsColors.of(context);
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 28),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 400),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(
                    child: Container(
                      width: 60,
                      height: 60,
                      decoration: BoxDecoration(
                        color: c.brandSoft,
                        borderRadius: BorderRadius.circular(18),
                      ),
                      child: Icon(Icons.lock_outline_rounded, size: 30, color: c.brand),
                    ),
                  ),
                  const SizedBox(height: 18),
                  Text(
                    '解锁本地凭证库',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 21,
                      fontWeight: FontWeight.w700,
                      color: c.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '本地 SSH 凭证与 API Key 已使用主密码 AES-256-GCM 加密保护',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 13, color: c.textSecondary),
                  ),
                  const SizedBox(height: 24),
                  if (_error != null) ...[
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: c.critSoft,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(_error!, style: TextStyle(color: c.crit, fontSize: 13)),
                    ),
                    const SizedBox(height: 14),
                  ],
                  TextField(
                    controller: _passCtrl,
                    obscureText: _obscure,
                    autofocus: true,
                    onSubmitted: (_) => _unlock(),
                    decoration: InputDecoration(
                      labelText: '主密码',
                      prefixIcon: Icon(Icons.vpn_key_outlined, color: c.textSecondary),
                      suffixIcon: IconButton(
                        icon: Icon(
                          _obscure ? Icons.visibility_outlined : Icons.visibility_off_outlined,
                          color: c.textMuted,
                        ),
                        onPressed: () => setState(() => _obscure = !_obscure),
                      ),
                    ),
                  ),
                  const SizedBox(height: 20),
                  SizedBox(
                    height: 48,
                    child: FilledButton(
                      onPressed: _submitting ? null : _unlock,
                      child: _submitting
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Text('解锁进入'),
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

Future<void> showEnableMasterPasswordSheet(BuildContext context, WidgetRef ref) async {
  final c = OpsColors.of(context);
  final p1 = TextEditingController();
  final p2 = TextEditingController();
  String? err;
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setS) => Padding(
        padding: EdgeInsets.fromLTRB(20, 4, 20, MediaQuery.of(ctx).viewInsets.bottom + 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('开启主密码锁', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            Text('开启后每次冷启动需输入主密码才能解密本地 SSH 凭证与 API Key。',
                style: TextStyle(fontSize: 13, color: c.textSecondary)),
            const SizedBox(height: 14),
            if (err != null) ...[
              Text(err!, style: TextStyle(fontSize: 13, color: c.crit)),
              const SizedBox(height: 8),
            ],
            TextField(
              controller: p1,
              obscureText: true,
              autofocus: true,
              decoration: const InputDecoration(labelText: '设置主密码 (至少 6 位)'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: p2,
              obscureText: true,
              decoration: const InputDecoration(labelText: '确认主密码'),
            ),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: () async {
                if (p1.text.length < 6) {
                  setS(() => err = '主密码长度至少 6 位');
                  return;
                }
                if (p1.text != p2.text) {
                  setS(() => err = '两次输入的主密码不一致');
                  return;
                }
                await ref.read(appProvider.notifier).enableMasterPassword(p1.text);
                if (ctx.mounted) Navigator.pop(ctx);
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('主密码锁已开启')),
                  );
                }
              },
              child: const Text('确认开启'),
            ),
          ],
        ),
      ),
    ),
  );
}

Future<void> showManageMasterPasswordSheet(BuildContext context, WidgetRef ref) async {
  final c = OpsColors.of(context);
  await showModalBottomSheet<void>(
    context: context,
    builder: (ctx) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('主密码锁管理', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
            const SizedBox(height: 12),
            FilledButton.tonalIcon(
              onPressed: () {
                Navigator.pop(ctx);
                ref.read(appProvider.notifier).lockVault();
              },
              icon: const Icon(Icons.lock_rounded),
              label: const Text('立即锁定凭证库'),
            ),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: () {
                Navigator.pop(ctx);
                _showChangeMasterPasswordSheet(context, ref);
              },
              icon: const Icon(Icons.password_rounded),
              label: const Text('修改主密码'),
            ),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(foregroundColor: c.crit),
              onPressed: () {
                Navigator.pop(ctx);
                _showDisableMasterPasswordSheet(context, ref);
              },
              icon: const Icon(Icons.lock_open_rounded),
              label: const Text('关闭主密码锁'),
            ),
          ],
        ),
      ),
    ),
  );
}

Future<void> _showChangeMasterPasswordSheet(BuildContext context, WidgetRef ref) async {
  final c = OpsColors.of(context);
  final oldCtrl = TextEditingController();
  final newCtrl = TextEditingController();
  String? err;
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setS) => Padding(
        padding: EdgeInsets.fromLTRB(20, 4, 20, MediaQuery.of(ctx).viewInsets.bottom + 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('修改主密码', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
            const SizedBox(height: 12),
            if (err != null) ...[
              Text(err!, style: TextStyle(fontSize: 13, color: c.crit)),
              const SizedBox(height: 8),
            ],
            TextField(
              controller: oldCtrl,
              obscureText: true,
              decoration: const InputDecoration(labelText: '当前主密码'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: newCtrl,
              obscureText: true,
              decoration: const InputDecoration(labelText: '新主密码 (至少 6 位)'),
            ),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: () async {
                if (newCtrl.text.length < 6) {
                  setS(() => err = '新主密码长度至少 6 位');
                  return;
                }
                final ok = await ref
                    .read(appProvider.notifier)
                    .changeMasterPassword(oldCtrl.text, newCtrl.text);
                if (!ok) {
                  setS(() => err = '当前主密码不正确');
                  return;
                }
                if (ctx.mounted) Navigator.pop(ctx);
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('主密码已更新')),
                  );
                }
              },
              child: const Text('保存新密码'),
            ),
          ],
        ),
      ),
    ),
  );
}

Future<void> _showDisableMasterPasswordSheet(BuildContext context, WidgetRef ref) async {
  final c = OpsColors.of(context);
  final pwCtrl = TextEditingController();
  String? err;
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setS) => Padding(
        padding: EdgeInsets.fromLTRB(20, 4, 20, MediaQuery.of(ctx).viewInsets.bottom + 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('关闭主密码锁', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
            const SizedBox(height: 12),
            if (err != null) ...[
              Text(err!, style: TextStyle(fontSize: 13, color: c.crit)),
              const SizedBox(height: 8),
            ],
            TextField(
              controller: pwCtrl,
              obscureText: true,
              decoration: const InputDecoration(labelText: '输入当前主密码以确认'),
            ),
            const SizedBox(height: 16),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: c.crit, foregroundColor: Colors.white),
              onPressed: () async {
                final ok = await ref
                    .read(appProvider.notifier)
                    .disableMasterPassword(pwCtrl.text);
                if (!ok) {
                  setS(() => err = '主密码不正确');
                  return;
                }
                if (ctx.mounted) Navigator.pop(ctx);
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('已关闭主密码锁')),
                  );
                }
              },
              child: const Text('确认关闭'),
            ),
          ],
        ),
      ),
    ),
  );
}
