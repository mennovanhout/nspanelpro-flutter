import 'dart:ui' show Size;

import '../ha/states.dart';
import 'dashboard.dart';

/// Lovelace's card conditions, decided on the panel.
///
/// Two spellings say the same thing: `visibility:` on any card (HA 2023.12+)
/// and the older `type: conditional` wrapper with `conditions:` and `card:`.
/// Both are lists of conditions that must all hold, as in HA's
/// `checkConditionsMet`. The browser evaluates them itself, so a dashboard
/// that hides cards in HA hides the same cards here.
///
/// Supported: `state` (with `state` or `state_not`, a value or a list),
/// `numeric_state` (`above`, `below`), `screen` (`media_query`), `user`
/// (`users`), `and`, `or`, and the legacy condition without a `condition`
/// key (`entity` with `state` or `state_not`). A condition this does not
/// know counts as met, so a card is never lost to a typo or to a newer HA.
List<Map<String, dynamic>> conditionsOf(CardConfig c) => [
      ..._maps(c['visibility']),
      if (cardType(c) == 'conditional') ..._maps(c['conditions']),
    ];

List<Map<String, dynamic>> _maps(Object? v) => v is List
    ? v.whereType<Map>().map((m) => m.cast<String, dynamic>()).toList()
    : const [];

/// What the conditions are decided against.
class ConditionContext {
  const ConditionContext({required this.states, required this.screen, this.userId});
  final HaStates states;

  /// The panel's logical size, which is what a CSS media query sees.
  final Size screen;

  /// The token's user; null until HA has said, and then `user` is not met.
  final String? userId;
}

/// Every entity the conditions read, `above` / `below` / `state` given as an
/// entity id included, so a card listens to exactly these.
Set<String> conditionEntities(Iterable<Map<String, dynamic>> conds) {
  final out = <String>{};
  for (final c in conds) {
    final e = c['entity'];
    if (e is String && e.isNotEmpty) out.add(e);
    for (final k in const ['state', 'state_not', 'above', 'below']) {
      for (final v in _values(c[k])) {
        if (v is String && _looksLikeEntity(v)) out.add(v);
      }
    }
    out.addAll(conditionEntities(_maps(c['conditions'])));
  }
  return out;
}

/// True when some condition is a `user` one, so the user id is worth asking.
bool needsUser(Iterable<Map<String, dynamic>> conds) => conds.any(
      (c) => _kind(c) == 'user' || needsUser(_maps(c['conditions'])),
    );

/// All of them hold (an empty list does).
bool conditionsMet(Iterable<Map<String, dynamic>> conds, ConditionContext ctx) =>
    conds.every((c) => conditionMet(c, ctx));

bool conditionMet(Map<String, dynamic> c, ConditionContext ctx) {
  switch (_kind(c)) {
    case 'state':
      final entity = c['entity']?.toString();
      if (entity == null) return true;
      final now = ctx.states.get(entity)?.state ?? 'unavailable';
      if (c.containsKey('state')) {
        return _resolved(c['state'], ctx).contains(now);
      }
      if (c.containsKey('state_not')) {
        return !_resolved(c['state_not'], ctx).contains(now);
      }
      return true;
    case 'numeric_state':
      final entity = c['entity']?.toString();
      if (entity == null) return true;
      final n = ctx.states.get(entity)?.numeric;
      if (n == null) return false;
      final above = _number(c['above'], ctx);
      final below = _number(c['below'], ctx);
      if (c['above'] != null && (above == null || !(n > above))) return false;
      if (c['below'] != null && (below == null || !(n < below))) return false;
      return true;
    case 'screen':
      final q = c['media_query']?.toString();
      return q == null || q.trim().isEmpty || mediaQueryMatches(q, ctx.screen);
    case 'user':
      final users = _values(c['users']).map((u) => u.toString()).toList();
      return ctx.userId != null && users.contains(ctx.userId);
    case 'and':
      return _maps(c['conditions']).every((x) => conditionMet(x, ctx));
    case 'or':
      final list = _maps(c['conditions']);
      return list.isEmpty || list.any((x) => conditionMet(x, ctx));
    default:
      return true;
  }
}

/// `condition`, or the legacy form: an entity with state / state_not.
String? _kind(Map<String, dynamic> c) {
  final k = c['condition'];
  if (k is String) return k;
  if (c['entity'] != null && (c.containsKey('state') || c.containsKey('state_not'))) {
    return 'state';
  }
  return null;
}

List<Object?> _values(Object? v) => v is List ? v : (v == null ? const [] : [v]);

bool _looksLikeEntity(String v) =>
    RegExp(r'^[a-z_]+\.[a-z0-9_]+$').hasMatch(v);

/// A state to compare against: an entity id that exists stands for its
/// state, as in HA; anything else is the literal value, as a string.
Set<String> _resolved(Object? v, ConditionContext ctx) => {
      for (final x in _values(v))
        if (x is String && _looksLikeEntity(x) && ctx.states.get(x) != null)
          ctx.states.get(x)!.state
        else if (x is bool)
          x ? 'on' : 'off'
        else if (x != null)
          x.toString(),
    };

num? _number(Object? v, ConditionContext ctx) {
  if (v is num) return v;
  if (v is String) {
    if (_looksLikeEntity(v)) return ctx.states.get(v)?.numeric;
    return num.tryParse(v);
  }
  return null;
}

/// The part of CSS media queries a Lovelace `screen` condition uses:
/// comma-separated alternatives, each `and`-joined features out of
/// `orientation`, `min-` / `max-` `width` / `height` and `aspect-ratio`, with
/// `only` and media types (`screen`, `all`) ignored and a leading `not`
/// honoured. A feature it does not know counts as matching.
bool mediaQueryMatches(String query, Size size) {
  for (final alt in query.toLowerCase().split(',')) {
    var q = alt.trim();
    if (q.isEmpty) continue;
    var negate = false;
    if (q.startsWith('not ')) {
      negate = true;
      q = q.substring(4);
    }
    var all = true;
    for (final part in q.split(RegExp(r'\s+and\s+'))) {
      if (!_featureMatches(part.trim(), size)) {
        all = false;
        break;
      }
    }
    if (all != negate) return true;
  }
  return false;
}

bool _featureMatches(String part, Size size) {
  if (part.isEmpty || part == 'only' || !part.startsWith('(')) {
    // a media type: screen, all, print (only screen and all are this)
    final t = part.replaceFirst(RegExp(r'^only\s+'), '');
    return t != 'print';
  }
  final m = RegExp(r'^\(\s*([a-z-]+)\s*(?::\s*([^)]*))?\)$').firstMatch(part);
  if (m == null) return true;
  final name = m.group(1)!;
  final value = (m.group(2) ?? '').trim();
  switch (name) {
    case 'orientation':
      // CSS: portrait when the height is at least the width, so a square
      // screen is portrait
      final portrait = size.height >= size.width;
      if (value == 'portrait') return portrait;
      if (value == 'landscape') return !portrait;
      return true;
    case 'min-width':
      final v = _px(value);
      return v == null || size.width >= v;
    case 'max-width':
      final v = _px(value);
      return v == null || size.width <= v;
    case 'min-height':
      final v = _px(value);
      return v == null || size.height >= v;
    case 'max-height':
      final v = _px(value);
      return v == null || size.height <= v;
    case 'min-aspect-ratio':
    case 'max-aspect-ratio':
    case 'aspect-ratio':
      final r = _ratio(value);
      if (r == null || size.height == 0) return true;
      final now = size.width / size.height;
      if (name == 'min-aspect-ratio') return now >= r;
      if (name == 'max-aspect-ratio') return now <= r;
      return (now - r).abs() < 0.001;
    default:
      return true;
  }
}

/// `600px`, `600`, `37.5em` / `rem` (16 px each); null otherwise.
double? _px(String v) {
  final m = RegExp(r'^([0-9.]+)\s*(px|em|rem)?$').firstMatch(v);
  if (m == null) return null;
  final n = double.tryParse(m.group(1)!);
  if (n == null) return null;
  return m.group(2) == 'em' || m.group(2) == 'rem' ? n * 16 : n;
}

double? _ratio(String v) {
  final p = v.split('/');
  final a = double.tryParse(p[0].trim());
  if (a == null) return null;
  if (p.length == 1) return a;
  final b = double.tryParse(p[1].trim());
  return b == null || b == 0 ? null : a / b;
}
