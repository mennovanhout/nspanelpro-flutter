import '../l10n/strings.dart';
import 'fmt.dart';

/// What HA's condition ids mean in a sentence, in the panel's language.
String conditionLabel(String state, [Strings t = Strings.en]) =>
    t.condition(state);

/// The rain in one forecast entry, as short as a forecast tile allows:
/// `80% · 1.2mm`, `3% · 0mm`, and just the half the provider sends when it
/// sends one. No space before the unit: five tiles across leave ~73 px. The amount is always shown when it is known, dry hours too:
/// the chance alone cannot tell a drizzle from a downpour, and a missing
/// amount looks like a missing feature. Null when the provider sends neither.
/// [wet] is "worth noticing": a real chance, or any amount at all.
({String text, bool wet})? rainOf(
  Map<dynamic, dynamic> f, {
  String unit = 'mm',
}) {
  final p = f['precipitation_probability'];
  final a = f['precipitation'];
  final prob = p is num ? p : null;
  final amount = a is num ? a : null;
  if (prob == null && amount == null) return null;
  final parts = <String>[
    if (prob != null) '${prob.round()}%',
    if (amount != null)
      amount > 0 ? '${fmt(amount, amount < 10 ? 1 : 0)}$unit' : '0$unit',
  ];
  return (text: parts.join(' · '), wet: (prob ?? 0) >= 30 || (amount ?? 0) > 0);
}

/// When one forecast slot is over: an hour when the next one starts, a
/// twice-daily slot after twelve hours, a day at midnight. Null for a slot
/// with no datetime, which is never over - there is nothing to judge it by.
DateTime? forecastEnd(dynamic f, String type) {
  final m = f is Map ? f : const {};
  final t = DateTime.tryParse(m['datetime']?.toString() ?? '')?.toLocal();
  if (t == null) return null;
  return switch (type) {
    'hourly' => t.add(const Duration(hours: 1)),
    'twice_daily' => t.add(const Duration(hours: 12)),
    // the local constructor, so a 23- or 25-hour DST day still ends at midnight
    _ => DateTime(t.year, t.month, t.day + 1),
  };
}

/// The slots of [list] that are not over at [now], in their order.
List<dynamic> upcomingForecast(List<dynamic> list, String type, DateTime now) =>
    [
      for (final f in list)
        if (forecastEnd(f, type)?.isAfter(now) ?? true) f,
    ];

/// Home Assistant's own `weather-forecast` card, read as an nspanel weather
/// card, so a dashboard that already has one renders on the panel without
/// being rewritten. Its options map across where they mean the same thing;
/// the rest (`theme`, `secondary_info_attribute`) have no counterpart and are
/// ignored.
Map<String, dynamic> weatherConfigFromHa(Map<String, dynamic> c) => {
  'type': 'custom:nspanel-weather-card',
  'entity': c['entity'],
  if (c['name'] != null) 'title': c['name'],
  'show_current': c['show_current'] is bool ? c['show_current'] : true,
  'show_forecast': c['show_forecast'] is bool ? c['show_forecast'] : true,
  'forecast_type': c['forecast_type'] ?? 'daily',
  'forecast_count': (c['forecast_slots'] as num?)?.toInt() ?? 5,
  // HA's card sizes itself; ours needs a height, and room for the rain line
  'height': c['height'] ?? (c['show_precipitation'] == true ? 280 : 240),
  for (final k in ['show_precipitation', 'icon', 'accent'])
    if (c.containsKey(k)) k: c[k],
};
