import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../config/settings.dart';
import 'client.dart';

/// The panel as a Home Assistant device, over MQTT discovery.
///
/// One `device` block ties every entity to the same panel; each entity is a
/// retained config under `homeassistant/{component}/{id}/{object}/config`,
/// states are retained on `nspanel/{id}/{object}`, and commands arrive on
/// `nspanel/{id}/{object}/set`. Availability is a will, so HA marks the panel
/// unavailable the moment the socket drops.
///
/// Sensor traffic is rate-limited here, not at the source: the proximity
/// sensor runs at 10 Hz and nobody wants that on a broker.
/// What counts as "audio to play" rather than "words to speak".
bool isPlayable(String text) =>
    text.startsWith('http://') ||
    text.startsWith('https://') ||
    text.startsWith('/') ||
    text.startsWith('media-source://') ||
    text.startsWith('sound:');

class PanelBridge {
  PanelBridge({
    required this.mqtt,
    required this.deviceId,
    required this.name,
    required this.version,
    this.presenceDelta = 12,
    this.onBrightness,
    this.onVolume,
    this.onScreensaver,
    this.onPage,
    this.onSay,
    this.onPlay,
    this.onStop,
    this.onWake,
    this.onInstall,
    this.onSetting,
    this.onVoiceStart,
    this.wakeWords,
  });

  final MqttClient mqtt;
  final String deviceId;
  final String name;
  final String version;
  final double presenceDelta;

  final void Function(int)? onBrightness;
  final void Function(int)? onVolume;
  final void Function(bool)? onScreensaver;
  final void Function(int)? onPage;
  final void Function(String)? onSay;
  final void Function(String)? onPlay;
  final VoidCallback? onStop;
  final VoidCallback? onWake;
  final VoidCallback? onInstall;

  /// The "Start conversation" button: talk without the wake word.
  final VoidCallback? onVoiceStart;

  /// The wake word select's options, asked at every announcement.
  final List<String> Function()? wakeWords;

  /// A panel setting changed from HA's device page: the object name and the
  /// raw payload. `settings_reset` is the button.
  final void Function(String object, String value)? onSetting;

  /// The settings HA can change, as [object, discovery component, extra
  /// config]. Every one is a `config` entity on the device page, so they sit
  /// apart from the controls.
  static const settingObjects = [
    'idle_timeout',
    'sleep',
    'sleep_after',
    'proximity_delta',
    'auto_brightness',
    'brightness_min',
    'brightness_max',
    'brightness_daylight',
    'text_size',
    'language',
    'return_after',
    'popup_timeout',
    'voice_enabled',
    'wake_word',
    'notification_volume',
    'speech_volume',
    'assistant_volume',
  ];

  /// What the voice sensor can say; `off` is no microphone.
  static const voiceStates = [
    'off',
    'idle',
    'listening',
    'thinking',
    'responding',
  ];

  /// The language select's options, each in its own language so whoever
  /// picks one can read it; the first follows Home Assistant.
  static const languageOptions = {
    '': 'Home Assistant',
    'en': 'English',
    'nl': 'Nederlands',
    'de': 'Deutsch',
    'cs': 'Čeština',
  };

  /// A panel language code (empty = follow HA) as the select shows it.
  static String languageOption(String code) =>
      languageOptions[code] ?? languageOptions['']!;

  /// The select's option back to a code; null for anything else.
  static String? languageCode(String option) {
    for (final e in languageOptions.entries) {
      if (e.value == option) return e.key;
    }
    return null;
  }

  String get base => 'nspanel/$deviceId';
  String get availabilityTopic => '$base/availability';

  Map<String, dynamic> get _device => {
    'identifiers': ['nspanel_$deviceId'],
    'name': name,
    'manufacturer': 'Sonoff',
    'model': 'NSPanel Pro 86',
    'sw_version': version,
  };

  /// Every entity, as HA discovery wants it. Public so a test can read it.
  Map<String, Map<String, dynamic>> discoveryConfigs() {
    Map<String, dynamic> e(
      String object,
      Map<String, dynamic> extra, {
      bool command = false,
    }) => {
      'name': extra.remove('name'),
      'unique_id': 'nspanel_${deviceId}_$object',
      'state_topic': '$base/$object',
      if (command) 'command_topic': '$base/$object/set',
      'availability_topic': availabilityTopic,
      'device': _device,
      ...extra,
    };

    final diag = {'entity_category': 'diagnostic'};
    final conf = {'entity_category': 'config'};
    return {
      'sensor/$deviceId/proximity': e('proximity', {
        'name': 'Proximity',
        'state_class': 'measurement',
        'icon': 'mdi:signal-distance-variant',
      }),
      'binary_sensor/$deviceId/presence': e('presence', {
        'name': 'Presence',
        'device_class': 'occupancy',
      }),
      'sensor/$deviceId/illuminance': e('illuminance', {
        'name': 'Illuminance',
        'device_class': 'illuminance',
        'unit_of_measurement': 'lx',
        'state_class': 'measurement',
      }),
      'binary_sensor/$deviceId/screensaver_active': e('screensaver', {
        'name': 'Screensaver',
        'icon': 'mdi:image-frame',
      }),
      'switch/$deviceId/screensaver': e('screensaver', {
        'name': 'Screensaver',
        'icon': 'mdi:image-frame',
      }, command: true),
      'sensor/$deviceId/last_touch': e('last_touch', {
        'name': 'Last touch',
        'device_class': 'timestamp',
        ...diag,
      }),
      'number/$deviceId/page': e('page', {
        'name': 'Page',
        'min': 0,
        'max': 20,
        'step': 1,
        'mode': 'box',
        'icon': 'mdi:view-carousel',
      }, command: true),
      'number/$deviceId/brightness': e('brightness', {
        'name': 'Screen brightness',
        'min': 0,
        'max': 255,
        'step': 1,
        'mode': 'slider',
        'icon': 'mdi:brightness-6',
      }, command: true),
      'number/$deviceId/volume': e('volume', {
        'name': 'Volume',
        'min': 0,
        'max': 100,
        'step': 1,
        'mode': 'slider',
        'icon': 'mdi:volume-high',
        'unit_of_measurement': '%',
      }, command: true),
      // the mix on top of Volume: what each kind of sound gets of it
      'number/$deviceId/notification_volume': e('notification_volume', {
        'name': 'Notification volume',
        'min': 0,
        'max': 100,
        'step': 1,
        'mode': 'slider',
        'icon': 'mdi:bell-ring',
        'unit_of_measurement': '%',
        ...conf,
      }, command: true),
      'number/$deviceId/speech_volume': e('speech_volume', {
        'name': 'Speech volume',
        'min': 0,
        'max': 100,
        'step': 1,
        'mode': 'slider',
        'icon': 'mdi:account-voice',
        'unit_of_measurement': '%',
        ...conf,
      }, command: true),
      'number/$deviceId/assistant_volume': e('assistant_volume', {
        'name': 'Assistant sounds volume',
        'min': 0,
        'max': 100,
        'step': 1,
        'mode': 'slider',
        'icon': 'mdi:music-note',
        'unit_of_measurement': '%',
        ...conf,
      }, command: true),
      'notify/$deviceId/announce': {
        'name': 'Announce',
        'unique_id': 'nspanel_${deviceId}_announce',
        'command_topic': '$base/say/set',
        'availability_topic': availabilityTopic,
        'device': _device,
        'icon': 'mdi:bullhorn',
      },
      'button/$deviceId/stop': {
        'name': 'Stop audio',
        'unique_id': 'nspanel_${deviceId}_stop',
        'command_topic': '$base/stop/set',
        'availability_topic': availabilityTopic,
        'device': _device,
        'icon': 'mdi:stop',
      },
      // voice: what the assistant is doing, a button to start talking
      // without the wake word, and the microphone on/off
      'sensor/$deviceId/voice': e('voice', {
        'name': 'Voice',
        'device_class': 'enum',
        'options': voiceStates,
        'icon': 'mdi:account-voice',
      }),
      'button/$deviceId/voice_start': {
        'name': 'Start conversation',
        'unique_id': 'nspanel_${deviceId}_voice_start',
        'command_topic': '$base/voice_start/set',
        'availability_topic': availabilityTopic,
        'device': _device,
        'icon': 'mdi:microphone-message',
      },
      'switch/$deviceId/voice_enabled': e('voice_enabled', {
        'name': 'Voice assistant',
        'icon': 'mdi:microphone',
        ...conf,
      }, command: true),
      'select/$deviceId/wake_word': e('wake_word', {
        'name': 'Wake word',
        'options': wakeWords?.call() ?? const ['Off'],
        'icon': 'mdi:account-voice',
        ...conf,
      }, command: true),
      'sensor/$deviceId/rssi': e('rssi', {
        'name': 'Wi-Fi signal',
        'device_class': 'signal_strength',
        'unit_of_measurement': 'dBm',
        'state_class': 'measurement',
        ...diag,
      }),
      'sensor/$deviceId/soc_temperature': e('soc_temperature', {
        'name': 'SoC temperature',
        'device_class': 'temperature',
        'unit_of_measurement': '°C',
        'state_class': 'measurement',
        ...diag,
      }),
      // HA's update entity: "0.3.0 available", release notes, an Install
      // button. The app fetches the APK from GitHub and installs it itself.
      'update/$deviceId/app': e('update', {
        'name': 'App',
        'device_class': 'firmware',
        'payload_install': 'install',
        'icon': 'mdi:cellphone-arrow-down',
        'entity_category': 'config',
      }, command: true),
      'sensor/$deviceId/slow_frames': e('slow_frames', {
        'name': 'Slow frames',
        'icon': 'mdi:speedometer-slow',
        'state_class': 'total_increasing',
        ...diag,
      }),
      'sensor/$deviceId/version': e('version', {
        'name': 'App version',
        'icon': 'mdi:tag',
        ...diag,
      }),
      // the panel's own settings, changed from HA rather than on the wall or
      // in YAML; the dashboard card stays the default, these win over it
      'number/$deviceId/idle_timeout': e('idle_timeout', {
        'name': 'Idle timeout',
        'min': 10,
        'max': 86400,
        'step': 1,
        'mode': 'box',
        'unit_of_measurement': 's',
        'icon': 'mdi:timer-sand',
        ...conf,
      }, command: true),
      'switch/$deviceId/sleep': e('sleep', {
        'name': 'Sleep (backlight off)',
        'icon': 'mdi:power-sleep',
        ...conf,
      }, command: true),
      'number/$deviceId/sleep_after': e('sleep_after', {
        'name': 'Sleep after',
        'min': 0,
        'max': 86400,
        'step': 1,
        'mode': 'box',
        'unit_of_measurement': 's',
        'icon': 'mdi:weather-night',
        ...conf,
      }, command: true),
      'number/$deviceId/text_size': e('text_size', {
        'name': 'Text size',
        'min': Settings.minTextSize,
        'max': Settings.maxTextSize,
        'step': 5,
        'mode': 'slider',
        'unit_of_measurement': '%',
        'icon': 'mdi:format-size',
        ...conf,
      }, command: true),
      'select/$deviceId/language': e('language', {
        'name': 'Language',
        'options': languageOptions.values.toList(),
        'icon': 'mdi:translate',
        ...conf,
      }, command: true),
      'number/$deviceId/return_after': e('return_after', {
        'name': 'Return to dashboard after',
        'min': 0,
        'max': Settings.maxReturnAfter,
        'step': 1,
        'mode': 'box',
        'unit_of_measurement': 's',
        'icon': 'mdi:keyboard-return',
        ...conf,
      }, command: true),
      'number/$deviceId/popup_timeout': e('popup_timeout', {
        'name': 'Close popups after',
        'min': 0,
        'max': Settings.maxPopupTimeout,
        'step': 1,
        'mode': 'box',
        'unit_of_measurement': 's',
        'icon': 'mdi:timer-outline',
        ...conf,
      }, command: true),
      'number/$deviceId/proximity_delta': e('proximity_delta', {
        'name': 'Wake sensitivity',
        'min': 1,
        'max': 1000,
        'step': 1,
        'mode': 'box',
        'icon': 'mdi:motion-sensor',
        ...conf,
      }, command: true),
      'switch/$deviceId/auto_brightness': e('auto_brightness', {
        'name': 'Auto brightness',
        'icon': 'mdi:brightness-auto',
        ...conf,
      }, command: true),
      'number/$deviceId/brightness_min': e('brightness_min', {
        'name': 'Auto brightness minimum',
        'min': 0,
        'max': 255,
        'step': 1,
        'mode': 'slider',
        'icon': 'mdi:brightness-4',
        ...conf,
      }, command: true),
      'number/$deviceId/brightness_max': e('brightness_max', {
        'name': 'Auto brightness maximum',
        'min': 0,
        'max': 255,
        'step': 1,
        'mode': 'slider',
        'icon': 'mdi:brightness-7',
        ...conf,
      }, command: true),
      'number/$deviceId/brightness_daylight': e('brightness_daylight', {
        'name': 'Auto brightness daylight',
        'min': 10,
        'max': 100000,
        'step': 10,
        'mode': 'box',
        'unit_of_measurement': 'lx',
        'icon': 'mdi:white-balance-sunny',
        ...conf,
      }, command: true),
      'button/$deviceId/settings_reset': {
        'name': 'Use dashboard settings',
        'unique_id': 'nspanel_${deviceId}_settings_reset',
        'command_topic': '$base/settings_reset/set',
        'availability_topic': availabilityTopic,
        'device': _device,
        'icon': 'mdi:restore',
        ...conf,
      },
    };
  }

  void start() {
    mqtt.onConnected = _announce;
    mqtt.start();
  }

  void _announce() {
    for (final entry in discoveryConfigs().entries) {
      mqtt.publish(
        'homeassistant/${entry.key}/config',
        jsonEncode(entry.value),
      );
    }
    mqtt.publish(availabilityTopic, 'online');
    mqtt.publish('$base/version', version);

    mqtt.subscribe('$base/brightness/set', (_, v) => _int(v, onBrightness));
    mqtt.subscribe('$base/volume/set', (_, v) => _int(v, onVolume));
    mqtt.subscribe('$base/page/set', (_, v) => _int(v, onPage));
    mqtt.subscribe(
      '$base/screensaver/set',
      (_, v) => onScreensaver?.call(v.trim().toUpperCase() == 'ON'),
    );
    mqtt.subscribe('$base/stop/set', (_, _) => onStop?.call());
    mqtt.subscribe('$base/voice_start/set', (_, _) => onVoiceStart?.call());
    mqtt.subscribe('$base/update/set', (_, v) {
      if (v.trim().toLowerCase() == 'install') onInstall?.call();
    });
    for (final o in settingObjects) {
      mqtt.subscribe('$base/$o/set', (_, v) => onSetting?.call(o, v.trim()));
    }
    mqtt.subscribe(
      '$base/settings_reset/set',
      (_, _) => onSetting?.call('settings_reset', 'PRESS'),
    );
    // The notify entity sends the message text. Anything that names audio is
    // played - a URL, an HA path like /local/x.mp3, a media-source:// id from
    // HA's media browser, or a built-in `sound:doorbell` - and anything else
    // is spoken. JSON gets the same by key, plus `wake` and `volume`.
    mqtt.subscribe('$base/say/set', (_, v) {
      var text = v.trim();
      try {
        final j = jsonDecode(text);
        if (j is Map) {
          if (j['volume'] is num) onVolume?.call((j['volume'] as num).round());
          if (j['wake'] == true) onWake?.call();
          if (j['sound'] != null) {
            onPlay?.call('sound:${j['sound']}');
            return;
          }
          if (j['url'] != null) {
            onPlay?.call(j['url'].toString());
            return;
          }
          text = (j['message'] ?? '').toString().trim();
        }
      } catch (_) {
        // plain text
      }
      if (text.isEmpty) return;
      if (isPlayable(text)) {
        onPlay?.call(text);
      } else {
        onSay?.call(text);
      }
    });

    // re-publish whatever we know so a fresh HA sees state, not "unknown"
    _last.forEach((object, value) => mqtt.publish('$base/$object', value));
  }

  void _int(String v, void Function(int)? cb) {
    final n = num.tryParse(v.trim());
    if (n != null) cb?.call(n.round());
  }

  // ---- state, rate-limited ---------------------------------------------

  final _last = <String, String>{};
  final _lastAt = <String, DateTime>{};

  void _set(
    String object,
    String value, {
    Duration minInterval = Duration.zero,
    bool force = false,
  }) {
    if (!force && _last[object] == value) return;
    final now = DateTime.now();
    final at = _lastAt[object];
    if (!force && at != null && now.difference(at) < minInterval) return;
    _last[object] = value;
    _lastAt[object] = now;
    mqtt.publish('$base/$object', value);
  }

  // presence from the graded proximity value: learn a resting level, then a
  // sustained departure from it is somebody there. The baseline adapts slowly
  // while nobody is, so a sensor that drifts over the day does not stick on.
  final _baselineSamples = <double>[];
  double? _baseline;
  int _departed = 0;
  bool _present = false;

  void proximity(double v) {
    if (_baseline == null) {
      _baselineSamples.add(v);
      if (_baselineSamples.length >= 20) {
        final s = [..._baselineSamples]..sort();
        _baseline = s[s.length ~/ 2];
      }
    } else {
      final away = (v - _baseline!).abs() > presenceDelta;
      _departed = away ? _departed + 1 : 0;
      final present = _departed >= 2;
      if (!present && !away) _baseline = _baseline! * 0.995 + v * 0.005;
      if (present != _present) {
        _present = present;
        _set('presence', present ? 'ON' : 'OFF');
      }
    }
    _set(
      'proximity',
      v.round().toString(),
      minInterval: const Duration(seconds: 1),
    );
  }

  void illuminance(double lux) => _set(
    'illuminance',
    lux.round().toString(),
    minInterval: const Duration(seconds: 2),
  );

  void screensaver(bool on) => _set('screensaver', on ? 'ON' : 'OFF');

  /// One of [voiceStates].
  void voice(String state) => _set('voice', state);

  /// The current value of one of [settingObjects], as HA should show it.
  void setting(String object, String value) => _set(object, value);
  void page(int i) => _set('page', i.toString());
  void brightness(int v) => _set('brightness', v.toString());
  void volume(int pct) => _set('volume', pct.toString());
  void rssi(int dbm) => _set('rssi', dbm.toString());
  void slowFrames(int n) => _set('slow_frames', n.toString());

  /// What the update entity shows. `latest` null means "no release known",
  /// which HA shows as up to date with the installed version.
  void updateState({
    required String installed,
    String? latest,
    String? url,
    String? notes,
    bool inProgress = false,
    int? percent,
  }) => _set(
    'update',
    jsonEncode({
      'installed_version': installed,
      'latest_version': latest ?? installed,
      'title': 'NSPanel app',
      'release_url': ?url,
      'release_summary': ?(notes == null || notes.isEmpty
          ? null
          : notes.length > 250
          ? '${notes.substring(0, 250)}…'
          : notes),
      'in_progress': inProgress,
      'update_percentage': ?percent,
    }),
    force: true,
  );
  void temperature(double c) => _set('soc_temperature', c.toStringAsFixed(1));
  void touched() => _set(
    'last_touch',
    DateTime.now().toUtc().toIso8601String(),
    minInterval: const Duration(seconds: 5),
    force: false,
  );
}
