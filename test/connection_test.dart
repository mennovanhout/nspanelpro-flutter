import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nspanel_app/ha/connection.dart';
import 'package:nspanel_app/ha/states.dart';
import 'package:nspanel_app/ha/transport.dart';

/// A fake Home Assistant speaking the real websocket protocol - the same
/// shape as dev/kiosk-mock.js in the cards repo. Service calls mutate its
/// house and echo back a state_changed, so the round trip is real.
class FakeHa implements HaTransport {
  FakeHa(
    this.states, {
    this.acceptToken = 'good',
    this.systemLanguage = 'en',
    this.userLanguage,
    this.userData = true,
  }) {
    scheduleMicrotask(
      () => _emit({'type': 'auth_required', 'ha_version': 'test'}),
    );
  }

  final Map<String, Map<String, dynamic>> states;
  final String acceptToken;

  /// get_config's language, and the profile's (null = never picked, as HA
  /// keeps it). [userData] false is an HA without frontend user data.
  final String systemLanguage;
  String? userLanguage;
  final bool userData;
  int? _userDataSub;

  /// camera/stream: refused (unknown_command) while both are unset, the URL
  /// when [streamUrl] is set, and never answered while [streamHangs].
  String? streamUrl;
  bool streamHangs = false;

  /// auth/current_user: the id of the token's user.
  String currentUserId = 'panel-user';

  /// render_template: what HA would make of a template. Null renders it as
  /// written. [renderTemplateIds] are the live subscriptions, for [rerender].
  String Function(String template)? renderTemplate;
  final renderTemplateIds = <int, String>{};

  /// calendar/event/subscribe: refused (an older core) while null, else the
  /// events per calendar; [pushCalendar] sends them again, as HA does when a
  /// calendar changes. [calendarSubs] are the live subscriptions.
  Map<String, List<Map<String, dynamic>>>? calendarEvents;
  final calendarSubs = <int, String>{};

  /// weather/subscribe_forecast: refused (an older core) while null, else
  /// this list for any weather entity, sent once on subscribing.
  List<Map<String, dynamic>>? forecast;
  final _out = StreamController<String>();
  final calls = <String>[];
  final sent = <Map<String, dynamic>>[];
  final _subs = <int, String>{};
  bool closed = false;

  // ---- the voice pipeline (assist_pipeline/run) ----
  /// Every binary frame, handler byte included.
  final binary = <List<int>>[];

  /// Every assist_pipeline/run message.
  final runs = <Map<String, dynamic>>[];

  /// HA's VAD: after this many audio frames it says the speech ended.
  /// Null = it never does (the panel's safety timeout has to end it).
  int? vadAfterFrames;

  /// An error code the pipeline ends with after the speech, instead of an
  /// answer (`stt-no-text-recognized`, say).
  String? pipelineError;

  /// Whether the answer asks for a reply without a wake word.
  bool continueConversation = false;

  /// False: the answer has no speech, so no tts-end.
  bool speaks = true;

  /// A wake word another device has just claimed: a run carrying this
  /// `wake_word_phrase` is refused as HA does within its 2 s cooldown.
  String? claimedPhrase;
  int? _runId;
  int _runFrames = 0;

  @override
  Stream<String> get messages => _out.stream;

  void _emit(Map<String, dynamic> m) => _out.add(jsonEncode(m));

  void _event(String type, [Map<String, dynamic> data = const {}]) => _emit({
    'id': _runId,
    'type': 'event',
    'event': {'type': type, 'data': data, 'timestamp': 'now'},
  });

  @override
  void sendBytes(List<int> data) {
    binary.add(List.of(data));
    if (_runId == null || data.isEmpty || data.first != 7) return;
    if (data.length > 1) {
      _runFrames++;
      if (_runFrames == vadAfterFrames) _event('stt-vad-end');
      return;
    }
    // the handler byte alone: the panel is done talking
    final err = pipelineError;
    if (err != null) {
      _event('error', {'code': err, 'message': 'fake error $err'});
      _event('run-end');
      _runId = null;
      return;
    }
    _event('stt-end', {
      'stt_output': {'text': 'what time is it'},
    });
    _event('intent-start');
    _event('intent-end', {
      'intent_output': {
        'conversation_id': 'conv-${runs.length}',
        'continue_conversation': continueConversation,
        'response': {
          'speech': {
            'plain': {'speech': 'It is noon'},
          },
        },
      },
    });
    if (speaks) {
      _event('tts-start');
      _event('tts-end', {
        'tts_output': {
          'url': '/api/tts_proxy/x.mp3',
          'mime_type': 'audio/mpeg',
        },
      });
    }
    _event('run-end');
    _runId = null;
  }

  @override
  void send(String data) {
    final msg = (jsonDecode(data) as Map).cast<String, dynamic>();
    sent.add(msg);
    switch (msg['type']) {
      case 'assist_pipeline/run':
        runs.add(msg);
        _runId = msg['id'] as int;
        _runFrames = 0;
        _emit({
          'id': msg['id'],
          'type': 'result',
          'success': true,
          'result': null,
        });
        _event('run-start', {
          'pipeline': 'sammy',
          'language': 'en',
          'runner_data': {'stt_binary_handler_id': 7, 'timeout': 300},
        });
        final phrase = (msg['input'] as Map?)?['wake_word_phrase'];
        if (phrase != null && phrase == claimedPhrase) {
          _event('error', {
            'code': 'duplicate_wake_up_detected',
            'message': 'Duplicate wake-up detected for $phrase',
          });
          _event('run-end');
          _runId = null;
          return;
        }
        _event('stt-start');
      case 'auth':
        _emit(
          msg['access_token'] == acceptToken
              ? {'type': 'auth_ok', 'ha_version': 'test'}
              : {'type': 'auth_invalid', 'message': 'invalid access token'},
        );
      case 'get_states':
        _emit({
          'id': msg['id'],
          'type': 'result',
          'success': true,
          'result': states.values.toList(),
        });
      case 'subscribe_events':
        _subs[msg['id'] as int] = msg['event_type'] as String;
        _emit({
          'id': msg['id'],
          'type': 'result',
          'success': true,
          'result': null,
        });
      case 'unsubscribe_events':
        _subs.remove(msg['subscription']);
        renderTemplateIds.remove(msg['subscription']);
        calendarSubs.remove(msg['subscription']);
        _emit({
          'id': msg['id'],
          'type': 'result',
          'success': true,
          'result': null,
        });
      case 'call_service':
        calls.add(
          '${msg['domain']}.${msg['service']} ${jsonEncode(msg['service_data'])}',
        );
        final data =
            (msg['service_data'] as Map?)?.cast<String, dynamic>() ?? const {};
        final id = data['entity_id'] as String?;
        // an alarm panel that only takes 1234, so a refused call is testable
        if (msg['domain'] == 'alarm_control_panel' &&
            data['code'] != null &&
            data['code'] != '1234') {
          _emit({
            'id': msg['id'],
            'type': 'result',
            'success': false,
            'error': {
              'code': 'invalid_code',
              'message': 'Invalid alarm code provided',
            },
          });
          return;
        }
        _emit({
          'id': msg['id'],
          'type': 'result',
          'success': true,
          'result': null,
        });
        if (id != null && states[id] != null && msg['domain'] == 'light') {
          final s = states[id]!;
          if (msg['service'] == 'toggle') {
            s['state'] = s['state'] == 'on' ? 'off' : 'on';
          }
          if (msg['service'] == 'turn_on') {
            s['state'] = 'on';
            if (data['brightness_pct'] is num) {
              (s['attributes'] as Map)['brightness'] =
                  ((data['brightness_pct'] as num) * 2.55).round();
            }
          }
          push(id);
        }
        // switches and the like: turn_on / turn_off / toggle from any domain, a beat later
        if (id != null &&
            states[id] != null &&
            const [
              'homeassistant',
              'switch',
              'input_boolean',
              'fan',
            ].contains(msg['domain'])) {
          final s = states[id]!;
          if (msg['service'] == 'turn_on') s['state'] = 'on';
          if (msg['service'] == 'turn_off') s['state'] = 'off';
          if (msg['service'] == 'toggle') {
            s['state'] = s['state'] == 'on' ? 'off' : 'on';
          }
          Timer(const Duration(milliseconds: 50), () => push(id));
        }
        if (id != null &&
            states[id] != null &&
            msg['domain'] == 'alarm_control_panel') {
          final s = states[id]!;
          s['state'] = msg['service'] == 'alarm_disarm'
              ? 'disarmed'
              : (msg['service'] as String).replaceFirst('alarm_arm_', 'armed_');
          // a beat later, like a real alarm: the card's optimistic label is visible meanwhile
          Timer(const Duration(milliseconds: 50), () => push(id));
        }
      case 'auth/current_user':
        _emit({
          'id': msg['id'],
          'type': 'result',
          'success': true,
          'result': {'id': currentUserId, 'name': 'Panel', 'is_admin': false},
        });
      case 'get_config':
        _emit({
          'id': msg['id'],
          'type': 'result',
          'success': true,
          'result': {'language': systemLanguage, 'version': 'test'},
        });
      case 'frontend/subscribe_user_data' when userData:
        _userDataSub = msg['id'] as int;
        _emit({
          'id': msg['id'],
          'type': 'result',
          'success': true,
          'result': null,
        });
        _emitUserLanguage();
      case 'calendar/event/subscribe' when calendarEvents != null:
        final id = msg['id'] as int;
        calendarSubs[id] = msg['entity_id'] as String;
        _emit({'id': id, 'type': 'result', 'success': true, 'result': null});
        _emitCalendar(id);
      case 'weather/subscribe_forecast' when forecast != null:
        final id = msg['id'] as int;
        _emit({'id': id, 'type': 'result', 'success': true, 'result': null});
        _emit({
          'id': id,
          'type': 'event',
          'event': {'type': msg['forecast_type'], 'forecast': forecast},
        });
      case 'camera/stream' when streamHangs:
        break;
      case 'camera/stream' when streamUrl != null:
        _emit({
          'id': msg['id'],
          'type': 'result',
          'success': true,
          'result': {'url': streamUrl},
        });
      case 'render_template':
        final id = msg['id'] as int;
        final tpl = msg['template'] as String;
        renderTemplateIds[id] = tpl;
        _emit({'id': id, 'type': 'result', 'success': true, 'result': null});
        _emit({
          'id': id,
          'type': 'event',
          'event': {
            'result': renderTemplate?.call(tpl) ?? tpl,
            'listeners': {},
          },
        });
      case 'lovelace/config':
        _emit({
          'id': msg['id'],
          'type': 'result',
          'success': true,
          'result': {
            'views': [
              {
                'cards': [
                  {'type': 'custom:nspanel-light-card', 'entity': 'light.a'},
                ],
              },
            ],
          },
        });
      default:
        _emit({
          'id': msg['id'],
          'type': 'result',
          'success': false,
          'error': {
            'code': 'unknown_command',
            'message': 'fake does not implement ${msg['type']}',
          },
        });
    }
  }

  /// An entity a template reads changed: HA sends every rendering again.
  void rerender() {
    for (final e in renderTemplateIds.entries) {
      _emit({
        'id': e.key,
        'type': 'event',
        'event': {
          'result': renderTemplate?.call(e.value) ?? e.value,
          'listeners': {},
        },
      });
    }
  }

  void _emitCalendar(int id) {
    _emit({
      'id': id,
      'type': 'event',
      'event': {'events': calendarEvents?[calendarSubs[id]] ?? const []},
    });
  }

  /// A calendar changed: HA sends its whole window again.
  void pushCalendar(String entity) {
    for (final e in calendarSubs.entries) {
      if (e.value == entity) _emitCalendar(e.key);
    }
  }

  /// The user picks a language in their HA profile.
  void setUserLanguage(String? code) {
    userLanguage = code;
    _emitUserLanguage();
  }

  void _emitUserLanguage() {
    final id = _userDataSub;
    if (id == null) return;
    _emit({
      'id': id,
      'type': 'event',
      'event': {
        'value': userLanguage == null
            ? null
            : {'language': userLanguage, 'number_format': 'language'},
      },
    });
  }

  void push(String id) {
    for (final e in _subs.entries) {
      if (e.value != 'state_changed') continue;
      _emit({
        'id': e.key,
        'type': 'event',
        'event': {
          'event_type': 'state_changed',
          'data': {'entity_id': id, 'new_state': states[id], 'old_state': null},
        },
      });
    }
  }

  @override
  Future<void> close() async {
    closed = true;
    await _out.close();
  }
}

Map<String, dynamic> st(
  String id,
  String state, [
  Map<String, dynamic>? attrs,
]) => {'entity_id': id, 'state': state, 'attributes': attrs ?? {}};

void main() {
  late FakeHa fake;
  late HaStates states;
  late HaConnection conn;

  setUp(() {
    fake = FakeHa({
      'light.a': st('light.a', 'on', {'friendly_name': 'A', 'brightness': 173}),
      'sensor.t': st('sensor.t', '21.4', {'unit_of_measurement': '°C'}),
    });
    states = HaStates();
    conn = HaConnection(
      transportFactory: () async => fake,
      token: 'good',
      states: states,
    );
  });

  tearDown(() => conn.dispose());

  test('auths, seeds every state, and reports online', () async {
    final ready = Completer<void>();
    conn.onReady = ready.complete;
    await conn.start();
    await ready.future.timeout(const Duration(seconds: 2));

    expect(conn.status.value, HaStatus.online);
    expect(states.get('light.a')?.isOn, isTrue);
    expect(states.get('sensor.t')?.numeric, 21.4);
    expect(fake.sent.first['type'], 'auth');
    expect(
      fake.sent
          .where((m) => m['type'] == 'subscribe_events')
          .single['event_type'],
      'state_changed',
    );
  });

  test(
    'a service call round-trips as a state_changed into the entity notifier',
    () async {
      final ready = Completer<void>();
      conn.onReady = ready.complete;
      await conn.start();
      await ready.future;

      final seen = <String>[];
      states
          .listen('light.a')
          .addListener(() => seen.add(states.get('light.a')!.state));

      await conn.callService('light', 'toggle', {'entity_id': 'light.a'});
      await pumpEventQueue();
      expect(fake.calls, ['light.toggle {"entity_id":"light.a"}']);
      expect(seen, ['off']);
      expect(states.get('light.a')?.isOn, isFalse);

      await conn.callService('light', 'turn_on', {
        'entity_id': 'light.a',
        'brightness_pct': 40,
      });
      await pumpEventQueue();
      expect(states.get('light.a')?.numAttr('brightness'), 102);
    },
  );

  test('an untouched entity never notifies', () async {
    final ready = Completer<void>();
    conn.onReady = ready.complete;
    await conn.start();
    await ready.future;

    var sensorNotified = 0;
    states.listen('sensor.t').addListener(() => sensorNotified++);
    await conn.callService('light', 'toggle', {'entity_id': 'light.a'});
    await pumpEventQueue();
    expect(sensorNotified, 0);
  });

  test('fetches the lovelace config', () async {
    final ready = Completer<void>();
    conn.onReady = ready.complete;
    await conn.start();
    await ready.future;

    final cfg = await conn.fetchLovelace('');
    expect((cfg['views'] as List).length, 1);
    final req = fake.sent.firstWhere((m) => m['type'] == 'lovelace/config');
    expect(req['url_path'], isNull);
  });

  test(
    'each connection is a new generation, and onReady runs on every one',
    () async {
      var fake = FakeHa({'light.a': st('light.a', 'on', {})});
      final states = HaStates();
      var readies = 0;
      final conn = HaConnection(
        transportFactory: () async => fake,
        token: 'good',
        states: states,
      );
      conn.onReady = () => readies++;
      await conn.start();
      await pumpEventQueue();
      expect(conn.generation, 1);
      expect(readies, 1);
      // HA goes away and comes back: a fresh transport, a fresh generation
      final old = fake;
      fake = FakeHa({'light.a': st('light.a', 'on', {})});
      await old.close();
      await Future<void>.delayed(const Duration(milliseconds: 1200));
      await pumpEventQueue();
      expect(conn.generation, 2);
      expect(readies, 2);
      expect(
        fake.sent
            .where((m) => m['type'] == 'subscribe_events')
            .single['event_type'],
        'state_changed',
        reason: 'the new socket has to be subscribed again',
      );
      unawaited(conn.dispose());
    },
  );

  test('a subscription can be released', () async {
    final ready = Completer<void>();
    conn.onReady = ready.complete;
    await conn.start();
    await ready.future;

    final unsub = await conn.subscribe({
      'type': 'subscribe_events',
      'event_type': 'lovelace_updated',
    }, (_) {});
    await unsub();
    expect(fake.sent.any((m) => m['type'] == 'unsubscribe_events'), isTrue);
  });

  test(
    'binary frames carry the handler id first, and not while offline',
    () async {
      conn.sendBinary(7, [1, 2]);
      final ready = Completer<void>();
      conn.onReady = ready.complete;
      await conn.start();
      await ready.future;
      expect(fake.binary, isEmpty, reason: 'nothing before auth');

      conn.sendBinary(7, [1, 2, 3]);
      conn.sendBinary(7, const []);
      expect(fake.binary, [
        [7, 1, 2, 3],
        [7],
      ]);
    },
  );

  test('a rejected token is reported and not retried', () async {
    final bad = HaConnection(
      transportFactory: () async => FakeHa({}, acceptToken: 'other'),
      token: 'good',
      states: HaStates(),
    );
    await bad.start();
    await pumpEventQueue();
    expect(bad.status.value, HaStatus.authFailed);
    await bad.dispose();
  });
}
