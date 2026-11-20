import 'dart:async';

import 'package:flutter/services.dart';

/// What the microphone side says (android/.../voice/VoiceEngine.kt).
sealed class VoiceEvent {
  const VoiceEvent();
}

/// The wake word was heard.
class WakeHeard extends VoiceEvent {
  const WakeHeard();
}

/// 40 ms of 16 kHz mono PCM16 LE, only while streaming is on.
class AudioChunk extends VoiceEvent {
  const AudioChunk(this.pcm);
  final Uint8List pcm;
}

class VoiceError extends VoiceEvent {
  const VoiceError(this.message);
  final String message;
}

/// The highest wake word probability of the last minute: for tuning.
class WakePeak extends VoiceEvent {
  const WakePeak(this.value);
  final double value;
}

/// The microphone, behind an interface so tests can stand in for it.
abstract class VoiceIo {
  Stream<VoiceEvent> get events;

  /// Starts the mic. [model] is the .tflite's path, null for no wake word
  /// (only [stream] then gets audio flowing). False when Android had to ask
  /// for the permission first; it starts once granted.
  Future<bool> start({String? model, double cutoff, int window});
  Future<void> stop();

  /// On: forward audio as [AudioChunk]s and skip wake detection.
  Future<void> stream(bool on);

  /// Wake detection on or off (off while the panel speaks).
  Future<void> wake(bool on);

  /// Forget what the detector heard lately, plus a short deaf spell.
  Future<void> quiet();
}

class ChannelVoiceIo implements VoiceIo {
  static const _method = MethodChannel('nl.mennovanhout.nspanel/voice');
  static const _events = EventChannel('nl.mennovanhout.nspanel/voiceEvents');

  @override
  late final Stream<VoiceEvent> events = _events
      .receiveBroadcastStream()
      .map<VoiceEvent?>((e) {
        if (e is! Map) return null;
        return switch (e['type']) {
          'wake' => const WakeHeard(),
          'audio' when e['data'] is Uint8List => AudioChunk(
            e['data'] as Uint8List,
          ),
          'error' => VoiceError('${e['message']}'),
          'peak' => WakePeak((e['value'] as num?)?.toDouble() ?? 0),
          _ => null,
        };
      })
      .where((e) => e != null)
      .cast<VoiceEvent>();

  @override
  Future<bool> start({
    String? model,
    double cutoff = 0.97,
    int window = 5,
  }) async =>
      await _method.invokeMethod<bool>('start', {
        'model': model,
        'cutoff': cutoff,
        'window': window,
      }) ??
      false;

  @override
  Future<void> stop() => _method.invokeMethod('stop');

  @override
  Future<void> stream(bool on) => _method.invokeMethod('stream', on);

  @override
  Future<void> wake(bool on) => _method.invokeMethod('wake', on);

  @override
  Future<void> quiet() => _method.invokeMethod('quiet');
}
