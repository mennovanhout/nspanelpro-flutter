import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../config/screensaver.dart';
import '../l10n/strings.dart';
import 'device.dart';
import 'display.dart';
import 'display_controller.dart';
import 'proximity.dart';
import 'proximity_presence.dart';

class NativeDisplayDriver implements DisplayDriver {
  final _power = DisplayPower();
  static const _control = MethodChannel(
    'nl.mennovanhout.nspanel/displayControl',
  );
  @override
  Future<void> idleTimeout(int? milliseconds) async {
    try {
      await _control.invokeMethod<void>('idleTimeout', milliseconds);
    } on MissingPluginException {
      /* Non-Android host. */
    }
  }

  @override
  Future<bool> off() => _power.off();
  @override
  Future<void> on() => _power.on();
  @override
  Future<void> holdCpu(bool on) => Device.holdCpu(on);
  @override
  Future<void> saver(bool on) async {
    try {
      await _control.invokeMethod<void>('saver', on);
    } on MissingPluginException {
      /* Widget tests and non-Android hosts. */
    }
  }
}

/// App-lifetime platform subscriptions; no dependency on HA or MQTT sockets.
class DisplaySession {
  DisplaySession() {
    controller.addListener(_changed);
    _events = const EventChannel('nl.mennovanhout.nspanel/displayEvents')
        .receiveBroadcastStream()
        .listen(
          (dynamic event) {
            final e = event as Map;
            controller.platform(
              kind: e['kind'] as String,
              screenOn: e['interactive'] == true,
              inForeground: e['foreground'] == true,
              pointerCount: (e['fingers'] as num?)?.toInt() ?? 0,
            );
          },
          onError: (Object e) => debugPrint(
            'display: platform stream unavailable (${e.runtimeType})',
          ),
        );
  }
  final controller = DisplayController(NativeDisplayDriver());

  /// Shown with the screensaver clock; null for none.
  final saverWeather = ValueNotifier<Widget?>(null);

  /// 1 is the normal size. Set by the dashboard, which has the settings; used
  /// by the app root, which does not.
  final textScale = ValueNotifier<double>(1);

  /// The panel's language, provided above the navigator by [L]; the
  /// dashboard sets it from the panel setting or Home Assistant.
  final strings = ValueNotifier<Strings>(Strings.en);

  /// The voice overlay, built by the dashboard (which has the assistant) and
  /// shown above everything, sheets and screensaver included; null for none.
  final voice = ValueNotifier<Widget?>(null);

  /// The voice overlay covers the whole screen right now, so what is under
  /// it need not be painted.
  final voiceCovering = ValueNotifier<bool>(false);
  StreamSubscription<dynamic>? _events;
  StreamSubscription<double>? _sensor;
  ProximityPresence? _presence;
  ScreensaverConfig? _sensorConfig;
  bool _disposed = false;
  bool _updating = false;

  void configure(ScreensaverConfig? config, {required bool active}) {
    controller.configure(config, active: active);
    _changed();
  }

  void _changed() {
    if (_disposed || _updating) return;
    _updating = true;
    try {
      _updateSensor();
    } finally {
      _updating = false;
    }
  }

  void _updateSensor() {
    final s = controller.config;
    if (!controller.enabled ||
        !controller.foreground ||
        s == null ||
        (!s.wakeOnProximity && !s.keepAwakeOnProximity)) {
      _sensor?.cancel();
      _sensor = null;
      _presence?.dispose();
      _presence = null;
      _sensorConfig = null;
      controller.proximity(false);
      return;
    }
    final old = _sensorConfig;
    if (_sensor == null ||
        old?.proximityAbove != s.proximityAbove ||
        old?.proximityBelow != s.proximityBelow ||
        old?.proximityDelta != s.proximityDelta) {
      _sensor?.cancel();
      _presence?.dispose();
      _sensorConfig = s;
      controller.proximity(false);
      final detector = ProximityPresence(s, controller.proximity);
      _presence = detector;
      _sensor = Proximity.stream.listen(
        detector.feed,
        onError: (Object e) {
          debugPrint('display: proximity unavailable (${e.runtimeType})');
          controller.proximity(false);
        },
      );
    }
    _presence?.dark(!controller.interactive);
    _presence?.saver(controller.saving);
  }

  void dispose() {
    _disposed = true;
    _events?.cancel();
    _sensor?.cancel();
    _presence?.dispose();
    controller.removeListener(_changed);
    controller.dispose();
    saverWeather.dispose();
    voice.dispose();
    voiceCovering.dispose();
    textScale.dispose();
    strings.dispose();
  }
}
