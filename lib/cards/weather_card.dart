import 'package:flutter/material.dart';

import '../config/dashboard.dart';
import '../ha/states.dart';
import '../ui/fill_card.dart';
import '../ui/info_shell.dart';
import '../ui/theme.dart';
import '../util/color.dart';
import '../util/fmt.dart';
import '../util/icons.dart';
import '../util/weather.dart';
import '../l10n/strings.dart';
import 'env.dart';
import 'forecast_feed.dart';

/// Current conditions off the entity, the forecast from [ForecastFeed]: its
/// own subscription, released in dispose, because pages get rebuilt on every
/// swipe and a leaked one per swipe is a slow bleed.
class WeatherCard extends StatefulWidget {
  const WeatherCard({super.key, required this.config, required this.env});
  final CardConfig config;
  final PanelEnv env;

  @override
  State<WeatherCard> createState() => _WeatherCardState();
}

class _WeatherCardState extends State<WeatherCard>
    with ForecastFeed<WeatherCard> {
  Strings get tr => L.of(context);

  CardConfig get c => widget.config;
  String get entity => c.str('entity') ?? '';

  @override
  PanelEnv get forecastEnv => widget.env;
  @override
  CardConfig get forecastConfig => widget.config;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<HaState?>(
      valueListenable: widget.env.states.listen(entity),
      builder: (context, s, _) {
        final broken = s == null || s.isBroken;
        final temp = s?.numAttr('temperature');
        final unit = s?.attr<String>('temperature_unit') ?? '°';
        final rainUnit = s?.attr<String>('precipitation_unit') ?? 'mm';
        final bits = <String>[];
        if (s != null && s.state.isNotEmpty) {
          bits.add(tr.condition(s.state));
        }
        final hum = s?.numAttr('humidity');
        if (hum != null) bits.add('${fmt(hum, 0)}%');
        final wind = s?.numAttr('wind_speed');
        if (wind != null) {
          bits.add(
            '${fmt(wind, 0)} ${s?.attr<String>('wind_speed_unit') ?? ''}'
                .trim(),
          );
        }

        final list = forecastList(s);
        // false: the title and the strip, so the provider's temperature does
        // not argue with a sensor of your own (cards repo issue 19)
        final current = c.boolOr('show_current', true);

        return InfoShell(
          height: c.numOr(
            'height',
            c.boolOr('show_precipitation', false) ? 280 : 240,
          ),
          accent: parseHex(c.str('accent')) ?? Ns.sky,
          broken: broken,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: current
                ? MainAxisAlignment.spaceBetween
                : MainAxisAlignment.center,
            children: [
              if (current)
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    IconBox(
                      mdi(
                        c.str('icon') ??
                            weatherIcons[s?.state] ??
                            'mdi:weather-cloudy',
                      ),
                    ),
                    const Spacer(),
                    BigValue(
                      temp == null ? '—' : fmt(temp, 0),
                      unit: temp == null ? '' : unit,
                    ),
                  ],
                ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    c.titleOr(friendlyName(s, entity)),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: nameStyle,
                  ),
                  if (current)
                    Text(
                      broken ? tr.unavailable : bits.join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: subStyle,
                    ),
                  if (list.isNotEmpty) ...[
                    SizedBox(height: current ? 14 : 10),
                    Row(
                      children: [
                        for (var i = 0; i < list.length; i++) ...[
                          if (i > 0) const SizedBox(width: 8),
                          Expanded(child: _day(list[i], unit, rainUnit)),
                        ],
                      ],
                    ),
                  ],
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _day(dynamic f, String unit, String rainUnit) {
    final m = f is Map ? f : const {};
    final when = DateTime.tryParse(m['datetime']?.toString() ?? '')?.toLocal();
    final hourly = c.str('forecast_type') == 'hourly';
    final label = when == null
        ? ''
        : (hourly ? when.hour.toString().padLeft(2, '0') : tr.dayShort(when));
    final hi = m['temperature'] as num?;
    final lo = m['templow'] as num?;
    // the chance and the amount of rain, under the temperature
    final rain = c.boolOr('show_precipitation', false)
        ? rainOf(m, unit: rainUnit)
        : null;
    return Container(
      padding: const EdgeInsets.fromLTRB(2, 8, 2, 10),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: .06),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        children: [
          Text(label, style: const TextStyle(color: Ns.muted, fontSize: 12)),
          const SizedBox(height: 2),
          Icon(
            mdi(weatherIcons[m['condition']] ?? 'mdi:weather-cloudy'),
            size: 22,
            color: Ns.text,
          ),
          const SizedBox(height: 2),
          Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: fmt(hi, 0),
                  style: const TextStyle(
                    color: Ns.text,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (lo != null)
                  TextSpan(
                    text: ' ${fmt(lo, 0)}',
                    style: TextStyle(
                      color: Ns.text.withValues(alpha: .55),
                      fontWeight: FontWeight.w500,
                    ),
                  ),
              ],
            ),
            style: const TextStyle(fontSize: 15, fontFeatures: Ns.tabular),
          ),
          if (c.boolOr('show_precipitation', false)) ...[
            const SizedBox(height: 3),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                rain?.text ?? '–',
                maxLines: 1,
                style: TextStyle(
                  color: rain != null && rain.wet ? Ns.sky : Ns.muted,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  fontFeatures: Ns.tabular,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
