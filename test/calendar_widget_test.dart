import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nspanel_app/cards/calendar_card.dart';
import 'package:nspanel_app/cards/env.dart';
import 'package:nspanel_app/config/settings.dart';
import 'package:nspanel_app/ha/connection.dart';
import 'package:nspanel_app/ha/states.dart';
import 'package:nspanel_app/l10n/strings.dart';

import 'connection_test.dart' show FakeHa, st;

// Issue 20 in the cards repo: bin days and birthdays, coloured by title.

String _ymd(int days) {
  final d = DateTime.now();
  final t = DateTime(d.year, d.month, d.day + days);
  return '${t.year}-${t.month.toString().padLeft(2, '0')}-${t.day.toString().padLeft(2, '0')}';
}

DateTime _at(int days, int h, int m) {
  final d = DateTime.now();
  return DateTime(d.year, d.month, d.day + days, h, m);
}

void main() {
  late FakeHa fake;
  late HaConnection conn;
  late PanelEnv env;

  Future<void> boot({
    Map<String, Map<String, dynamic>> extra = const {},
  }) async {
    fake = FakeHa({
      'calendar.waste': st('calendar.waste', 'off', {'friendly_name': 'Waste'}),
      'calendar.family': st('calendar.family', 'off', {
        'friendly_name': 'Family',
      }),
      ...extra,
    });
    final states = HaStates();
    conn = HaConnection(
      transportFactory: () async => fake,
      token: 'good',
      states: states,
    );
    final ready = Completer<void>();
    conn.onReady = ready.complete;
    await conn.start();
    await ready.future.timeout(const Duration(seconds: 2));
    env = PanelEnv(
      states: states,
      conn: conn,
      settings: Settings(url: 'http://x', token: 't'),
    );
  }

  Widget page(Map<String, dynamic> config, {Strings? strings}) => MaterialApp(
    home: Scaffold(
      body: Column(
        children: [
          strings == null
              ? CalendarCard(config: config, env: env)
              : L(
                  strings: ValueNotifier(strings),
                  child: CalendarCard(config: config, env: env),
                ),
        ],
      ),
    ),
  );

  final config = {
    'type': 'custom:nspanel-calendar-card',
    'height': 456,
    'max_events': 7,
    'entities': [
      'calendar.waste',
      {'entity': 'calendar.family', 'name': 'Fam', 'color': '#60a5fa'},
    ],
    'colors': [
      {'match': 'bio', 'color': '#4ade80', 'background': '#12301c'},
      {'match': 'abfall', 'color': '#ff0000'},
      {'match': 'Papier (blau', 'color': '#0000ff'},
    ],
  };

  testWidgets('merged, in order, the date once a day, first colour rule wins', (
    t,
  ) async {
    await boot();
    final dentist = _at(1, 15, 30);
    fake.calendarEvents = {
      'calendar.waste': [
        {'summary': 'Bioabfall', 'start': _ymd(1), 'end': _ymd(2)},
        {'summary': 'Papier (blau)', 'start': _ymd(3), 'end': _ymd(4)},
        {'summary': 'Gone', 'start': _ymd(-2), 'end': _ymd(0)},
        {'summary': 'Too far', 'start': _ymd(9), 'end': _ymd(10)},
      ],
      'calendar.family': [
        {
          'summary': 'Dentist',
          'start': dentist.toUtc().toIso8601String(),
          'end': dentist
              .add(const Duration(hours: 1))
              .toUtc()
              .toIso8601String(),
        },
      ],
    };
    await t.pumpWidget(page(config));
    await t.pump(const Duration(milliseconds: 100));
    expect(t.takeException(), isNull);
    expect(fake.calendarSubs.values.toSet(), {
      'calendar.waste',
      'calendar.family',
    });

    expect(find.text('Bioabfall'), findsOneWidget);
    expect(find.text('Dentist'), findsOneWidget);
    expect(find.text('15:30 · Fam'), findsOneWidget);
    expect(
      find.text('Papier (blau)'),
      findsOneWidget,
      reason: 'a bad regex is plain text',
    );
    expect(find.text('Gone'), findsNothing, reason: 'over yesterday');
    expect(find.text('Too far'), findsNothing, reason: 'past the 7-day window');
    expect(
      find.text('Tomorrow'),
      findsOneWidget,
      reason: 'once, for both of tomorrow',
    );
    // in order: Bioabfall (all day) and the dentist tomorrow, then Papier
    final y = (String s) => t.getTopLeft(find.text(s)).dy;
    expect(
      y('Bioabfall') < y('Dentist') && y('Dentist') < y('Papier (blau)'),
      isTrue,
    );
    // bio before abfall: the first rule wins
    expect(
      t.widget<Text>(find.text('Bioabfall')).style!.color,
      const Color(0xFF4ADE80),
    );
    expect(
      t.widget<Text>(find.text('Papier (blau)')).style!.color,
      const Color(0xFF0000FF),
    );

    // a calendar changes: HA pushes its window again
    fake.calendarEvents!['calendar.waste'] = [
      {'summary': 'Wertstoff', 'start': _ymd(2), 'end': _ymd(3)},
    ];
    fake.pushCalendar('calendar.waste');
    await t.pump(const Duration(milliseconds: 100));
    expect(find.text('Bioabfall'), findsNothing);
    expect(find.text('Wertstoff'), findsOneWidget);

    // leaving the page releases both subscriptions
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(milliseconds: 100));
    expect(fake.calendarSubs, isEmpty);
  });

  testWidgets('an older core: each calendar shows its state\'s next event', (
    t,
  ) async {
    await boot(
      extra: {
        'calendar.waste': st('calendar.waste', 'off', {
          'message': 'Restmüll',
          'start_time': '${_ymd(1)} 07:30:00',
          'end_time': '${_ymd(1)} 08:00:00',
          'all_day': false,
        }),
      },
    );
    // calendarEvents stays null: the fake refuses the subscription
    await t.pumpWidget(page(config));
    await t.pump(const Duration(milliseconds: 100));
    expect(t.takeException(), isNull);
    expect(find.text('Restmüll'), findsOneWidget);
    expect(find.text('07:30'), findsOneWidget);
  });

  testWidgets('nothing coming up says so, in the panel\'s language', (t) async {
    await boot();
    fake.calendarEvents = {};
    await t.pumpWidget(page(config, strings: Strings.de));
    await t.pump(const Duration(milliseconds: 100));
    expect(find.text('Keine Termine'), findsOneWidget);
  });

  testWidgets('an ongoing event says until when, in 12-hour time', (t) async {
    await boot();
    final now = DateTime.now();
    final end = now.add(const Duration(hours: 1));
    fake.calendarEvents = {
      'calendar.waste': [
        {
          'summary': 'Meeting',
          'start': now
              .subtract(const Duration(hours: 1))
              .toUtc()
              .toIso8601String(),
          'end': end.toUtc().toIso8601String(),
        },
      ],
    };
    await t.pumpWidget(page({...config, 'hour_24': false}));
    await t.pump(const Duration(milliseconds: 100));
    final h = end.hour % 12 == 0 ? 12 : end.hour % 12;
    final mm = end.minute.toString().padLeft(2, '0');
    expect(
      find.text('until $h:$mm${end.hour < 12 ? 'am' : 'pm'}'),
      findsOneWidget,
    );
    expect(find.text('Today'), findsOneWidget);
  });

  testWidgets('rows that do not fit are left out, not cut', (t) async {
    await boot();
    fake.calendarEvents = {
      'calendar.waste': [
        for (var i = 1; i <= 6; i++)
          {'summary': 'Event $i', 'start': _ymd(i), 'end': _ymd(i + 1)},
      ],
    };
    // 160 - 36 padding = 124: two 48 px rows and a 6 px gap fit, a third does not
    await t.pumpWidget(page({...config, 'height': 160}));
    await t.pump(const Duration(milliseconds: 100));
    expect(t.takeException(), isNull);
    expect(find.text('Event 2'), findsOneWidget);
    expect(find.text('Event 3'), findsNothing);
  });

  testWidgets('a reconnect takes the subscriptions again', (t) async {
    await boot();
    fake.calendarEvents = {
      'calendar.waste': [
        {'summary': 'Bioabfall', 'start': _ymd(1), 'end': _ymd(2)},
      ],
    };
    await t.pumpWidget(page(config));
    await t.pump(const Duration(milliseconds: 100));
    expect(
      fake.sent.where((m) => m['type'] == 'calendar/event/subscribe'),
      hasLength(2),
    );
    conn.status.value = HaStatus.connecting;
    conn.status.value = HaStatus.online;
    await t.pump(const Duration(milliseconds: 100));
    expect(
      fake.sent.where((m) => m['type'] == 'calendar/event/subscribe'),
      hasLength(4),
    );
    expect(find.text('Bioabfall'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(milliseconds: 100));
  });
}
