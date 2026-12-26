import 'dart:convert';
import 'dart:io';

import 'package:tomevoice_spike/deepl.dart';

/// Answers on this computer as DeepL's API does. No key here is anybody's.
class DeepLTestServer {
  DeepLTestServer._(this._server) {
    _server.listen(_answer);
  }

  static Future<DeepLTestServer> start() async =>
      DeepLTestServer._(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));

  static const key = 'a-key-of-a-test-and-nothing-else:fx';
  final HttpServer _server;

  int used = 1000, most = 500000;

  /// What it was sent to translate, a request each.
  final asked = <Map<String, Object?>>[];
  Iterable<String> get texts => asked.expand((a) => (a['text']! as List).cast<String>());

  /// What it answers next in place of its answers, with what it says of when
  /// to ask again.
  final refusals = <(int, String?)>[];

  /// Awaited before the answer to what is to be translated, with how many it
  /// gave before.
  Future<void> Function(int given)? before;
  var _given = 0;

  String Function(String text) says = (text) => 'In English: $text';

  DeepL client() => DeepL(home: (_) => Uri.parse('http://127.0.0.1:${_server.port}/'), rest: (_) => Duration.zero);

  Future<void> close() => _server.close(force: true);

  Future<void> _answer(HttpRequest req) async {
    final body = await utf8.decoder.bind(req).join();
    final res = req.response;
    void json(Object? value) {
      res.headers.contentType = ContentType.json;
      res.write(jsonEncode(value));
    }

    if (req.headers.value('authorization') != 'DeepL-Auth-Key $key') {
      res.statusCode = 403;
      json({'message': 'Forbidden'});
    } else if (refusals.isNotEmpty && req.uri.path == '/v2/translate') {
      final (status, after) = refusals.removeAt(0);
      res.statusCode = status;
      if (after != null) res.headers.set('retry-after', after);
      json({'message': 'No'});
    } else if (req.uri.path == '/v2/usage' && req.method == 'GET') {
      json({'character_count': used, 'character_limit': most});
    } else if (req.uri.path == '/v2/translate' && req.method == 'POST') {
      final said = Map<String, Object?>.from(jsonDecode(body) as Map);
      await before?.call(_given++);
      asked.add(said);
      final texts = (said['text']! as List).cast<String>();
      for (final t in texts) {
        used += t.runes.length;
      }
      json({
        'translations': [
          for (final t in texts) {'detected_source_language': 'ES', 'text': says(t)},
        ],
      });
    } else {
      res.statusCode = 404;
      json({'message': 'Not found'});
    }
    await res.close();
  }
}
