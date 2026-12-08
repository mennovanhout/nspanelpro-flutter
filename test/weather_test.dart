import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nspanel_app/cards/env.dart';
import 'package:nspanel_app/cards/registry.dart';
import 'package:nspanel_app/cards/weather_card.dart';
import 'package:nspanel_app/config/screensaver.dart';
import 'package:nspanel_app/config/settings.dart';
import 'package:nspanel_app/ha/connection.dart';
import 'package:nspanel_app/ha/states.dart';
import 'package:nspanel_app/ui/info_shell.dart';
import 'package:nspanel_app/ui/saver_weather.dart';
import 'package:nspanel_app/util/weather.dart';

import 'connection_test.dart' show FakeHa, st;

// the hour we are in, and the ones after it: the card drops hours that are over
final _h0 = () {
  final n = DateTime.now();
  return DateTime(n.year, n.month, n.day, n.hour);
}();
String _at(int hours) =>
    _h0.add(Duration(hours: hours)).toUtc().toIso8601String();

// what Met.no sends through HA, entry for entry
final _forecast = [
  {
    'datetime': _at(0),
    'condition': 'cloudy',
    'temperature': 11.6,
    'templow': 9.0,
    'precipitation': 0.0,
    'precipitation_probability': 4.6,
  },
  {
    'datetime': _at(1),
    'condition': 'rainy',
    'temperature': 11.8,
    'precipitation': 1.24,
    'precipitation_probability': 80.1,
  },
  {'datetime': _at(2), 'condition': 'cloudy', 'temperature': 12.0},
];

Future<PanelEnv> _env(FakeHa fake) async {
  final states = HaStates();
  final conn = HaConnection(
    transportFactory: () async => fake,
    token: 'good',
    states: states,
  );
  final ready = Completer<void>();
  conn.onReady = ready.complete;
  await conn.start();
  await ready.future.timeout(const Duration(seconds: 2));
  return PanelEnv(
    states: states,
    conn: conn,
    settings: Settings(url: 'http://x', token: 't'),
  );
}

void main() {
  test('rain, as short as a tile allows', () {
    expect(
      rainOf(_forecast[0])!.text,
      '5% · 0mm',
      reason: 'a dry hour says how dry',
    );
    expect(rainOf(_forecast[0])!.wet, isFalse);
    expect(rainOf(_forecast[1])!.text, '80% · 1.2mm');
    expect(rainOf(_forecast[1])!.wet, isTrue);
    expect(rainOf(_forecast[2]), isNull, reason: 'the provider sends neither');
    expect(rainOf({'precipitation': 0.4}, unit: 'in')!.text, '0.4in');
    expect(rainOf({'precipitation': 0})!.text, '0mm');
    expect(
      rainOf({'precipitation_probability': 40})!.text,
      '40%',
      reason: 'a provider that sends only the chance',
    );
    expect(
      rainOf({'precipitation_probability': 3, 'precipitation': 0.8})!.text,
      '3% · 0.8mm',
    );
  });

  // cards repo issue 17: a forecast taken hours ago still began with them
  test('a slot is over when the next one starts; a day at midnight', () {
    final at = DateTime(2026, 12, 8, 14, 30);
    String iso(DateTime d) => d.toUtc().toIso8601String();
    final hours = [
      for (var h = 12; h <= 16; h++)
        {'datetime': iso(DateTime(2026, 12, 8, h))},
    ];
    expect(upcomingForecast(hours, 'hourly', at).map((f) => f['datetime']), [
      for (var h = 14; h <= 16; h++) iso(DateTime(2026, 12, 8, h)),
    ], reason: '14:00 is the hour we are in');
    final days = [
      for (var d = 7; d <= 9; d++) {'datetime': iso(DateTime(2026, 12, d, 23))},
    ];
    expect(upcomingForecast(days, 'daily', at), days.sublist(1));
    expect(
      forecastEnd({'datetime': iso(DateTime(2026, 12, 8, 6))}, 'twice_daily'),
      DateTime(2026, 12, 8, 18),
    );
    expect(
      upcomingForecast(
        [
          {'condition': 'sunny'},
        ],
        'hourly',
        at,
      ),
      hasLength(1),
      reason: 'no datetime, nothing to judge it by',
    );
  });

  test("Home Assistant's own weather card maps onto ours", () {
    final c = weatherConfigFromHa({
      'type': 'weather-forecast',
      'entity': 'weather.home',
      'name': 'Garden',
      'forecast_type': 'hourly',
      'forecast_slots': 4,
      'show_current': false,
    });
    expect(c['entity'], 'weather.home');
    expect(c['title'], 'Garden');
    expect(c['forecast_type'], 'hourly');
    expect(c['forecast_count'], 4);
    expect(c['show_forecast'], isTrue);
    expect(c['show_current'], isFalse, reason: 'the forecast alone, as in HA');
    expect(
      weatherConfigFromHa({'entity': 'weather.home'})['forecast_count'],
      5,
      reason: "HA's default",
    );
  });

  test('the screensaver weather keys, kept through the overrides from HA', () {
    final s = ScreensaverConfig.fromMap({
      'weather': 'weather.home',
      'weather_forecast': false,
    });
    expect(s.weather, 'weather.home');
    expect(s.weatherForecast, isFalse);
    final o = s.withOverrides({'after': 60});
    expect(o.weather, 'weather.home');
    expect(o.weatherForecast, isFalse);
    expect(
      ScreensaverConfig.fromMap({'weather': 'sensor.temp'}).weather,
      isNull,
      reason: 'only a weather entity',
    );
    expect(ScreensaverConfig.fromMap({}).weather, isNull);
  });

  testWidgets(
    'show_precipitation puts the chance and the amount under each hour',
    (tester) async {
      final fake = FakeHa({
        'weather.home': st('weather.home', 'cloudy', {
          'friendly_name': 'Home',
          'temperature': 11.6,
          'temperature_unit': '°C',
          'precipitation_unit': 'mm',
          'forecast': _forecast,
        }),
      });
      final env = await _env(fake);
      Future<void> show(Map<String, dynamic> c) async {
        await tester.pumpWidget(
          MaterialApp(home: Scaffold(body: buildCard(c, env))),
        );
        await tester.pump(const Duration(milliseconds: 50));
      }

      await show({
        'type': 'custom:nspanel-weather-card',
        'entity': 'weather.home',
        'forecast_type': 'hourly',
        'show_precipitation': true,
        'height': 300,
      });
      expect(find.text('80% · 1.2mm'), findsOneWidget);
      expect(find.text('5% · 0mm'), findsOneWidget);
      expect(
        find.text('–'),
        findsOneWidget,
        reason: 'an hour without rain data says so',
      );

      // off by default: the card looks as it did
      await show({
        'type': 'custom:nspanel-weather-card',
        'entity': 'weather.home',
        'height': 300,
      });
      expect(find.text('80% · 1.2mm'), findsNothing);

      // HA's own card renders, as ours
      await show({
        'type': 'weather-forecast',
        'entity': 'weather.home',
        'name': 'Garden',
        'show_precipitation': true,
        'height': 320, // the test font is taller than Roboto
      });
      expect(find.byType(WeatherCard), findsOneWidget);
      expect(find.text('Garden'), findsOneWidget);
      expect(find.text('80% · 1.2mm'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      unawaited(env.conn.dispose());
    },
  );

  testWidgets('hours that are over are left out, and the strip moves on', (
    tester,
  ) async {
    final fake = FakeHa({
      'weather.home': st('weather.home', 'cloudy', {
        'friendly_name': 'Home',
        'temperature': 30.0,
        'temperature_unit': '°C',
      }),
    });
    // an hour over two hours ago, one that ends in half a second, and two
    // after it; temperatures that cannot pass for an hour label
    final now = DateTime.now();
    String slot(Duration from) => now.add(from).toUtc().toIso8601String();
    fake.forecast = [
      for (final (i, d) in [
        const Duration(hours: -3),
        const Duration(minutes: -59, seconds: -59, milliseconds: -500),
        const Duration(hours: 1),
        const Duration(hours: 2),
      ].indexed)
        {'datetime': slot(d), 'condition': 'sunny', 'temperature': 41.0 + i},
    ];
    final env = await _env(fake);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: buildCard({
            'type': 'custom:nspanel-weather-card',
            'entity': 'weather.home',
            'forecast_type': 'hourly',
            'height': 300,
          }, env),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('41'), findsNothing, reason: 'three hours ago');
    expect(find.text('42'), findsOneWidget);
    expect(find.text('43'), findsOneWidget);

    // nothing new from HA; the hour ends, and the card moves on by itself
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 800)),
    );
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('42'), findsNothing);
    expect(find.text('43'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    unawaited(env.conn.dispose());
  });

  testWidgets('a reconnect takes the forecast subscription again', (
    tester,
  ) async {
    final fake = FakeHa({
      'weather.home': st('weather.home', 'cloudy', {'temperature': 10.0}),
    })..forecast = [];
    final env = await _env(fake);
    int subs() => fake.sent
        .where((m) => m['type'] == 'weather/subscribe_forecast')
        .length;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: buildCard({
            'type': 'custom:nspanel-weather-card',
            'entity': 'weather.home',
          }, env),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 50));
    expect(subs(), 1);
    env.conn.status.value = HaStatus.connecting;
    env.conn.status.value = HaStatus.online;
    await tester.pump(const Duration(milliseconds: 50));
    expect(subs(), 2, reason: 'the old one went with the socket');
    await tester.pumpWidget(const SizedBox());
    unawaited(env.conn.dispose());
  });

  // cards repo issue 19: a sensor of your own shows the temperature
  testWidgets('show_current false leaves the title and the forecast', (
    tester,
  ) async {
    final fake = FakeHa({
      'weather.home': st('weather.home', 'cloudy', {
        'friendly_name': 'Home',
        'temperature': 30.0,
        'temperature_unit': '°C',
        'humidity': 64,
        'forecast': _forecast,
      }),
    });
    final env = await _env(fake);
    Future<void> show(Map<String, dynamic> extra) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                buildCard({
                  'type': 'custom:nspanel-weather-card',
                  'entity': 'weather.home',
                  'forecast_type': 'hourly',
                  ...extra,
                }, env),
              ],
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 50));
      expect(tester.takeException(), isNull);
    }

    await show({'show_current': false, 'height': 160});
    expect(find.byType(BigValue), findsNothing);
    expect(find.textContaining('64%'), findsNothing);
    expect(find.text('Home'), findsOneWidget);
    expect(find.text('12'), findsWidgets, reason: 'the forecast');

    // and HA's own card says the same thing the same way
    await show({
      'type': 'weather-forecast',
      'show_current': false,
      'height': 160,
    });
    expect(find.byType(BigValue), findsNothing);
    expect(find.text('12'), findsWidgets);

    await show({'height': 300}); // the test font is taller than Roboto
    expect(find.byType(BigValue), findsOneWidget);
    expect(find.textContaining('64%'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    unawaited(env.conn.dispose());
  });

  // issue #16: style pro showed weekdays in hourly mode
  testWidgets('style pro labels an hourly forecast with the hour', (
    tester,
  ) async {
    // temperatures above 23, so no "12°" can pass for the hour 12 in
    // whatever timezone the test runs (CI is UTC)
    final forecast = [
      for (final (i, f) in _forecast.indexed)
        {...f, 'temperature': 31.0 + i, 'templow': null},
    ];
    final fake = FakeHa({
      'weather.home': st('weather.home', 'cloudy', {
        'friendly_name': 'Home',
        'temperature': 30.0,
        'temperature_unit': '°C',
        'forecast': forecast,
      }),
    });
    final env = await _env(fake);
    Future<void> show(Map<String, dynamic> c) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(width: 480, height: 480, child: buildCard(c, env)),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }

    String hourOf(Map f) =>
        DateTime.parse(f['datetime'] as String)
            .toLocal()
            .hour
            .toString()
            .padLeft(2, '0');
    const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    final day =
        days[DateTime.parse(_forecast[0]['datetime'] as String)
                .toLocal()
                .weekday -
            1];

    await show({
      'type': 'custom:nspanel-weather-card',
      'entity': 'weather.home',
      'style': 'pro',
      'forecast_type': 'hourly',
    });
    expect(tester.takeException(), isNull);
    for (final f in forecast) {
      expect(find.text(hourOf(f)), findsOneWidget);
    }
    expect(find.text(day), findsNothing);

    // daily stays on weekdays
    await show({
      'type': 'custom:nspanel-weather-card',
      'entity': 'weather.home',
      'style': 'pro',
    });
    expect(find.text(day), findsWidgets);
    expect(find.text(hourOf(forecast[1])), findsNothing);

    await tester.pumpWidget(const SizedBox());
    unawaited(env.conn.dispose());
  });

  testWidgets('the screensaver weather: now, and today', (tester) async {
    final fake = FakeHa({
      'weather.home': st('weather.home', 'rainy', {
        'temperature': 11.6,
        'temperature_unit': '°C',
        'forecast': [_forecast[1]..['templow'] = 9.0],
      }),
    });
    final env = await _env(fake);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SaverWeather(entity: 'weather.home', env: env),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('12°  Rainy'), findsOneWidget);
    expect(find.text('12° / 9° · 80% · 1.2mm rain'), findsOneWidget);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SaverWeather(entity: 'weather.home', env: env, forecast: false),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('12°  Rainy'), findsOneWidget);
    expect(find.textContaining('rain'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    unawaited(env.conn.dispose());
  });
}
