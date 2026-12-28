import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../l10n/strings.dart';

/// Where Home Assistant is and how to prove who we are. Stored on the panel
/// and nowhere else.
class Settings {
  Settings({
    required this.url,
    required this.token,
    this.dashboard = '',
    this.cachedConfig,
    this.screensaver,
    this.mqtt,
    this.name = 'NSPanel',
    this.ttsEngine = '',
    this.feedback,
    this.overrides,
    this.brightness,
    this.voice,
    this.volumes,
    int textSize = 100,
    this.language = '',
    this.haLanguage = '',
    int returnAfter = 0,
    int popupTimeout = 30,
  }) {
    this.textSize = textSize;
    this.returnAfter = returnAfter;
    this.popupTimeout = popupTimeout;
  }

  String url;
  String token;

  /// Panel-level screensaver settings from setup.json; a dashboard card
  /// overrides them when present.
  Map<String, dynamic>? screensaver;

  /// {host, port, username, password}. Null = no MQTT, no HA device.
  Map<String, dynamic>? mqtt;

  /// What the device is called in Home Assistant.
  String name;

  /// e.g. tts.google_en_com; empty = whichever engine HA lists first.
  String ttsEngine;

  /// Touch feedback: {sound: true, vibrate: true, volume: 0.5}. Null = all on.
  Map<String, dynamic>? feedback;

  /// Screensaver keys changed from Home Assistant's device page - `after`,
  /// `sleep`, `sleep_after`, `proximity_delta` - which win over the dashboard
  /// card. Null or empty: the dashboard card as it is.
  Map<String, dynamic>? overrides;

  /// Auto brightness: {auto, min, max, daylight_lux}. Also under `brightness`
  /// in setup.json.
  Map<String, dynamic>? brightness;

  bool get autoBrightness =>
      brightness?['auto'] is bool ? brightness!['auto'] as bool : false;
  int get brightnessMin =>
      ((brightness?['min'] as num?)?.toInt() ?? 20).clamp(0, 255);
  int get brightnessMax =>
      ((brightness?['max'] as num?)?.toInt() ?? 255).clamp(0, 255);
  double get brightnessDaylight =>
      ((brightness?['daylight_lux'] as num?)?.toDouble() ?? 500).clamp(
        10,
        100000,
      );

  /// Voice: {enabled, wake_word, pipeline, status_entity, cutoff, sounds}.
  /// Null = no microphone at all. Also under `voice` in setup.json.
  Map<String, dynamic>? voice;

  /// The mix, in percent of the speaker's volume: {notifications, speech,
  /// assistant}. Also under `volumes` in setup.json.
  Map<String, dynamic>? volumes;

  int _volume(String key, int fallback) =>
      ((volumes?[key] as num?)?.round() ?? fallback).clamp(0, 100);

  /// Built-in sounds and audio files: the notify entity, the alarm card.
  int get notificationVolume => _volume('notifications', 100);

  /// Spoken words: announcements and the assistant's answers.
  int get speechVolume => _volume('speech', 100);

  /// The assistant's own sounds: the listening pling, "got it", the oops.
  int get assistantVolume => _volume('assistant', 70);

  /// On when there is a voice block that does not say `enabled: false`.
  bool get voiceEnabled => voice != null && voice!['enabled'] != false;

  /// URL of the microWakeWord JSON, usually `/local/wakewords/x.json` on HA;
  /// empty = no wake word, only the button on HA's device page.
  String get voiceWakeWord => voice?['wake_word']?.toString().trim() ?? '';

  /// More wake word JSONs for the select on the device page.
  List<String> get voiceWakeWords => [
    for (final u in (voice?['wake_words'] as List?) ?? const [])
      if (u.toString().trim().isNotEmpty) u.toString().trim(),
  ];

  /// An Assist pipeline id; empty = HA's preferred pipeline.
  String get voicePipeline => voice?['pipeline']?.toString().trim() ?? '';

  /// An input_select with the options idle/listening/thinking/responding
  /// that the panel keeps up to date; empty = none.
  String get voiceStatusEntity =>
      voice?['status_entity']?.toString().trim() ?? '';

  /// Overrides the model's own probability_cutoff, for tuning.
  double? get voiceCutoff => (voice?['cutoff'] as num?)?.toDouble();

  /// The assistant's name on the voice overlay ("Sammy AI"); empty is
  /// "Assist".
  String get voiceName => voice?['name']?.toString().trim() ?? '';

  /// The listening chime and the error buzz.
  bool get voiceSounds =>
      voice?['sounds'] is bool ? voice!['sounds'] as bool : true;

  bool get touchSound =>
      feedback?['sound'] is bool ? feedback!['sound'] as bool : true;
  bool get touchVibrate =>
      feedback?['vibrate'] is bool ? feedback!['vibrate'] as bool : true;
  double get touchVolume =>
      ((feedback?['volume'] as num?)?.toDouble() ?? 0.5).clamp(0.0, 1.0);

  String get mqttHost => mqtt?['host']?.toString().trim() ?? '';
  int get mqttPort => (mqtt?['port'] as num?)?.toInt() ?? 1883;
  String? get mqttUser => (mqtt?['username']?.toString().trim().isEmpty ?? true)
      ? null
      : mqtt!['username'].toString().trim();
  String? get mqttPass => (mqtt?['password']?.toString().isEmpty ?? true)
      ? null
      : mqtt!['password'].toString();
  bool get hasMqtt => mqttHost.isNotEmpty;

  /// As the setup screen shows it. The port has to be in there, because that
  /// one field is all the screen saves.
  String get mqttAddress =>
      mqttPort == 1883 ? mqttHost : '$mqttHost:$mqttPort';

  /// Everything but the screensaver's text, in percent of the normal size.
  int get textSize => _textSize;
  set textSize(int v) => _textSize = v.clamp(minTextSize, maxTextSize);
  int _textSize = 100;
  static const minTextSize = 80, maxTextSize = 140;

  /// The panel's language: `en`, `nl`, `de`, `cs`, or empty to follow Home
  /// Assistant. Panel-only, like the text size; the select on the device
  /// page and setup.json's `language` set it.
  String language;

  /// The language Home Assistant last said it speaks, kept so the panel
  /// starts in it before the websocket is up.
  String haLanguage;

  /// The language to draw in now: the panel's own, else HA's, else English.
  Lang get lang => langFromCode(language) ?? langFromCode(haLanguage) ?? Lang.en;

  /// Seconds another app may have the screen before this one comes back in
  /// front; 0 is never. Panel-only, like the text size.
  int get returnAfter => _returnAfter;
  set returnAfter(int v) => _returnAfter = v.clamp(0, maxReturnAfter);
  int _returnAfter = 0;
  static const maxReturnAfter = 3600;

  /// Seconds untouched before a long-press page closes itself; 0 is never.
  int get popupTimeout => _popupTimeout;
  set popupTimeout(int v) => _popupTimeout = v.clamp(0, maxPopupTimeout);
  int _popupTimeout = 30;
  static const maxPopupTimeout = 600;

  /// Lovelace url_path of the dashboard to render; empty = the default one.
  String dashboard;

  /// The last dashboard config we fetched, so the panel has something to
  /// draw before HA answers - and something to draw when it does not.
  String? cachedConfig;

  static const _kUrl = 'url';
  static const _kToken = 'token';
  static const _kDash = 'dashboard';
  static const _kCache = 'cached_config';
  static const _kSaver = 'screensaver';
  static const _kMqtt = 'mqtt';
  static const _kName = 'name';
  static const _kTts = 'tts_engine';
  static const _kFeedback = 'feedback';
  static const _kOverrides = 'overrides';
  static const _kBrightness = 'brightness';
  static const _kVoice = 'voice';
  static const _kVolumes = 'volumes';
  static const _kTextSize = 'text_size';
  static const _kLanguage = 'language';
  static const _kHaLanguage = 'ha_language';
  static const _kReturnAfter = 'return_after';
  static const _kPopupTimeout = 'popup_timeout';

  /// `nl`, `NL`, `nl-BE` -> `nl`; `auto`, empty, or a language the panel
  /// does not speak -> empty, which follows Home Assistant.
  static String _languageSetting(String? v) => langFromCode(v)?.name ?? '';

  static Map<String, dynamic>? _map(SharedPreferences p, String key) {
    final raw = p.getString(key);
    if (raw == null) return null;
    try {
      return (jsonDecode(raw) as Map).cast<String, dynamic>();
    } catch (_) {
      return null;
    }
  }

  /// Provisioning without a keyboard.
  ///
  /// A wall panel has no comfortable way to type a 180-character token. So on
  /// every launch the app looks for `setup.json` in its own external files
  /// directory - writable with a plain `adb push`, no storage permission - and
  /// if it is there, takes `url`, `token` and `dashboard` from it, saves them,
  /// and deletes the file. The token is on the panel's flash for exactly as
  /// long as it takes to read it once.
  ///
  ///   adb push setup.json /sdcard/Android/data/nl.mennovanhout.nspanel/files/setup.json
  static Future<bool> consumeSetupFile() async {
    try {
      final dir = await getExternalStorageDirectory();
      if (dir == null) return false;
      final f = File('${dir.path}${Platform.pathSeparator}setup.json');
      if (!await f.exists()) return false;
      final j = jsonDecode(await f.readAsString());
      await f.delete();
      if (j is! Map) return false;
      final s = fromSetup(j.cast<String, dynamic>(), await load());
      if (s == null) return false;
      await s.save();
      return true;
    } catch (e) {
      debugPrint('setup.json: $e');
      return false;
    }
  }

  /// setup.json on top of what the panel has. Partial: only the keys present
  /// are changed, so a file with just `screensaver` in it adjusts the
  /// screensaver and touches nothing else. Null without a url and a token.
  static Settings? fromSetup(Map<String, dynamic> j, Settings? current) {
    final url = j['url']?.toString().trim() ?? current?.url ?? '';
    final token = j['token']?.toString().trim() ?? current?.token ?? '';
    if (url.isEmpty || token.isEmpty) return null;
    return Settings(
      url: url,
      token: token,
      dashboard: j.containsKey('dashboard')
          ? (j['dashboard']?.toString().trim() ?? '')
          : (current?.dashboard ?? ''),
      cachedConfig: current?.cachedConfig,
      screensaver: j.containsKey('screensaver')
          ? (j['screensaver'] is Map
                ? (j['screensaver'] as Map).cast<String, dynamic>()
                : null)
          : current?.screensaver,
      mqtt: j.containsKey('mqtt')
          ? (j['mqtt'] is Map
                ? (j['mqtt'] as Map).cast<String, dynamic>()
                : null)
          : current?.mqtt,
      name: j['name']?.toString().trim() ?? current?.name ?? 'NSPanel',
      ttsEngine: j['tts_engine']?.toString().trim() ?? current?.ttsEngine ?? '',
      feedback: j.containsKey('feedback')
          ? (j['feedback'] is Map
                ? (j['feedback'] as Map).cast<String, dynamic>()
                : null)
          : current?.feedback,
      overrides: current?.overrides,
      brightness: j.containsKey('brightness')
          ? (j['brightness'] is Map
                ? (j['brightness'] as Map).cast<String, dynamic>()
                : null)
          : current?.brightness,
      voice: j.containsKey('voice')
          ? (j['voice'] is Map
                ? (j['voice'] as Map).cast<String, dynamic>()
                : null)
          : current?.voice,
      volumes: j.containsKey('volumes')
          ? (j['volumes'] is Map
                ? (j['volumes'] as Map).cast<String, dynamic>()
                : null)
          : current?.volumes,
      textSize: (j['text_size'] as num?)?.toInt() ?? current?.textSize ?? 100,
      language: j.containsKey('language')
          ? _languageSetting(j['language']?.toString())
          : current?.language ?? '',
      haLanguage: current?.haLanguage ?? '',
      returnAfter:
          (j['return_after'] as num?)?.toInt() ?? current?.returnAfter ?? 0,
      popupTimeout:
          (j['popup_timeout'] as num?)?.toInt() ?? current?.popupTimeout ?? 30,
    );
  }

  static Future<Settings?> load() async {
    final p = await SharedPreferences.getInstance();
    final url = p.getString(_kUrl);
    final token = p.getString(_kToken);
    if (url == null || url.isEmpty || token == null || token.isEmpty) {
      return null;
    }
    return Settings(
      url: url,
      token: token,
      dashboard: p.getString(_kDash) ?? '',
      cachedConfig: p.getString(_kCache),
      screensaver: _map(p, _kSaver),
      mqtt: _map(p, _kMqtt),
      name: p.getString(_kName) ?? 'NSPanel',
      ttsEngine: p.getString(_kTts) ?? '',
      feedback: _map(p, _kFeedback),
      overrides: _map(p, _kOverrides),
      brightness: _map(p, _kBrightness),
      voice: _map(p, _kVoice),
      volumes: _map(p, _kVolumes),
      textSize: p.getInt(_kTextSize) ?? 100,
      language: p.getString(_kLanguage) ?? '',
      haLanguage: p.getString(_kHaLanguage) ?? '',
      returnAfter: p.getInt(_kReturnAfter) ?? 0,
      popupTimeout: p.getInt(_kPopupTimeout) ?? 30,
    );
  }

  Future<void> save() async {
    final p = await SharedPreferences.getInstance();
    await p.setString(_kUrl, url);
    await p.setString(_kToken, token);
    await p.setString(_kDash, dashboard);
    await p.setString(_kName, name);
    await p.setString(_kTts, ttsEngine);
    await p.setInt(_kTextSize, textSize);
    await p.setString(_kLanguage, language);
    await p.setString(_kHaLanguage, haLanguage);
    await p.setInt(_kReturnAfter, returnAfter);
    await p.setInt(_kPopupTimeout, popupTimeout);
    final maps = {
      _kSaver: screensaver,
      _kMqtt: mqtt,
      _kFeedback: feedback,
      _kOverrides: overrides,
      _kBrightness: brightness,
      _kVoice: voice,
      _kVolumes: volumes,
    };
    for (final e in maps.entries) {
      if (e.value == null) {
        await p.remove(e.key);
      } else {
        await p.setString(e.key, jsonEncode(e.value));
      }
    }
  }

  Future<void> cacheConfig(String json) async {
    cachedConfig = json;
    final p = await SharedPreferences.getInstance();
    await p.setString(_kCache, json);
  }

  static Future<void> clear() async {
    final p = await SharedPreferences.getInstance();
    await p.remove(_kUrl);
    await p.remove(_kToken);
    await p.remove(_kDash);
    await p.remove(_kCache);
    await p.remove(_kSaver);
    await p.remove(_kMqtt);
    await p.remove(_kName);
    await p.remove(_kTextSize);
    await p.remove(_kLanguage);
    await p.remove(_kHaLanguage);
    await p.remove(_kReturnAfter);
    await p.remove(_kPopupTimeout);
    await p.remove(_kTts);
    await p.remove(_kOverrides);
    await p.remove(_kBrightness);
    await p.remove(_kVoice);
    await p.remove(_kVolumes);
  }

  /// The dashboard's url_path, however it was typed. People paste what the
  /// address bar shows, and that is `/dining-area/0` - the view index on the
  /// end, a slash on the front, sometimes the whole URL. HA wants `dining-area`.
  String get dashboardPath => normaliseDashboard(dashboard);

  static String normaliseDashboard(String raw) {
    var s = raw.trim();
    if (s.contains('://')) {
      s = Uri.tryParse(s)?.path ?? s;
    }
    s = s.replaceAll(RegExp(r'^/+'), '');
    // drop a trailing view segment: "/0", "/kitchen", but not the dashboard itself
    final parts = s.split('/').where((p) => p.isNotEmpty).toList();
    if (parts.isEmpty) return '';
    if (parts.first == 'lovelace') return ''; // the default dashboard's own URL
    return parts.first;
  }

  Uri get base {
    var raw = url.trim();
    if (!raw.contains('://')) raw = 'http://$raw';
    return Uri.parse(raw);
  }

  Uri get wsUri {
    final b = base;
    return b.replace(
      scheme: b.scheme == 'https' ? 'wss' : 'ws',
      path: '/api/websocket',
    );
  }

  /// entity_picture and friends are relative to HA. Plain concatenation, not
  /// Uri.replace(path:), which would encode the `?` in
  /// `/api/media_player_proxy/x?token=…` and 404 every album cover.
  String resolve(String path) {
    if (!path.startsWith('/')) return path;
    final b = base;
    return '${b.scheme}://${b.authority}$path';
  }
}
