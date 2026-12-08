import 'package:flutter/material.dart';

import '../config/dashboard.dart';
import '../ha/connection.dart';
import '../ui/fill_card.dart';
import '../ui/theme.dart';
import '../util/color.dart';
import '../util/icons.dart';
import '../util/markdown.dart';
import 'env.dart';

/// Text you write yourself, with Home Assistant templates in it.
///
/// `content` is Markdown (the subset in util/markdown.dart) and may carry
/// Jinja. A template is rendered by Home Assistant over the websocket with
/// `render_template`, which is a subscription: HA sends the text again
/// whenever an entity it reads changes, and every minute when it reads
/// `now()`. So the panel never evaluates a template itself, and a countdown
/// written as a template ticks at HA's pace, not the panel's.
///
/// Content without `{{` or `{%` is drawn as it is and never touches the
/// socket.
class MarkdownCard extends StatefulWidget {
  const MarkdownCard({super.key, required this.config, required this.env});
  final CardConfig config;
  final PanelEnv env;

  @override
  State<MarkdownCard> createState() => _MarkdownCardState();
}

/// HA's `markdown` card in our terms. Its other options (card_size,
/// entity_id, theme) have no meaning on the panel and are dropped.
CardConfig markdownConfigFromHa(CardConfig ha) => {
      'type': 'custom:nspanel-markdown-card',
      'content': ha['content'],
      if (ha['title'] != null) 'title': ha['title'],
      if (ha['text_only'] == true) 'transparent': true,
      if (ha['height'] != null) 'height': ha['height'],
    };

bool isTemplate(String s) => s.contains('{{') || s.contains('{%');

class _MarkdownCardState extends State<MarkdownCard> {
  CardConfig get c => widget.config;
  String get content => c.str('content') ?? '';

  /// HA's latest rendering; null until the first one arrives.
  String? _rendered;
  String? _error;
  Future<void> Function()? _unsub;
  bool _subscribing = false;
  int _token = 0; // drops an answer to a subscription that is no longer wanted

  @override
  void initState() {
    super.initState();
    widget.env.conn.status.addListener(_onStatus);
    _onStatus();
  }

  @override
  void didUpdateWidget(covariant MarkdownCard old) {
    super.didUpdateWidget(old);
    if (old.config['content'] != c['content'] || old.env.conn != widget.env.conn) {
      old.env.conn.status.removeListener(_onStatus);
      widget.env.conn.status.addListener(_onStatus);
      _release();
      _rendered = null;
      _error = null;
      _onStatus();
    }
  }

  @override
  void dispose() {
    widget.env.conn.status.removeListener(_onStatus);
    _release();
    super.dispose();
  }

  void _release() {
    _token++;
    final u = _unsub;
    _unsub = null;
    _subscribing = false;
    u?.call();
  }

  /// A subscription does not survive the socket: forget it when the
  /// connection drops, take a new one when it is back.
  void _onStatus() {
    if (!isTemplate(content)) return;
    if (widget.env.conn.status.value != HaStatus.online) {
      _token++;
      _unsub = null; // the socket took it with it; nothing to unsubscribe
      _subscribing = false;
      return;
    }
    _subscribe();
  }

  Future<void> _subscribe() async {
    if (_unsub != null || _subscribing) return;
    _subscribing = true;
    final mine = ++_token;
    try {
      final unsub = await widget.env.conn.subscribe(
        {
          'type': 'render_template',
          'template': content,
          'strict': false,
          'report_errors': true,
        },
        (ev) {
          if (!mounted || mine != _token || ev is! Map) return;
          setState(() {
            if (ev['result'] != null) {
              _rendered = ev['result'].toString();
              _error = null;
            } else if (ev['error'] != null) {
              _error = ev['error'].toString();
            }
          });
        },
      );
      if (mine != _token) {
        unsub(); // released or reconnected while we waited
        return;
      }
      _unsub = unsub;
    } catch (e) {
      // HA refuses a template that does not parse at subscribe time.
      if (mounted && mine == _token) setState(() => _error = '$e');
    } finally {
      if (mine == _token) _subscribing = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final accent = parseHex(c.str('accent')) ?? Ns.text;
    final center = c.str('align') == 'center';
    final transparent = c.boolOr('transparent', false);
    final icon = c.str('icon');
    final title = c.str('title') ?? c.str('name');

    final text = isTemplate(content) ? (_rendered ?? (_error == null ? '…' : '')) : content;
    final body = _error != null && _rendered == null
        ? Text(_error!, style: const TextStyle(color: Ns.danger, fontSize: 14, height: 1.4))
        : MarkdownView(parseMarkdown(text), accent: accent, center: center);

    final head = (icon == null && title == null)
        ? null
        : Row(children: [
            if (icon != null) IconBox(mdi(icon)),
            if (icon != null && title != null) const SizedBox(width: 14),
            if (title != null)
              Expanded(
                child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: nameStyle),
              ),
          ]);

    return Container(
      height: c.numOr('height', 200),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: transparent ? Colors.transparent : Ns.surface,
        borderRadius: BorderRadius.circular(Ns.radius),
      ),
      padding: transparent
          ? const EdgeInsets.symmetric(horizontal: 4, vertical: 2)
          : const EdgeInsets.fromLTRB(20, 18, 20, 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (head != null) ...[head, const SizedBox(height: 12)],
          // Too much text is cut at the bottom, never squeezed or scrolled:
          // the card keeps the height the dashboard gave it.
          Expanded(
            child: ClipRect(
              child: OverflowBox(
                alignment: center ? Alignment.center : Alignment.topLeft,
                minHeight: 0,
                maxHeight: double.infinity,
                child: body,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
