import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nspanel_app/cards/clock_card.dart';
import 'package:nspanel_app/cards/env.dart';
import 'package:nspanel_app/config/settings.dart';
import 'package:nspanel_app/ha/connection.dart';
import 'package:nspanel_app/ha/states.dart';
import 'package:nspanel_app/l10n/strings.dart';

import 'connection_test.dart' show FakeHa;

void main() {
  HaState weather(String state, Map<String, dynamic> attributes) =>
      HaState(entityId: 'weather.h', state: state, attributes: attributes);
  const now = {
    'temperature': -12.4,
    'temperature_unit': '°C',
    'wind_speed': 10,
    'wind_speed_unit': 'km/h',
  };

  Widget card(HaStates states, Map<String, dynamic> config, Strings strings) {
    final env = PanelEnv(
      states: states,
      conn: HaConnection(
        transportFactory: () async => FakeHa({}),
        token: 't',
        states: states,
      ),
      settings: Settings(url: 'http://x', token: 't'),
    );
    return L(
      strings: ValueNotifier(strings),
      child: MaterialApp(
        home: Scaffold(
          body: Column(children: [ClockCard(env: env, config: config)]),
        ),
      ),
    );
  }

  testWidgets('the weather beside the clock, in the panel\'s language', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(480, 480);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final states = HaStates()..update('weather.h', weather('partlycloudy', now));
    // a low card: the weather shrinks to fit instead of running off it
    final config = {'height': 144, 'weather_entity': 'weather.h', 'show_date': false};
    await tester.pumpWidget(card(states, config, Strings.cs));
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.text('-12°C'), findsOneWidget);
    expect(find.text('Polojasno'), findsOneWidget);
    expect(find.text('Vítr 10 km/h'), findsOneWidget);

    states.update('weather.h', weather('unavailable', const {}));
    await tester.pump();
    expect(find.text('Nedostupné'), findsOneWidget);
    expect(find.text('—'), findsOneWidget);
    expect(find.textContaining('Vítr'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
}
