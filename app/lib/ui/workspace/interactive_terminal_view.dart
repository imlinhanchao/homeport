import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:xterm/xterm.dart';
import '../../core/state/terminal_sessions_state.dart';
import '../../core/theme/app_theme.dart';

class InteractiveTerminalView extends StatelessWidget {
  final TerminalSessionEntry entry;
  final Future<String?> Function() onCopy;
  final Future<bool> Function() onPaste;
  final VoidCallback onSelectAll;
  final bool autofocus;

  const InteractiveTerminalView({
    super.key,
    required this.entry,
    required this.onCopy,
    required this.onPaste,
    required this.onSelectAll,
    this.autofocus = true,
  });

  static Map<ShortcutActivator, Intent> buildShortcuts() {
    if (defaultTargetPlatform == TargetPlatform.macOS ||
        defaultTargetPlatform == TargetPlatform.iOS) {
      return {
        const SingleActivator(LogicalKeyboardKey.keyC, meta: true):
            CopySelectionTextIntent.copy,
        const SingleActivator(LogicalKeyboardKey.keyV, meta: true):
            const PasteTextIntent(SelectionChangedCause.keyboard),
        const SingleActivator(LogicalKeyboardKey.keyA, meta: true):
            const SelectAllTextIntent(SelectionChangedCause.keyboard),
      };
    }
    return {
      const SingleActivator(LogicalKeyboardKey.keyC, control: true, shift: true):
          CopySelectionTextIntent.copy,
      const SingleActivator(LogicalKeyboardKey.insert, control: true):
          CopySelectionTextIntent.copy,
      const SingleActivator(LogicalKeyboardKey.keyV, control: true, shift: true):
          const PasteTextIntent(SelectionChangedCause.keyboard),
      const SingleActivator(LogicalKeyboardKey.insert, shift: true):
          const PasteTextIntent(SelectionChangedCause.keyboard),
      const SingleActivator(LogicalKeyboardKey.keyV, control: true):
          const PasteTextIntent(SelectionChangedCause.keyboard),
      const SingleActivator(LogicalKeyboardKey.keyA, control: true, shift: true):
          const SelectAllTextIntent(SelectionChangedCause.keyboard),
    };
  }

  Future<void> _handleCopy(BuildContext context) async {
    final copied = await onCopy();
    if (copied != null && copied.isNotEmpty && context.mounted) {
      HapticFeedback.selectionClick();
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text('已复制到剪贴板'),
            duration: Duration(seconds: 1),
          ),
        );
    }
  }

  Future<void> _showContextMenu(BuildContext context, Offset globalPos) async {
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox?;
    if (overlay == null) return;
    final hasSelection = entry.controller.selection != null;
    final position = RelativeRect.fromRect(
      Rect.fromLTWH(globalPos.dx, globalPos.dy, 1, 1),
      Offset.zero & overlay.size,
    );

    final action = await showMenu<String>(
      context: context,
      position: position,
      items: [
        PopupMenuItem<String>(
          value: 'copy',
          enabled: hasSelection,
          child: const Row(
            children: [
              Icon(Icons.copy_rounded, size: 18),
              SizedBox(width: 10),
              Text('复制'),
            ],
          ),
        ),
        const PopupMenuItem<String>(
          value: 'paste',
          child: Row(
            children: [
              Icon(Icons.content_paste_rounded, size: 18),
              SizedBox(width: 10),
              Text('粘贴'),
            ],
          ),
        ),
        const PopupMenuItem<String>(
          value: 'select_all',
          child: Row(
            children: [
              Icon(Icons.select_all_rounded, size: 18),
              SizedBox(width: 10),
              Text('全选'),
            ],
          ),
        ),
        if (hasSelection)
          const PopupMenuItem<String>(
            value: 'clear',
            child: Row(
              children: [
                Icon(Icons.clear_rounded, size: 18),
                SizedBox(width: 10),
                Text('取消选择'),
              ],
            ),
          ),
      ],
    );

    if (!context.mounted || action == null) return;
    switch (action) {
      case 'copy':
        await _handleCopy(context);
      case 'paste':
        await onPaste();
      case 'select_all':
        onSelectAll();
      case 'clear':
        entry.controller.clearSelection();
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = OpsColors.of(context);
    return Stack(
      children: [
        TerminalView(
          key: ValueKey(entry.key),
          entry.terminal,
          controller: entry.controller,
          autofocus: autofocus,
          backgroundOpacity: 1.0,
          shortcuts: buildShortcuts(),
          onSecondaryTapUp: (details, _) =>
              _showContextMenu(context, details.globalPosition),
        ),
        ListenableBuilder(
          listenable: entry.controller,
          builder: (context, _) {
            if (entry.controller.selection == null) {
              return const SizedBox.shrink();
            }
            return Positioned(
              top: 8,
              right: 10,
              child: Material(
                color: c.bgElevated.withValues(alpha: 0.94),
                elevation: 4,
                borderRadius: BorderRadius.circular(999),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      TextButton.icon(
                        key: const Key('terminal_floating_copy_btn'),
                        style: TextButton.styleFrom(
                          foregroundColor: c.ok,
                          minimumSize: const Size(0, 32),
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        onPressed: () => _handleCopy(context),
                        icon: const Icon(Icons.copy_rounded, size: 15),
                        label: const Text('复制', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
                      ),
                      TextButton(
                        key: const Key('terminal_floating_select_all_btn'),
                        style: TextButton.styleFrom(
                          foregroundColor: Colors.white,
                          minimumSize: const Size(0, 32),
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        onPressed: onSelectAll,
                        child: const Text('全选', style: TextStyle(fontSize: 12.5)),
                      ),
                      IconButton(
                        key: const Key('terminal_floating_clear_selection_btn'),
                        tooltip: '取消选择',
                        constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
                        padding: EdgeInsets.zero,
                        onPressed: entry.controller.clearSelection,
                        icon: const Icon(Icons.close_rounded, size: 16, color: Colors.white70),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ],
    );
  }
}
