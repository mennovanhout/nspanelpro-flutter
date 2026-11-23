import 'package:flutter_test/flutter_test.dart';
import 'package:nspanel_app/config/settings.dart';

void main() {
  group('the dashboard field takes whatever the address bar showed', () {
    final n = Settings.normaliseDashboard;

    test('a bare url_path', () => expect(n('dining-area'), 'dining-area'));
    test('with the view index HA appends', () => expect(n('/dining-area/0'), 'dining-area'));
    test('with a named view', () => expect(n('dining-area/kitchen'), 'dining-area'));
    test('the whole URL', () => expect(n('http://10.234.50.2:8123/dining-area/0'), 'dining-area'));
    test('whitespace and stray slashes', () => expect(n('  //dining-area/ '), 'dining-area'));
    test('empty means the default dashboard', () => expect(n(''), ''));
    test('the default dashboard by its own URL', () => expect(n('/lovelace/0'), ''));
  });

  test('wsUri is derived from the base URL', () {
    expect(Settings(url: 'http://10.0.0.2:8123', token: 't').wsUri.toString(),
        'ws://10.0.0.2:8123/api/websocket');
    expect(Settings(url: 'https://ha.example.com', token: 't').wsUri.toString(),
        'wss://ha.example.com/api/websocket');
    expect(Settings(url: '10.0.0.2:8123', token: 't').wsUri.toString(), 'ws://10.0.0.2:8123/api/websocket');
  });

  test('relative entity pictures resolve against HA', () {
    final s = Settings(url: 'http://10.0.0.2:8123', token: 't');
    expect(s.resolve('/api/media_player_proxy/x?token=1'), 'http://10.0.0.2:8123/api/media_player_proxy/x?token=1');
    expect(s.resolve('https://cdn.example.com/a.jpg'), 'https://cdn.example.com/a.jpg');
  });

  group('the voice block in setup.json', () {
    final current = Settings(url: 'http://ha:8123', token: 't', name: 'Dining');

    test('read in full', () {
      final s = Settings.fromSetup({
        'voice': {
          'enabled': true,
          'wake_word': '/local/wakewords/hey_sammy.json',
          'pipeline': ' sammy ',
          'status_entity': 'input_select.sammy_status',
          'cutoff': 0.95,
          'sounds': false,
        },
      }, current)!;
      expect(s.voiceEnabled, isTrue);
      expect(s.voiceWakeWord, '/local/wakewords/hey_sammy.json');
      expect(s.voicePipeline, 'sammy');
      expect(s.voiceStatusEntity, 'input_select.sammy_status');
      expect(s.voiceCutoff, 0.95);
      expect(s.voiceSounds, isFalse);
      expect(s.name, 'Dining', reason: 'a partial file keeps the rest');
      expect(s.token, 't');
    });

    test(
      'defaults: on, no wake word, preferred pipeline, no status entity',
      () {
        final s = Settings.fromSetup({'voice': <String, dynamic>{}}, current)!;
        expect(s.voiceEnabled, isTrue);
        expect(s.voiceWakeWord, '');
        expect(s.voicePipeline, '');
        expect(s.voiceStatusEntity, '');
        expect(s.voiceCutoff, isNull);
        expect(s.voiceSounds, isTrue);
      },
    );

    test('kept when the file does not mention it, cleared by null', () {
      final on = Settings(url: 'u', token: 't', voice: {'enabled': true});
      expect(Settings.fromSetup({'name': 'x'}, on)!.voiceEnabled, isTrue);
      expect(Settings.fromSetup({'voice': null}, on)!.voiceEnabled, isFalse);
      expect(
        Settings.fromSetup({
          'voice': {'enabled': false},
        }, on)!.voiceEnabled,
        isFalse,
      );
      expect(current.voiceEnabled, isFalse, reason: 'no block, no microphone');
    });

    test('no url or token anywhere is no settings', () {
      expect(Settings.fromSetup({'voice': {}}, null), isNull);
    });
  });

  test('the volume mix: defaults, setup.json, clamped to 0-100', () {
    final none = Settings(url: 'u', token: 't');
    expect(none.notificationVolume, 100);
    expect(none.speechVolume, 100);
    expect(none.assistantVolume, 70, reason: 'the plings sit under speech');

    final s = Settings.fromSetup({
      'volumes': {'notifications': 40, 'speech': 150, 'assistant': -3},
    }, none)!;
    expect(s.notificationVolume, 40);
    expect(s.speechVolume, 100);
    expect(s.assistantVolume, 0);
    expect(
      Settings.fromSetup({'name': 'x'}, s)!.notificationVolume,
      40,
      reason: 'a partial file keeps the mix',
    );
  });
}
