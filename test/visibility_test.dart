import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nspanel_app/cards/env.dart';
import 'package:nspanel_app/cards/registry.dart';
import 'package:nspanel_app/config/dashboard.dart';
import 'package:nspanel_app/config/settings.dart';
import 'package:nspanel_app/config/visibility.dart';
import 'package:nspanel_app/ha/connection.dart';
import 'package:nspanel_app/ha/states.dart';

import 'connection_test.dart' show FakeHa, st;

HaStates _states(Map<String, String> s) {
  final st = HaStates();
  st.replaceAll({
    for (final e in s.entries) e.key: HaState(entityId: e.key, state: e.value, attributes: const {}),
  });
  return st;
}

ConditionContext _ctx(Map<String, String> s, {Size screen = const Size(480, 480), String? user}) =>
    ConditionContext(states: _states(s), screen: screen, userId: user);

Future<PanelEnv> _env(FakeHa fake) async {
  final states = HaStates();
  final conn = HaConnection(transportFactory: () async => fake, token: 'good', states: states);
  final ready = Completer<void>();
  conn.onReady = ready.complete;
  await conn.start();
  await ready.future.timeout(const Duration(seconds: 2));
  return PanelEnv(states: states, conn: conn, settings: Settings(url: 'http://x', token: 't'));
}

Map<String, dynamic> _text(String t, [List<Map<String, dynamic>>? visibility]) => {
      'type': 'markdown',
      'content': t,
      if (visibility != null) 'visibility': visibility,
    };

/// A page is a column of cards, as on the panel, at the panel's size.
Widget _page(Widget card, {Size size = const Size(480, 480)}) => MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(size: size),
        child: Scaffold(body: Column(children: [card])),
      ),
    );

bool _shows(String t) => find.textContaining(t, findRichText: true).evaluate().isNotEmpty;

void main() {
  group('conditions', () {
    test('state and state_not, a value or a list', () {
      final c = _ctx({'input_boolean.melk': 'on', 'climate.mats': 'heat'});
      expect(conditionMet({'condition': 'state', 'entity': 'input_boolean.melk', 'state': 'on'}, c), isTrue);
      expect(conditionMet({'condition': 'state', 'entity': 'input_boolean.melk', 'state': 'off'}, c), isFalse);
      expect(conditionMet({'condition': 'state', 'entity': 'climate.mats', 'state_not': 'off'}, c), isTrue);
      expect(conditionMet({'condition': 'state', 'entity': 'climate.mats', 'state': ['cool', 'heat']}, c), isTrue);
      expect(conditionMet({'condition': 'state', 'entity': 'climate.mats', 'state_not': ['cool', 'heat']}, c), isFalse);
    });

    test('a missing entity is unavailable', () {
      final c = _ctx({});
      expect(conditionMet({'condition': 'state', 'entity': 'light.gone', 'state': 'unavailable'}, c), isTrue);
      expect(conditionMet({'condition': 'state', 'entity': 'light.gone', 'state_not': 'on'}, c), isTrue);
    });

    test('a state given as an entity id is that entity\'s state', () {
      final c = _ctx({'input_select.mode': 'away', 'input_select.wanted': 'away'});
      expect(conditionMet({'condition': 'state', 'entity': 'input_select.mode', 'state': 'input_select.wanted'}, c),
          isTrue);
    });

    test('the legacy form without condition:', () {
      final c = _ctx({'light.a': 'on'});
      expect(conditionMet({'entity': 'light.a', 'state': 'on'}, c), isTrue);
      expect(conditionMet({'entity': 'light.a', 'state_not': 'on'}, c), isFalse);
    });

    test('numeric_state: above and below, a number or an entity', () {
      final c = _ctx({'sensor.n': '0', 'sensor.t': '21.5', 'input_number.max': '22', 'sensor.x': 'unknown'});
      expect(conditionMet({'condition': 'numeric_state', 'entity': 'sensor.n', 'below': 1}, c), isTrue);
      expect(conditionMet({'condition': 'numeric_state', 'entity': 'sensor.n', 'above': 0}, c), isFalse,
          reason: 'above is strict, as in HA');
      expect(conditionMet({'condition': 'numeric_state', 'entity': 'sensor.t', 'above': 20, 'below': 22}, c), isTrue);
      expect(conditionMet({'condition': 'numeric_state', 'entity': 'sensor.t', 'below': 'input_number.max'}, c),
          isTrue);
      expect(conditionMet({'condition': 'numeric_state', 'entity': 'sensor.x', 'below': 100}, c), isFalse,
          reason: 'a state that is not a number never matches');
    });

    test('and / or', () {
      final c = _ctx({'light.a': 'on', 'light.b': 'off'});
      final a = {'condition': 'state', 'entity': 'light.a', 'state': 'on'};
      final b = {'condition': 'state', 'entity': 'light.b', 'state': 'on'};
      expect(conditionMet({'condition': 'and', 'conditions': [a, b]}, c), isFalse);
      expect(conditionMet({'condition': 'or', 'conditions': [a, b]}, c), isTrue);
    });

    test('user: only the token\'s user, and nobody until HA has said', () {
      final cond = {'condition': 'user', 'users': ['u1', 'u2']};
      expect(conditionMet(cond, _ctx({}, user: 'u2')), isTrue);
      expect(conditionMet(cond, _ctx({}, user: 'u3')), isFalse);
      expect(conditionMet(cond, _ctx({})), isFalse);
    });

    test('a condition it does not know counts as met', () {
      expect(conditionMet({'condition': 'location', 'locations': ['home']}, _ctx({})), isTrue);
    });

    test('the entities conditions read, nested and by reference', () {
      expect(
        conditionEntities([
          {'condition': 'state', 'entity': 'light.a', 'state': 'on'},
          {'condition': 'numeric_state', 'entity': 'sensor.t', 'below': 'input_number.max'},
          {
            'condition': 'or',
            'conditions': [
              {'entity': 'switch.c', 'state_not': 'off'},
            ],
          },
          {'condition': 'screen', 'media_query': '(orientation: portrait)'},
        ]),
        {'light.a', 'sensor.t', 'input_number.max', 'switch.c'},
      );
    });

    test('visibility and a conditional card\'s conditions both count', () {
      final c = {
        'type': 'conditional',
        'conditions': [
          {'condition': 'state', 'entity': 'light.a', 'state': 'on'},
        ],
        'visibility': [
          {'condition': 'state', 'entity': 'light.b', 'state': 'on'},
        ],
        'card': {'type': 'markdown', 'content': 'x'},
      };
      expect(conditionsOf(c), hasLength(2));
      expect(conditionsOf({'type': 'markdown', 'conditions': []}), isEmpty,
          reason: 'only the conditional card has conditions:');
    });
  });

  group('screen media queries', () {
    const square = Size(480, 480), wide = Size(1280, 720), tall = Size(720, 1280);
    test('orientation: a square screen is portrait, as in CSS', () {
      expect(mediaQueryMatches('(orientation: portrait)', square), isTrue);
      expect(mediaQueryMatches('(orientation: landscape)', square), isFalse);
      expect(mediaQueryMatches('(orientation: landscape)', wide), isTrue);
      expect(mediaQueryMatches('(orientation: portrait)', tall), isTrue);
    });

    test('HA\'s editor presets: width ranges joined by and, alternatives by comma', () {
      expect(mediaQueryMatches('(min-width: 0px) and (max-width: 767px)', square), isTrue);
      expect(mediaQueryMatches('(min-width: 768px) and (max-width: 1023px)', square), isFalse);
      expect(mediaQueryMatches('(min-width: 1280px)', wide), isTrue);
      expect(mediaQueryMatches('(max-width: 400px), (min-height: 1000px)', tall), isTrue);
    });

    test('only, screen and not', () {
      expect(mediaQueryMatches('only screen and (max-width: 500px)', square), isTrue);
      expect(mediaQueryMatches('not screen and (orientation: landscape)', square), isTrue);
      expect(mediaQueryMatches('print', square), isFalse);
    });

    test('a feature it does not know matches', () {
      expect(mediaQueryMatches('(hover: hover)', square), isTrue);
    });
  });

  group('pages', () {
    test('a page stack with its own visibility stays whole', () {
      final pages = pagesFromLovelace({
        'views': [
          {
            'cards': [
              {
                'type': 'custom:nspanel-swipe-card',
                'cards': [
                  {
                    'type': 'vertical-stack',
                    'visibility': [
                      {'condition': 'state', 'entity': 'light.a', 'state': 'on'},
                    ],
                    'cards': [_text('a'), _text('b')],
                  },
                  {
                    'type': 'vertical-stack',
                    'cards': [_text('c'), _text('d')],
                  },
                ],
              },
            ],
          },
        ],
      });
      expect(pages.first.cards.single['type'], 'vertical-stack');
      expect(pages.last.cards, hasLength(2), reason: 'a plain page stack still unwraps');
    });
  });

  group('rendering', () {
    testWidgets('a hidden card is left out and shows when its condition holds', (tester) async {
      final fake = FakeHa({'input_boolean.melk': st('input_boolean.melk', 'off', {})});
      final env = await _env(fake);
      final on = [
        {'condition': 'state', 'entity': 'input_boolean.melk', 'state': 'on'},
      ];
      final off = [
        {'condition': 'state', 'entity': 'input_boolean.melk', 'state': 'off'},
      ];
      await tester.pumpWidget(_page(buildCard({
        'type': 'vertical-stack',
        'cards': [_text('Heeft melk op', on), _text('Krijgt nog melk', off), _text('Altijd')],
      }, env)));
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(_shows('Heeft melk op'), isFalse);
      expect(_shows('Krijgt nog melk'), isTrue);
      expect(_shows('Altijd'), isTrue);

      fake.states['input_boolean.melk']!['state'] = 'on';
      fake.push('input_boolean.melk');
      await tester.pump();
      await tester.pump();
      expect(_shows('Heeft melk op'), isTrue);
      expect(_shows('Krijgt nog melk'), isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets('HA\'s conditional card: its card, when its conditions hold', (tester) async {
      final fake = FakeHa({'sensor.meldingen': st('sensor.meldingen', '2', {})});
      final env = await _env(fake);
      await tester.pumpWidget(_page(buildCard({
        'type': 'vertical-stack',
        'cards': [
          {
            'type': 'conditional',
            'conditions': [
              {'condition': 'numeric_state', 'entity': 'sensor.meldingen', 'below': 1},
            ],
            'card': {'type': 'markdown', 'content': 'Geen meldingen'},
          },
          _text('Daaronder'),
        ],
      }, env)));
      await tester.pump();
      expect(_shows('Geen meldingen'), isFalse);
      expect(find.textContaining('Not rendered here'), findsNothing, reason: 'conditional is known now');

      fake.states['sensor.meldingen']!['state'] = '0';
      fake.push('sensor.meldingen');
      await tester.pump();
      await tester.pump();
      expect(_shows('Geen meldingen'), isTrue);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a hidden card leaves no gap: the stack is as tall as without it', (tester) async {
      final fake = FakeHa({});
      final env = await _env(fake);
      Widget stack(List<Map<String, dynamic>> cards) => _page(Align(
            alignment: Alignment.topCenter,
            child: SizedBox(
              width: 400,
              child: KeyedSubtree(key: const ValueKey('stack'), child: buildCard({'type': 'vertical-stack', 'cards': cards}, env)),
            ),
          ));
      final never = [
        {'condition': 'state', 'entity': 'light.none', 'state': 'on'},
      ];
      await tester.pumpWidget(stack([_text('a'), _text('b')]));
      await tester.pump();
      final plain = tester.getSize(find.byKey(const ValueKey('stack'))).height;
      await tester.pumpWidget(stack([_text('a'), _text('hidden', never), _text('b')]));
      await tester.pump();
      expect(tester.getSize(find.byKey(const ValueKey('stack'))).height, plain);
      expect(tester.takeException(), isNull);
    });

    testWidgets('screen: follows the panel\'s orientation', (tester) async {
      final fake = FakeHa({});
      final env = await _env(fake);
      Widget page(Size size) => _page(
            buildCard({
              'type': 'vertical-stack',
              'cards': [
                _text('Staand', [
                  {'condition': 'screen', 'media_query': '(orientation: portrait)'},
                ]),
                _text('Liggend', [
                  {'condition': 'screen', 'media_query': '(orientation: landscape)'},
                ]),
              ],
            }, env),
            size: size,
          );
      await tester.pumpWidget(page(const Size(480, 480)));
      await tester.pump();
      expect(_shows('Staand'), isTrue);
      expect(_shows('Liggend'), isFalse);
      await tester.pumpWidget(page(const Size(1280, 720)));
      await tester.pump();
      expect(_shows('Staand'), isFalse);
      expect(_shows('Liggend'), isTrue);
    });

    testWidgets('user: asks HA who the token is, once', (tester) async {
      final fake = FakeHa({})..currentUserId = 'u-panel';
      final env = await _env(fake);
      await tester.pumpWidget(_page(buildCard({
        'type': 'horizontal-stack',
        'cards': [
          _text('Voor het paneel', [
            {'condition': 'user', 'users': ['u-panel']},
          ]),
          _text('Voor iemand anders', [
            {'condition': 'user', 'users': ['u-other']},
          ]),
        ],
      }, env)));
      await tester.pump();
      await tester.pump();
      await tester.pump();
      expect(_shows('Voor het paneel'), isTrue);
      expect(_shows('Voor iemand anders'), isFalse);
      expect(fake.sent.where((m) => m['type'] == 'auth/current_user'), hasLength(1));
      expect(tester.takeException(), isNull);
    });

    testWidgets('no conditions, no question to HA', (tester) async {
      final fake = FakeHa({});
      final env = await _env(fake);
      await tester.pumpWidget(_page(buildCard({
        'type': 'vertical-stack',
        'cards': [_text('a'), _text('b')],
      }, env)));
      await tester.pump();
      expect(_shows('a'), isTrue);
      expect(fake.sent.where((m) => m['type'] == 'auth/current_user'), isEmpty);
    });
  });
}
