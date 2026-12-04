import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/agent/command_safety.dart';
import '../../core/agent/quick_command_service.dart';
import '../../core/state/app_state.dart';
import '../../core/theme/app_theme.dart';

typedef QuickAiApiFn = Future<Map<String, dynamic>> Function(Map<String, dynamic> body);

enum _QuickAiPhase { input, loading, clarify, review, executing, result, error }

class TerminalQuickAiBar extends ConsumerStatefulWidget {
  final String serverId;
  final String terminalSessionId;
  final String cwd;
  final String recentOutput;
  final String initialText;
  final bool autoTriggered;
  final bool connected;
  final VoidCallback onClose;
  final void Function(String cmd) onFillCommand;
  final void Function(String raw) onSendRaw;
  final void Function(String prompt) onEscalate;
  final QuickAiApiFn? suggestFn;
  final QuickAiApiFn? executeFn;
  final QuickAiApiFn? explainFn;

  const TerminalQuickAiBar({
    super.key,
    required this.serverId,
    this.terminalSessionId = '',
    this.cwd = '',
    this.recentOutput = '',
    this.initialText = '',
    this.autoTriggered = false,
    required this.connected,
    required this.onClose,
    required this.onFillCommand,
    required this.onSendRaw,
    required this.onEscalate,
    this.suggestFn,
    this.executeFn,
    this.explainFn,
  });

  @override
  ConsumerState<TerminalQuickAiBar> createState() => _TerminalQuickAiBarState();
}

class _TerminalQuickAiBarState extends ConsumerState<TerminalQuickAiBar> {
  static const Color _cardBg = Color(0xF5141820);
  static const Color _insetBg = Color(0xFF090C11);
  static const Color _fgPrimary = Color(0xFFF3F5F8);
  static const Color _fgSecondary = Colors.white70;
  static const Color _fgMuted = Colors.white54;

  late final TextEditingController _inputCtrl;
  final FocusNode _inputFocus = FocusNode();

  _QuickAiPhase _phase = _QuickAiPhase.input;
  QuickCommandSuggestion? _suggestion;
  QuickExecResult? _execResult;
  String _errorMsg = '';
  bool _retryingExplain = false;
  bool _copied = false;
  bool _showOutput = false;
  int _requestGen = 0;

  @override
  void initState() {
    super.initState();
    _inputCtrl = TextEditingController(text: widget.initialText);
    _inputFocus.addListener(_onFocusChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _inputFocus.requestFocus();
      _inputCtrl.selection = TextSelection.collapsed(offset: _inputCtrl.text.length);
    });
  }

  void _onFocusChanged() {
    if (mounted) setState(() {});
  }

  @override
  void didUpdateWidget(covariant TerminalQuickAiBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialText != oldWidget.initialText &&
        _phase == _QuickAiPhase.input &&
        widget.initialText.isNotEmpty) {
      _inputCtrl.text = widget.initialText;
      _inputCtrl.selection = TextSelection.collapsed(offset: _inputCtrl.text.length);
    }
  }

  @override
  void dispose() {
    _requestGen++;
    _inputFocus.removeListener(_onFocusChanged);
    _inputCtrl.dispose();
    _inputFocus.dispose();
    super.dispose();
  }

  QuickAiApiFn get _suggest =>
      widget.suggestFn ?? ref.read(appProvider.notifier).ops.suggestQuickCommand;
  QuickAiApiFn get _execute =>
      widget.executeFn ?? ref.read(appProvider.notifier).ops.executeQuickCommand;
  QuickAiApiFn get _explain =>
      widget.explainFn ?? ref.read(appProvider.notifier).ops.explainQuickOutput;

  void _cancelPending() {
    _requestGen++;
    setState(() {
      _phase = _QuickAiPhase.input;
      _retryingExplain = false;
    });
    _focusInput();
  }

  void _focusInput() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _inputFocus.requestFocus();
      _inputCtrl.selection = TextSelection.collapsed(offset: _inputCtrl.text.length);
    });
  }

  void _closeBar() {
    _requestGen++;
    widget.onClose();
  }

  Future<void> _submitQuestion() async {
    final q = _inputCtrl.text.trim();
    if (q.isEmpty || _phase == _QuickAiPhase.loading) return;
    final gen = ++_requestGen;
    setState(() {
      _phase = _QuickAiPhase.loading;
      _errorMsg = '';
      _copied = false;
    });
    try {
      final raw = await _suggest({
        'server_id': widget.serverId,
        'question': q,
        'cwd': widget.cwd,
        'terminal_session_id': widget.terminalSessionId,
        if (widget.recentOutput.isNotEmpty) 'recent_output': widget.recentOutput,
      });
      if (!mounted || gen != _requestGen) return;
      final sug = QuickCommandSuggestion.fromJson(raw);
      setState(() {
        _suggestion = sug;
        if (sug.needsClarification || sug.command.isEmpty) {
          _phase = _QuickAiPhase.clarify;
        } else {
          _phase = _QuickAiPhase.review;
        }
      });
      if (_phase == _QuickAiPhase.clarify) _focusInput();
    } catch (e) {
      if (!mounted || gen != _requestGen) return;
      setState(() {
        _errorMsg = e.toString().replaceFirst('Bad state: ', '');
        _phase = _QuickAiPhase.error;
      });
    }
  }

  Future<void> _executeCommand() async {
    final sug = _suggestion;
    if (sug == null ||
        sug.command.isEmpty ||
        sug.riskLevel == RiskLevel.blocked ||
        _phase == _QuickAiPhase.executing) {
      return;
    }
    final gen = ++_requestGen;
    setState(() {
      _phase = _QuickAiPhase.executing;
      _errorMsg = '';
    });
    try {
      final raw = await _execute({
        'server_id': widget.serverId,
        'command': sug.command,
        'cwd': sug.cwd.isNotEmpty ? sug.cwd : widget.cwd,
        'question': _inputCtrl.text.trim(),
        'provider_id': sug.providerId,
        'model': sug.model,
        'explain': true,
      });
      if (!mounted || gen != _requestGen) return;
      final res = QuickExecResult.fromJson(raw);
      setState(() {
        _execResult = res;
        _showOutput = res.exitCode != 0 || res.explainError.isNotEmpty;
        _phase = _QuickAiPhase.result;
      });
    } catch (e) {
      if (!mounted || gen != _requestGen) return;
      setState(() {
        _errorMsg = e.toString().replaceFirst('Bad state: ', '');
        _phase = _QuickAiPhase.error;
      });
    }
  }

  Future<void> _retryExplain() async {
    final res = _execResult;
    if (res == null || _retryingExplain) return;
    final gen = ++_requestGen;
    setState(() => _retryingExplain = true);
    try {
      final raw = await _explain({
        'server_id': widget.serverId,
        'question': _inputCtrl.text.trim(),
        'command': res.command,
        'output': res.output,
        'exit_code': res.exitCode,
        'truncated': res.truncated,
        'provider_id': _suggestion?.providerId ?? res.providerId,
        'model': _suggestion?.model ?? res.model,
      });
      if (!mounted || gen != _requestGen) return;
      final exp = QuickExplainResult.fromJson(raw);
      setState(() {
        _execResult = res.copyWith(
          explanation: exp.explanation,
          explainError: '',
          providerId: exp.providerId,
          model: exp.model,
        );
        _retryingExplain = false;
      });
    } catch (e) {
      if (!mounted || gen != _requestGen) return;
      setState(() {
        _execResult = res.copyWith(
          explainError: e.toString().replaceFirst('Bad state: ', ''),
        );
        _retryingExplain = false;
      });
    }
  }

  Future<void> _copyCommand() async {
    final cmd = _suggestion?.command ?? '';
    if (cmd.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: cmd));
    if (!mounted) return;
    HapticFeedback.selectionClick();
    setState(() => _copied = true);
    Future.delayed(const Duration(seconds: 2), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  void _escalate() {
    final parts = <String>[];
    final q = _inputCtrl.text.trim();
    if (q.isNotEmpty) parts.add('我在终端里问：$q');
    if (widget.cwd.isNotEmpty) parts.add('当前工作目录：${widget.cwd}');
    if (_suggestion != null && _suggestion!.command.isNotEmpty) {
      parts.add('建议命令：`${_suggestion!.command}`');
    }
    if (_execResult != null) {
      parts.add('已执行退出码：${_execResult!.exitCode}');
      final out = _execResult!.output.trim();
      if (out.isNotEmpty) {
        final excerpt = out.length > 1200 ? '${out.substring(0, 1200)}\n...(已截断)' : out;
        parts.add('执行输出：\n```text\n$excerpt\n```');
      }
    }
    parts.add(parts.isNotEmpty ? '请基于以上信息继续协助我排查或处理。' : '请协助我排查当前终端遇到的问题。');
    _requestGen++;
    widget.onEscalate(parts.join('\n\n'));
  }

  Widget _compactIconBtn({
    required IconData icon,
    required VoidCallback onTap,
    Color? color,
    String? tooltip,
  }) {
    final btn = Material(
      color: Colors.white.withValues(alpha: 0.06),
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: SizedBox(
          width: 28,
          height: 28,
          child: Icon(icon, size: 17, color: color ?? _fgMuted),
        ),
      ),
    );
    return tooltip != null ? Tooltip(message: tooltip, child: btn) : btn;
  }

  Widget _pillChip({
    Key? key,
    required String label,
    required VoidCallback onTap,
    IconData? icon,
    IconData? trailingIcon,
    Color? background,
    Color? borderColor,
    Color? foreground,
  }) {
    return Material(
      key: key,
      color: background ?? Colors.white.withValues(alpha: 0.07),
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: borderColor ?? Colors.white.withValues(alpha: 0.11)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(icon, size: 12.5, color: foreground ?? _fgSecondary),
                const SizedBox(width: 5),
              ],
              Text(
                label,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w500,
                  color: foreground ?? _fgSecondary,
                ),
              ),
              if (trailingIcon != null) ...[
                const SizedBox(width: 3),
                Icon(trailingIcon, size: 12, color: foreground ?? _fgSecondary),
              ],
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = OpsColors.of(context);
    final inInputPhase =
        _phase == _QuickAiPhase.input || _phase == _QuickAiPhase.clarify || _phase == _QuickAiPhase.loading;
    final outerBorder = inInputPhase && _inputFocus.hasFocus
        ? c.brand.withValues(alpha: 0.42)
        : Colors.white.withValues(alpha: 0.12);

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): _closeBar,
      },
      child: Material(
        color: Colors.transparent,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          constraints: const BoxConstraints(maxHeight: 280),
          decoration: BoxDecoration(
            color: _cardBg,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: outerBorder),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.56),
                blurRadius: 24,
                offset: const Offset(0, 10),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(16),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
              child: switch (_phase) {
                _QuickAiPhase.input ||
                _QuickAiPhase.clarify ||
                _QuickAiPhase.loading =>
                  _buildInputPhase(c),
                _QuickAiPhase.review || _QuickAiPhase.executing => _buildReviewPhase(c),
                _QuickAiPhase.result => _buildResultPhase(c),
                _QuickAiPhase.error => _buildErrorPhase(c),
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildInputPhase(OpsColors c) {
    final loading = _phase == _QuickAiPhase.loading;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_phase == _QuickAiPhase.clarify && (_suggestion?.explanation ?? '').isNotEmpty) ...[
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            decoration: BoxDecoration(
              color: c.info.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: c.info.withValues(alpha: 0.35)),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.auto_awesome_rounded, size: 15, color: c.info),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    _suggestion!.explanation,
                    style: const TextStyle(fontSize: 12, color: _fgPrimary),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
        ],
        Row(
          children: [
            Container(
              width: 28,
              height: 28,
              decoration: BoxDecoration(
                color: c.brand.withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(8),
              ),
              alignment: Alignment.center,
              child: loading
                  ? SizedBox(
                      key: const Key('quick_ai_loading_spinner'),
                      width: 15,
                      height: 15,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        valueColor: AlwaysStoppedAnimation<Color>(c.brand),
                      ),
                    )
                  : Icon(Icons.auto_awesome_rounded, size: 16, color: c.brand),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: TextField(
                key: const Key('quick_ai_input_field'),
                controller: _inputCtrl,
                focusNode: _inputFocus,
                enabled: !loading,
                cursorColor: c.brand,
                textInputAction: TextInputAction.send,
                style: const TextStyle(fontSize: 13.5, color: _fgPrimary, height: 1.35),
                decoration: const InputDecoration(
                  filled: false,
                  isCollapsed: true,
                  contentPadding: EdgeInsets.symmetric(vertical: 8),
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  disabledBorder: InputBorder.none,
                  errorBorder: InputBorder.none,
                  focusedErrorBorder: InputBorder.none,
                  hintText: '用自然语言描述命令或问题...',
                  hintStyle: TextStyle(fontSize: 13, color: _fgMuted),
                ).copyWith(
                  hintText: _phase == _QuickAiPhase.clarify
                      ? '补充说明（如服务名、路径）...'
                      : '用自然语言描述命令或问题...',
                ),
                onSubmitted: (_) => _submitQuestion(),
              ),
            ),
            const SizedBox(width: 8),
            if (loading) ...[
              const Text('思考中...', style: TextStyle(fontSize: 11.5, color: _fgMuted)),
              const SizedBox(width: 8),
              Material(
                color: Colors.white.withValues(alpha: 0.07),
                borderRadius: BorderRadius.circular(9),
                child: InkWell(
                  borderRadius: BorderRadius.circular(9),
                  onTap: _cancelPending,
                  child: Container(
                    height: 32,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    alignment: Alignment.center,
                    child: const Text(
                      '取消',
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: _fgSecondary),
                    ),
                  ),
                ),
              ),
            ] else ...[
              Material(
                key: const Key('quick_ai_submit_btn'),
                color: c.brand,
                borderRadius: BorderRadius.circular(9),
                child: InkWell(
                  borderRadius: BorderRadius.circular(9),
                  onTap: _submitQuestion,
                  child: Container(
                    height: 32,
                    padding: const EdgeInsets.symmetric(horizontal: 13),
                    alignment: Alignment.center,
                    child: const Text(
                      '生成',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF1A1002),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              _compactIconBtn(
                icon: Icons.close_rounded,
                tooltip: '关闭',
                onTap: _closeBar,
              ),
            ],
          ],
        ),
        const SizedBox(height: 8),
        Divider(height: 1, thickness: 1, color: Colors.white.withValues(alpha: 0.07)),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: Wrap(
                spacing: 6,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (widget.cwd.isNotEmpty)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.05),
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(color: Colors.white.withValues(alpha: 0.09)),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.folder_outlined, size: 12, color: c.brand),
                          const SizedBox(width: 4),
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 145),
                            child: Text(
                              widget.cwd,
                              style: const TextStyle(
                                fontSize: 11,
                                fontFamily: 'monospace',
                                color: _fgSecondary,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
                  if (widget.autoTriggered)
                    _pillChip(
                      key: const Key('quick_ai_send_raw_btn'),
                      icon: Icons.terminal_rounded,
                      label: '原样发给终端',
                      onTap: () {
                        final txt = _inputCtrl.text;
                        _requestGen++;
                        widget.onSendRaw(txt);
                      },
                    ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            _pillChip(
              label: '深度排障',
              trailingIcon: Icons.north_east_rounded,
              background: c.brand.withValues(alpha: 0.14),
              borderColor: c.brand.withValues(alpha: 0.30),
              foreground: c.brand,
              onTap: _escalate,
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildReviewPhase(OpsColors c) {
    final sug = _suggestion!;
    final executing = _phase == _QuickAiPhase.executing;
    final blocked = sug.riskLevel == RiskLevel.blocked;
    final (badgeText, badgeBg, badgeFg) = switch (sug.riskLevel) {
      RiskLevel.readonly => ('只读', c.ok.withValues(alpha: 0.16), c.ok),
      RiskLevel.blocked => ('高危拦截', c.crit.withValues(alpha: 0.18), c.crit),
      RiskLevel.write => ('写操作', c.warn.withValues(alpha: 0.16), c.warn),
    };

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
              decoration: BoxDecoration(color: badgeBg, borderRadius: BorderRadius.circular(6)),
              child: Text(
                badgeText,
                style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: badgeFg),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                sug.explanation,
                style: const TextStyle(fontSize: 12, color: _fgSecondary),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: 6),
            _compactIconBtn(icon: Icons.close_rounded, onTap: _closeBar),
          ],
        ),
        const SizedBox(height: 8),
        Container(
          padding: const EdgeInsets.fromLTRB(10, 7, 7, 7),
          decoration: BoxDecoration(
            color: _insetBg,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: Colors.white.withValues(alpha: 0.09)),
          ),
          child: Row(
            children: [
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: SelectableText(
                    sug.command,
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 12.5,
                      color: Color(0xFFE6EDF3),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              _compactIconBtn(
                icon: _copied ? Icons.check_rounded : Icons.copy_rounded,
                color: _copied ? c.ok : _fgSecondary,
                tooltip: '复制命令',
                onTap: _copyCommand,
              ),
            ],
          ),
        ),
        if (blocked) ...[
          const SizedBox(height: 6),
          Text(
            '已拦截高危命令：${sug.riskReason.isNotEmpty ? sug.riskReason : '命中安全策略'}',
            style: TextStyle(fontSize: 11.5, color: c.crit),
          ),
        ] else if (sug.riskLevel == RiskLevel.write && sug.riskReason.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text('风险提示：${sug.riskReason}', style: TextStyle(fontSize: 11, color: c.warn)),
        ],
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (!blocked)
              FilledButton.icon(
                key: const Key('quick_ai_fill_btn'),
                style: FilledButton.styleFrom(
                  backgroundColor: c.brand,
                  foregroundColor: const Color(0xFF1A1002),
                  minimumSize: const Size(0, 34),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
                ),
                onPressed: (!widget.connected || executing)
                    ? null
                    : () => widget.onFillCommand(sug.command),
                icon: const Icon(Icons.keyboard_return_rounded, size: 15),
                label: const Text('填入提示符', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
              ),
            if (!blocked)
              OutlinedButton.icon(
                key: const Key('quick_ai_exec_btn'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: _fgPrimary,
                  backgroundColor: Colors.white.withValues(alpha: 0.05),
                  side: BorderSide(color: Colors.white.withValues(alpha: 0.16)),
                  minimumSize: const Size(0, 34),
                  padding: const EdgeInsets.symmetric(horizontal: 11),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
                ),
                onPressed: executing ? null : _executeCommand,
                icon: executing
                    ? SizedBox(
                        key: const Key('quick_ai_exec_spinner'),
                        width: 13,
                        height: 13,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          valueColor: AlwaysStoppedAnimation<Color>(c.brand),
                        ),
                      )
                    : Icon(Icons.play_arrow_rounded, size: 16, color: c.ok),
                label: Text(
                  executing ? '执行并解读中...' : '执行并解读',
                  style: const TextStyle(fontSize: 12),
                ),
              ),
            _pillChip(
              label: '修改',
              onTap: executing
                  ? () {}
                  : () {
                      setState(() => _phase = _QuickAiPhase.input);
                      _focusInput();
                    },
            ),
            _pillChip(
              label: '深度排障',
              trailingIcon: Icons.north_east_rounded,
              background: c.brand.withValues(alpha: 0.14),
              borderColor: c.brand.withValues(alpha: 0.30),
              foreground: c.brand,
              onTap: _escalate,
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildResultPhase(OpsColors c) {
    final res = _execResult!;
    final okExit = res.exitCode == 0;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.auto_awesome_rounded, size: 16, color: c.brand),
            const SizedBox(width: 7),
            Expanded(
              child: res.explanation.isNotEmpty
                  ? Text(
                      res.explanation,
                      style: const TextStyle(fontSize: 12.5, height: 1.45, color: _fgPrimary),
                    )
                  : Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          '解读失败：${res.explainError}',
                          style: TextStyle(fontSize: 12, color: c.warn),
                        ),
                        OutlinedButton.icon(
                          key: const Key('quick_ai_retry_explain_btn'),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: c.warn,
                            side: BorderSide(color: c.warn),
                            minimumSize: const Size(0, 28),
                            padding: const EdgeInsets.symmetric(horizontal: 9),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                          ),
                          onPressed: _retryingExplain ? null : _retryExplain,
                          icon: _retryingExplain
                              ? SizedBox(
                                  width: 12,
                                  height: 12,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    valueColor: AlwaysStoppedAnimation<Color>(c.warn),
                                  ),
                                )
                              : const Icon(Icons.refresh_rounded, size: 13),
                          label: Text(
                            _retryingExplain ? '重试中...' : '仅重试解读',
                            style: const TextStyle(fontSize: 11.5),
                          ),
                        ),
                      ],
                    ),
            ),
            const SizedBox(width: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: okExit ? c.ok.withValues(alpha: 0.16) : c.crit.withValues(alpha: 0.18),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                'exit ${res.exitCode} · ${res.durationMs}ms',
                style: TextStyle(
                  fontSize: 10.5,
                  fontFamily: 'monospace',
                  color: okExit ? c.ok : c.crit,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Container(
          decoration: BoxDecoration(
            color: _insetBg,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: Colors.white.withValues(alpha: 0.09)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: () => setState(() => _showOutput = !_showOutput),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
                  child: Row(
                    children: [
                      Icon(
                        _showOutput ? Icons.expand_less_rounded : Icons.expand_more_rounded,
                        size: 16,
                        color: _fgSecondary,
                      ),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Text(
                          '\$ ${res.command}',
                          style: const TextStyle(fontSize: 11.5, fontFamily: 'monospace', color: _fgSecondary),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (res.truncated)
                        Text('已截断', style: TextStyle(fontSize: 10.5, color: c.warn)),
                    ],
                  ),
                ),
              ),
              if (_showOutput)
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 110),
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(9, 0, 9, 8),
                    child: SelectableText(
                      res.output.isEmpty ? '(无输出)' : res.output,
                      style: const TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 11.5,
                        color: Color(0xFFE6EDF3),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (widget.connected)
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: _fgPrimary,
                  backgroundColor: Colors.white.withValues(alpha: 0.05),
                  side: BorderSide(color: Colors.white.withValues(alpha: 0.16)),
                  minimumSize: const Size(0, 32),
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
                ),
                onPressed: () => widget.onFillCommand(res.command),
                icon: const Icon(Icons.keyboard_return_rounded, size: 14),
                label: const Text('填入提示符', style: TextStyle(fontSize: 12)),
              ),
            _pillChip(
              label: '再问一句',
              onTap: () {
                _inputCtrl.clear();
                setState(() {
                  _suggestion = null;
                  _execResult = null;
                  _phase = _QuickAiPhase.input;
                });
                _focusInput();
              },
            ),
            _pillChip(
              label: '深度排障',
              trailingIcon: Icons.north_east_rounded,
              background: c.brand.withValues(alpha: 0.14),
              borderColor: c.brand.withValues(alpha: 0.30),
              foreground: c.brand,
              onTap: _escalate,
            ),
            _pillChip(
              label: '关闭',
              foreground: _fgMuted,
              onTap: _closeBar,
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildErrorPhase(OpsColors c) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.warning_amber_rounded, size: 17, color: c.crit),
            const SizedBox(width: 7),
            Expanded(
              child: Text(_errorMsg, style: TextStyle(fontSize: 12, color: c.crit)),
            ),
            const SizedBox(width: 6),
            _compactIconBtn(icon: Icons.close_rounded, onTap: _closeBar),
          ],
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: c.brand,
                foregroundColor: const Color(0xFF1A1002),
                minimumSize: const Size(0, 32),
                padding: const EdgeInsets.symmetric(horizontal: 13),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
              ),
              onPressed: _submitQuestion,
              child: const Text('重试', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
            ),
            _pillChip(
              label: '修改问题',
              onTap: () {
                setState(() => _phase = _QuickAiPhase.input);
                _focusInput();
              },
            ),
            if (widget.autoTriggered && _inputCtrl.text.trim().isNotEmpty)
              _pillChip(
                icon: Icons.terminal_rounded,
                label: '原样发给终端',
                onTap: () {
                  final txt = _inputCtrl.text;
                  _requestGen++;
                  widget.onSendRaw(txt);
                },
              ),
          ],
        ),
      ],
    );
  }
}
