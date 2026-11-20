import '../config/settings.dart';

/// One wake word on the device page's select: what it shows, and the
/// microWakeWord JSON behind it.
class WakeWordChoice {
  const WakeWordChoice(this.label, this.url);
  final String label;
  final String url;
}

/// The select's first option: no wake word, only the Start conversation
/// button.
const wakeWordOff = 'Off';

const _esphome =
    'https://raw.githubusercontent.com/esphome/micro-wake-word-models/main/models/v2';

/// ESPHome's own microWakeWord models (Apache-2.0), fetched from GitHub when
/// picked - the ones Home Assistant's Voice PE ships with.
const esphomeWakeWords = [
  WakeWordChoice('Okay Nabu', '$_esphome/okay_nabu.json'),
  WakeWordChoice('Hey Jarvis', '$_esphome/hey_jarvis.json'),
  WakeWordChoice('Hey Mycroft', '$_esphome/hey_mycroft.json'),
  WakeWordChoice('Alexa', '$_esphome/alexa.json'),
];

bool _builtin(String url) => esphomeWakeWords.any((c) => c.url == url);

/// `/local/wakewords/hey_sammy.json` -> `Hey Sammy`.
String wakeWordName(String url) {
  final file = Uri.tryParse(url)?.pathSegments.lastOrNull ?? url;
  final base = file.replaceAll(RegExp(r'\.json$', caseSensitive: false), '');
  return base
      .split(RegExp(r'[_\-\s]+'))
      .where((w) => w.isNotEmpty)
      .map((w) => w[0].toUpperCase() + w.substring(1))
      .join(' ');
}

/// Your own models first (the current one and `wake_words` from
/// setup.json), then ESPHome's. Every label once.
List<WakeWordChoice> wakeWordChoices(Settings s) {
  final out = <WakeWordChoice>[];
  void add(String url, String label) {
    if (url.isEmpty || out.any((c) => c.url == url)) return;
    var name = label.isEmpty ? url : label;
    var n = 2;
    while (name == wakeWordOff || out.any((c) => c.label == name)) {
      name = '${label.isEmpty ? url : label} ${n++}';
    }
    out.add(WakeWordChoice(name, url));
  }

  for (final url in [s.voiceWakeWord, ...s.voiceWakeWords]) {
    if (!_builtin(url)) add(url, wakeWordName(url));
  }
  for (final c in esphomeWakeWords) {
    add(c.url, c.label);
  }
  return out;
}

/// The select's options.
List<String> wakeWordOptions(Settings s) => [
  wakeWordOff,
  for (final c in wakeWordChoices(s)) c.label,
];

/// What the select shows for the current wake word.
String wakeWordLabel(Settings s) {
  final url = s.voiceWakeWord;
  if (url.isEmpty) return wakeWordOff;
  for (final c in wakeWordChoices(s)) {
    if (c.url == url) return c.label;
  }
  return wakeWordOff;
}

/// The voice block with [label] picked; null for a label the select does
/// not have. A model of your own that is picked away from stays in
/// `wake_words`, so it is still on the list.
Map<String, dynamic>? voiceWithWakeWord(Settings s, String label) {
  final String url;
  if (label == wakeWordOff) {
    url = '';
  } else {
    final c = wakeWordChoices(s).where((c) => c.label == label).firstOrNull;
    if (c == null) return null;
    url = c.url;
  }
  final old = s.voiceWakeWord;
  final keep = [...s.voiceWakeWords];
  if (old.isNotEmpty && !_builtin(old) && !keep.contains(old)) keep.add(old);
  return {
    ...?s.voice,
    'wake_word': url,
    if (keep.isNotEmpty) 'wake_words': keep,
  };
}

/// A folder name per model, so switching never mixes up their caches.
String wakeWordCacheName(String url) {
  final u = Uri.tryParse(url);
  final key = '${u?.host ?? ''}${u?.path ?? url}';
  final safe = key
      .replaceAll(RegExp(r'[^A-Za-z0-9]+'), '_')
      .replaceAll(RegExp(r'^_+|_+$'), '');
  return safe.length > 80 ? safe.substring(safe.length - 80) : safe;
}
