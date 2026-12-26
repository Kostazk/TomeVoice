import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'secrets.dart';

// DeepL, which puts articles into English or Greek: with a key its reader has from an
// account of their own (the free plan has one too), and only for what they
// ask to have translated. The key is kept with the other secrets, on this
// phone and in no backup, and goes to DeepL alone.

/// Why it could not be translated, in words for the reader.
class DeepLProblem implements Exception {
  const DeepLProblem(this.message, {this.refused = false});
  final String message;

  /// The key is not one it knows, or not any more.
  final bool refused;

  @override
  String toString() => message;
}

/// How many characters were sent this month, and how many the plan has.
typedef DeepLUsage = ({int used, int most});

/// 1234567 as "1,234,567".
String inThousands(int n) => '$n'.replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',');

class DeepL extends ChangeNotifier {
  /// [home] and [rest] are a test's own: where it is asked, and how long it
  /// waits before it asks again.
  DeepL({Uri Function(String key)? home, Duration Function(int again)? rest})
      : _home = home ?? homeOf,
        _rest = rest ?? ((again) => Duration(seconds: 2 << again));

  static final instance = DeepL();

  static const _name = 'deepl';

  final Uri Function(String key) _home;
  final Duration Function(int again) _rest;
  Directory? _root;
  String? _key;

  bool get connected => _key != null;

  /// Whether the key is of the free plan.
  bool get free => _key?.endsWith(':fx') ?? false;

  /// As last asked; null before.
  DeepLUsage? usage;

  /// Keys of the free plan end in ":fx", and have an address of their own.
  static Uri homeOf(String key) => Uri.parse(key.endsWith(':fx') ? 'https://api-free.deepl.com/' : 'https://api.deepl.com/');

  /// The key kept with the library at [root], if there is one.
  Future<void> open(Directory root) async {
    if (_root?.path == root.path) return;
    final key = (await Secrets.of(root))[_name];
    _root = root;
    _key = key;
    usage = null;
    notifyListeners();
  }

  static final _aKey = RegExp(r'^[\w-]{20,}(:fx)?$');

  /// Connect with [key], copied by its reader from their account. It is kept
  /// once DeepL has answered to it.
  Future<void> connect(Directory root, String key) async {
    final k = key.trim();
    if (!_aKey.hasMatch(k)) throw const DeepLProblem('That does not look like a DeepL key.');
    final now = await _used(k);
    await (await Secrets.of(root)).set(_name, k);
    _root = root;
    _key = k;
    usage = now;
    notifyListeners();
  }

  /// Forget the key. What is translated stays.
  Future<void> disconnect() async {
    final root = _root;
    if (root != null) await (await Secrets.of(root)).set(_name, null);
    _key = null;
    usage = null;
    notifyListeners();
  }

  /// How much of this month's is used, asked anew.
  Future<DeepLUsage> refreshUsage() async {
    final now = usage = await _used(_key ?? (throw _none));
    notifyListeners();
    return now;
  }

  static const _none = DeepLProblem('DeepL is not set up.', refused: true);

  Future<DeepLUsage> _used(String key) async {
    final got = await _ask(key, 'v2/usage');
    return (used: (got['character_count'] as num?)?.toInt() ?? 0, most: (got['character_limit'] as num?)?.toInt() ?? 0);
  }

  /// The languages it is told an article is in; it finds out others itself.
  static const _known = {
    'ar', 'bg', 'cs', 'da', 'de', 'el', 'en', 'es', 'et', 'fi', 'fr', 'he', 'hu', 'id', 'it', 'ja', 'ko', 'lt', 'lv', 'nb', //
    'nl', 'pl', 'pt', 'ro', 'ru', 'sk', 'sl', 'sv', 'th', 'tr', 'uk', 'vi', 'zh',
  };

  /// [texts], each in the language [to] and in their order. [from] is the
  /// language they are in; [about] is what they are part of, for the sense of
  /// them, and is neither translated nor counted.
  Future<List<String>> translate(List<String> texts, {String? from, String to = 'en', String about = ''}) async {
    if (texts.isEmpty) return const [];
    final got = await _ask(_key ?? (throw _none), 'v2/translate', body: {
      'text': texts,
      // It asks which English.
      'target_lang': to == 'en' ? 'EN-GB' : to.toUpperCase(),
      if (_known.contains(from)) 'source_lang': from!.toUpperCase(),
      if (about.isNotEmpty) 'context': about,
      'model_type': 'prefer_quality_optimized',
    });
    final said = [
      for (final t in got['translations'] as List? ?? const [])
        if (t is Map) '${t['text'] ?? ''}'.replaceAll(RegExp(r'\s+'), ' ').trim(),
    ];
    if (said.length != texts.length) throw const DeepLProblem('DeepL’s answer could not be read.');
    return said;
  }

  /// What [path] of its API answers, to [body] when there is one. Asked again
  /// after a while when it is busy; otherwise throws [DeepLProblem].
  Future<Map<String, Object?>> _ask(String key, String path, {Map<String, Object?>? body}) async {
    for (var again = 0;; again++) {
      final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
      try {
        final at = _home(key).resolve(path);
        final request = body == null ? await client.getUrl(at) : await client.postUrl(at);
        // The key goes to DeepL alone, wherever it would send this.
        request.followRedirects = false;
        request.headers.set(HttpHeaders.authorizationHeader, 'DeepL-Auth-Key $key');
        if (body != null) {
          final bytes = utf8.encode(jsonEncode(body));
          request.headers.contentType = ContentType.json;
          request.contentLength = bytes.length;
          request.add(bytes);
        }
        final response = await request.close().timeout(const Duration(seconds: 90));
        final text = await response.transform(utf8.decoder).join().timeout(const Duration(seconds: 90));
        switch (response.statusCode) {
          case HttpStatus.ok:
            return Map<String, Object?>.from(jsonDecode(text) as Map);
          case HttpStatus.forbidden:
            throw const DeepLProblem('DeepL does not know that key. Copy it again from your account there.', refused: true);
          case 456:
            throw const DeepLProblem('This month’s characters on your DeepL plan are used up.');
          case 429 || 500 || 503 || 504 || 529 when again < 3:
            final asked = int.tryParse(response.headers.value(HttpHeaders.retryAfterHeader) ?? '');
            await Future<void>.delayed(asked == null || asked > 60 ? _rest(again) : Duration(seconds: asked));
          case 429 || 503 || 529:
            throw const DeepLProblem('DeepL is busy. Try again in a few minutes.');
          case final status:
            throw DeepLProblem('DeepL answered with an error ($status).');
        }
      } on DeepLProblem {
        rethrow;
      } on FormatException {
        throw const DeepLProblem('DeepL’s answer could not be read.');
      } on Exception {
        throw const DeepLProblem('Could not reach DeepL. Check the internet connection.');
      } finally {
        client.close(force: true);
      }
    }
  }
}
