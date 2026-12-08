import 'dart:async';

import 'package:flutter/widgets.dart';

import '../config/dashboard.dart';
import '../ha/connection.dart';
import '../ha/states.dart';
import '../util/weather.dart';
import 'env.dart';

/// The forecast both weather cards draw: its own websocket subscription
/// (HA 2024.4+), the old attribute as a fallback, and only the slots that are
/// not over yet.
///
/// Cards repo issue 17 was two bugs here. A reconnect left the card holding
/// the dead subscription's handle, so it never asked again and the forecast
/// froze at whatever HA last sent; and nothing dropped the hours that had
/// gone by since, so by lunchtime the strip still opened at 06:00. Now a
/// dropped socket forgets the subscription (the socket took it along), the
/// next `online` takes it again, and one timer to the end of the first slot
/// shown moves the strip on by itself.
mixin ForecastFeed<T extends StatefulWidget> on State<T> {
  PanelEnv get forecastEnv;
  CardConfig get forecastConfig;

  List<dynamic>? _forecast;
  Future<void> Function()? _unsub;
  bool _subscribing = false;
  // bumped when the subscription goes, so a late answer is dropped
  int _gen = 0;
  Timer? _expiry;
  DateTime? _expiryAt;

  String get forecastType => forecastConfig.str('forecast_type') ?? 'daily';

  @override
  void initState() {
    super.initState();
    forecastEnv.conn.status.addListener(_onStatus);
    _onStatus();
  }

  @override
  void dispose() {
    forecastEnv.conn.status.removeListener(_onStatus);
    _gen++;
    _unsub?.call();
    _unsub = null;
    _expiry?.cancel();
    super.dispose();
  }

  void _onStatus() {
    if (forecastEnv.conn.status.value != HaStatus.online) {
      // the socket took the subscription with it; nothing to unsubscribe
      _gen++;
      _unsub = null;
      _subscribing = false;
      return;
    }
    if (_unsub == null && !_subscribing) _subscribe();
  }

  Future<void> _subscribe() async {
    if (!forecastConfig.boolOr('show_forecast', true)) return;
    final gen = _gen;
    _subscribing = true;
    try {
      final unsub = await forecastEnv.conn.subscribe(
        {
          'type': 'weather/subscribe_forecast',
          'forecast_type': forecastType,
          'entity_id': forecastConfig.str('entity') ?? '',
        },
        (ev) {
          if (!mounted || gen != _gen) return;
          setState(
            () => _forecast = (ev as Map?)?['forecast'] as List? ?? const [],
          );
        },
      );
      if (gen != _gen) return; // disposed, or the socket dropped meanwhile
      _unsub = unsub;
    } catch (_) {
      // Older core: the attribute fallback covers it.
    } finally {
      if (gen == _gen) _subscribing = false;
    }
  }

  /// What the card shows: up to `forecast_count` slots from now on. Arms the
  /// timer as a side effect, which is why it is read in build and nowhere else.
  List<dynamic> forecastList(HaState? s) {
    if (!forecastConfig.boolOr('show_forecast', true)) return const [];
    final source =
        _forecast ?? (s?.attributes['forecast'] as List?) ?? const [];
    final left = upcomingForecast(
      source,
      forecastType,
      DateTime.now(),
    ).take(forecastConfig.intOr('forecast_count', 4).clamp(1, 5)).toList();
    _arm(left.isEmpty ? null : forecastEnd(left.first, forecastType));
    return left;
  }

  void _arm(DateTime? at) {
    if (at == _expiryAt) return;
    _expiry?.cancel();
    _expiry = null;
    _expiryAt = at;
    if (at == null) return;
    final wait = at.difference(DateTime.now()) + const Duration(seconds: 1);
    _expiry = Timer(wait.isNegative ? Duration.zero : wait, () {
      _expiry = null;
      _expiryAt = null;
      if (mounted) setState(() {});
    });
  }
}
