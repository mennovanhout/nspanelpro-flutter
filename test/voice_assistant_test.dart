import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:nspanel_app/config/settings.dart';
import 'package:nspanel_app/ha/connection.dart';
import 'package:nspanel_app/ha/states.dart';
import 'package:nspanel_app/voice/assistant.dart';
import 'package:nspanel_app/voice/model.dart';
import 'package:nspanel_app/voice/voice_channel.dart';

import 'connection_test.dart' show FakeHa, st;

/// The microphone side, as a log of what Dart asked of it.
class FakeVoiceIo implements VoiceIo {
  final _events = StreamController<VoiceEvent>.broadcast();
  final log = <String>[];

  @override
  Stream<VoiceEvent> get events => _events.stream;

  void emit(VoiceEvent e) => _events.add(e);

  @override
  Future<bool> start({
    String? model,
    double cutoff = 0.97,
    int window = 5,
  }) async {
    log.add('start ${model ?? '-'} $cutoff $window');
    return true;
  }

  @override
  Future<void> stop() async => log.add('stop');

  @override
  Future<void> stream(bool on) async => log.add('stream $on');

  @override
  Future<void> wake(bool on) async => log.add('wake $on');

  @override
  Future<void> quiet() async => log.add('quiet');
}

const status = 'input_select.sammy_status';

void main() {
  late FakeHa ha;
  late HaStates states;
  late HaConnection conn;
  late FakeVoiceIo io;
  late VoiceAssistant va;
  late List<VoiceState> seen;
  late List<String> played;
  Completer<void>? answer;

  VoiceAssistant make({
    Map<String, dynamic> voice = const {'status_entity': status},
    Duration vadTimeout = const Duration(seconds: 15),
  }) {
    final a = VoiceAssistant(
      conn: conn,
      states: states,
      settings: Settings(url: 'http://ha:8123', token: 'good', voice: voice),
      io: io,
      play: (ref) async => played.add(ref),
      playAndWait: (ref) async {
        played.add('answer $ref');
        await answer?.future;
      },
      stopPlaying: () async => played.add('stop'),
      vadTimeout: vadTimeout,
    );
    a.state.addListener(() => seen.add(a.state.value));
    return a;
  }

  setUp(() async {
    ha = FakeHa({
      status: st(status, 'idle', {
        'options': ['idle', 'listening', 'thinking', 'responding'],
      }),
    });
    states = HaStates();
    conn = HaConnection(
      transportFactory: () async => ha,
      token: 'good',
      states: states,
    );
    final ready = Completer<void>();
    conn.onReady = ready.complete;
    await conn.start();
    await ready.future;
    io = FakeVoiceIo();
    seen = [];
    played = [];
    answer = null;
    va = make();
  });

  tearDown(() => conn.dispose());

  /// [n] chunks of 40 ms from the microphone.
  Future<void> talk(int n) async {
    for (var i = 0; i < n; i++) {
      io.emit(AudioChunk(Uint8List.fromList([1, 2, 3, 4])));
    }
    await pumpEventQueue();
  }

  Future<void> hear() async {
    io.emit(const WakeHeard());
    await pumpEventQueue();
  }

  List<String> reported() => [
    for (final c in ha.calls)
      if (c.startsWith('input_select.select_option'))
        RegExp(r'"option":"(\w+)"').firstMatch(c)!.group(1)!,
  ];

  test(
    'wake word to answer: stream, end of speech, think, speak, listen again',
    () async {
      ha.vadAfterFrames = 3;
      await va.enable(
        model: const WakeWordModel(path: '/m.tflite', cutoff: 0.9, window: 4),
      );
      expect(io.log, ['start /m.tflite 0.9 4']);
      await hear();

      final run = ha.runs.single;
      expect(run['start_stage'], 'stt');
      expect(run['end_stage'], 'tts');
      expect(run['input'], {'sample_rate': 16000});
      expect(
        run.containsKey('pipeline'),
        isFalse,
        reason: "HA's preferred one",
      );
      expect(run.containsKey('conversation_id'), isFalse);
      expect(io.log.last, 'stream true');

      await talk(3); // HA's VAD hears the end after the third
      await pumpEventQueue();
      await talk(2); // too late: the mic is listening for the wake word again

      expect(ha.binary.length, 4);
      expect(
        ha.binary.every((f) => f.first == 7),
        isTrue,
        reason: 'the handler id',
      );
      expect(ha.binary.take(3), everyElement([7, 1, 2, 3, 4]));
      expect(ha.binary.last, [7], reason: 'the empty frame ends the stream');

      expect(seen, [
        VoiceState.idle,
        VoiceState.listening,
        VoiceState.thinking,
        VoiceState.responding,
        VoiceState.idle,
      ]);
      expect(io.log, [
        'start /m.tflite 0.9 4',
        'stream true',
        'stream false',
        'wake false',
        'wake true',
        'quiet',
      ]);
      expect(played, [
        'sound:listen',
        'sound:heard',
        'answer /api/tts_proxy/x.mp3',
      ]);
      expect(reported(), [
        'idle',
        'listening',
        'thinking',
        'responding',
        'idle',
      ]);
      expect(
        ha.sent.where((m) => m['type'] == 'unsubscribe_events').length,
        1,
        reason: 'the finished run is released',
      );
    },
  );

  test(
    'the wake word stays off until the answer has finished playing',
    () async {
      ha.vadAfterFrames = 1;
      answer = Completer();
      await va.enable();
      await hear();
      await talk(1);
      await pumpEventQueue();
      expect(va.state.value, VoiceState.responding);
      expect(io.log.last, 'wake false');

      await hear(); // the panel hearing itself, say: ignored
      expect(ha.runs.length, 1);

      answer!.complete();
      await pumpEventQueue();
      expect(io.log.sublist(io.log.length - 2), ['wake true', 'quiet']);
      expect(va.state.value, VoiceState.idle);
    },
  );

  test(
    'no end of speech from HA: the panel ends it after the timeout',
    () async {
      va = make(vadTimeout: const Duration(milliseconds: 40));
      await va.enable();
      await hear();
      await talk(2);
      expect(va.state.value, VoiceState.listening);
      await Future<void>.delayed(const Duration(milliseconds: 80));
      await pumpEventQueue();
      expect(ha.binary.last, [7]);
      expect(io.log, contains('stream false'));
      expect(va.state.value, VoiceState.idle);
    },
  );

  test('an error ends the run with the error sound', () async {
    ha.vadAfterFrames = 1;
    ha.pipelineError = 'intent-failed';
    await va.enable();
    await hear();
    await talk(1);
    await pumpEventQueue();
    expect(played, ['sound:listen', 'sound:heard', 'sound:oops']);
    expect(io.log, isNot(contains('wake false')));
    expect(seen.last, VoiceState.idle);
  });

  test(
    'an answer that asks back listens again, in the same conversation',
    () async {
      ha.vadAfterFrames = 1;
      ha.continueConversation = true;
      await va.enable();
      await hear();
      await talk(1);
      await pumpEventQueue();

      expect(ha.runs.length, 2, reason: 'no wake word needed');
      expect(ha.runs.last['conversation_id'], 'conv-1');
      expect(va.state.value, VoiceState.listening);

      // silence instead of an answer: the conversation is over, quietly
      ha.continueConversation = false;
      ha.pipelineError = 'stt-no-text-recognized';
      await talk(1);
      await pumpEventQueue();
      expect(va.state.value, VoiceState.idle);
      expect(played.where((p) => p == 'sound:oops'), isEmpty);
      expect(seen, [
        VoiceState.idle,
        VoiceState.listening,
        VoiceState.thinking,
        VoiceState.responding,
        VoiceState.listening, // no idle in between
        VoiceState.thinking,
        VoiceState.idle,
      ]);

      // a new wake word soon after still continues that conversation
      ha.pipelineError = null;
      await hear();
      expect(ha.runs.last['conversation_id'], 'conv-1');
    },
  );

  test('an answer without speech goes straight back to idle', () async {
    ha.vadAfterFrames = 1;
    ha.speaks = false;
    await va.enable();
    await hear();
    await talk(1);
    await pumpEventQueue();
    expect(va.state.value, VoiceState.idle);
    expect(played, ['sound:listen', 'sound:heard']);
  });

  group('several devices hear the wake word', () {
    const sammy = WakeWordModel(
      path: '/m.tflite',
      cutoff: 0.95,
      window: 5,
      name: 'hey sammy',
    );

    test('the run carries the phrase, verbatim, for HA to compare', () async {
      ha.vadAfterFrames = 1;
      ha.continueConversation = true;
      await va.enable(model: sammy);
      await hear();
      expect(ha.runs.single['input'], {
        'sample_rate': 16000,
        'wake_word_phrase': 'hey sammy',
      });
      await talk(1);
      await pumpEventQueue();
      expect(
        (ha.runs.last['input'] as Map).containsKey('wake_word_phrase'),
        isFalse,
        reason: 'a follow-up was not woken: nothing to deduplicate',
      );
    });

    test('the button sends no phrase', () async {
      await va.enable(model: sammy);
      await va.start();
      await pumpEventQueue();
      expect(
        (ha.runs.single['input'] as Map).containsKey('wake_word_phrase'),
        isFalse,
      );
    });

    test('a model without a name sends no phrase', () async {
      await va.enable(
        model: const WakeWordModel(path: '/m.tflite', cutoff: 0.9, window: 5),
      );
      await hear();
      expect(ha.runs.single['input'], {'sample_rate': 16000});
    });

    test('another device was first: nothing seen, nothing heard', () async {
      ha.claimedPhrase = 'hey sammy';
      await va.enable(model: sammy);
      await hear();
      await pumpEventQueue();
      expect(ha.runs, hasLength(1));
      expect(seen, [VoiceState.idle], reason: 'never listening, no overlay');
      expect(played, isEmpty, reason: 'no chime, no error sound');
      expect(va.failed.value, isFalse);
      expect(reported(), ['idle'], reason: 'sammy_status untouched');
      expect(
        io.log.last,
        'stream false',
        reason: 'the mic went back to the wake word',
      );
      expect(io.log, isNot(contains('wake false')));
      expect(
        ha.sent.where((m) => m['type'] == 'unsubscribe_events'),
        hasLength(1),
      );

      // the next wake word is this panel's again
      ha.claimedPhrase = null;
      await hear();
      expect(ha.runs, hasLength(2));
      expect(va.state.value, VoiceState.listening);
      expect(played, ['sound:listen']);
    });

    test('until HA accepts it, a second wake word is ignored', () async {
      await va.enable(model: sammy);
      io.emit(const WakeHeard());
      io.emit(const WakeHeard());
      await pumpEventQueue();
      expect(ha.runs, hasLength(1));
    });
  });

  test('the button starts a conversation without the wake word', () async {
    await va.enable();
    await va.start();
    await pumpEventQueue();
    expect(ha.runs.length, 1);
    expect(va.state.value, VoiceState.listening);
  });

  test(
    'a pipeline from the settings; no status entity, no service calls',
    () async {
      va = make(voice: {'pipeline': 'sammy-ai', 'sounds': false});
      ha.vadAfterFrames = 1;
      await va.enable();
      await hear();
      await talk(1);
      await pumpEventQueue();
      expect(ha.runs.single['pipeline'], 'sammy-ai');
      expect(reported(), isEmpty);
      expect(played, ['answer /api/tts_proxy/x.mp3']);
    },
  );

  test('a status entity HA does not have is left alone', () async {
    va = make(voice: {'status_entity': 'input_select.nope'});
    await va.enable();
    await hear();
    expect(reported(), isEmpty);
  });

  test('losing HA mid-conversation stops the stream and goes idle', () async {
    await va.enable();
    await hear();
    await talk(1);
    await ha.close();
    await pumpEventQueue();
    expect(conn.isOnline, isFalse);
    expect(io.log.last, 'stream false');
    expect(va.state.value, VoiceState.idle);

    await talk(1);
    expect(ha.binary.length, 1, reason: 'nothing sent into a dead socket');
  });

  test('off stops the microphone', () async {
    await va.enable();
    await va.disable();
    expect(io.log.last, 'stop');
    expect(va.state.value, VoiceState.off);
    await hear();
    expect(ha.runs, isEmpty);
  });

  test('what was heard and answered, for the overlay', () async {
    ha.vadAfterFrames = 1;
    await va.enable();
    await hear();
    expect(va.heard.value, '');
    await talk(1);
    await pumpEventQueue();
    expect(va.heard.value, 'what time is it');
    expect(va.reply.value, 'It is noon');
    expect(va.failed.value, isFalse);

    // the next conversation starts clean, and a failure is marked
    ha.pipelineError = 'intent-failed';
    await hear();
    expect(va.heard.value, '');
    expect(va.reply.value, '');
    await talk(1);
    await pumpEventQueue();
    expect(va.failed.value, isTrue);
  });

  test('cancel: the run is released, the answer stops, back to idle', () async {
    await va.enable();
    await hear();
    await talk(1);
    await va.cancel();
    await pumpEventQueue();
    expect(va.state.value, VoiceState.idle);
    expect(io.log.last, 'stream false');
    expect(played.last, 'stop');
    expect(
      ha.sent.where((m) => m['type'] == 'unsubscribe_events'),
      hasLength(1),
    );
    await talk(1);
    expect(ha.binary.length, 1, reason: 'no audio after the cancel');
  });
}
