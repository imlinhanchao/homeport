import 'package:flutter/material.dart';
import '../../core/theme/app_theme.dart';

class TerminalKeyBar extends StatelessWidget {
  final bool ctrlActive;
  final bool altActive;
  final VoidCallback onToggleCtrl;
  final VoidCallback onToggleAlt;
  final void Function(String raw) onSendRaw;

  const TerminalKeyBar({
    super.key,
    required this.ctrlActive,
    required this.altActive,
    required this.onToggleCtrl,
    required this.onToggleAlt,
    required this.onSendRaw,
  });

  @override
  Widget build(BuildContext context) {
    final c = OpsColors.of(context);
    return Container(
      height: 46,
      decoration: BoxDecoration(
        color: c.bgSurface,
        border: Border(top: BorderSide(color: c.borderSubtle)),
      ),
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        children: [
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
      child: OutlinedButton(
        style: OutlinedButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          minimumSize: const Size(0, 34),
          backgroundColor: active ? c.accentSoft : c.bgElevated,
          side: BorderSide(color: active ? c.accent : c.borderSubtle),
        ),
        onPressed: onTap,
        child: Text(
          label,
          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: active ? c.accent : c.textPrimary),
        ),
      ),
    );
  }

  Widget _keyBtn(BuildContext context, String label, VoidCallback onTap) {
    final c = OpsColors.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 3),
      child: TextButton(
        style: TextButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          minimumSize: const Size(0, 34),
          backgroundColor: c.bgSubtle,
          foregroundColor: c.textPrimary,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        ),
        onPressed: onTap,
        child: Text(label, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500)),
      ),
    );
  }
}
