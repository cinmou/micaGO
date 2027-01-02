// ignore_for_file: valid_regexps

/// C24: lightweight emoji-only detection, adapted from BlueBubbles'
/// `shouldShowBigEmoji` (`helpers/types/helpers/message_helper.dart`). An
/// emoji-only message (no other visible text) with a small number of emoji is
/// rendered larger and cleaner; mixed text+emoji stays a normal text bubble.
/// Pure + unit-testable; intentionally not a full grapheme parser.
library;

import 'package:flutter/widgets.dart';

import '../../core/platform/android_emoji_font.dart';

// Extended_Pictographic covers the vast majority of emoji. Country flags are
// different: they are made from two regional indicator code points, so handle
// those pairs explicitly before stripping the remaining emoji "glue".
final RegExp _regionalIndicatorPair = RegExp(
  r'[\u{1F1E6}-\u{1F1FF}]{2}',
  unicode: true,
);
final RegExp _keycapEmoji = RegExp(r'^[0-9#*]\uFE0F?\u{20E3}$', unicode: true);

// Strip the emoji "glue" code points (skin-tone modifiers, regional indicators,
// ZWJ U+200D, variation selector U+FE0F, keycap U+20E3) so multi-codepoint emoji
// do not leave visible text behind during emoji-only detection.
final RegExp _emojiGlue = RegExp(
  r'[\u{1F1E6}-\u{1F1FF}\u{1F3FB}-\u{1F3FF}\u200D\uFE0F\u{20E3}]',
  unicode: true,
);
// The analyzer's static regex check doesn't understand Unicode property escapes,
// but Dart's runtime does (covered by emoji_text_test.dart).
final RegExp _pictographic = RegExp(
  r'\p{Extended_Pictographic}',
  unicode: true,
);
final RegExp _emojiPresentation = RegExp(
  r'\p{Emoji_Presentation}',
  unicode: true,
);
final RegExp _possibleEmoji = RegExp(
  r'[\u{1F1E6}-\u{1F1FF}\u200D\uFE0F\u{20E3}]|\p{Emoji_Presentation}',
  unicode: true,
);

// SoftBank's legacy Shibuya 109 character is rendered with our bundled image
// asset. Count it as emoji so an E50A-only message gets the normal large emoji
// presentation instead of a text bubble.
final RegExp _imageBackedEmoji = RegExp(r'^\uE50A$');

/// True when [text] is only emoji (plus whitespace) — no other visible text.
bool isEmojiOnly(String text) {
  final t = text.trim();
  if (t.isEmpty) return false;
  final clusters = t.characters.where((c) => c.trim().isNotEmpty).toList();
  return clusters.isNotEmpty && clusters.every(_isEmojiCluster);
}

/// Number of emoji in [text] (a rough cluster count).
int emojiCount(String text) =>
    text.characters.where((c) => c.trim().isNotEmpty).length;

bool _isEmojiCluster(String cluster) {
  if (_imageBackedEmoji.hasMatch(cluster)) return true;
  if (_regionalIndicatorPair.stringMatch(cluster) == cluster) return true;
  if (_keycapEmoji.hasMatch(cluster)) return true;
  if (_pictographic.firstMatch(cluster) == null) return false;
  final stripped = cluster
      .replaceAll(_pictographic, '')
      .replaceAll(_emojiGlue, '')
      .replaceAll(RegExp(r'\s+'), '');
  return stripped.isEmpty;
}

/// Fast pre-check before grapheme splitting; returns false for pure ASCII and
/// normal CJK/Latin text without emoji markers.
bool mayContainEmoji(String text) {
  for (var i = 0; i < text.length; i++) {
    if (text.codeUnitAt(i) >= 0x80) {
      return _possibleEmoji.hasMatch(text);
    }
  }
  return false;
}

/// True when a single grapheme [cluster] should be rendered with Android's
/// dynamically loaded updated emoji font.
///
/// NotoColorEmoji maps bare ASCII digits (`0-9`), `#`, `*`, and space
/// (`U+0020`) for keycap sequences, so the font must never be placed on global
/// or mixed-text fallback chains; isolating it to emoji-presentation clusters
/// preserves 3D emoji while keeping digits and spaces in the normal text font.
bool isEmojiFontCluster(String cluster) {
  if (cluster.contains('\uFE0E') || _imageBackedEmoji.hasMatch(cluster)) {
    return false;
  }
  if (_regionalIndicatorPair.stringMatch(cluster) == cluster) return true;
  if (_keycapEmoji.hasMatch(cluster)) return true;
  if (_emojiPresentation.hasMatch(cluster)) return true;
  return _pictographic.hasMatch(cluster) &&
      (cluster.contains('\uFE0F') || cluster.contains('\u200D'));
}

/// Appends [text] to [out], isolating emoji-presentation clusters onto
/// [emojiFont]. Returns true if at least one emoji span was emitted.
bool appendEmojiTextSpans(
  List<InlineSpan> out,
  String text, {
  required String emojiFont,
  TextStyle? baseStyle,
}) {
  if (text.isEmpty) return false;
  if (!mayContainEmoji(text)) {
    out.add(TextSpan(text: text, style: baseStyle));
    return false;
  }
  final emojiStyle = (baseStyle ?? const TextStyle()).copyWith(
    fontFamily: emojiFont,
  );
  final buffer = StringBuffer();
  var inEmoji = false;
  var foundEmoji = false;
  void flush() {
    if (buffer.isEmpty) return;
    out.add(
      TextSpan(
        text: buffer.toString(),
        style: inEmoji ? emojiStyle : baseStyle,
      ),
    );
    buffer.clear();
  }

  for (final cluster in text.characters) {
    final emoji = isEmojiFontCluster(cluster);
    if (emoji) foundEmoji = true;
    if (buffer.isNotEmpty && emoji != inEmoji) flush();
    inEmoji = emoji;
    buffer.write(cluster);
  }
  flush();
  return foundEmoji;
}

/// Splits [text] into plain and emoji-font spans, or returns `null` when
/// [text] contains no emoji clusters that need [emojiFont].
List<InlineSpan>? buildEmojiTextSpans(
  String text, {
  required String emojiFont,
  TextStyle? baseStyle,
}) {
  if (!mayContainEmoji(text)) return null;
  final spans = <InlineSpan>[];
  return appendEmojiTextSpans(
        spans,
        text,
        emojiFont: emojiFont,
        baseStyle: baseStyle,
      )
      ? spans
      : null;
}

/// Drop-in [Text] for user-facing chat strings that may contain emoji.
/// Renders plain [Text] unless Android's updated emoji font is loaded and
/// [data] actually contains emoji clusters.
class EmojiText extends StatelessWidget {
  final String data;
  final TextStyle? style;
  final StrutStyle? strutStyle;
  final TextAlign? textAlign;
  final int? maxLines;
  final TextOverflow? overflow;
  final bool? softWrap;

  const EmojiText(
    this.data, {
    super.key,
    this.style,
    this.strutStyle,
    this.textAlign,
    this.maxLines,
    this.overflow,
    this.softWrap,
  });

  Widget _plain() => Text(
    data,
    style: style,
    strutStyle: strutStyle,
    textAlign: textAlign,
    maxLines: maxLines,
    overflow: overflow,
    softWrap: softWrap,
  );

  @override
  Widget build(BuildContext context) {
    if (!mayContainEmoji(data)) return _plain();
    return ValueListenableBuilder<String?>(
      valueListenable: AndroidUpdatedEmojiFont.loadedFamily,
      builder: (context, emojiFont, _) {
        final spans = emojiFont == null
            ? null
            : buildEmojiTextSpans(data, emojiFont: emojiFont);
        if (spans == null) return _plain();
        return Text.rich(
          TextSpan(style: style, children: spans),
          strutStyle: strutStyle,
          textAlign: textAlign,
          maxLines: maxLines,
          overflow: overflow,
          softWrap: softWrap,
        );
      },
    );
  }
}

/// [TextEditingController] that isolates emoji clusters onto Android's updated
/// emoji font without altering UTF-16 offsets or composing ranges.
class EmojiTextEditingController extends TextEditingController {
  EmojiTextEditingController({super.text}) {
    AndroidUpdatedEmojiFont.loadedFamily.addListener(_onEmojiFontChanged);
  }

  void _onEmojiFontChanged() {
    if (mayContainEmoji(text)) notifyListeners();
  }

  @override
  void dispose() {
    AndroidUpdatedEmojiFont.loadedFamily.removeListener(_onEmojiFontChanged);
    super.dispose();
  }

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    final emojiFont = AndroidUpdatedEmojiFont.loadedFamily.value;
    if (emojiFont == null || !mayContainEmoji(text)) {
      return super.buildTextSpan(
        context: context,
        style: style,
        withComposing: withComposing,
      );
    }
    if (!value.isComposingRangeValid || !withComposing) {
      final spans = buildEmojiTextSpans(text, emojiFont: emojiFont);
      return spans == null
          ? TextSpan(style: style, text: text)
          : TextSpan(style: style, children: spans);
    }
    final composingStyle =
        style?.merge(const TextStyle(decoration: TextDecoration.underline)) ??
        const TextStyle(decoration: TextDecoration.underline);
    final spans = <InlineSpan>[];
    appendEmojiTextSpans(
      spans,
      value.composing.textBefore(value.text),
      emojiFont: emojiFont,
    );
    appendEmojiTextSpans(
      spans,
      value.composing.textInside(value.text),
      emojiFont: emojiFont,
      baseStyle: composingStyle,
    );
    appendEmojiTextSpans(
      spans,
      value.composing.textAfter(value.text),
      emojiFont: emojiFont,
    );
    return TextSpan(style: style, children: spans);
  }
}

/// BlueBubbles-style "big emoji": emoji-only with at most 3 emoji. These render
/// at [bigEmojiFontSize]; everything else renders as a normal text bubble.
bool isBigEmoji(String text) {
  if (!isEmojiOnly(text)) return false;
  final n = emojiCount(text);
  return n >= 1 && n <= 3;
}

/// Font size for a big-emoji message (≈3× a normal body line, like BB's 3.0
/// scale factor), nudged down a little as the count grows so 3 emoji still fit.
double bigEmojiFontSize(String text) {
  switch (emojiCount(text)) {
    case 1:
      return 86.4;
    case 2:
      return 64.8;
    default:
      return 52.2;
  }
}
