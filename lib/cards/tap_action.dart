import 'package:flutter/services.dart';

import 'env.dart';

/// Home Assistant's own `tap_action` shape - the one Mushroom and the built-in
/// cards take - so a config written for those moves across unchanged. Only a
/// map with an `action` counts; anything else means "not set".
bool hasTapAction(Object? a) => a is Map && a['action'] is String;

/// The action a tap on an entry runs: the entry's own, then the card's, else
/// null (the card keeps its old behaviour). Mirrors `_tap` in the web bundle.
Map<String, dynamic>? tapActionFor(
  Map<String, dynamic>? item,
  Map<String, dynamic> card,
) {
  final own = item?['tap_action'];
  if (hasTapAction(own)) return (own as Map).cast<String, dynamic>();
  final shared = card['tap_action'];
  if (hasTapAction(shared)) return (shared as Map).cast<String, dynamic>();
  return null;
}

/// Runs what a panel without the HA frontend can run: `toggle` (the tapped
/// entity) and `perform-action` / the older `call-service`. `more-info`,
/// `navigate`, `url` and the rest need a browser and do nothing here, which is
/// what the cards README says. Returns whether anything was sent, so the
/// caller only acknowledges a tap that did something.
bool runTapAction(PanelEnv env, String entity, Map<String, dynamic> action) {
  switch (action['action']) {
    case 'toggle':
      if (entity.isEmpty) return false;
      env.conn.callService('homeassistant', 'toggle', {'entity_id': entity});
    case 'perform-action':
    case 'call-service':
      final name =
          (action['perform_action'] ?? action['service'])?.toString() ?? '';
      final dot = name.indexOf('.');
      if (dot < 1) return false;
      // call_service takes the target's keys as service data, which is how HA
      // itself folded `target` in before it had a field of its own.
      final data = <String, dynamic>{
        ...?((action['data'] ?? action['service_data']) as Map?)
            ?.cast<String, dynamic>(),
        ...?(action['target'] as Map?)?.cast<String, dynamic>(),
      };
      env.conn.callService(
        name.substring(0, dot),
        name.substring(dot + 1),
        data,
      );
    default:
      return false;
  }
  HapticFeedback.lightImpact();
  return true;
}
