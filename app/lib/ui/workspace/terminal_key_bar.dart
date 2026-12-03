import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/theme/app_theme.dart';

class TerminalKeyBar extends StatelessWidget {
  final bool ctrlActive;
  final bool altActive;
  final bool hasSelection;
  final bool quickAiActive;
  final VoidCallback onToggleCtrl;
  final VoidCallback onToggleAlt;
  final void Function(String raw) onSendRaw;
  final VoidCallback? onToggleQuickAi;
  final VoidCallback? onShowSnippets;
  final VoidCallback? onCopy;
  final VoidCallback? onPaste;

  const TerminalKeyBar({
    super.key,
    required this.ctrlActive,
    required this.altActive,
    this.hasSelection = false,
    this.quickAiActive = false,
    required this.onToggleCtrl,
    required this.onToggleAlt,
    required this.onSendRaw,
    this.onToggleQuickAi,
    this.onShowSnippets,
    this.onCopy,
    this.onPaste,
  });

  @override
  Widget build(BuildContext context) {
    final c = OpsColors.of(context);
    return Container(
      height: 46,
      decoration: BoxDecoration(
        color: c.terminalBg,
        border: Border(top: BorderSide(color: Colors.white.withValues(alpha: 0.08))),
      ),
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        children: [
          if (onToggleQuickAi != null)
            _keyBtn(
              context,
              'AI',
              onToggleQuickAi!,
              key: const Key('terminal_keybar_ai_btn'),
              icon: Icons.auto_awesome_rounded,
              highlight: c.brand,
              active: quickAiActive,
            ),
          if (hasSelection && onCopy != null)
            _keyBtn(
              context,
              '复制',
              onCopy!,
              key: const Key('terminal_keybar_copy_btn'),
              icon: Icons.copy_rounded,
              highlight: c.ok,
            ),
          if (onShowSnippets != null)
            _keyBtn(
              context,
              '命令',
              onShowSnippets!,
              icon: Icons.code_rounded,
              highlight: c.brand,
            ),
          if (onPaste != null)
            _keyBtn(
              context,
              '粘贴',
              onPaste!,
              key: const Key('terminal_keybar_paste_btn'),
              icon: Icons.content_paste_rounded,
            ),
          _modBtn(context, 'CTRL', ctrlActive, onToggleCtrl),
          _modBtn(context, 'ALT', altActive, onToggleAlt),
          _keyBtn(context, 'ESC', () => onSendRaw('\x1b')),
          _keyBtn(context, 'TAB', () => onSendRaw('\t')),
          _keyBtn(context, '↑', () => onSendRaw('\x1b[A')),
          _keyBtn(context, '↓', () => onSendRaw('\x1b[B')),
          _keyBtn(context, '←', () => onSendRaw('\x1b[D')),
          _keyBtn(context, '→', () => onSendRaw('\x1b[C')),
          _keyBtn(context, 'Ctrl+C', () => onSendRaw('\x03')),
          _keyBtn(context, 'Ctrl+D', () => onSendRaw('\x04')),
          _keyBtn(context, '|', () => onSendRaw('|')),
          _keyBtn(context, '/', () => onSendRaw('/')),
          _keyBtn(context, '-', () => onSendRaw('-')),
          _keyBtn(context, '~', () => onSendRaw('~')),
        ],
      ),
    );
  }

  Widget _modBtn(BuildContext context, String label, bool active, VoidCallback onTap) {
    final c = OpsColors.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 3),
      child: Material(
        color: active ? c.brandSoft : Colors.white.withValues(alpha: 0.09),
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: () {
            HapticFeedback.selectionClick();
            onTap();
          },
          child: Container(
            height: 34,
            padding: const EdgeInsets.symmetric(horizontal: 11),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: active ? c.brand : Colors.transparent),
            ),
            alignment: Alignment.center,
            child: Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: active ? c.brand : Colors.white,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _keyBtn(
    BuildContext context,
    String label,
    VoidCallback onTap, {
    Key? key,
    IconData? icon,
    Color? highlight,
    bool active = false,
  }) {
    final c = OpsColors.of(context);
    return Padding(
      key: key,
      padding: const EdgeInsets.symmetric(horizontal: 3),
      child: Material(
        color: active ? c.brandSoft : Colors.white.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: () {
            HapticFeedback.selectionClick();
            onTap();
          },
          child: Container(
            height: 34,
            padding: const EdgeInsets.symmetric(horizontal: 11),
            decoration: active
                ? BoxDecoration(
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: c.brand),
                  )
                : null,
            alignment: Alignment.center,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (icon != null) ...[
                  Icon(icon, size: 14, color: highlight ?? Colors.white),
                  const SizedBox(width: 4),
                ],
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    color: highlight ?? Colors.white.withValues(alpha: 0.92),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
