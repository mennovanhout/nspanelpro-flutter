import 'package:flutter/material.dart';

import '../ui/theme.dart';

/// The small part of Markdown a wall panel needs, drawn as plain Text widgets.
///
/// Not a Markdown package on purpose: a panel card shows a few lines of
/// status, and a full renderer (tables, images, HTML, links to follow) is
/// both more than a 480px tile can hold and more layout work per rebuild than
/// the Mali-G31 should do while a template re-renders every few seconds.
///
/// Blocks: `#`, `##`, `###` headings, `-`/`*`/`+` and `1.` list items, `---`
/// rules, and paragraphs. A single newline inside a paragraph is a line
/// break, as in Home Assistant's own markdown card (it renders with
/// `breaks: true`); a blank line ends the paragraph.
/// Inline: `**bold**`, `__bold__`, `*italic*`, `_italic_`, `~~strike~~` and
/// `` `code` ``. Anything else is shown as written.
sealed class MdBlock {
  const MdBlock();
}

class MdHeading extends MdBlock {
  const MdHeading(this.level, this.text);
  final int level;
  final String text;
}

class MdParagraph extends MdBlock {
  const MdParagraph(this.text);
  final String text;
}

class MdItem extends MdBlock {
  const MdItem(this.marker, this.text);
  final String marker; // '•' or '3.'
  final String text;
}

class MdRule extends MdBlock {
  const MdRule();
}

final _heading = RegExp(r'^(#{1,3})\s+(.*?)\s*#*\s*$');
final _bullet = RegExp(r'^\s*[-*+]\s+(.*)$');
final _ordered = RegExp(r'^\s*(\d+)[.)]\s+(.*)$');
final _rule = RegExp(r'^\s*([-*_])(\s*\1){2,}\s*$');

List<MdBlock> parseMarkdown(String source) {
  final out = <MdBlock>[];
  final para = <String>[];

  void flush() {
    if (para.isEmpty) return;
    out.add(MdParagraph(para.join('\n')));
    para.clear();
  }

  for (final raw in source.replaceAll('\r\n', '\n').split('\n')) {
    final line = raw.trimRight();
    if (line.trim().isEmpty) {
      flush();
      continue;
    }
    // A rule before a bullet: `---` and `***` would otherwise read as items.
    if (_rule.hasMatch(line)) {
      flush();
      out.add(const MdRule());
      continue;
    }
    final h = _heading.firstMatch(line);
    if (h != null) {
      flush();
      out.add(MdHeading(h.group(1)!.length, h.group(2)!));
      continue;
    }
    final b = _bullet.firstMatch(line);
    if (b != null) {
      flush();
      out.add(MdItem('•', b.group(1)!));
      continue;
    }
    final o = _ordered.firstMatch(line);
    if (o != null) {
      flush();
      out.add(MdItem('${o.group(1)}.', o.group(2)!));
      continue;
    }
    para.add(line.trim());
  }
  flush();
  return out;
}

// Longest markers first, so `**` is not read as two `*`. A mark opens before a
// non-space and closes after one, as in CommonMark, so `5 * 3 * 2` stays
// arithmetic. An underscore inside a word is never a mark - `sensor_living_room`
// and `not_home` are what templates print all day - while an asterisk inside a
// word still is, as in CommonMark and in Home Assistant's own markdown card.
// Groups: 1-2 bold (`**`, `__`), 3 strike, 4 code, 5-6 italic (`*`, `_`).
final _inline = RegExp(
  r'\*\*(?=\S)(.+?)(?<=\S)\*\*'
  r'|(?<![\p{L}\p{N}_])__(?=\S)(.+?)(?<=\S)__(?![\p{L}\p{N}_])'
  r'|~~(.+?)~~'
  r'|`([^`]+)`'
  r'|\*(?=\S)(.+?)(?<=\S)\*'
  r'|(?<![\p{L}\p{N}_])_(?=\S)(.+?)(?<=\S)_(?![\p{L}\p{N}_])',
  unicode: true,
);

/// The inline markup of one block as spans over [base].
List<InlineSpan> inlineSpans(String text, TextStyle base) {
  final spans = <InlineSpan>[];
  var at = 0;
  for (final m in _inline.allMatches(text)) {
    if (m.start > at) spans.add(TextSpan(text: text.substring(at, m.start)));
    final bold = m.group(1) ?? m.group(2);
    final italic = m.group(5) ?? m.group(6);
    if (bold != null) {
      spans.add(TextSpan(
          children: inlineSpans(bold, base),
          style: const TextStyle(fontWeight: FontWeight.w700)));
    } else if (m.group(3) != null) {
      spans.add(TextSpan(
          text: m.group(3),
          style: const TextStyle(decoration: TextDecoration.lineThrough)));
    } else if (m.group(4) != null) {
      spans.add(TextSpan(
          text: m.group(4),
          style: TextStyle(
              fontFamily: 'monospace',
              backgroundColor: Colors.white.withValues(alpha: .10))));
    } else {
      spans.add(TextSpan(
          children: inlineSpans(italic!, base),
          style: const TextStyle(fontStyle: FontStyle.italic)));
    }
    at = m.end;
  }
  if (at < text.length) spans.add(TextSpan(text: text.substring(at)));
  return spans;
}

/// Parsed blocks as a column. [accent] colours the headings; [center] centres
/// every block, for a card that shows one big line.
class MarkdownView extends StatelessWidget {
  const MarkdownView(this.blocks, {super.key, this.accent = Ns.text, this.center = false});
  final List<MdBlock> blocks;
  final Color accent;
  final bool center;

  static const body = TextStyle(
      color: Ns.text, fontSize: 18, height: 1.35, fontWeight: FontWeight.w500, shadows: Ns.shadow);

  TextStyle _headingStyle(int level) => body.copyWith(
        color: accent,
        fontWeight: FontWeight.w700,
        height: 1.15,
        letterSpacing: -.3,
        fontSize: switch (level) { 1 => 34, 2 => 26, _ => 21 },
      );

  Widget _text(String s, TextStyle style) => Text.rich(
        TextSpan(style: style, children: inlineSpans(s, style)),
        textAlign: center ? TextAlign.center : TextAlign.start,
      );

  @override
  Widget build(BuildContext context) {
    final children = <Widget>[];
    for (var i = 0; i < blocks.length; i++) {
      final b = blocks[i];
      // Headings and paragraphs get air above them; list items stay tight.
      if (i > 0) children.add(SizedBox(height: b is MdItem && blocks[i - 1] is MdItem ? 4 : 10));
      children.add(switch (b) {
        MdHeading(:final level, :final text) => _text(text, _headingStyle(level)),
        MdParagraph(:final text) => _text(text, body),
        MdItem(:final marker, :final text) => Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: center ? MainAxisSize.min : MainAxisSize.max,
            children: [
              SizedBox(
                width: marker == '•' ? 20 : 28,
                child: Text(marker, style: body.copyWith(color: accent)),
              ),
              Flexible(child: _text(text, body)),
            ],
          ),
        MdRule() => Container(height: 1, color: Colors.white.withValues(alpha: .18)),
      });
    }
    return Column(
      crossAxisAlignment: center ? CrossAxisAlignment.center : CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: children,
    );
  }
}
