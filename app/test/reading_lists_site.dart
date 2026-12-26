// A site with reading lists of its own, made up, and the pages they lead to.

import 'dart:convert';
import 'dart:io';

import 'article_pages.dart';

/// [count] paragraphs of nothing in particular.
String paragraphs(int count) => [
      for (var i = 0; i < count; i++)
        '<p>The harbour was rebuilt that year, stone by stone, and part $i of the wall took longer than anyone in the town had '
            'thought it would when the work began in the spring.</p>',
    ].join();

class ListSite {
  late HttpServer server;
  final asked = <String>[];

  /// What is at each path: a file's words, or an error's number.
  final files = <String, Object>{};

  String get base => 'http://127.0.0.1:${server.port}';

  Future<void> start() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      final path = req.uri.path;
      asked.add(path);
      final res = req.response;
      final file = files[path];
      if (file is String) {
        // As GitHub's pages do, so that what has not changed is not sent.
        final tag = '"${file.hashCode}"';
        res.headers
          ..set('etag', tag)
          ..contentType = path.endsWith('.json')
              ? ContentType.json
              : (path.endsWith('.txt') ? ContentType.text : (path.endsWith('.opml') ? ContentType('text', 'x-opml') : ContentType.html));
        if (req.headers.value('if-none-match') == tag) {
          res.statusCode = 304;
        } else {
          res.add(utf8.encode(file));
        }
      } else {
        res.statusCode = file is int ? file : 404;
      }
      await res.close();
    });
    files.addAll({
      '/news': newsPage,
      '/medium': mediumPage,
      '/shut': 403,
      '/broken': 500,
      '/short': '<html><head><title>On tides</title><meta property="og:type" content="article"></head><body><article><h1>On tides</h1>'
          '${paragraphs(4)}</article></body></html>',
      '/files/83689414.txt': [for (var i = 0; i < 40; i++) 'The tide table for the harbour, line $i, as it was printed.'].join('\n\n'),
    });
  }

  Future<void> stop() => server.close(force: true);

  Map<String, Object?> piece(String id, String path, {String? section, String? why, String? title, Map<String, Object?> more = const {}}) => {
        'id': id,
        'url': '$base$path',
        'title': title ?? 'Piece $id',
        'authors': [
          {'name': 'Ada Reed'},
        ],
        if (why != null) 'content_text': why,
        '_anagnost': {if (section != null) 'section': section, ...more},
      };

  /// A list called [title] at /[name].json, of [weeks], each with its pieces.
  void put(String name, String title, Map<String, List<Map<String, Object?>>> weeks, {String description = ''}) {
    files['/$name.json'] = jsonEncode({
      'version': 'https://jsonfeed.org/version/1.1',
      'title': title,
      'description': description,
      '_anagnost': {
        'sections': [
          for (final w in weeks.keys) {'id': w, 'title': w},
        ],
      },
      'items': [
        for (final MapEntry(key: week, value: pieces) in weeks.entries)
          for (final p in pieces)
            {
              ...p,
              '_anagnost': {...p['_anagnost']! as Map<String, Object?>, 'section': week},
            },
      ],
    });
  }

  /// A file at /all.opml that names the lists at [names].
  void name(List<String> names) => files['/all.opml'] = '<?xml version="1.0"?><opml version="2.0"><body>'
      '${[for (final n in names) '<outline type="rss" text="$n" xmlUrl="$base/$n.json"/>'].join()}</body></opml>';
}
