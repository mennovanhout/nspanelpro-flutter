import 'package:flutter/widgets.dart';

import 'dashboard.dart';

/// What the panel does when nobody has touched it for a while.
///
/// Configured either as a `custom:nspanel-screensaver` card anywhere in the
/// dashboard (renders nothing; the app reads it and drops it), or under
/// `screensaver` in a pushed setup.json. The card wins when both exist.
class ScreensaverConfig {
  const ScreensaverConfig({
    this.afterSeconds = 300,
    this.imageUrl,
    this.imageRefreshSeconds = 600,
    this.imageFit = 'contain',
    this.clock = true,
    this.clockPosition = 'wander',
    this.clockSize = 64,
    this.clockDate = true,
    this.hour24 = true,
    this.moveSeconds = 60,
    this.frost = true,
    this.weather,
    this.weatherForecast = true,
    this.sleep = false,
    this.sleepAfterSeconds = 0,
    this.wakeOnProximity = true,
    this.keepAwakeOnProximity = false,
    this.proximityDelta = 12,
    this.proximityBelow,
    this.proximityAbove,
  });

  final int afterSeconds;
  final String? imageUrl;
  final int imageRefreshSeconds;

  /// `contain`: the whole picture, its own shape, black around it.
  /// `cover`: fill the screen and crop.
  final String imageFit;
  final bool clock;

  /// `wander` (a new random spot every [moveSeconds]), or one of the nine
  /// fixed spots in [clockSpots]. A fixed clock never moves.
  final String clockPosition;

  /// Height of the digits in logical pixels; the date and the panel around
  /// it scale with it.
  final double clockSize;
  final bool clockDate;

  /// `hour_24: false` draws 3:05 with a small pm, as the clock card does.
  final bool hour24;
  final int moveSeconds;

  static const clockSpots = {
    'center': Alignment.center,
    'top-left': Alignment(-0.8, -0.8),
    'top': Alignment(0, -0.8),
    'top-right': Alignment(0.8, -0.8),
    'left': Alignment(-0.8, 0),
    'right': Alignment(0.8, 0),
    'bottom-left': Alignment(-0.8, 0.8),
    'bottom': Alignment(0, 0.8),
    'bottom-right': Alignment(0.8, 0.8),
  };

  bool get clockWanders => !clockSpots.containsKey(clockPosition);
  final bool frost;

  /// A weather entity to show with the clock: the condition and the
  /// temperature, and with [weatherForecast] today's high, low and chance of
  /// rain. Null: no weather.
  final String? weather;
  final bool weatherForecast;

  /// Turn the LCD backlight fully off [sleepAfterSeconds] into the
  /// screensaver (0: as soon as it starts). Proximity and Home Assistant
  /// still wake it; the photo is only shown until then.
  final bool sleep;
  final int sleepAfterSeconds;

  /// Wake when the proximity reading moves away from its resting level by
  /// more than [proximityDelta] - learned during the first seconds of the
  /// screensaver, so nobody has to know which way the sensor counts.
  /// [proximityBelow] / [proximityAbove] are absolute overrides for people who
  /// have watched the readout and know.
  final bool wakeOnProximity;
  final bool keepAwakeOnProximity;
  final double proximityDelta;
  final double? proximityBelow;
  final double? proximityAbove;

  static const cardTypeName = 'nspanel-screensaver';

  static ScreensaverConfig fromMap(Map<String, dynamic> m) => ScreensaverConfig(
    afterSeconds: (m['after'] as num?)?.toInt() ?? 300,
    imageUrl: m['image_url']?.toString(),
    imageRefreshSeconds: (m['image_refresh'] as num?)?.toInt() ?? 600,
    imageFit: m['image_fit'] == 'cover' ? 'cover' : 'contain',
    clock: m['clock'] is bool ? m['clock'] as bool : true,
    clockPosition: clockSpots.containsKey(m['clock_position'])
        ? m['clock_position'] as String
        : 'wander',
    clockSize: ((m['clock_size'] as num?)?.toDouble() ?? 64)
        .clamp(24, 160)
        .toDouble(),
    clockDate: m['clock_date'] is bool ? m['clock_date'] as bool : true,
    hour24: m['hour_24'] is bool ? m['hour_24'] as bool : true,
    moveSeconds: (m['move_every'] as num?)?.toInt() ?? 60,
    frost: m['frost'] is bool ? m['frost'] as bool : true,
    weather: (m['weather']?.toString().startsWith('weather.') ?? false)
        ? m['weather'].toString()
        : null,
    weatherForecast: m['weather_forecast'] is bool
        ? m['weather_forecast'] as bool
        : true,
    sleep: m['sleep'] is bool ? m['sleep'] as bool : false,
    sleepAfterSeconds: ((m['sleep_after'] as num?)?.toInt() ?? 0).clamp(
      0,
      86400,
    ),
    wakeOnProximity: m['wake_on_proximity'] is bool
        ? m['wake_on_proximity'] as bool
        : true,
    keepAwakeOnProximity: m['keep_awake_on_proximity'] == true,
    proximityDelta: (m['proximity_delta'] as num?)?.toDouble() ?? 12,
    proximityBelow: (m['proximity_below'] as num?)?.toDouble(),
    proximityAbove: (m['proximity_above'] as num?)?.toDouble(),
  );

  /// The same config with the panel's own settings from Home Assistant laid
  /// over it: the keys a person changed on the panel's device page win over
  /// the dashboard card, which stays the default for every panel.
  ScreensaverConfig withOverrides(Map<String, dynamic>? o) {
    if (o == null || o.isEmpty) return this;
    return ScreensaverConfig(
      afterSeconds:
          (o['after'] as num?)?.toInt().clamp(10, 86400) ?? afterSeconds,
      imageUrl: imageUrl,
      imageRefreshSeconds: imageRefreshSeconds,
      imageFit: imageFit,
      clock: clock,
      clockPosition: clockPosition,
      clockSize: clockSize,
      clockDate: clockDate,
      hour24: hour24,
      moveSeconds: moveSeconds,
      frost: frost,
      weather: weather,
      weatherForecast: weatherForecast,
      sleep: o['sleep'] is bool ? o['sleep'] as bool : sleep,
      sleepAfterSeconds:
          (o['sleep_after'] as num?)?.toInt().clamp(0, 86400) ??
          sleepAfterSeconds,
      wakeOnProximity: wakeOnProximity,
      keepAwakeOnProximity: keepAwakeOnProximity,
      proximityDelta:
          (o['proximity_delta'] as num?)?.toDouble().clamp(1, 1000) ??
          proximityDelta,
      proximityBelow: proximityBelow,
      proximityAbove: proximityAbove,
    );
  }

  /// The screensaver card, wherever it is in the dashboard - a view, a stack,
  /// a swipe card, a grid. First one wins.
  static ScreensaverConfig? findInLovelace(Map<String, dynamic> config) {
    CardConfig? found;
    void walk(dynamic node) {
      if (found != null) return;
      if (node is Map) {
        final m = node.cast<String, dynamic>();
        if (cardType(m) == ScreensaverConfig.cardTypeName) {
          found = m;
          return;
        }
        for (final key in ['views', 'cards', 'sections']) {
          if (m[key] is List) walk(m[key]);
        }
      } else if (node is List) {
        for (final n in node) {
          walk(n);
        }
      }
    }

    walk(config);
    return found == null ? null : fromMap(found!);
  }
}
