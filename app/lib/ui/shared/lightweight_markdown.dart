import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/theme/app_theme.dart';

class LightweightMarkdown extends StatelessWidget {
  final String data;
  final void Function(String code)? onInsertCode;
  final String insertLabel;

  const LightweightMarkdown({
    super.key,
    required this.data,
    this.onInsertCode,
    this.insertLabel = '填入终端',
  });

  @override
  Widget build(BuildContext context) {
    final blocks = _parseBlocks(data);
    if (blocks.isEmpty) {
      return const SizedBox.shrink();
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < blocks.length; i++) ...[
          _buildBlock(context, blocks[i]),
          if (i < blocks.length - 1) const SizedBox(height: 8),
        ],
      ],
    );
  }

  Widget _buildBlock(BuildContext context, _MdBlock block) {
    final c = OpsColors.of(context);
    switch (block.kind) {
      case _MdKind.code:
        return _CodeBlockView(
          language: block.meta,
          code: block.text,
          onInsertCode: onInsertCode,
          insertLabel: insertLabel,
        );
      case _MdKind.heading:
        final size = block.level == 1 ? 18.0 : (block.level == 2 ? 16.0 : 15.0);
        return Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text.rich(
            _parseInline(block.text, TextStyle(fontSize: size, fontWeight: FontWeight.w700, height: 1.4, color: c.textPrimary), c),
          ),
        );
      case _MdKind.quote:
        return Container(
          padding: const EdgeInsets.fromLTRB(12, 6, 8, 6),
          decoration: BoxDecoration(
            border: Border(left: BorderSide(color: c.brand, width: 3)),
            color: c.bgElevated.withValues(alpha: 0.5),
            borderRadius: const BorderRadius.horizontal(right: Radius.circular(8)),
          ),
          child: Text.rich(
            _parseInline(block.text, TextStyle(fontSize: 13.5, height: 1.45, color: c.textSecondary), c),
          ),
        );
      case _MdKind.listItem:
        return Padding(
          padding: const EdgeInsets.only(left: 4),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                block.meta.isNotEmpty ? '${block.meta} ' : '• ',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, height: 1.5, color: c.brand),
              ),
              Expanded(
                child: Text.rich(
                  _parseInline(block.text, TextStyle(fontSize: 14.5, height: 1.5, color: c.textPrimary), c),
                ),
              ),
            ],
          ),
        );
      case _MdKind.paragraph:
        return SelectableText.rich(
          _parseInline(block.text, TextStyle(fontSize: 14.5, height: 1.55, color: c.textPrimary), c),
        );
    }
  }

  List<_MdBlock> _parseBlocks(String src) {
    final lines = src.replaceAll('\r\n', '\n').split('\n');
    final out = <_MdBlock>[];
    final paraBuf = <String>[];

    void flushPara() {
      if (paraBuf.isNotEmpty) {
        out.add(_MdBlock(_MdKind.paragraph, paraBuf.join('\n').trim()));
        paraBuf.clear();
      }
    }

    var i = 0;
    while (i < lines.length) {
      final line = lines[i];
      final trimmed = line.trim();

      if (trimmed.startsWith('```')) {
        flushPara();
        final lang = trimmed.substring(3).trim();
        final codeLines = <String>[];
        i++;
        while (i < lines.length && !lines[i].trim().startsWith('```')) {
          codeLines.add(lines[i]);
          i++;
        }
        if (i < lines.length && lines[i].trim().startsWith('```')) {
          i++;
        }
        out.add(_MdBlock(_MdKind.code, codeLines.join('\n').trimRight(), meta: lang));
        continue;
      }

      if (trimmed.isEmpty) {
        flushPara();
        i++;
        continue;
      }

      final headingMatch = RegExp(r'^(#{1,3})\s+(.+)$').firstMatch(trimmed);
      if (headingMatch != null) {
        flushPara();
        out.add(_MdBlock(
          _MdKind.heading,
          headingMatch.group(2)!.trim(),
          level: headingMatch.group(1)!.length,
        ));
        i++;
        continue;
      }

      if (trimmed.startsWith('> ')) {
        flushPara();
        final quoteLines = <String>[];
        while (i < lines.length && lines[i].trim().startsWith('> ')) {
          quoteLines.add(lines[i].trim().substring(2));
          i++;
        }
        out.add(_MdBlock(_MdKind.quote, quoteLines.join('\n')));
        continue;
      }

      final bulletMatch = RegExp(r'^[-*+]\s+(.+)$').firstMatch(trimmed);
      if (bulletMatch != null) {
        flushPara();
        out.add(_MdBlock(_MdKind.listItem, bulletMatch.group(1)!));
        i++;
        continue;
      }

      final numMatch = RegExp(r'^(\d+\.)\s+(.+)$').firstMatch(trimmed);
      if (numMatch != null) {
        flushPara();
        out.add(_MdBlock(_MdKind.listItem, numMatch.group(2)!, meta: numMatch.group(1)!));
        i++;
        continue;
      }

      paraBuf.add(line);
      i++;
    }
    flushPara();
    return out;
  }

  TextSpan _parseInline(String text, TextStyle baseStyle, OpsColors c) {
    final spans = <InlineSpan>[];
    final tokenReg = RegExp(r'(`[^`]+`|\*\*[^*]+\*\*|\*[^*]+\*)');
    var idx = 0;
    for (final m in tokenReg.allMatches(text)) {
      if (m.start > idx) {
        spans.add(TextSpan(text: text.substring(idx, m.start), style: baseStyle));
      }
      final tok = m.group(0)!;
      if (tok.startsWith('`') && tok.endsWith('`') && tok.length >= 2) {
        spans.add(TextSpan(
          text: ' ${tok.substring(1, tok.length - 1)} ',
          style: baseStyle.copyWith(
            fontFamily: 'monospace',
            fontSize: (baseStyle.fontSize ?? 14) - 1,
            backgroundColor: c.bgElevated,
            color: c.brand,
          ),
        ));
      } else if (tok.startsWith('**') && tok.endsWith('**') && tok.length >= 4) {
        spans.add(TextSpan(
          text: tok.substring(2, tok.length - 2),
          style: baseStyle.copyWith(fontWeight: FontWeight.w700),
        ));
      } else if (tok.startsWith('*') && tok.endsWith('*') && tok.length >= 2) {
        spans.add(TextSpan(
          text: tok.substring(1, tok.length - 1),
          style: baseStyle.copyWith(fontStyle: FontStyle.italic),
        ));
      } else {
        spans.add(TextSpan(text: tok, style: baseStyle));
      }
      idx = m.end;
    }
    if (idx < text.length) {
      spans.add(TextSpan(text: text.substring(idx), style: baseStyle));
    }
    return TextSpan(children: spans);
  }
}

enum _MdKind { paragraph, heading, code, listItem, quote }

class _MdBlock {
  final _MdKind kind;
  final String text;
  final String meta;
  final int level;

  _MdBlock(this.kind, this.text, {this.meta = '', this.level = 1});
}

class _CodeBlockView extends StatefulWidget {
  final String language;
  final String code;
  final void Function(String code)? onInsertCode;
  final String insertLabel;

  const _CodeBlockView({
    required this.language,
    required this.code,
    this.onInsertCode,
    required this.insertLabel,
  });

  @override
  State<_CodeBlockView> createState() => _CodeBlockViewState();
}

class _CodeBlockViewState extends State<_CodeBlockView> {
  bool _copied = false;

  @override
  Widget build(BuildContext context) {
    final c = OpsColors.of(context);
    final isShell = widget.language.isEmpty ||
        const {'bash', 'sh', 'shell', 'zsh', 'powershell', 'pwsh', 'ps1', 'cmd', 'bat'}
            .contains(widget.language.toLowerCase());

    return Container(
      decoration: BoxDecoration(
        color: c.terminalBg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: c.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.04),
              borderRadius: const BorderRadius.vertical(top: Radius.circular(11)),
            ),
            child: Row(
              children: [
                Text(
                  widget.language.isEmpty ? 'code' : widget.language,
                  style: TextStyle(fontSize: 11.5, fontFamily: 'monospace', color: c.textMuted),
                ),
                const Spacer(),
                InkWell(
                  borderRadius: BorderRadius.circular(6),
                  onTap: () {
                    Clipboard.setData(ClipboardData(text: widget.code));
                    HapticFeedback.selectionClick();
                    setState(() => _copied = true);
                    Future.delayed(const Duration(seconds: 2), () {
                      if (mounted) setState(() => _copied = false);
                    });
                  },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          _copied ? Icons.check_rounded : Icons.copy_rounded,
                          size: 13.5,
                          color: _copied ? c.ok : Colors.white70,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          _copied ? '已复制' : '复制',
                          style: TextStyle(fontSize: 11.5, color: _copied ? c.ok : Colors.white70),
                        ),
                      ],
                    ),
                  ),
                ),
                if (widget.onInsertCode != null && isShell) ...[
                  const SizedBox(width: 8),
                  InkWell(
                    borderRadius: BorderRadius.circular(6),
                    onTap: () {
                      HapticFeedback.lightImpact();
                      widget.onInsertCode!(widget.code);
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                      decoration: BoxDecoration(
                        color: c.brandSoft,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.terminal_rounded, size: 13.5, color: c.brand),
                          const SizedBox(width: 4),
                          Text(
                            widget.insertLabel,
                            style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: c.brand),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.all(12),
            child: SelectableText(
              widget.code,
              style: const TextStyle(
                fontFamily: 'monospace',
                fontSize: 12.5,
                height: 1.45,
                color: Color(0xFFE6EDF3),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
