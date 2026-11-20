// Renders the voice overlay at the panel's 480x480 in each state, for
// looking at it without talking to a panel in somebody's house. Not part of
// `flutter test` (it lives outside test/):
//
//   flutter test tool/shots/voice_shots_test.dart --dart-define=SHOTS=<dir>
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nspanel_app/ui/theme.dart';
import 'package:nspanel_app/ui/voice_overlay.dart';
import 'package:nspanel_app/voice/assistant.dart';

const _out = String.fromEnvironment('SHOTS');

Future<void> _font(String family, List<String> files) async {
  final loader = FontLoader(family);
  for (final f in files) {
    final bytes = File(f).readAsBytesSync();
    loader.addFont(Future.value(ByteData.view(bytes.buffer)));
  }
  await loader.load();
}

String get _flutterRoot {
  final env = Platform.environment['FLUTTER_ROOT'];
  if (env != null && env.isNotEmpty) return env;
  // the test runs in .../flutter/bin/cache/artifacts/engine/<host>/flutter_tester
  var d = File(Platform.resolvedExecutable).parent;
  while (!Directory('${d.path}/bin/cache/artifacts/material_fonts').existsSync()) {
    d = d.parent;
  }
  return d.path;
}

String get _pubCache =>
    Platform.environment['PUB_CACHE'] ??
    '${Platform.environment['LOCALAPPDATA']}/Pub/Cache';

Future<void> _fonts() async {
  final fonts = '$_flutterRoot/bin/cache/artifacts/material_fonts';
  await _font('Roboto', [
    for (final w in ['regular', 'medium', 'bold']) '$fonts/roboto-$w.ttf',
  ]);
  await _font('MaterialIcons', ['$fonts/materialicons-regular.otf']);
  final mdi = Directory('$_pubCache/hosted/pub.dev')
      .listSync()
      .whereType<Directory>()
      .firstWhere((d) => d.path.contains('material_design_icons_flutter-'));
  await _font('packages/material_design_icons_flutter/Material Design Icons', [
    '${mdi.path}/lib/fonts/materialdesignicons-webfont.ttf',
  ]);
}

Future<void> _shot(
  WidgetTester t,
  String name,
  VoiceState state, {
  String heard = '',
  String reply = '',
  bool failed = false,
}) async {
  final key = GlobalKey();
  final s = ValueNotifier(VoiceState.idle);
  await t.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: Ns.theme(),
      home: RepaintBoundary(
        key: key,
        child: VoiceOverlay(
          state: s,
          heard: ValueNotifier(heard),
          reply: ValueNotifier(reply),
          failed: ValueNotifier(failed),
          onClose: () {},
          name: 'Sammy AI',
        ),
      ),
    ),
  );
  // in through listening, as on the panel, then the state to draw
  s.value = VoiceState.listening;
  await t.pump();
  s.value = state;
  await t.pump();
  await t.pump(const Duration(milliseconds: 600));
  expect(t.takeException(), isNull, reason: name);
  await t.runAsync(() async {
    final boundary =
        key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage();
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    File('$_out/$name.png').writeAsBytesSync(png!.buffer.asUint8List());
  });
  await t.pumpWidget(const SizedBox());
}

void main() {
  testWidgets('voice shots', (t) async {
    if (_out.isEmpty) return;
    await t.runAsync(_fonts);
    t.view.physicalSize = const Size(480, 480);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    Directory(_out).createSync(recursive: true);

    await _shot(t, 'voice-listening', VoiceState.listening);
    await _shot(
      t,
      'voice-thinking',
      VoiceState.thinking,
      heard: 'Turn on the dining light and tell me the weather for tomorrow',
    );
    await _shot(
      t,
      'voice-responding',
      VoiceState.responding,
      heard: 'What is the weather tomorrow?',
      reply:
          'Tomorrow will be mostly cloudy with a high of 9 degrees and a '
          'chance of light rain in the afternoon.',
    );
    await _shot(
      t,
      'voice-done',
      VoiceState.idle,
      heard: 'Turn on the dining light',
      reply: 'The dining light is on.',
    );
    await _shot(t, 'voice-failed', VoiceState.idle, failed: true);
  });
}
