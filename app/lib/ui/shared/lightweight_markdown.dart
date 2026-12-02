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
      case _MdKind.hr:
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Divider(height: 12, thickness: 1, color: c.borderSubtle),
        );
      case _MdKind.table:
        return _TableBlockView(
          headers: block.headers,
          rows: block.rows,
          alignments: block.alignments,
        );
      case _MdKind.heading:
        final size = switch (block.level) {
          1 => 18.0,
          2 => 16.5,
          3 => 15.0,
          4 => 14.5,
          5 => 14.0,
          _ => 13.5,
        };
        final color = block.level >= 6 ? c.textSecondary : c.textPrimary;
        return Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text.rich(
            _parseInline(
              block.text,
              TextStyle(fontSize: size, fontWeight: FontWeight.w700, height: 1.4, color: color),
              c,
            ),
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
        final leftPad = 4.0 + block.indent * 14.0;
        return Padding(
          padding: EdgeInsets.only(left: leftPad),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (block.checked != null)
                Padding(
                  padding: const EdgeInsets.only(top: 3, right: 6),
                  child: Icon(
                    block.checked! ? Icons.check_box_outlined : Icons.check_box_outline_blank_rounded,
                    size: 16,
                    color: block.checked! ? c.ok : c.textMuted,
                  ),
                )
              else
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

  static final RegExp _hrRe = RegExp(r'^\s*([-*_])(\s*\1){2,}\s*$');
  static final RegExp _headingRe = RegExp(r'^(#{1,6})\s+(.+?)(?:\s+#+)?$');
  static final RegExp _tableSepMultiRe = RegExp(r'^\s*\|?\s*:?-{1,}:?\s*(\|\s*:?-{1,}:?\s*)+\|?\s*$');
  static final RegExp _tableSepSingleRe = RegExp(r'^\s*\|\s*:?-{1,}:?\s*\|?\s*$');
  static final RegExp _bulletRe = RegExp(r'^(\s*)([-*+])\s+(.+)$');
  static final RegExp _orderedRe = RegExp(r'^(\s*)(\d+[.)])\s+(.+)$');
  static final RegExp _taskRe = RegExp(r'^\[([ xX])\]\s+(.*)$');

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

      if (trimmed.startsWith('```') || trimmed.startsWith('~~~')) {
        flushPara();
        final fence = trimmed.startsWith('~~~') ? '~~~' : '```';
        final lang = trimmed.substring(3).trim();
        final codeLines = <String>[];
        i++;
        while (i < lines.length && !lines[i].trim().startsWith(fence)) {
          codeLines.add(lines[i]);
          i++;
        }
        if (i < lines.length && lines[i].trim().startsWith(fence)) {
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

      if (_hrRe.hasMatch(trimmed)) {
        flushPara();
        out.add(_MdBlock(_MdKind.hr, ''));
        i++;
        continue;
      }

      final headingMatch = _headingRe.firstMatch(trimmed);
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

      if (line.contains('|') && i + 1 < lines.length && _isTableSeparator(lines[i + 1])) {
        flushPara();
        final headers = _splitTableRow(line);
        final sepCells = _splitTableRow(lines[i + 1]);
        final colCount = headers.isNotEmpty ? headers.length : sepCells.length;
        final alignments = List<TextAlign>.generate(colCount, (idx) {
          final cell = idx < sepCells.length ? sepCells[idx].trim() : '';
          final left = cell.startsWith(':');
          final right = cell.endsWith(':');
          if (left && right) return TextAlign.center;
          if (right) return TextAlign.right;
          return TextAlign.left;
        });

        final rows = <List<String>>[];
        i += 2;
        while (i < lines.length) {
          final rowTrimmed = lines[i].trim();
          if (rowTrimmed.isEmpty ||
              !lines[i].contains('|') ||
              rowTrimmed.startsWith('```') ||
              rowTrimmed.startsWith('~~~') ||
              _hrRe.hasMatch(rowTrimmed) ||
              _headingRe.hasMatch(rowTrimmed)) {
            break;
          }
          final cells = _splitTableRow(lines[i]);
          final normalized = List<String>.generate(
            colCount,
            (idx) => idx < cells.length ? cells[idx] : '',
          );
          rows.add(normalized);
          i++;
        }

        out.add(_MdBlock(
          _MdKind.table,
          '',
          headers: List<String>.generate(colCount, (idx) => idx < headers.length ? headers[idx] : ''),
          rows: rows,
          alignments: alignments,
        ));
        continue;
      }

      if (trimmed.startsWith('>')) {
        flushPara();
        final quoteLines = <String>[];
        while (i < lines.length && lines[i].trim().startsWith('>')) {
          var q = lines[i].trim().substring(1);
          if (q.startsWith(' ')) {
            q = q.substring(1);
          }
          quoteLines.add(q);
          i++;
        }
        out.add(_MdBlock(_MdKind.quote, quoteLines.join('\n')));
        continue;
      }

      final bulletMatch = _bulletRe.firstMatch(line);
      if (bulletMatch != null) {
        flushPara();
        final indent = _computeIndent(bulletMatch.group(1)!);
        var body = bulletMatch.group(3)!;
        bool? checked;
        final taskMatch = _taskRe.firstMatch(body);
        if (taskMatch != null) {
          checked = taskMatch.group(1)!.toLowerCase() == 'x';
          body = taskMatch.group(2)!;
        }
        out.add(_MdBlock(_MdKind.listItem, body, indent: indent, checked: checked));
        i++;
        continue;
      }

      final numMatch = _orderedRe.firstMatch(line);
      if (numMatch != null) {
        flushPara();
        final indent = _computeIndent(numMatch.group(1)!);
        var body = numMatch.group(3)!;
        bool? checked;
        final taskMatch = _taskRe.firstMatch(body);
        if (taskMatch != null) {
          checked = taskMatch.group(1)!.toLowerCase() == 'x';
          body = taskMatch.group(2)!;
        }
        out.add(_MdBlock(_MdKind.listItem, body, meta: numMatch.group(2)!, indent: indent, checked: checked));
        i++;
        continue;
      }

      paraBuf.add(line);
      i++;
    }
    flushPara();
    return out;
  }

  static bool _isTableSeparator(String line) {
    final t = line.trim();
    return _tableSepMultiRe.hasMatch(t) || _tableSepSingleRe.hasMatch(t);
  }

  static int _computeIndent(String leading) {
    final spaces = leading.replaceAll('\t', '  ').length;
    return (spaces ~/ 2).clamp(0, 4);
  }

  static List<String> _splitTableRow(String line) {
    var raw = line.trim();
    if (raw.startsWith('|')) {
      raw = raw.substring(1);
    }
    if (raw.endsWith('|') && !(raw.length >= 2 && raw[raw.length - 2] == '\\')) {
      raw = raw.substring(0, raw.length - 1);
    }
    final cells = <String>[];
    final buf = StringBuffer();
    for (var i = 0; i < raw.length; i++) {
      final ch = raw[i];
      if (ch == '\\' && i + 1 < raw.length && raw[i + 1] == '|') {
        buf.write('|');
        i++;
      } else if (ch == '|') {
        cells.add(buf.toString().trim());
        buf.clear();
      } else {
        buf.write(ch);
      }
    }
    cells.add(buf.toString().trim());
    return cells;
  }
}

TextSpan _parseInline(String text, TextStyle baseStyle, OpsColors c) {
  return TextSpan(children: _parseInlineSpans(text, baseStyle, c));
}

final RegExp _inlineTokenRe = RegExp(
  r'`([^`]+)`'
  r'|\[([^\]]+)\]\(([^)\s]+)\)'
  r'|\*\*\*(.+?)\*\*\*'
  r'|(?<![A-Za-z0-9_])___(.+?)___(?![A-Za-z0-9_])'
  r'|\*\*(.+?)\*\*'
  r'|(?<![A-Za-z0-9_])__(.+?)__(?![A-Za-z0-9_])'
  r'|~~(.+?)~~'
  r'|\*([^\s*](?:[^*]*?[^\s*])?)\*'
  r'|(?<![A-Za-z0-9_])_([^\s_](?:[^_]*?[^\s_])?)_(?![A-Za-z0-9_])',
);

List<InlineSpan> _parseInlineSpans(String text, TextStyle baseStyle, OpsColors c) {
  if (text.isEmpty) return const [];
  final spans = <InlineSpan>[];
  var idx = 0;

  for (final m in _inlineTokenRe.allMatches(text)) {
    if (m.start > idx) {
      spans.add(TextSpan(text: text.substring(idx, m.start), style: baseStyle));
    }

    if (m.group(1) != null) {
      spans.add(TextSpan(
        text: ' ${m.group(1)!} ',
        style: baseStyle.copyWith(
          fontFamily: 'monospace',
          fontSize: (baseStyle.fontSize ?? 14) - 1,
          backgroundColor: c.bgElevated,
          color: c.brand,
        ),
      ));
    } else if (m.group(2) != null) {
      final linkStyle = baseStyle.copyWith(
        color: c.brand,
        decoration: TextDecoration.underline,
        decorationColor: c.brand,
      );
      spans.addAll(_parseInlineSpans(m.group(2)!, linkStyle, c));
    } else if (m.group(4) != null || m.group(5) != null) {
      final inner = m.group(4) ?? m.group(5)!;
      spans.addAll(_parseInlineSpans(
        inner,
        baseStyle.copyWith(fontWeight: FontWeight.w700, fontStyle: FontStyle.italic),
        c,
      ));
    } else if (m.group(6) != null || m.group(7) != null) {
      final inner = m.group(6) ?? m.group(7)!;
      spans.addAll(_parseInlineSpans(
        inner,
        baseStyle.copyWith(fontWeight: FontWeight.w700),
        c,
      ));
    } else if (m.group(8) != null) {
      spans.addAll(_parseInlineSpans(
        m.group(8)!,
        baseStyle.copyWith(decoration: TextDecoration.lineThrough),
        c,
      ));
    } else if (m.group(9) != null || m.group(10) != null) {
      final inner = m.group(9) ?? m.group(10)!;
      spans.addAll(_parseInlineSpans(
        inner,
        baseStyle.copyWith(fontStyle: FontStyle.italic),
        c,
      ));
    } else {
      spans.add(TextSpan(text: m.group(0), style: baseStyle));
    }

    idx = m.end;
  }

  if (idx < text.length) {
    spans.add(TextSpan(text: text.substring(idx), style: baseStyle));
  }
  return spans;
}

enum _MdKind { paragraph, heading, code, listItem, quote, table, hr }

class _MdBlock {
  final _MdKind kind;
  final String text;
  final String meta;
  final int level;
  final List<String> headers;
  final List<List<String>> rows;
  final List<TextAlign> alignments;
  final int indent;
  final bool? checked;

  _MdBlock(
    this.kind,
    this.text, {
    this.meta = '',
    this.level = 1,
    this.headers = const [],
    this.rows = const [],
    this.alignments = const [],
    this.indent = 0,
    this.checked,
  });
}

class _TableBlockView extends StatelessWidget {
  final List<String> headers;
  final List<List<String>> rows;
  final List<TextAlign> alignments;

  const _TableBlockView({
    required this.headers,
    required this.rows,
    required this.alignments,
  });

  @override
  Widget build(BuildContext context) {
    final c = OpsColors.of(context);
    final headerStyle = TextStyle(
      fontSize: 13,
      fontWeight: FontWeight.w700,
      height: 1.4,
      color: c.textPrimary,
    );
    final cellStyle = TextStyle(
      fontSize: 13,
      height: 1.45,
      color: c.textPrimary,
    );

    return Container(
      decoration: BoxDecoration(
        color: c.bgSurface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: c.borderSubtle),
      ),
      clipBehavior: Clip.antiAlias,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Table(
          defaultColumnWidth: const IntrinsicColumnWidth(),
          defaultVerticalAlignment: TableCellVerticalAlignment.middle,
          border: TableBorder.symmetric(
            inside: BorderSide(color: c.borderSubtle.withValues(alpha: 0.6)),
          ),
          children: [
            TableRow(
              decoration: BoxDecoration(color: c.bgElevated),
              children: [
                for (var col = 0; col < headers.length; col++)
                  _buildCell(
                    headers[col],
                    headerStyle,
                    col < alignments.length ? alignments[col] : TextAlign.left,
                    c,
                  ),
              ],
            ),
            for (var r = 0; r < rows.length; r++)
              TableRow(
                decoration: r.isOdd ? BoxDecoration(color: c.bgElevated.withValues(alpha: 0.25)) : null,
                children: [
                  for (var col = 0; col < headers.length; col++)
                    _buildCell(
                      col < rows[r].length ? rows[r][col] : '',
                      cellStyle,
                      col < alignments.length ? alignments[col] : TextAlign.left,
                      c,
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildCell(String text, TextStyle style, TextAlign align, OpsColors c) {
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 260),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        child: SelectableText.rich(
          _parseInline(text, style, c),
          textAlign: align,
        ),
      ),
    );
  }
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
