// The box before an article is saved: what it is and how long it takes, in
// plain words.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_spike/article.dart';
import 'package:tomevoice_spike/article_browser.dart';
import 'package:tomevoice_spike/video.dart';

import 'video_pages.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Article article(int words, {int? expected}) => Article(
        title: 'The Garden',
        site: 'Example',
        url: Uri.parse('https://example.org/story'),
        html: '',
        text: List.filled(words, 'word').join(' '),
        language: 'en-us',
        expectedWords: expected,
      );

  Future<void> show(WidgetTester tester, Article article) async {
    late BuildContext context;
    await tester.pumpWidget(MaterialApp(home: Builder(builder: (c) {
      context = c;
      return const SizedBox();
    })));
    unawaited(showArticlePreview(context, article, null, article.url));
    await tester.pumpAndSettle();
  }

  testWidgets('says how long it takes, and nothing of how it was fetched', (tester) async {
    await show(tester, article(1650));
    expect(find.text('The Garden'), findsOneWidget);
    expect(find.textContaining(RegExp(r'^About \d+ min to listen to\.$')), findsOneWidget);
    for (final gone in ['HTTP', 'WebView', 'Language', 'en-us', 'words', 'xtractor']) {
      expect(find.textContaining(gone), findsNothing, reason: gone);
    }
    expect(find.text('Open the page'), findsOneWidget);
  });

  testWidgets('says how long a video is, and offers its words', (tester) async {
    final video = readYoutube(
        youtubePage(about: 'A walk.', captions: [
          {'languageCode': 'en'},
        ]),
        'abcdefghijk')!;
    await show(tester, videoArticle(video));
    expect(find.textContaining('A video of 30 min on YouTube.'), findsOneWidget);
    expect(find.textContaining('to listen to'), findsNothing);
    expect(find.text('Get its words'), findsOneWidget);
    await show(tester, videoArticle(readYoutube(youtubePage(), 'abcdefghijk')!));
    expect(find.text('Open the page'), findsOneWidget);
  });

  testWidgets("offers to look for the words of another site's video", (tester) async {
    await show(tester, videoArticle(videoPage(talkPage(), url: Uri.parse('https://talks.test/mills'))!));
    expect(find.text('Get its words'), findsOneWidget);
  });

  testWidgets('says when there should be more of it', (tester) async {
    await show(tester, article(200, expected: 3000));
    expect(find.textContaining('the site says it has 3000 words, and 200 were found.'), findsOneWidget);
  });
}
