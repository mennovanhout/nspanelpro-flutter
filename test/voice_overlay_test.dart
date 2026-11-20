import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nspanel_app/ui/voice_overlay.dart';
import 'package:nspanel_app/voice/assistant.dart';

void main() {
  late ValueNotifier<VoiceState> state;
  late ValueNotifier<String> heard, reply;
  late ValueNotifier<bool> failed, covering;
  late int closed;

  Future<void> show(WidgetTester t) async {
    state = ValueNotifier(VoiceState.idle);
    heard = ValueNotifier('');
    reply = ValueNotifier('');
    failed = ValueNotifier(false);
    covering = ValueNotifier(false);
    closed = 0;
    await t.pumpWidget(
      MaterialApp(
        home: VoiceOverlay(
          state: state,
          heard: heard,
          reply: reply,
          failed: failed,
          covering: covering,
          onClose: () => closed++,
          name: 'Sammy AI',
        ),
      ),
    );
  }

  testWidgets('nothing until a conversation starts', (t) async {
    await show(t);
    expect(find.text('SAMMY AI'), findsNothing);
    state.value = VoiceState.off;
    await t.pump();
    expect(find.text('SAMMY AI'), findsNothing);
  });

  testWidgets('in on listening, covering once faded in, through to the answer', (t) async {
    await show(t);
    state.value = VoiceState.listening;
    await t.pump();
    expect(find.text('Listening'), findsOneWidget);
    expect(covering.value, isFalse, reason: 'still fading in');
    await t.pump(const Duration(milliseconds: 300));
    expect(covering.value, isTrue);

    state.value = VoiceState.thinking;
    heard.value = 'what time is it';
    await t.pump(const Duration(milliseconds: 100));
    expect(find.text('Thinking'), findsOneWidget);
    expect(find.text('“what time is it”'), findsOneWidget);

    reply.value = 'It is noon.';
    state.value = VoiceState.responding;
    await t.pump(const Duration(milliseconds: 100));
    expect(find.text('It is noon.'), findsOneWidget);
    expect(t.takeException(), isNull);

    // done: the answer stays readable, then it all goes
    state.value = VoiceState.idle;
    await t.pump(const Duration(milliseconds: 100));
    expect(find.text('Done'), findsOneWidget);
    expect(covering.value, isTrue);
    await t.pump(VoiceOverlay.linger);
    expect(covering.value, isFalse, reason: 'the dashboard paints again');
    await t.pump(const Duration(milliseconds: 300));
    expect(find.text('SAMMY AI'), findsNothing);
    expect(closed, 0);
  });

  testWidgets('a tap ends the conversation and closes at once', (t) async {
    await show(t);
    state.value = VoiceState.listening;
    await t.pump(const Duration(milliseconds: 300));
    await t.tap(find.text('Listening'));
    expect(closed, 1);
    await t.pump(const Duration(milliseconds: 300));
    expect(find.text('SAMMY AI'), findsNothing);
    expect(covering.value, isFalse);
  });

  testWidgets('a failure says so in words', (t) async {
    await show(t);
    state.value = VoiceState.listening;
    await t.pump(const Duration(milliseconds: 300));
    failed.value = true;
    state.value = VoiceState.idle;
    await t.pump(const Duration(milliseconds: 100));
    expect(find.text('That did not work'), findsOneWidget);
    await t.pump(VoiceOverlay.linger);
    await t.pump(const Duration(milliseconds: 300));
    expect(find.text('SAMMY AI'), findsNothing);
  });

  testWidgets('a long answer fits the panel without an overflow', (t) async {
    t.view.physicalSize = const Size(480, 480);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await show(t);
    state.value = VoiceState.listening;
    await t.pump(const Duration(milliseconds: 300));
    heard.value = 'tell me ' * 30;
    reply.value = 'a very long answer ' * 40;
    state.value = VoiceState.responding;
    await t.pump(const Duration(milliseconds: 300));
    expect(t.takeException(), isNull);
  });
}
