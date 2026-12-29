import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

/// Lightweight, dependency-free Markdown renderer tailored for GitHub Release
/// notes (headings, nested bullet/numbered lists, blockquotes, horizontal
/// rules, fenced code blocks, bold/italic, inline code, and tappable links).
class ReleaseNotesMarkdown extends StatefulWidget {
  final String text;
  final TextStyle? baseStyle;
  final Color? textColor;
  final Color? mutedColor;
  final Color? accentColor;
  final Color? codeBackgroundColor;
  final Color? dividerColor;
  final void Function(String url)? onTapLink;

  const ReleaseNotesMarkdown({
    super.key,
    required this.text,
    this.baseStyle,
    this.textColor,
    this.mutedColor,
    this.accentColor,
    this.codeBackgroundColor,
    this.dividerColor,
    this.onTapLink,
  });

  @override
  State<ReleaseNotesMarkdown> createState() => _ReleaseNotesMarkdownState();
}

class _ReleaseNotesMarkdownState extends State<ReleaseNotesMarkdown> {
  final List<TapGestureRecognizer> _recognizers = [];
  late List<_MdBlock> _blocks;

  @override
  void initState() {
    super.initState();
    _blocks = _parseBlocks(widget.text);
  }

  @override
  void didUpdateWidget(covariant ReleaseNotesMarkdown oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text != widget.text) {
      _blocks = _parseBlocks(widget.text);
    }
  }

  void _clearRecognizers() {
    for (final recognizer in _recognizers) {
      recognizer.dispose();
    }
    _recognizers.clear();
  }

  TapGestureRecognizer _registerLink(String url) {
    final recognizer = TapGestureRecognizer()
      ..onTap = () => widget.onTapLink?.call(url);
    _recognizers.add(recognizer);
    return recognizer;
  }

  @override
  void dispose() {
    _clearRecognizers();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _clearRecognizers();
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final resolvedTextColor = widget.textColor ?? scheme.onSurface;
    final resolvedMutedColor = widget.mutedColor ?? scheme.onSurfaceVariant;
    final resolvedAccentColor = widget.accentColor ?? scheme.primary;
    final resolvedCodeBg =
        widget.codeBackgroundColor ??
        scheme.surfaceContainerHighest.withValues(alpha: 0.72);
    final resolvedDivider =
        widget.dividerColor ?? scheme.outlineVariant.withValues(alpha: 0.6);
    final base = (widget.baseStyle ?? theme.textTheme.bodySmall ?? const TextStyle(fontSize: 13))
        .copyWith(color: resolvedTextColor, height: 1.48);

    final blocks = _blocks;
    final children = <Widget>[];
    for (var i = 0; i < blocks.length; i++) {
      final block = blocks[i];
      if (i > 0) {
        children.add(
          SizedBox(
            height: switch (block.kind) {
              _BlockKind.heading => 12,
              _BlockKind.rule => 10,
              _BlockKind.bullet || _BlockKind.ordered =>
                blocks[i - 1].kind == block.kind ? 4 : 8,
              _ => 8,
            },
          ),
        );
      }
      children.add(
        _buildBlock(
          block,
          base: base,
          mutedColor: resolvedMutedColor,
          accentColor: resolvedAccentColor,
          codeBg: resolvedCodeBg,
          dividerColor: resolvedDivider,
        ),
      );
    }

    return SelectionArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: children,
      ),
    );
  }

  Widget _buildBlock(
    _MdBlock block, {
    required TextStyle base,
    required Color mutedColor,
    required Color accentColor,
    required Color codeBg,
    required Color dividerColor,
  }) {
    switch (block.kind) {
      case _BlockKind.heading:
        final baseSize = base.fontSize ?? 13.0;
        final scale = switch (block.level) {
          1 => 1.32,
          2 => 1.18,
          3 => 1.08,
          _ => 1.02,
        };
        final headingStyle = base.copyWith(
          fontSize: baseSize * scale,
          fontWeight: FontWeight.w700,
          height: 1.32,
        );
        return Text.rich(
          TextSpan(
            style: headingStyle,
            children: _parseInline(
              block.text,
              base: headingStyle,
              accentColor: accentColor,
              codeBg: codeBg,
            ),
          ),
        );

      case _BlockKind.rule:
        return Divider(height: 1, thickness: 1, color: dividerColor);

      case _BlockKind.codeBlock:
        final codeStyle = base.copyWith(
          fontFamily: 'monospace',
          fontSize: (base.fontSize ?? 13.0) * 0.92,
          height: 1.4,
        );
        return Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: codeBg,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Text(block.text, style: codeStyle),
        );

      case _BlockKind.quote:
        final quoteStyle = base.copyWith(color: mutedColor);
        return Container(
          width: double.infinity,
          padding: const EdgeInsets.only(left: 10, top: 2, bottom: 2),
          decoration: BoxDecoration(
            border: Border(
              left: BorderSide(
                color: accentColor.withValues(alpha: 0.65),
                width: 3,
              ),
            ),
          ),
          child: Text.rich(
            TextSpan(
              style: quoteStyle,
              children: _parseInline(
                block.text,
                base: quoteStyle,
                accentColor: accentColor,
                codeBg: codeBg,
              ),
            ),
          ),
        );

      case _BlockKind.bullet:
        final indent = (block.level.clamp(0, 3)) * 14.0;
        final marker = block.level > 0 ? '◦' : '•';
        return Padding(
          padding: EdgeInsets.only(left: indent),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 14,
                child: Text(
                  marker,
                  style: base.copyWith(
                    color: mutedColor,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              Expanded(
                child: Text.rich(
                  TextSpan(
                    style: base,
                    children: _parseInline(
                      block.text,
                      base: base,
                      accentColor: accentColor,
                      codeBg: codeBg,
                    ),
                  ),
                ),
              ),
            ],
          ),
        );

      case _BlockKind.ordered:
        final indent = (block.level.clamp(0, 3)) * 14.0;
        return Padding(
          padding: EdgeInsets.only(left: indent),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 20),
                child: Text(
                  '${block.ordinal}. ',
                  style: base.copyWith(
                    color: mutedColor,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              Expanded(
                child: Text.rich(
                  TextSpan(
                    style: base,
                    children: _parseInline(
                      block.text,
                      base: base,
                      accentColor: accentColor,
                      codeBg: codeBg,
                    ),
                  ),
                ),
              ),
            ],
          ),
        );

      case _BlockKind.paragraph:
        return Text.rich(
          TextSpan(
            style: base,
            children: _parseInline(
              block.text,
              base: base,
              accentColor: accentColor,
              codeBg: codeBg,
            ),
          ),
        );
    }
  }

  List<InlineSpan> _parseInline(
    String input, {
    required TextStyle base,
    required Color accentColor,
    required Color codeBg,
  }) {
    final spans = <InlineSpan>[];
    final buffer = StringBuffer();

    void flushPlain() {
      if (buffer.isEmpty) return;
      spans.add(TextSpan(text: buffer.toString()));
      buffer.clear();
    }

    var i = 0;
    while (i < input.length) {
      // Inline code: `code`
      if (input.codeUnitAt(i) == 0x60 /* ` */) {
        final end = input.indexOf('`', i + 1);
        if (end > i + 1) {
          flushPlain();
          final code = input.substring(i + 1, end);
          spans.add(
            TextSpan(
              text: '\u00A0$code\u00A0',
              style: base.copyWith(
                fontFamily: 'monospace',
                fontSize: (base.fontSize ?? 13.0) * 0.92,
                backgroundColor: codeBg,
              ),
            ),
          );
          i = end + 1;
          continue;
        }
      }

      // Markdown link: [label](https://...)
      if (input.codeUnitAt(i) == 0x5B /* [ */) {
        final closeBracket = input.indexOf(']', i + 1);
        if (closeBracket > i + 1 &&
            closeBracket + 1 < input.length &&
            input.codeUnitAt(closeBracket + 1) == 0x28 /* ( */) {
          final closeParen = input.indexOf(')', closeBracket + 2);
          if (closeParen > closeBracket + 2) {
            final label = input.substring(i + 1, closeBracket);
            final rawUrl = input.substring(closeBracket + 2, closeParen).trim();
            final uri = Uri.tryParse(rawUrl);
            final validHttp =
                uri != null &&
                (uri.scheme == 'https' || uri.scheme == 'http') &&
                uri.host.isNotEmpty;
            if (validHttp) {
              flushPlain();
              spans.add(
                TextSpan(
                  text: label,
                  style: base.copyWith(
                    color: accentColor,
                    decoration: TextDecoration.underline,
                    decorationColor: accentColor,
                  ),
                  recognizer: widget.onTapLink != null
                      ? _registerLink(rawUrl)
                      : null,
                ),
              );
              i = closeParen + 1;
              continue;
            }
          }
        }
      }

      // Bold: **text** or __text__
      if ((input.startsWith('**', i) || input.startsWith('__', i))) {
        final delim = input.substring(i, i + 2);
        final end = input.indexOf(delim, i + 2);
        if (end > i + 2) {
          flushPlain();
          final inner = input.substring(i + 2, end);
          final boldStyle = base.copyWith(fontWeight: FontWeight.w700);
          spans.add(
            TextSpan(
              style: boldStyle,
              children: _parseInline(
                inner,
                base: boldStyle,
                accentColor: accentColor,
                codeBg: codeBg,
              ),
            ),
          );
          i = end + 2;
          continue;
        }
      }

      // Italic: *text* (only single asterisk, avoiding ** and leading space)
      if (input.codeUnitAt(i) == 0x2A /* * */ &&
          !input.startsWith('**', i) &&
          i + 1 < input.length &&
          input.codeUnitAt(i + 1) != 0x20) {
        final end = input.indexOf('*', i + 1);
        if (end > i + 1 && input.codeUnitAt(end - 1) != 0x20) {
          flushPlain();
          final inner = input.substring(i + 1, end);
          final italicStyle = base.copyWith(fontStyle: FontStyle.italic);
          spans.add(
            TextSpan(
              style: italicStyle,
              children: _parseInline(
                inner,
                base: italicStyle,
                accentColor: accentColor,
                codeBg: codeBg,
              ),
            ),
          );
          i = end + 1;
          continue;
        }
      }

      // Bare https:// or http:// URL
      if (input.startsWith('https://', i) || input.startsWith('http://', i)) {
        final match = _bareUrlRegExp.matchAsPrefix(input, i);
        if (match != null) {
          var url = match.group(0)!;
          while (url.isNotEmpty &&
              const ['.', ',', ';', ')', ']', '!'].contains(url[url.length - 1])) {
            url = url.substring(0, url.length - 1);
          }
          if (url.length > 10) {
            flushPlain();
            spans.add(
              TextSpan(
                text: url,
                style: base.copyWith(
                  color: accentColor,
                  decoration: TextDecoration.underline,
                  decorationColor: accentColor,
                ),
                recognizer: widget.onTapLink != null
                    ? _registerLink(url)
                    : null,
              ),
            );
            i += url.length;
            continue;
          }
        }
      }

      buffer.writeCharCode(input.codeUnitAt(i));
      i++;
    }

    flushPlain();
    return spans;
  }
}

final RegExp _headingRegExp = RegExp(r'^(#{1,4})\s+(.+?)\s*#*$');
final RegExp _ruleRegExp = RegExp(r'^(\s*[-*_]\s*){3,}$');
final RegExp _bulletRegExp = RegExp(r'^(\s*)[-*+]\s+(.+)$');
final RegExp _orderedRegExp = RegExp(r'^(\s*)(\d+)\.\s+(.+)$');
final RegExp _bareUrlRegExp = RegExp(r'https?://[^\s<>]+');

enum _BlockKind { heading, rule, codeBlock, quote, bullet, ordered, paragraph }

class _MdBlock {
  final _BlockKind kind;
  final String text;
  final int level;
  final String ordinal;

  const _MdBlock({
    required this.kind,
    this.text = '',
    this.level = 0,
    this.ordinal = '',
  });
}

List<_MdBlock> _parseBlocks(String raw) {
  final lines = raw.replaceAll('\r\n', '\n').replaceAll('\r', '\n').split('\n');
  final blocks = <_MdBlock>[];
  final paragraphLines = <String>[];
  final quoteLines = <String>[];

  void flushParagraph() {
    if (paragraphLines.isEmpty) return;
    blocks.add(
      _MdBlock(
        kind: _BlockKind.paragraph,
        text: paragraphLines.join('\n'),
      ),
    );
    paragraphLines.clear();
  }

  void flushQuote() {
    if (quoteLines.isEmpty) return;
    blocks.add(
      _MdBlock(
        kind: _BlockKind.quote,
        text: quoteLines.join('\n'),
      ),
    );
    quoteLines.clear();
  }

  var i = 0;
  while (i < lines.length) {
    final line = lines[i];
    final trimmed = line.trim();

    // Fenced code block ```
    if (trimmed.startsWith('```')) {
      flushParagraph();
      flushQuote();
      final codeLines = <String>[];
      i++;
      while (i < lines.length && !lines[i].trim().startsWith('```')) {
        codeLines.add(lines[i]);
        i++;
      }
      if (i < lines.length) i++;
      blocks.add(
        _MdBlock(kind: _BlockKind.codeBlock, text: codeLines.join('\n')),
      );
      continue;
    }

    if (trimmed.isEmpty) {
      flushParagraph();
      flushQuote();
      i++;
      continue;
    }

    // Blockquote
    if (trimmed.startsWith('>')) {
      flushParagraph();
      final content = trimmed.substring(1).trimLeft();
      quoteLines.add(content);
      i++;
      continue;
    } else {
      flushQuote();
    }

    // Horizontal rule
    if (_ruleRegExp.hasMatch(trimmed)) {
      flushParagraph();
      blocks.add(const _MdBlock(kind: _BlockKind.rule));
      i++;
      continue;
    }

    // Heading
    final headingMatch = _headingRegExp.firstMatch(trimmed);
    if (headingMatch != null) {
      flushParagraph();
      blocks.add(
        _MdBlock(
          kind: _BlockKind.heading,
          level: headingMatch.group(1)!.length,
          text: headingMatch.group(2)!.trim(),
        ),
      );
      i++;
      continue;
    }

    // Bullet item
    final bulletMatch = _bulletRegExp.firstMatch(line);
    if (bulletMatch != null) {
      flushParagraph();
      final indentSpaces = bulletMatch.group(1)!.length;
      blocks.add(
        _MdBlock(
          kind: _BlockKind.bullet,
          level: indentSpaces ~/ 2,
          text: bulletMatch.group(2)!.trim(),
        ),
      );
      i++;
      continue;
    }

    // Ordered list item
    final orderedMatch = _orderedRegExp.firstMatch(line);
    if (orderedMatch != null) {
      flushParagraph();
      final indentSpaces = orderedMatch.group(1)!.length;
      blocks.add(
        _MdBlock(
          kind: _BlockKind.ordered,
          level: indentSpaces ~/ 2,
          ordinal: orderedMatch.group(2)!,
          text: orderedMatch.group(3)!.trim(),
        ),
      );
      i++;
      continue;
    }

    paragraphLines.add(trimmed);
    i++;
  }

  flushParagraph();
  flushQuote();
  return blocks;
}
