import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nspanel_app/cards/env.dart';
import 'package:nspanel_app/cards/markdown_card.dart';
import 'package:nspanel_app/cards/registry.dart';
import 'package:nspanel_app/config/settings.dart';
import 'package:nspanel_app/ha/connection.dart';
import 'package:nspanel_app/ha/states.dart';
import 'package:nspanel_app/util/markdown.dart';

import 'connection_test.dart' show FakeHa;

Future<PanelEnv> _env(FakeHa fake) async {
  final states = HaStates();
  final conn = HaConnection(transportFactory: () async => fake, token: 'good', states: states);
  final ready = Completer<void>();
  conn.onReady = ready.complete;
  await conn.start();
  await ready.future.timeout(const Duration(seconds: 2));
  return PanelEnv(states: states, conn: conn, settings: Settings(url: 'http://x', token: 't'));
}

/// A page is a column of cards, as on the panel.
Widget _page(Widget card) => MaterialApp(
      home: Scaffold(
        body: Padding(padding: const EdgeInsets.all(12), child: Column(children: [card])),
      ),
    );

String _plain(InlineSpan s) => s.toPlainText();

void main() {
  group('parseMarkdown', () {
    test('headings, items, rules and paragraphs', () {
      final b = parseMarkdown('# Vertrek\n\nAlles uit\nalarm aan\n\n- muziek\n* tv\n2. poort\n---\nklaar');
      expect(b[0], isA<MdHeading>().having((h) => h.level, 'level', 1).having((h) => h.text, 'text', 'Vertrek'));
      expect(b[1], isA<MdParagraph>().having((p) => p.text, 'text', 'Alles uit\nalarm aan'),
          reason: 'a single newline is a line break, as in HA');
      expect(b[2], isA<MdItem>().having((i) => i.marker, 'marker', '•').having((i) => i.text, 'text', 'muziek'));
      expect(b[3], isA<MdItem>().having((i) => i.text, 'text', 'tv'));
      expect(b[4], isA<MdItem>().having((i) => i.marker, 'marker', '2.'));
      expect(b[5], isA<MdRule>(), reason: '--- is a rule, not an item');
      expect(b[6], isA<MdParagraph>());
      expect(b, hasLength(7));
    });

    test('a hash without a space is text', () {
      expect(parseMarkdown('#hashtag').single, isA<MdParagraph>());
    });
  });

  group('inlineSpans', () {
    const base = TextStyle();
    test('bold, italic, strike and code', () {
      final spans = inlineSpans('a **b** _c_ ~~d~~ `e` f', base);
      expect(spans.map(_plain).join(), 'a b c d e f');
      final bold = spans[1] as TextSpan;
      expect(bold.style!.fontWeight, FontWeight.w700);
      expect((spans[3] as TextSpan).style!.fontStyle, FontStyle.italic);
      expect((spans[5] as TextSpan).style!.decoration, TextDecoration.lineThrough);
    });

    test('nested italic inside bold', () {
      final spans = inlineSpans('**vertrek _nu_**', base);
      expect(spans.map(_plain).join(), 'vertrek nu');
    });

    test('an underscore inside a word stays, as in HA and CommonMark', () {
      for (final s in ['sensor_living_room is on', 'switch.is_on_off', 'not_home', 'a_b_c']) {
        final spans = inlineSpans(s, base);
        expect(spans.map(_plain).join(), s, reason: s);
      }
      // still a mark at a word's edge
      final spans = inlineSpans('it is _now_ or __never__', base);
      expect(spans.map(_plain).join(), 'it is now or never');
      expect((spans[1] as TextSpan).style!.fontStyle, FontStyle.italic);
      expect((spans[3] as TextSpan).style!.fontWeight, FontWeight.w700);
    });

    test('arithmetic is not italic', () {
      final spans = inlineSpans('5 * 3 * 2', base);
      expect(spans, hasLength(1));
      expect(spans.map(_plain).join(), '5 * 3 * 2');
    });
  });

  testWidgets('plain content draws without the socket', (tester) async {
    final fake = FakeHa({});
    final env = await _env(fake);
    await tester.pumpWidget(_page(buildCard({
      'type': 'custom:nspanel-markdown-card',
      'content': '## Hal\nAlles **uit**',
      'height': 160,
    }, env)));
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.text('Hal'), findsOneWidget);
    expect(find.textContaining('Alles uit', findRichText: true), findsOneWidget);
    expect(fake.sent.where((m) => m['type'] == 'render_template'), isEmpty);
  });

  testWidgets('a template is rendered by HA and follows its updates', (tester) async {
    final fake = FakeHa({});
    var left = 180;
    fake.renderTemplate = (t) => t.replaceAll('{{ x }}', '$left');
    final env = await _env(fake);
    await tester.pumpWidget(_page(buildCard({
      'type': 'custom:nspanel-markdown-card',
      'title': 'Vertrek',
      'icon': 'mdi:home-export-outline',
      'content': '# {{ x }} s\nAlles uit, alarm aan',
      'height': 300,
    }, env)));
    await tester.pump();
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.text('180 s'), findsOneWidget);
    expect(fake.renderTemplateIds, hasLength(1));

    left = 179;
    fake.rerender();
    await tester.pump();
    await tester.pump();
    expect(find.text('179 s'), findsOneWidget);

    // leaving the page releases the subscription
    await tester.pumpWidget(_page(const SizedBox()));
    await tester.pump();
    await tester.pump();
    expect(fake.renderTemplateIds, isEmpty);
  });

  testWidgets('Home Assistant\'s own markdown card is drawn as ours', (tester) async {
    final fake = FakeHa({});
    final env = await _env(fake);
    final cfg = markdownConfigFromHa({'type': 'markdown', 'content': 'Hallo', 'text_only': true});
    expect(cfg['transparent'], isTrue);
    await tester.pumpWidget(_page(buildCard({'type': 'markdown', 'content': 'Hallo'}, env)));
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.textContaining('Hallo', findRichText: true), findsOneWidget);
  });

  testWidgets('more text than fits is cut, not an overflow', (tester) async {
    final fake = FakeHa({});
    final env = await _env(fake);
    await tester.pumpWidget(_page(buildCard({
      'type': 'custom:nspanel-markdown-card',
      'content': List.filled(40, '- regel').join('\n'),
      'height': 120,
      'align': 'center',
      'transparent': true,
    }, env)));
    await tester.pump();
    expect(tester.takeException(), isNull);
  });
}
