import 'package:flutter_test/flutter_test.dart';
import 'package:nspanel_app/config/settings.dart';
import 'package:nspanel_app/voice/catalog.dart';

Settings _with(Map<String, dynamic>? voice) =>
    Settings(url: 'http://ha:8123', token: 't', voice: voice);

void main() {
  const sammy = '/local/wakewords/hey_sammy.json';
  const nabu =
      'https://raw.githubusercontent.com/esphome/micro-wake-word-models/main/models/v2/okay_nabu.json';

  test('names from the file: hey_sammy.json is Hey Sammy', () {
    expect(wakeWordName(sammy), 'Hey Sammy');
    expect(wakeWordName('http://x/local/ok-computer.json'), 'Ok Computer');
  });

  test('options: off, your own first, then ESPHome\'s', () {
    final s = _with({
      'wake_word': sammy,
      'wake_words': ['/local/wakewords/hey_panel.json'],
    });
    expect(wakeWordOptions(s), [
      'Off',
      'Hey Sammy',
      'Hey Panel',
      'Okay Nabu',
      'Hey Jarvis',
      'Hey Mycroft',
      'Alexa',
    ]);
    expect(wakeWordLabel(s), 'Hey Sammy');
    expect(wakeWordLabel(_with(null)), 'Off');
    expect(wakeWordLabel(_with({'wake_word': nabu})), 'Okay Nabu');
  });

  test('picking another keeps your own model on the list', () {
    final s = _with({'wake_word': sammy, 'pipeline': 'p'});
    final v = voiceWithWakeWord(s, 'Okay Nabu')!;
    expect(v['wake_word'], nabu);
    expect(v['wake_words'], [sammy]);
    expect(v['pipeline'], 'p', reason: 'the rest of the block stays');

    final after = _with(v);
    expect(wakeWordLabel(after), 'Okay Nabu');
    expect(wakeWordOptions(after), contains('Hey Sammy'));
    expect(voiceWithWakeWord(after, 'Hey Sammy')!['wake_word'], sammy);
    expect(voiceWithWakeWord(after, 'Off')!['wake_word'], '');
    expect(voiceWithWakeWord(after, 'Hey Nobody'), isNull);
  });

  test('a model of your own named like a built-in one stays apart', () {
    final s = _with({'wake_word': '/local/wakewords/alexa.json'});
    expect(wakeWordOptions(s), containsAllInOrder(['Alexa', 'Alexa 2']));
    expect(wakeWordLabel(s), 'Alexa');
  });

  test('one cache folder per model', () {
    expect(wakeWordCacheName(nabu), isNot(wakeWordCacheName(sammy)));
    expect(wakeWordCacheName(sammy), 'local_wakewords_hey_sammy_json');
  });
}
