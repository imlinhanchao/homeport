import 'package:flutter/material.dart';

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
    final bg = Theme.of(context).colorScheme.surface;
    return Container(
      height: 44,
      decoration: BoxDecoration(
        color: bg,
        border: Border(top: BorderSide(color: Theme.of(context).dividerColor)),
      ),
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        children: [
          _modBtn(context, 'CTRL', ctrlActive, onToggleCtrl),
          _modBtn(context, 'ALT', altActive, onToggleAlt),
          _keyBtn('ESC', () => onSendRaw('\x1b')),
          _keyBtn('TAB', () => onSendRaw('\t')),
          _keyBtn('↑', () => onSendRaw('\x1b[A')),
          _keyBtn('↓', () => onSendRaw('\x1b[B')),
          _keyBtn('←', () => onSendRaw('\x1b[D')),
          _keyBtn('→', () => onSendRaw('\x1b[C')),
          _keyBtn('Ctrl+C', () => onSendRaw('\x03')),
          _keyBtn('Ctrl+D', () => onSendRaw('\x04')),
          _keyBtn('|', () => onSendRaw('|')),
          _keyBtn('/', () => onSendRaw('/')),
          _keyBtn('-', () => onSendRaw('-')),
          _keyBtn('~', () => onSendRaw('~')),
        ],
      ),
    );
  }

  Widget _modBtn(BuildContext context, String label, bool active, VoidCallback onTap) {
    final primary = Theme.of(context).colorScheme.primary;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 3),
      child: OutlinedButton(
        style: OutlinedButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          minimumSize: const Size(0, 32),
          backgroundColor: active ? primary.withValues(alpha: 0.22) : null,
          side: BorderSide(color: active ? primary : Colors.grey.withValues(alpha: 0.4)),
        ),
        onPressed: onTap,
        child: Text(label, style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: active ? primary : null)),
      ),
    );
  }

  Widget _keyBtn(String label, VoidCallback onTap) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 3),
      child: TextButton(
        style: TextButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          minimumSize: const Size(0, 32),
          backgroundColor: Colors.white.withValues(alpha: 0.06),
        ),
        onPressed: onTap,
        child: Text(label, style: const TextStyle(fontSize: 12)),
      ),
    );
  }
}
