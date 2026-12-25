import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nspanel_app/cards/env.dart';
import 'package:nspanel_app/cards/sensor_card.dart';
import 'package:nspanel_app/cards/sensors_card.dart';
import 'package:nspanel_app/config/settings.dart';
import 'package:nspanel_app/ha/connection.dart';
import 'package:nspanel_app/ha/states.dart';

import 'connection_test.dart' show FakeHa, st;

// Issue 21 in the cards repo: a temperature that is also the radiator's button.
void main() {
  late FakeHa fake;
  late PanelEnv env;

  Future<void> boot() async {
    fake = FakeHa({
      'sensor.attic': st('sensor.attic', '18.5', {
        'friendly_name': 'Attic',
        'unit_of_measurement': '°C',
      }),
      'sensor.hum': st('sensor.hum', '52', {'friendly_name': 'Humidity'}),
      'switch.radiator': st('switch.radiator', 'off', {}),
    });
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
    env = PanelEnv(
      states: states,
      conn: conn,
      settings: Settings(url: 'http://x', token: 't'),
    );
  }

  Widget host(Widget card) => MaterialApp(
    home: Scaffold(body: Column(children: [card])),
  );

  testWidgets(
    'sensors: an entry\'s tap_action wins, the card\'s covers the rest',
    (tester) async {
      await boot();
      await tester.pumpWidget(
        host(
          SensorsCard(
            env: env,
            config: {
              'type': 'custom:nspanel-sensors-card',
              'height': 180,
              'tap_action': {'action': 'toggle'},
              'entities': [
                {
                  'entity': 'sensor.attic',
                  'tap_action': {
                    'action': 'perform-action',
                    'perform_action': 'switch.toggle',
                    'target': {'entity_id': 'switch.radiator'},
                  },
                },
                'sensor.hum',
              ],
            },
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Attic'));
      await tester.tap(find.text('Humidity'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(fake.calls, [
        'switch.toggle {"entity_id":"switch.radiator"}',
        'homeassistant.toggle {"entity_id":"sensor.hum"}',
      ]);
    },
  );

  testWidgets('sensors: without a tap_action a tap sends nothing', (
    tester,
  ) async {
    await boot();
    await tester.pumpWidget(
      host(
        SensorsCard(
          env: env,
          config: {
            'type': 'custom:nspanel-sensors-card',
            'height': 180,
            'entities': [
              'sensor.attic',
              {
                'entity': 'sensor.hum',
                // more-info needs a browser; here it is nothing
                'tap_action': {'action': 'more-info'},
              },
            ],
          },
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.text('Attic'));
    await tester.tap(find.text('Humidity'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(fake.calls, isEmpty);
  });

  testWidgets('sensors: state_entity lights a reading while it is on', (
    tester,
  ) async {
    await boot();
    await tester.pumpWidget(
      host(
        SensorsCard(
          env: env,
          config: {
            'type': 'custom:nspanel-sensors-card',
            'height': 180,
            'accent': '#00ff00',
            'entities': [
              {
                'entity': 'sensor.attic',
                'state_entity': 'switch.radiator',
                'color': '#ffa500',
              },
              {'entity': 'sensor.hum', 'state_entity': 'switch.radiator'},
              // on, but nothing asked for it to light up
              {'entity': 'switch.radiator', 'name': 'Own', 'color': '#ffa500'},
            ],
          },
        ),
      ),
    );
    await tester.pump();
    Color? name(String text) =>
        tester.widget<Text>(find.text(text)).style?.color;
    final quiet = name('Own');
    expect(name('Attic'), quiet);
    expect(name('Humidity'), quiet);

    // only the switch changes, not the reading: the card has to listen to it
    env.states.update(
      'switch.radiator',
      const HaState(entityId: 'switch.radiator', state: 'on', attributes: {}),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(name('Attic'), const Color(0xFFFFA500));
    expect(name('Humidity'), const Color(0xFF00FF00));
    expect(name('Own'), quiet);
  });

  testWidgets('sensor: call-service with data on the card', (tester) async {
    await boot();
    await tester.pumpWidget(
      host(
        SensorCard(
          env: env,
          config: {
            'type': 'custom:nspanel-sensor-card',
            'entity': 'sensor.attic',
            'tap_action': {
              'action': 'call-service',
              'service': 'switch.turn_on',
              'service_data': {'entity_id': 'switch.radiator'},
            },
          },
        ),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Attic'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(fake.calls, ['switch.turn_on {"entity_id":"switch.radiator"}']);
  });
}
