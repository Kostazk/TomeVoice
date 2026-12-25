import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'article.dart';
import 'book_card.dart' show tileTime;
import 'prefs.dart' show ListeningPrefs;
import 'shared_text.dart';

const _channel = MethodChannel('tomevoice/tts');

Future<bool> articleOnWifi() async {
  try {
    return await _channel.invokeMethod<bool>('articleWifi') ?? false;
  } on PlatformException {
    return false;
  } on MissingPluginException {
    return false;
  }
}

/// The native browser has a dedicated persistent WebView profile. Its
/// rendered DOM is returned in a temporary file, not fetched again by Dart.
Future<FetchedPage?> openArticleBrowser(Uri url, {bool words = false}) async {
  final answer = await _channel.invokeMapMethod<String, Object?>('articleBrowser', {'url': url.toString(), 'words': words});
  final path = answer?['file'];
  if (path is! String) return null;
  final file = File(path);
  try {
    final data = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
    return FetchedPage(url: Uri.parse(data['url'] as String), html: data['html'] as String);
  } finally {
    if (await file.exists()) await file.delete();
  }
}

Future<bool> clearArticleLogins() async =>
    (await _channel.invokeMapMethod<String, Object?>('articleBrowser', {'clear': true}))?['cleared'] == true;

/// The speed [article] would be read at: the one for its language.
double _speedFor(Article article) =>
    (ListeningPrefs.loaded ?? ListeningPrefs.memory).speedFor(null, language: article.language ?? 'en');

Future<ArticleAction> showArticlePreview(BuildContext context, Article? article, String? problem, Uri url) async {
  final short = article == null || article.suspicious;
  final video = article?.video;
  return await showDialog<ArticleAction>(
    context: context,
    builder: (context) => AlertDialog(
      scrollable: true,
      title: Text(article?.title ?? 'Article preview'),
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (article != null) ...[
            Text([article.site, if (article.byline != null) article.byline!,
              if (article.published != null) dateLabel(article.published!)].join(' · ')),
            if (video == null || video.words) ...[
              const SizedBox(height: 12),
              Text('About ${tileTime(article.words, speed: _speedFor(article))} to listen to.'),
            ],
            if (article.about case final about?) ...[const SizedBox(height: 12), Text(about)],
          ] else Text(url.host),
          if (short || problem != null) ...[
            const SizedBox(height: 16),
            Text(
              problem ?? 'This may be only the start of the article'
                  '${article?.expectedWords == null ? '' : ': the site says it has ${article!.expectedWords} words, and ${article.words} were found'}. '
                  'Open the page here to look, and to sign in if it asks.',
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ],
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, ArticleAction.cancel), child: const Text('Cancel')),
        TextButton(onPressed: () => Navigator.pop(context, ArticleAction.browser), child: Text(video != null && !video.words && video.wordsAt != null ? 'Get its words' : 'Open the page')),
        FilledButton(
          onPressed: article == null ? null : () => Navigator.pop(context, ArticleAction.save),
          child: const Text('Save'),
        ),
      ],
    ),
  ) ?? ArticleAction.cancel;
}
