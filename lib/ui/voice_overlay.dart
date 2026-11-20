import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../l10n/strings.dart';
import '../voice/assistant.dart';
import 'theme.dart';

/// The two colours of each state, from the Sammy AI card in HDashboards'
/// command center: cyan listening, magenta thinking, amber speaking.
@immutable
class VoiceLook {
  const VoiceLook(this.c1, this.c2);
  final Color c1, c2;

  static const listening = VoiceLook(Color(0xFF22D3EE), Color(0xFF3B82F6));
  static const thinking = VoiceLook(Color(0xFFE879F9), Color(0xFF7C3AED));
  static const responding = VoiceLook(Color(0xFFFBBF24), Color(0xFFF472B6));
  static const done = VoiceLook(Color(0xFF2DD4BF), Color(0xFFA78BFA));
  static const failed = VoiceLook(Color(0xFFFB7185), Color(0xFFBE185D));

  static VoiceLook of(VoiceState s, {bool failed = false}) => switch (s) {
    VoiceState.listening => listening,
    VoiceState.thinking => thinking,
    VoiceState.responding => responding,
    _ => failed ? VoiceLook.failed : done,
  };
}

/// Full screen while a conversation runs: an orb in the state's colours,
/// what the panel heard and what the assistant answered. It fades in at the
/// first `listening`, stays through `thinking` and `responding`, lingers a
/// moment on the answer, and fades out. A tap anywhere ends the conversation.
///
/// The one continuous animation in the app, and only while a conversation
/// runs: every moving part is a cached layer that is only scaled, turned or
/// faded (never repainted), the background is opaque, and once it has faded
/// in, [covering] lets the app stop painting what is underneath.
class VoiceOverlay extends StatefulWidget {
  const VoiceOverlay({
    super.key,
    required this.state,
    required this.heard,
    required this.reply,
    required this.failed,
    required this.onClose,
    this.covering,
    this.name = '',
  });

  final ValueListenable<VoiceState> state;
  final ValueListenable<String> heard;
  final ValueListenable<String> reply;
  final ValueListenable<bool> failed;
  final VoidCallback onClose;

  /// True while the overlay hides everything under it.
  final ValueNotifier<bool>? covering;

  /// The assistant's name for the header ("Sammy AI"); empty is "Assist".
  final String name;

  /// How long an answer (or an error) stays readable after the conversation
  /// ended; without one the overlay goes almost at once.
  static Duration linger = const Duration(seconds: 4);
  static Duration lingerEmpty = const Duration(milliseconds: 700);

  @override
  State<VoiceOverlay> createState() => _VoiceOverlayState();
}

class _VoiceOverlayState extends State<VoiceOverlay>
    with TickerProviderStateMixin {
  late final _fade = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 240),
  )..addStatusListener(_faded);
  late final _beat = AnimationController(vsync: this);
  late final _spin = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2600),
  );
  late final _ring = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1600),
  );
  Animation<double> _scale = const AlwaysStoppedAnimation(1);
  bool _shown = false;
  Timer? _hide;

  static bool _active(VoiceState s) =>
      s == VoiceState.listening ||
      s == VoiceState.thinking ||
      s == VoiceState.responding;

  @override
  void initState() {
    super.initState();
    widget.state.addListener(_changed);
    _changed();
  }

  @override
  void didUpdateWidget(VoiceOverlay old) {
    super.didUpdateWidget(old);
    if (old.state != widget.state) {
      old.state.removeListener(_changed);
      widget.state.addListener(_changed);
    }
  }

  @override
  void dispose() {
    widget.state.removeListener(_changed);
    _hide?.cancel();
    final covering = widget.covering;
    // the app root listens to it, and the tree is locked during dispose
    if (covering != null) scheduleMicrotask(() => covering.value = false);
    _fade.dispose();
    _beat.dispose();
    _spin.dispose();
    _ring.dispose();
    super.dispose();
  }

  void _faded(AnimationStatus s) {
    if (s == AnimationStatus.completed) widget.covering?.value = true;
    if (s == AnimationStatus.dismissed && mounted) {
      setState(() => _shown = false);
    }
  }

  void _changed() {
    if (!mounted) return;
    final s = widget.state.value;
    if (_active(s)) {
      _hide?.cancel();
      _shown = true;
      if (!_fade.isForwardOrCompleted) _fade.forward();
    } else if (_shown) {
      _hide?.cancel();
      final news = widget.reply.value.isNotEmpty || widget.failed.value;
      _hide = Timer(
        news ? VoiceOverlay.linger : VoiceOverlay.lingerEmpty,
        _close,
      );
    }
    _motion(s);
    setState(() {});
  }

  /// Breathing while listening, quick while thinking (with the particles
  /// turning), a speaking pulse while responding; still otherwise.
  void _motion(VoiceState s) {
    final (ms, amp) = switch (s) {
      VoiceState.listening => (1400, .05),
      VoiceState.thinking => (900, .03),
      VoiceState.responding => (420, .08),
      _ => (0, 0.0),
    };
    if (ms == 0) {
      _beat.stop();
      _spin.stop();
      _ring.stop();
      _scale = const AlwaysStoppedAnimation(1);
      return;
    }
    _scale = Tween<double>(
      begin: 1,
      end: 1 + amp,
    ).animate(CurvedAnimation(parent: _beat, curve: Curves.easeInOut));
    _beat.duration = Duration(milliseconds: ms);
    _beat.repeat(reverse: true);
    if (s == VoiceState.thinking) {
      _spin.repeat();
    } else {
      _spin.stop();
    }
    if (s == VoiceState.listening) {
      _ring.repeat();
    } else {
      _ring.stop();
    }
  }

  void _close() {
    _hide?.cancel();
    widget.covering?.value = false;
    _fade.reverse();
  }

  void _tap() {
    widget.onClose();
    _close();
  }

  @override
  Widget build(BuildContext context) {
    if (!_shown) return const SizedBox.shrink();
    final t = L.of(context);
    final s = widget.state.value;
    final failed = widget.failed.value && !_active(s);
    final look = VoiceLook.of(s, failed: failed);
    final (label, hint) = switch (s) {
      VoiceState.listening => (t.voiceListening, t.voiceListeningHint),
      VoiceState.thinking => (t.voiceThinking, t.voiceThinkingHint),
      VoiceState.responding => (t.voiceResponding, t.voiceRespondingHint),
      _ when failed => (t.voiceFailed, t.voiceFailedHint),
      _ => (t.voiceDone, t.voiceDoneHint),
    };
    final name = widget.name.trim().isEmpty ? 'Assist' : widget.name.trim();

    return FadeTransition(
      opacity: _fade,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _tap,
        // above the navigator there is no Material: this one gives the text
        // the theme's style and font
        child: Material(
          color: Ns.ground,
          child: Stack(
            children: [
              Positioned.fill(
                child: RepaintBoundary(
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 400),
                    child: DecoratedBox(
                      key: ValueKey(look),
                      decoration: BoxDecoration(
                        gradient: RadialGradient(
                          center: const Alignment(0, -0.3),
                          radius: 0.95,
                          colors: [
                            look.c1.withValues(alpha: .22),
                            look.c2.withValues(alpha: .06),
                            look.c2.withValues(alpha: 0),
                          ],
                          stops: const [0, .55, 1],
                        ),
                      ),
                      child: const SizedBox.expand(),
                    ),
                  ),
                ),
              ),
              SafeArea(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(22, 12, 12, 20),
                  child: Column(
                    children: [
                      _header(name, look, t),
                      Expanded(child: _orb(look, s)),
                      Text(
                        label,
                        textAlign: TextAlign.center,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: look.c1,
                          fontSize: 32,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -.5,
                          height: 1.1,
                        ),
                      ),
                      const SizedBox(height: 8),
                      SizedBox(
                        height: 112,
                        width: double.infinity,
                        child: _words(hint, failed),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _header(String name, VoiceLook look, Strings t) => Row(
    children: [
      Container(
        width: 10,
        height: 10,
        decoration: BoxDecoration(color: look.c1, shape: BoxShape.circle),
      ),
      const SizedBox(width: 10),
      Expanded(
        child: Text(
          name.toUpperCase(),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            color: Ns.muted,
            fontSize: 15,
            fontWeight: FontWeight.w700,
            letterSpacing: 2.4,
          ),
        ),
      ),
      Semantics(
        button: true,
        label: t.voiceClose,
        child: Container(
          width: 64,
          height: 64,
          decoration: BoxDecoration(
            color: Ns.text.withValues(alpha: .12),
            shape: BoxShape.circle,
          ),
          child: const Icon(Icons.close_rounded, size: 34, color: Ns.text),
        ),
      ),
    ],
  );

  Widget _orb(VoiceLook look, VoiceState s) => LayoutBuilder(
    builder: (context, c) {
      final d = math.min(c.maxWidth, c.maxHeight);
      return Center(
        child: SizedBox.square(
          dimension: d,
          child: Stack(
            alignment: Alignment.center,
            children: [
              if (s == VoiceState.listening)
                ScaleTransition(
                  scale: Tween<double>(begin: .8, end: 1.25).animate(_ring),
                  child: FadeTransition(
                    opacity: Tween<double>(begin: .7, end: 0).animate(_ring),
                    child: RepaintBoundary(
                      child: CustomPaint(
                        size: Size.square(d),
                        painter: _Ring(look.c1),
                      ),
                    ),
                  ),
                ),
              if (s == VoiceState.thinking)
                RotationTransition(
                  turns: _spin,
                  child: RepaintBoundary(
                    child: CustomPaint(
                      size: Size.square(d),
                      painter: _Particles(look.c1),
                    ),
                  ),
                ),
              ScaleTransition(
                scale: _scale,
                child: RepaintBoundary(
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 350),
                    child: CustomPaint(
                      key: ValueKey(look),
                      size: Size.square(d),
                      painter: _Orb(look),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    },
  );

  Widget _words(String hint, bool failed) => AnimatedBuilder(
    animation: Listenable.merge([widget.heard, widget.reply]),
    builder: (context, _) {
      final heard = widget.heard.value;
      final reply = widget.reply.value;
      return Column(
        mainAxisAlignment: MainAxisAlignment.start,
        children: [
          if (heard.isNotEmpty)
            Text(
              '“$heard”',
              textAlign: TextAlign.center,
              maxLines: reply.isEmpty ? 3 : 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Ns.muted,
                fontSize: 18,
                fontStyle: FontStyle.italic,
                height: 1.25,
              ),
            ),
          if (reply.isNotEmpty && !failed) ...[
            if (heard.isNotEmpty) const SizedBox(height: 6),
            Text(
              reply,
              textAlign: TextAlign.center,
              maxLines: heard.isEmpty ? 4 : 3,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Ns.text,
                fontSize: 20,
                fontWeight: FontWeight.w500,
                height: 1.25,
              ),
            ),
          ],
          if (heard.isEmpty && (reply.isEmpty || failed))
            Text(
              hint,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Ns.muted, fontSize: 18),
            ),
        ],
      );
    },
  );
}

/// The orb: a glow, a soft outer shell, a two-colour body, a highlight and a
/// white core - the HDashboards orb without its per-frame wobble and blur,
/// which this GPU cannot afford. Painted once per state.
class _Orb extends CustomPainter {
  const _Orb(this.look);
  final VoiceLook look;

  @override
  void paint(Canvas canvas, Size size) {
    final o = size.center(Offset.zero);
    final r = size.shortestSide * .25;
    Rect at(double radius, [Offset c = Offset.zero]) =>
        Rect.fromCircle(center: o + c, radius: radius);

    canvas.drawCircle(
      o,
      r * 2,
      Paint()
        ..shader = RadialGradient(
          colors: [
            look.c1.withValues(alpha: .42),
            look.c1.withValues(alpha: .12),
            look.c1.withValues(alpha: 0),
          ],
          stops: const [.2, .6, 1],
        ).createShader(at(r * 2)),
    );
    canvas.drawCircle(o, r * 1.12, Paint()..color = look.c2.withValues(alpha: .36));
    canvas.drawCircle(
      o,
      r,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [look.c1, look.c2],
        ).createShader(at(r)),
    );
    canvas.drawCircle(
      o,
      r * .97,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(-.35, -.4),
          radius: .95,
          colors: [
            Colors.white.withValues(alpha: .5),
            Colors.white.withValues(alpha: 0),
          ],
        ).createShader(at(r)),
    );
    canvas.drawCircle(o, r * .13, Paint()..color = Colors.white.withValues(alpha: .85));
  }

  @override
  bool shouldRepaint(_Orb old) => old.look != look;
}

/// Listening: one ring that grows out of the orb and fades, again and again.
class _Ring extends CustomPainter {
  const _Ring(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) => canvas.drawCircle(
    size.center(Offset.zero),
    size.shortestSide * .36,
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5
      ..color = color,
  );

  @override
  bool shouldRepaint(_Ring old) => old.color != color;
}

/// Thinking: seven sparks on a flattened orbit, turned as one layer.
class _Particles extends CustomPainter {
  const _Particles(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final o = size.center(Offset.zero);
    final rx = size.shortestSide * .36, ry = rx * .82;
    for (var i = 0; i < 7; i++) {
      final a = i / 7 * 2 * math.pi + (i.isEven ? .2 : 0);
      final p = o + Offset(math.cos(a) * rx, math.sin(a) * ry);
      final dot = 4.0 + (i % 3);
      canvas.drawCircle(
        p,
        dot * 2.2,
        Paint()
          ..shader = RadialGradient(
            colors: [color.withValues(alpha: .95), color.withValues(alpha: 0)],
          ).createShader(Rect.fromCircle(center: p, radius: dot * 2.2)),
      );
    }
  }

  @override
  bool shouldRepaint(_Particles old) => old.color != color;
}
