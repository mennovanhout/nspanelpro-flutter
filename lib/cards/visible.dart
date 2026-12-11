import 'package:flutter/widgets.dart';

import '../config/dashboard.dart';
import '../config/visibility.dart';
import 'env.dart';

/// A list of cards with their conditions applied: [builder] gets the indexes
/// of the cards that are shown now, in order, and lays them out.
///
/// Hiding happens in the list, not in the card, so a stack or a page closes
/// up around a hidden card: no gap left where it was, and a horizontal
/// stack's remaining cards share the row, as in HA. Key each built card by
/// its index (see [keyed]) so a card keeps its state when one before it
/// comes or goes.
///
/// Listens to exactly the entities the conditions read, and rebuilds only
/// when what is shown changes. A list without conditions costs nothing:
/// no listeners, the builder gets every index.
class VisibleCards extends StatefulWidget {
  const VisibleCards({
    super.key,
    required this.cards,
    required this.env,
    required this.builder,
  });

  final List<CardConfig> cards;
  final PanelEnv env;
  final Widget Function(BuildContext context, List<int> shown) builder;

  @override
  State<VisibleCards> createState() => _VisibleCardsState();
}

class _VisibleCardsState extends State<VisibleCards> {
  late List<List<Map<String, dynamic>>> _conds;
  bool _any = false;
  Listenable? _listening;
  String? _userId;
  int _userGen = -1;
  Size _size = Size.zero;
  List<int>? _shown;

  @override
  void initState() {
    super.initState();
    _setup();
  }

  @override
  void didUpdateWidget(VisibleCards old) {
    super.didUpdateWidget(old);
    if (!identical(old.cards, widget.cards) || !identical(old.env, widget.env)) {
      _teardown();
      _setup();
    }
  }

  @override
  void dispose() {
    _teardown();
    super.dispose();
  }

  void _setup() {
    _conds = [for (final c in widget.cards) conditionsOf(c)];
    _any = _conds.any((c) => c.isNotEmpty);
    _shown = null;
    if (!_any) return;
    final all = _conds.expand((c) => c);
    final ids = conditionEntities(all);
    if (ids.isNotEmpty) {
      _listening = Listenable.merge([for (final id in ids) widget.env.states.listen(id)])
        ..addListener(_recheck);
    }
    if (needsUser(all)) _askUser();
  }

  void _teardown() {
    _listening?.removeListener(_recheck);
    _listening = null;
  }

  /// The token's user, once per connection; a reconnect asks again.
  void _askUser() {
    final conn = widget.env.conn;
    if (_userGen == conn.generation) return;
    _userGen = conn.generation;
    conn.currentUserId().then((id) {
      if (!mounted || id == _userId) return;
      _userId = id;
      _recheck();
    });
  }

  List<int> _compute() {
    final ctx = ConditionContext(
      states: widget.env.states,
      screen: _size,
      userId: _userId,
    );
    return [
      for (var i = 0; i < widget.cards.length; i++)
        if (conditionsMet(_conds[i], ctx)) i,
    ];
  }

  void _recheck() {
    if (!mounted) return;
    final next = _compute();
    if (_shown != null && _same(next, _shown!)) return;
    setState(() => _shown = next);
  }

  static bool _same(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  @override
  Widget build(BuildContext context) {
    if (!_any) {
      return widget.builder(context, [for (var i = 0; i < widget.cards.length; i++) i]);
    }
    _size = MediaQuery.maybeSizeOf(context) ?? Size.zero;
    if (needsUser(_conds.expand((c) => c))) _askUser();
    _shown = _compute();
    return widget.builder(context, _shown!);
  }
}

/// A built card keyed by its place in the configured list, so it keeps its
/// state while cards before it are hidden or shown.
Widget keyed(int index, Widget child) => KeyedSubtree(key: ValueKey(index), child: child);
