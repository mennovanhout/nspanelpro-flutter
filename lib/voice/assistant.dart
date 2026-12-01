import 'dart:async';

import 'package:flutter/foundation.dart';

import '../config/settings.dart';
import '../ha/connection.dart';
import '../ha/states.dart';
import 'model.dart';
import 'voice_channel.dart';

/// `off` until the microphone runs; the other four are what
/// `input_select.*_status` and the MQTT `voice` sensor show.
enum VoiceState { off, idle, listening, thinking, responding }

/// The panel as a voice satellite for Home Assistant's Assist.
///
/// The wake word runs on the panel (VoiceEngine.kt); nothing leaves it until
/// that fires or [start] is called. Then one `assist_pipeline/run` from
/// speech to speech: the mic's PCM goes to HA as binary frames until HA's VAD
/// hears the end (or [vadTimeout] passes), HA does STT, the agent and TTS,
/// and the panel plays the answer - with the wake word off meanwhile, so
/// the panel does not wake itself. An answer that asks something back
/// (`continue_conversation`) listens again without a wake word.
///
/// A run started by the wake word carries the model's phrase
/// (`wake_word_phrase`), so when several devices hear it HA lets only the
/// first one through (`duplicate_wake_up_detected` for the rest, within 2 s).
/// Such a run stays out of sight until HA has accepted it (`stt-start`): a
/// panel that loses shows nothing and plays nothing.
class VoiceAssistant {
  VoiceAssistant({
    required this.conn,
    required this.states,
    required this.settings,
    required this.io,
    required this.play,
    required this.playAndWait,
    this.stopPlaying,
    this.vadTimeout = const Duration(seconds: 15),
    this.conversationTtl = const Duration(minutes: 5),
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now {
    conn.status.addListener(_onConnection);
  }

  final HaConnection conn;
  final HaStates states;
  final Settings settings;
  final VoiceIo io;

  /// A short sound, not waited for (the listening chime, the error buzz).
  final Future<void> Function(String ref) play;

  /// The spoken answer; completes when it finished playing.
  final Future<void> Function(String ref) playAndWait;

  /// Cuts the answer short, for [cancel].
  final Future<void> Function()? stopPlaying;

  /// How long the panel streams when HA never hears the end of the speech.
  final Duration vadTimeout;

  /// A follow-up within this long continues the same conversation.
  final Duration conversationTtl;
  final DateTime Function() _now;

  final state = ValueNotifier(VoiceState.off);

  /// What HA understood, once speech-to-text is done; empty meanwhile.
  final heard = ValueNotifier('');

  /// The answer as text, from the agent; empty until it has one.
  final reply = ValueNotifier('');

  /// The last conversation ended in an error rather than an answer.
  final failed = ValueNotifier(false);

  StreamSubscription<VoiceEvent>? _events;
  _Run? _run;
  String? _conversation;
  DateTime? _conversationAt;
  String? _reported;
  bool _disposed = false;

  /// The wake word as HA compares it across devices: the model's own
  /// `wake_word`, verbatim, so every device with that model sends the same.
  String? _phrase;

  bool get enabled => state.value != VoiceState.off;

  /// Starts the microphone; [model] null means no wake word, only [start].
  Future<void> enable({WakeWordModel? model}) async {
    if (_disposed) return;
    _events ??= io.events.listen(_onIo);
    final name = model?.name?.trim();
    _phrase = name == null || name.isEmpty ? null : name;
    final granted = await io.start(
      model: model?.path,
      cutoff: model?.cutoff ?? 0.97,
      window: model?.window ?? 5,
    );
    debugPrint(
      'voice: on, ${model == null ? 'no wake word' : 'wake word ${model.name ?? model.path} '
                '(cutoff ${model.cutoff}, window ${model.window})'}'
      '${granted ? '' : ', waiting for the microphone permission'}',
    );
    _set(VoiceState.idle);
  }

  Future<void> disable() async {
    final r = _run;
    if (r != null) _finish(r);
    await io.stop();
    _set(VoiceState.off);
  }

  /// A conversation without the wake word: a button on HA's device page.
  Future<void> start() => _start(wake: false);

  Future<void> _start({required bool wake}) async {
    // off, already talking, or a wake word HA has not accepted yet
    if (state.value != VoiceState.idle || _run != null) return;
    if (!conn.isOnline) {
      debugPrint('voice: not connected to Home Assistant');
      return;
    }
    await _begin(followUp: false, phrase: wake ? _phrase : null);
  }

  /// Ends the conversation now: the overlay's tap. HA's run is released,
  /// the answer stops, and the wake word listens again.
  Future<void> cancel() async {
    final r = _run;
    if (r == null) return;
    debugPrint('voice: cancelled');
    _finish(r);
    await stopPlaying?.call();
  }

  Future<void> dispose() async {
    _disposed = true;
    conn.status.removeListener(_onConnection);
    final r = _run;
    if (r != null) _finish(r);
    await _events?.cancel();
    try {
      await io.stop();
    } catch (_) {
      // the engine is going away with the activity anyway
    }
    state.dispose();
    heard.dispose();
    reply.dispose();
    failed.dispose();
  }

  // ---- the run ---------------------------------------------------------------

  /// [phrase]: the wake word that started it, for HA's duplicate check; the
  /// run then waits for HA's `stt-start` before it shows itself.
  Future<void> _begin({required bool followUp, String? phrase}) async {
    final r = _run = _Run(followUp: followUp, pending: phrase != null);
    heard.value = '';
    reply.value = '';
    failed.value = false;
    if (!r.pending) _listening(r);
    final at = _conversationAt;
    final conversation = at != null && _now().difference(at) < conversationTtl
        ? _conversation
        : null;
    try {
      final unsub = await conn.subscribe({
        'type': 'assist_pipeline/run',
        'start_stage': 'stt',
        'end_stage': 'tts',
        'input': {'sample_rate': 16000, 'wake_word_phrase': ?phrase},
        if (settings.voicePipeline.isNotEmpty)
          'pipeline': settings.voicePipeline,
        'conversation_id': ?conversation,
        'timeout': 60,
      }, (ev) => _onEvent(r, ev));
      if (r.done) {
        unawaited(unsub());
      } else {
        r.unsub = unsub;
      }
    } catch (e) {
      debugPrint('voice: the pipeline refused to start: $e');
      if (r.pending) _listening(r); // so the failure is seen and heard
      failed.value = true;
      if (settings.voiceSounds) unawaited(play('sound:oops'));
      _finish(r);
    }
  }

  /// The run is HA's: the overlay, the sammy_status, the chime.
  void _listening(_Run r) {
    r.pending = false;
    _set(VoiceState.listening);
    if (settings.voiceSounds) unawaited(play('sound:listen'));
  }

  void _onEvent(_Run r, dynamic ev) {
    if (r.done || ev is! Map) return;
    final data = ev['data'] is Map ? ev['data'] as Map : const {};
    switch (ev['type']) {
      case 'run-start':
        final h = (data['runner_data'] as Map?)?['stt_binary_handler_id'];
        if (h is! int) return;
        r.handler = h;
        r.streaming = true;
        unawaited(io.stream(true));
        r.vad = Timer(vadTimeout, () {
          debugPrint('voice: no end of speech after ${vadTimeout.inSeconds} s');
          _endSpeech(r);
        });
      case 'stt-start':
        if (r.pending) _listening(r);
      case 'stt-vad-end':
        _endSpeech(r);
      case 'stt-end':
        _endSpeech(r);
        final text = (data['stt_output'] as Map?)?['text'];
        if (text is String) heard.value = text.trim();
      case 'intent-end':
        final out = data['intent_output'] as Map?;
        final id = out?['conversation_id'];
        if (id is String && id.isNotEmpty) {
          _conversation = id;
          _conversationAt = _now();
        }
        r.continues = out?['continue_conversation'] == true;
        final speech =
            (((out?['response'] as Map?)?['speech'] as Map?)?['plain']
                as Map?)?['speech'];
        if (speech is String) reply.value = speech.trim();
      case 'tts-end':
        final url = (data['tts_output'] as Map?)?['url'];
        if (url is String && url.isNotEmpty) unawaited(_speak(r, url));
      case 'error':
        final code = data['code'];
        if (code == 'duplicate_wake_up_detected') {
          // another device heard it first and answers: not a failure here
          debugPrint('voice: another device answers this one');
          _finish(r);
          return;
        }
        debugPrint('voice: $code: ${data['message']}');
        // silence after "anything else?" is an answer, not a failure
        final expected = r.followUp && code == 'stt-no-text-recognized';
        if (!expected) failed.value = true;
        if (settings.voiceSounds && !expected) unawaited(play('sound:oops'));
        _finish(r);
      case 'run-end':
        if (!r.speaking) _finish(r);
    }
  }

  /// The end of what was said: the mic goes back to listening for the wake
  /// word, and HA gets the empty frame that closes its audio stream.
  void _endSpeech(_Run r) {
    if (!r.streaming || r.done) return;
    r.streaming = false;
    r.vad?.cancel();
    unawaited(io.stream(false));
    conn.sendBinary(r.handler!, const []);
    if (settings.voiceSounds) unawaited(play('sound:heard'));
    _set(VoiceState.thinking);
  }

  Future<void> _speak(_Run r, String url) async {
    r.speaking = true;
    _endSpeech(r);
    _set(VoiceState.responding);
    await io.wake(false);
    try {
      await playAndWait(url);
    } catch (e) {
      debugPrint('voice: playing the answer: $e');
    }
    if (r.done) return; // stopped meanwhile; _finish put the wake word back
    r.speaking = false;
    await io.wake(true);
    await io.quiet();
    final again = r.continues && conn.isOnline && !_disposed;
    _finish(r, next: again);
    if (again) await _begin(followUp: true);
  }

  /// [next]: another run follows at once, so no `idle` in between.
  void _finish(_Run r, {bool next = false}) {
    if (r.done) return;
    r.done = true;
    r.vad?.cancel();
    if (r.streaming) {
      r.streaming = false;
      unawaited(io.stream(false));
    }
    if (r.speaking) unawaited(io.wake(true));
    final unsub = r.unsub;
    if (unsub != null) unawaited(unsub());
    if (identical(_run, r)) _run = null;
    if (!next && state.value != VoiceState.off && !_disposed) {
      _set(VoiceState.idle);
    }
  }

  void _onConnection() {
    if (conn.status.value == HaStatus.online) {
      // HA may have restarted, or missed the last change while we were
      // away: say it again on the next change
      _reported = null;
      return;
    }
    final r = _run;
    if (r == null) return;
    debugPrint('voice: lost Home Assistant mid-conversation');
    _finish(r);
  }

  /// Tells HA the current state again (after a reconnect, once the states
  /// are in, so the helper is known).
  void report() {
    if (enabled) _set(state.value);
  }

  void _onIo(VoiceEvent e) {
    switch (e) {
      case WakeHeard():
        debugPrint('voice: wake word');
        unawaited(_start(wake: true));
      case AudioChunk(:final pcm):
        final r = _run;
        if (r != null && r.streaming && !r.done) {
          conn.sendBinary(r.handler!, pcm);
        }
      case VoiceError(:final message):
        debugPrint('voice: $message');
      case WakePeak(:final value):
        debugPrint(
          'voice: wake word peak ${value.toStringAsFixed(3)} in the last minute',
        );
    }
  }

  // ---- the status, for HA ----------------------------------------------------

  void _set(VoiceState s) {
    if (_disposed) return;
    if (state.value != s) debugPrint('voice: ${s.name}');
    state.value = s;
    if (s == VoiceState.off) return;
    // the helper (input_select.sammy_status, say) that dashboards and other
    // systems show; skipped when HA has no such entity
    final id = settings.voiceStatusEntity;
    if (id.isEmpty || states.get(id) == null || _reported == s.name) return;
    _reported = s.name;
    conn.callService('input_select', 'select_option', {
      'entity_id': id,
      'option': s.name,
    });
  }
}

class _Run {
  _Run({required this.followUp, this.pending = false});

  /// Started by an answer that asked something back, not by a wake word.
  final bool followUp;

  /// Started by the wake word and not yet accepted by HA (no `stt-start`):
  /// another device may have heard it first.
  bool pending;
  int? handler;
  bool streaming = false;
  bool speaking = false;
  bool continues = false;
  bool done = false;
  Timer? vad;
  Future<void> Function()? unsub;
}
