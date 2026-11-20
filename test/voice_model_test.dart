import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nspanel_app/voice/model.dart';

/// HA's /local, as far as the loader cares: a JSON, a .tflite with an ETag,
/// and 304 when the panel already has it.
void main() {
  late HttpServer server;
  late Directory dir;
  late String base;
  late String url;
  final requests = <String>[];
  var modelBytes = [1, 2, 3];
  var etag = '"v1"';
  var manifest = <String, dynamic>{};

  setUp(() async {
    requests.clear();
    modelBytes = [1, 2, 3];
    etag = '"v1"';
    manifest = {
      'type': 'micro',
      'wake_word': 'Hey Sammy',
      'model': 'hey_sammy.tflite',
      'micro': {'probability_cutoff': 0.97, 'sliding_window_size': 5},
    };
    dir = await Directory.systemTemp.createTemp('wakeword');
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    base = 'http://127.0.0.1:${server.port}';
    url = '$base/local/wakewords/hey_sammy.json';
    server.listen((req) async {
      final res = req.response;
      switch (req.uri.path) {
        case '/local/wakewords/hey_sammy.json':
          requests.add('json');
          res.write(jsonEncode(manifest));
        case '/local/wakewords/hey_sammy.tflite':
          if (req.headers.value(HttpHeaders.ifNoneMatchHeader) == etag) {
            requests.add('tflite 304');
            res.statusCode = HttpStatus.notModified;
          } else {
            requests.add('tflite');
            res.headers.set(HttpHeaders.etagHeader, etag);
            res.add(modelBytes);
          }
        default:
          res.statusCode = HttpStatus.notFound;
      }
      await res.close();
    });
  });

  tearDown(() async {
    await server.close(force: true);
    await dir.delete(recursive: true);
  });

  test('reads the manifest and fetches the model next to it', () async {
    final m = (await loadWakeWord(url, dir: dir))!;
    expect(m.cutoff, 0.97);
    expect(m.window, 5);
    expect(m.name, 'Hey Sammy');
    expect(await File(m.path).readAsBytes(), [1, 2, 3]);
    expect(requests, ['json', 'tflite']);
  });

  test('the model is only downloaded again when it changed', () async {
    await loadWakeWord(url, dir: dir);
    await loadWakeWord(url, dir: dir);
    expect(requests, ['json', 'tflite', 'json', 'tflite 304']);

    modelBytes = [9, 9];
    etag = '"v2"';
    final m = (await loadWakeWord(url, dir: dir))!;
    expect(await File(m.path).readAsBytes(), [9, 9]);
  });

  test('a cutoff from the settings wins over the JSON', () async {
    final m = (await loadWakeWord(url, dir: dir, cutoff: 0.9))!;
    expect(m.cutoff, 0.9);
  });

  test('HA unreachable: the copy from last time', () async {
    await loadWakeWord(url, dir: dir);
    await server.close(force: true);
    final m = (await loadWakeWord(url, dir: dir))!;
    expect(m.name, 'Hey Sammy');
    expect(await File(m.path).readAsBytes(), [1, 2, 3]);
  });

  test('nothing to go on: null', () async {
    expect(await loadWakeWord('$base/local/nope.json', dir: dir), isNull);
    manifest.remove('model');
    expect(await loadWakeWord(url, dir: dir), isNull);
  });
}
