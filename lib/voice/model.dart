import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

/// A microWakeWord model, ready for the microphone side.
class WakeWordModel {
  const WakeWordModel({
    required this.path,
    required this.cutoff,
    required this.window,
    this.name,
  });

  /// The .tflite on the panel's flash.
  final String path;

  /// ESPHome's rule: the mean of the last [window] probabilities above this.
  final double cutoff;
  final int window;

  /// What the JSON calls it ("Hey Sammy"), for the log.
  final String? name;
}

/// Fetches the model a microWakeWord JSON manifest names - the file the
/// trainer writes next to the .tflite, served by HA from /config/www:
///
///   { "type": "micro", "wake_word": "Hey Sammy", "model": "hey_sammy.tflite",
///     "micro": { "probability_cutoff": 0.97, "sliding_window_size": 5, ... } }
///
/// The .tflite is relative to the JSON. It is kept in [dir] and only fetched
/// again when HA says it changed (ETag / Last-Modified), so a restart costs
/// one small JSON and a 304. When HA cannot be reached, the copy from last
/// time is used. [cutoff] overrides the JSON's, for tuning.
Future<WakeWordModel?> loadWakeWord(
  String url, {
  required Directory dir,
  double? cutoff,
  HttpClient Function() client = HttpClient.new,
}) async {
  final manifest = File('${dir.path}/manifest.json');
  final model = File('${dir.path}/model.tflite');
  final validator = File('${dir.path}/model.validator');
  await dir.create(recursive: true);

  final http = client()..connectionTimeout = const Duration(seconds: 10);
  try {
    Map? json;
    try {
      final (body, _) = await _get(http, Uri.parse(url));
      json = jsonDecode(utf8.decode(body!)) as Map;
      await manifest.writeAsString(jsonEncode(json));
    } catch (e) {
      debugPrint('voice: wake word manifest $url: $e');
      if (await manifest.exists()) {
        json = jsonDecode(await manifest.readAsString()) as Map;
      }
    }
    if (json == null) return null;
    final micro = (json['micro'] as Map?) ?? const {};
    final file = json['model']?.toString() ?? '';
    if (file.isEmpty) {
      debugPrint('voice: $url names no model');
      return null;
    }

    final modelUri = Uri.parse(url).resolve(file);
    try {
      final known = await model.exists() && await validator.exists()
          ? await validator.readAsString()
          : null;
      final (got, newValidator) = await _get(http, modelUri, validator: known);
      if (got != null) {
        final tmp = File('${model.path}.part');
        await tmp.writeAsBytes(got, flush: true);
        await tmp.rename(model.path);
        await validator.writeAsString(newValidator ?? '');
        debugPrint('voice: downloaded $modelUri (${got.length} bytes)');
      }
    } catch (e) {
      debugPrint('voice: wake word model $modelUri: $e');
    }
    if (!await model.exists()) return null;
    return WakeWordModel(
      path: model.path,
      cutoff:
          cutoff ?? (micro['probability_cutoff'] as num?)?.toDouble() ?? 0.97,
      window: (micro['sliding_window_size'] as num?)?.toInt() ?? 5,
      name: json['wake_word']?.toString(),
    );
  } finally {
    http.close(force: true);
  }
}

/// The body and what to send next time to ask "changed?", or a null body
/// for "not modified" when [validator] (an ETag, else a Last-Modified, as
/// stored) still matches. Throws on anything else.
Future<(List<int>?, String?)> _get(
  HttpClient http,
  Uri uri, {
  String? validator,
}) async {
  final req = await http.getUrl(uri);
  if (validator != null && validator.isNotEmpty) {
    if (validator.startsWith('etag:')) {
      req.headers.set(HttpHeaders.ifNoneMatchHeader, validator.substring(5));
    } else if (validator.startsWith('lm:')) {
      req.headers.set(
        HttpHeaders.ifModifiedSinceHeader,
        validator.substring(3),
      );
    }
  }
  final res = await req.close();
  if (res.statusCode == HttpStatus.notModified) {
    await res.drain<void>();
    return (null, validator);
  }
  if (res.statusCode != HttpStatus.ok) {
    await res.drain<void>();
    throw HttpException('HTTP ${res.statusCode}', uri: uri);
  }
  final etag = res.headers.value(HttpHeaders.etagHeader);
  final lm = res.headers.value(HttpHeaders.lastModifiedHeader);
  final out = BytesBuilder(copy: false);
  await for (final c in res) {
    out.add(c);
  }
  return (
    out.takeBytes() as List<int>,
    etag != null ? 'etag:$etag' : (lm != null ? 'lm:$lm' : null),
  );
}
