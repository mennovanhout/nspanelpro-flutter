import 'package:flutter/material.dart';

import '../cards/env.dart';
import '../cards/forecast_feed.dart';
import '../config/dashboard.dart';
import '../ha/states.dart';
import '../util/fmt.dart';
import '../util/icons.dart';
import '../util/weather.dart';
import '../l10n/strings.dart';

/// The weather under the screensaver clock: the condition and the
/// temperature now, and - when [forecast] - today's high and low and the
/// chance of rain from the daily forecast.
///
/// The screensaver can stand for hours, so the current conditions follow the
/// entity like any card, and the forecast is one websocket subscription
/// ([ForecastFeed]) for as long as the screensaver is up, dropped when it
/// goes and taken again after a reconnect.
class SaverWeather extends StatefulWidget {
  const SaverWeather({
    super.key,
    required this.entity,
    required this.env,
    this.forecast = true,
    this.size = 64,
  });
  final String entity;
  final PanelEnv env;
  final bool forecast;

  /// The clock's digit height, so the weather scales with the clock.
  final double size;

  @override
  State<SaverWeather> createState() => _SaverWeatherState();
}

class _SaverWeatherState extends State<SaverWeather>
    with ForecastFeed<SaverWeather> {
  // the first daily slot that is not over: today, also after midnight when
  // HA has not sent a new forecast yet
  @override
  PanelEnv get forecastEnv => widget.env;
  @override
  CardConfig get forecastConfig => {
    'entity': widget.entity,
    'forecast_type': 'daily',
    'forecast_count': 1,
    'show_forecast': widget.forecast,
  };

  @override
  Widget build(BuildContext context) {
    final t = L.of(context);
    final k = widget.size / 64;
    const shadow = [
      Shadow(offset: Offset(0, 1), blurRadius: 4, color: Color(0x80000000)),
    ];
    return ValueListenableBuilder<HaState?>(
      valueListenable: widget.env.states.listen(widget.entity),
      builder: (context, s, _) {
        if (s == null || s.isBroken) return const SizedBox.shrink();
        final temp = s.numAttr('temperature');
        final unit = s.attr<String>('temperature_unit') ?? '°';
        final rainUnit = s.attr<String>('precipitation_unit') ?? 'mm';
        final first = forecastList(s).firstOrNull;
        final today = first is Map ? first : null;

        final second = <String>[];
        if (today != null) {
          final hi = today['temperature'];
          final lo = today['templow'];
          if (hi is num && lo is num) {
            second.add('${fmt(hi, 0)}° / ${fmt(lo, 0)}°');
          } else if (hi is num) {
            second.add('${fmt(hi, 0)}°');
          }
          final rain = rainOf(today, unit: rainUnit);
          if (rain != null && rain.wet) second.add(t.rainLine(rain.text));
        }

        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  mdi(weatherIcons[s.state] ?? 'mdi:weather-cloudy'),
                  size: 22 * k,
                  color: Colors.white,
                  shadows: shadow,
                ),
                SizedBox(width: 8 * k),
                Flexible(
                  child: Text(
                    [
                      if (temp != null)
                        '${fmt(temp, 0)}${unit.startsWith('°') ? '°' : ' $unit'}',
                      t.condition(s.state),
                    ].join('  '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 17 * k,
                      fontWeight: FontWeight.w600,
                      shadows: shadow,
                    ),
                  ),
                ),
              ],
            ),
            if (second.isNotEmpty) ...[
              SizedBox(height: 2 * k),
              Text(
                second.join(' · '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: .8),
                  fontSize: 14 * k,
                  fontWeight: FontWeight.w500,
                  shadows: shadow,
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}
