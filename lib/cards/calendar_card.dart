import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../config/dashboard.dart';
import '../ha/connection.dart';
import '../l10n/strings.dart';
import '../ui/info_shell.dart';
import '../ui/theme.dart';
import '../util/color.dart';
import '../util/icons.dart';
import 'env.dart';

/// One event, whichever shape it came in.
class CalEvent {
  const CalEvent(this.summary, this.start, this.end, this.allDay, this.entity);
  final String summary;
  final DateTime start, end;
  final bool allDay;
  final String entity;
}

/// A calendar date as HA sends it: `2026-12-10` (all day: local midnight, which
/// `DateTime.parse` already reads as local), an ISO date-time with an offset,
/// the state attributes' `2026-12-10 08:00:00`, or the REST shape's
/// `{date}` / `{dateTime}`.
({DateTime t, bool day})? parseCalDate(Object? v) {
  if (v is Map) v = v['dateTime'] ?? v['date'];
  if (v is! String || v.isEmpty) return null;
  final day = RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(v);
  final t = DateTime.tryParse(v);
  if (t == null) return null;
  return (t: t.toLocal(), day: day);
}

CalEvent? calEvent(Map<String, dynamic> raw, String entity) {
  final a = parseCalDate(raw['start']);
  if (a == null) return null;
  final b = parseCalDate(raw['end']);
  final allDay = raw['all_day'] == true || a.day;
  // a missing end is a moment, or a whole day for an all-day event
  final end = b?.t ?? (allDay ? _addDays(a.t, 1) : a.t);
  return CalEvent(
    (raw['summary'] ?? raw['message'] ?? '').toString(),
    a.t,
    end,
    allDay,
    entity,
  );
}

DateTime _midnight(DateTime t) => DateTime(t.year, t.month, t.day);

/// Calendar days, not 24-hour steps, so a DST change does not shift midnight.
DateTime _addDays(DateTime t, int n) =>
    DateTime(t.year, t.month, t.day + n, t.hour, t.minute, t.second);

/// One colour rule: the first whose `match` finds the title wins.
class _Rule {
  _Rule(this.re, this.color, this.background);
  final RegExp re;
  final Color? color, background;
}

/// What is coming up: bin days, birthdays, appointments, from one or more
/// calendars, with colours picked by the event's title. The list comes from
/// HA's `calendar/event/subscribe` (2026.5+), which pushes the whole window and
/// pushes it again on every change; on an older core each calendar shows the
/// next event its state carries. Mirrors `nspanel-calendar-card` in the cards
/// repo, except the REST fallback, which needs the browser's session.
///
/// One timer, at the next moment the list would read differently - an event
/// ending or starting, or midnight - so nothing polls. Subscriptions are
/// released in dispose and dropped with the socket; a new one is taken when it
/// is back, and at midnight, when the window moves.
class CalendarCard extends StatefulWidget {
  const CalendarCard({super.key, required this.config, required this.env});
  final CardConfig config;
  final PanelEnv env;

  @override
  State<CalendarCard> createState() => _CalendarCardState();
}

class _CalendarCardState extends State<CalendarCard> {
  CardConfig get c => widget.config;
  List<CardConfig> get items => c
      .maps('entities')
      .where((i) => (i.str('entity') ?? '').isNotEmpty)
      .toList();
  int get _days => c.intOr('days', 7).clamp(1, 62);

  /// Only calendars that have answered; the others use their state.
  final _events = <String, List<CalEvent>>{};
  final _unsubs = <Future<void> Function()>[];
  int _gen = 0; // bumped on release, so a late answer is dropped
  DateTime? _window; // the midnight the subscriptions start at
  Timer? _tick;
  DateTime? _tickAt;
  late List<_Rule> _rules;

  @override
  void initState() {
    super.initState();
    _rules = _compileRules();
    widget.env.conn.status.addListener(_onStatus);
    _onStatus();
  }

  String _key(CardConfig cfg) => jsonEncode([cfg['entities'], cfg['days']]);

  @override
  void didUpdateWidget(covariant CalendarCard old) {
    super.didUpdateWidget(old);
    _rules = _compileRules();
    if (_key(old.config) != _key(c) || old.env.conn != widget.env.conn) {
      old.env.conn.status.removeListener(_onStatus);
      widget.env.conn.status.addListener(_onStatus);
      _release();
      _events.clear();
      _onStatus();
    }
  }

  @override
  void dispose() {
    widget.env.conn.status.removeListener(_onStatus);
    _release();
    _tick?.cancel();
    super.dispose();
  }

  /// `colors: [{match, color, background}]`, case ignored; a match that is
  /// not valid regex is taken as plain text, so "Papier (blau" still works.
  List<_Rule> _compileRules() {
    final out = <_Rule>[];
    for (final r in c.maps('colors')) {
      final m = r.str('match');
      if (m == null || m.isEmpty) continue;
      RegExp re;
      try {
        re = RegExp(m, caseSensitive: false);
      } on FormatException {
        re = RegExp(RegExp.escape(m), caseSensitive: false);
      }
      out.add(
        _Rule(
          re,
          parseHex(r.str('color') ?? r.str('colour')),
          parseHex(r.str('background')),
        ),
      );
    }
    return out;
  }

  _Rule? _ruleFor(String summary) {
    for (final r in _rules) {
      if (r.re.hasMatch(summary)) return r;
    }
    return null;
  }

  void _release() {
    _gen++;
    final list = List.of(_unsubs);
    _unsubs.clear();
    for (final u in list) {
      u();
    }
  }

  void _onStatus() {
    if (widget.env.conn.status.value != HaStatus.online) {
      // the socket took the subscriptions with it; nothing to unsubscribe
      _gen++;
      _unsubs.clear();
      return;
    }
    if (_unsubs.isEmpty) _subscribe();
  }

  void _subscribe() {
    final gen = _gen;
    final from = _midnight(DateTime.now());
    final to = _addDays(from, _days);
    _window = from;
    for (final item in items) {
      final id = item.str('entity')!;
      widget.env.conn
          .subscribe(
            {
              'type': 'calendar/event/subscribe',
              'entity_id': id,
              'start': from.toUtc().toIso8601String(),
              'end': to.toUtc().toIso8601String(),
            },
            (ev) {
              if (!mounted || gen != _gen) return;
              final list =
                  (ev is Map ? ev['events'] : null) as List? ?? const [];
              setState(() {
                _events[id] = [
                  for (final raw in list)
                    if (raw is Map) ?calEvent(raw.cast<String, dynamic>(), id),
                ];
              });
            },
          )
          .then((unsub) {
            if (gen != _gen) {
              unsub(); // released or reconnected while we waited
            } else {
              _unsubs.add(unsub);
            }
          })
          .catchError((Object _) {
            // An older core: this calendar keeps showing its state's event.
          });
    }
  }

  /// Until a calendar has answered - or when it never can - the next event
  /// its state carries: message, start_time, end_time, all_day.
  List<CalEvent> _fromState(String id) {
    final s = widget.env.states.get(id);
    final message = s?.attr<String>('message');
    final start = s?.attributes['start_time'];
    if (message == null || start == null) return const [];
    final e = calEvent({
      'summary': message,
      'start': start,
      'end': s!.attributes['end_time'],
      'all_day': s.attributes['all_day'],
    }, id);
    return e == null ? const [] : [e];
  }

  List<(CalEvent, CardConfig)> _upcoming(DateTime now) {
    final end = _addDays(_window ?? _midnight(now), _days);
    final all = <(CalEvent, CardConfig)>[];
    for (final item in items) {
      final id = item.str('entity')!;
      for (final e in _events[id] ?? _fromState(id)) {
        if (e.end.isAfter(now) && e.start.isBefore(end)) all.add((e, item));
      }
    }
    all.sort((x, y) {
      final byStart = x.$1.start.compareTo(y.$1.start);
      return byStart != 0 ? byStart : x.$1.summary.compareTo(y.$1.summary);
    });
    return all.take(c.intOr('max_events', 5).clamp(1, 20)).toList();
  }

  /// The next moment the list reads differently; at midnight the window
  /// moves too, so the subscriptions are taken again for the new day.
  void _arm(List<(CalEvent, CardConfig)> list, DateTime now) {
    var next = _addDays(_midnight(now), 1);
    for (final (e, _) in list) {
      if (e.end.isAfter(now) && e.end.isBefore(next)) next = e.end;
      if (!e.allDay && e.start.isAfter(now) && e.start.isBefore(next))
        next = e.start;
    }
    if (_tickAt == next && _tick != null) return;
    _tick?.cancel();
    _tickAt = next;
    final wait = next.difference(now) + const Duration(milliseconds: 500);
    _tick = Timer(wait, () {
      _tick = null;
      if (!mounted) return;
      final today = _midnight(DateTime.now());
      if (_window != null &&
          today != _window &&
          widget.env.conn.status.value == HaStatus.online) {
        _release();
        _subscribe();
      }
      setState(() {});
    });
  }

  String _time(DateTime t) {
    final mm = t.minute.toString().padLeft(2, '0');
    if (c.boolOr('hour_24', true))
      return '${t.hour.toString().padLeft(2, '0')}:$mm';
    final h = t.hour % 12 == 0 ? 12 : t.hour % 12;
    return '$h:$mm${t.hour < 12 ? 'am' : 'pm'}';
  }

  String _dayLabel(Strings tr, DateTime start, DateTime today) {
    final day = _midnight(start.isBefore(today) ? today : start);
    if (day == today) return tr.calToday;
    if (day == _addDays(today, 1)) return tr.calTomorrow;
    return tr.shortDate(day);
  }

  @override
  Widget build(BuildContext context) {
    final ids = [for (final i in items) i.str('entity')!];
    return AnimatedBuilder(
      animation: Listenable.merge([
        for (final id in ids) widget.env.states.listen(id),
      ]),
      builder: (context, _) {
        final tr = L.of(context);
        final now = DateTime.now();
        final today = _midnight(now);
        final list = _upcoming(now);
        _arm(list, now);
        final accent = parseHex(c.str('accent')) ?? Ns.violet;
        return InfoShell(
          height: c.numOr('height', 260),
          accent: accent,
          child: list.isEmpty
              ? _empty(tr, accent)
              : LayoutBuilder(
                  builder: (context, box) {
                    // Rows are one height, so whole rows are counted instead of
                    // measured; one that would be cut in half is left out.
                    final scaler = MediaQuery.textScalerOf(context);
                    final rowH = math.max(
                      48.0,
                      scaler.scale(16) * 1.25 + scaler.scale(13) * 1.25 + 10,
                    );
                    final fit = math.max(
                      1,
                      ((box.maxHeight + 6) / (rowH + 6)).floor(),
                    );
                    final shown = list.take(fit).toList();
                    String? last;
                    // A card shorter than one row still shows it, cut off
                    // rather than overflowing: the scroll view only clips.
                    return SingleChildScrollView(
                      physics: const NeverScrollableScrollPhysics(),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (var i = 0; i < shown.length; i++) ...[
                            if (i > 0) const SizedBox(height: 6),
                            () {
                              final label = _dayLabel(
                                tr,
                                shown[i].$1.start,
                                today,
                              );
                              final row = _row(
                                tr,
                                shown[i].$1,
                                shown[i].$2,
                                label == last ? '' : label,
                                now,
                                accent,
                                rowH,
                              );
                              last = label;
                              return row;
                            }(),
                          ],
                        ],
                      ),
                    );
                  },
                ),
        );
      },
    );
  }

  Widget _empty(Strings tr, Color accent) => Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(mdi('mdi:calendar-check'), size: 40, color: accent),
        const SizedBox(height: 10),
        Text(
          tr.calNothing,
          style: const TextStyle(
            color: Ns.muted,
            fontSize: 17,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    ),
  );

  Widget _row(
    Strings tr,
    CalEvent e,
    CardConfig item,
    String label,
    DateTime now,
    Color accent,
    double height,
  ) {
    final rule = _ruleFor(e.summary);
    final stripe = rule?.color ?? parseHex(item.str('color')) ?? accent;
    final name = item.str('name');
    final when = e.allDay
        ? tr.calAllDay
        : (e.start.isAfter(now) ? _time(e.start) : tr.calUntil(_time(e.end)));
    // No tap: the more-info dialog a browser opens has no counterpart here.
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: Container(
        height: height,
        color: rule?.background ?? Colors.white.withValues(alpha: .06),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(width: 4, color: stripe),
            SizedBox(
              width: 82,
              child: Padding(
                padding: const EdgeInsets.only(left: 10),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Ns.muted,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(right: 12),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      e.summary,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: rule?.color ?? Ns.text,
                        fontSize: 16,
                        height: 1.25,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      name == null ? when : '$when · $name',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Ns.muted,
                        fontSize: 13,
                        height: 1.25,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
