import 'dart:async';

import 'package:flutter/material.dart';

import '../config/dashboard.dart';
import '../ha/states.dart';
import '../ui/fill_card.dart';
import '../ui/info_shell.dart';
import '../ui/theme.dart';
import '../util/color.dart';
import '../util/icons.dart';
import '../util/fmt.dart';
import '../l10n/strings.dart';
import 'env.dart';


/// Time, date, and an optional line from any entity. One timer, re-armed
/// against the wall clock each tick so it cannot drift.
class ClockCard extends StatefulWidget {
  const ClockCard({super.key, required this.config, required this.env});
  final CardConfig config;
  final PanelEnv env;

  @override
  State<ClockCard> createState() => _ClockCardState();
}

class _ClockCardState extends State<ClockCard> {
  CardConfig get c => widget.config;
  Timer? _timer;
  DateTime _now = DateTime.now();

  @override
  void initState() {
    super.initState();
    _arm();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _arm() {
    _now = DateTime.now();
    final period = c.boolOr('show_seconds', false) ? 1000 : 60000;
    final wait = period - (_now.millisecondsSinceEpoch % period) + 20;
    _timer = Timer(Duration(milliseconds: wait), () {
      if (!mounted) return;
      setState(_arm);
    });
  }

  @override
  Widget build(BuildContext context) {
    final entity = c.str('entity');
    final weatherEntity = c.str('weather_entity');
    final h24 = c.boolOr('hour_24', true);
    var h = _now.hour;
    var suffix = '';
    if (!h24) {
      suffix = h < 12 ? 'am' : 'pm';
      h = h % 12 == 0 ? 12 : h % 12;
    }
    final hh = h24 ? h.toString().padLeft(2, '0') : h.toString();
    final mm = _now.minute.toString().padLeft(2, '0');
    final ss = c.boolOr('show_seconds', false)
        ? ':${_now.second.toString().padLeft(2, '0')}'
        : '';

    Widget content(HaState? lineState, HaState? weatherState) {
      final line = lineState == null
          ? ''
          : (c.str('title') != null ? '${c.str('title')}: ' : '') +
              (lineState.attr<String>('message') ?? lineState.state);

      final clock = Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text.rich(
              TextSpan(children: [
                TextSpan(text: '$hh:$mm$ss'),
                if (suffix.isNotEmpty)
                  TextSpan(
                    text: ' $suffix',
                    style: TextStyle(
                      fontSize: 34,
                      fontWeight: FontWeight.w600,
                      color: Ns.text.withValues(alpha: .55),
                    ),
                  ),
              ]),
              style: const TextStyle(
                color: Ns.text,
                fontSize: 88,
                fontWeight: FontWeight.w700,
                letterSpacing: -3.5,
                height: 1,
                fontFeatures: Ns.tabular,
              ),
            ),
          ),
          if (c.boolOr('show_date', true)) ...[
            const SizedBox(height: 10),
            Text(
              L.of(context).longDate(_now),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Ns.muted,
                fontSize: 20,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
          if (line.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(line, maxLines: 1, overflow: TextOverflow.ellipsis, style: subStyle),
          ],
        ],
      );

      final temp = weatherState?.numAttr('temperature');
      final unit = weatherState?.attr<String>('temperature_unit') ?? '°';
      final condition = weatherState == null
          ? ''
          : L.of(context).condition(weatherState.state);
      final wind = weatherState?.numAttr('wind_speed');
      final windUnit = weatherState?.attr<String>('wind_speed_unit') ?? '';

      return InfoShell(
        height: c.numOr('height', 200),
        accent: parseHex(c.str('accent')) ?? Ns.sky,
        child: weatherEntity == null
            ? clock
            : Row(
                children: [
                  Expanded(flex: 6, child: clock),
                  const SizedBox(width: 12),
                  Container(width: 1, height: 112, color: Ns.text.withValues(alpha: .16)),
                  const SizedBox(width: 12),
                  Expanded(
                    flex: 4,
                    // as big as it is until the card is low or the text large
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          Icon(
                            mdi(weatherIcons[weatherState?.state] ?? 'mdi:weather-cloudy'),
                            size: 42,
                            color: Ns.text,
                          ),
                          const SizedBox(height: 5),
                          Text(
                            temp == null ? '—' : '${fmt(temp, 0)}$unit',
                            maxLines: 1,
                            style: const TextStyle(
                              color: Ns.text,
                              fontSize: 34,
                              fontWeight: FontWeight.w700,
                              fontFeatures: Ns.tabular,
                            ),
                          ),
                          if (condition.isNotEmpty)
                            Text(
                              condition,
                              textAlign: TextAlign.center,
                              maxLines: 1,
                              style: subStyle,
                            ),
                          if (wind != null)
                            Text(
                              '${L.of(context).wind} ${fmt(wind, 0)} $windUnit'.trim(),
                              textAlign: TextAlign.center,
                              maxLines: 1,
                              style: subStyle,
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
      );
    }

    Widget withWeather(HaState? lineState) {
      if (weatherEntity == null) return content(lineState, null);
      return ValueListenableBuilder<HaState?>(
        valueListenable: widget.env.states.listen(weatherEntity),
        builder: (context, weatherState, _) => content(lineState, weatherState),
      );
    }

    if (entity == null) return withWeather(null);
    return ValueListenableBuilder<HaState?>(
      valueListenable: widget.env.states.listen(entity),
      builder: (context, lineState, _) => withWeather(lineState),
    );
  }
}
