import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_document/tomevoice_document.dart' show SourceKind;
import 'package:tomevoice_spike/article_metadata.dart';
import 'package:tomevoice_spike/library_store.dart' show LibraryEntry;
import 'package:tomevoice_spike/prefs.dart';

void main() {
  test('shortlist reuses subject labels in Greek and English', () {
    final greek = articleTagCandidates(
      'Μισέλ Φουκώ',
      'Συζήτηση για τον Φουκώ και την εξουσία.',
      ['Foucault', 'READ'],
    );
    expect(greek, contains('Foucault'));
    expect(greek, isNot(contains('READ')));
    expect(
      articleMetadataPrompt(greek, language: 'Modern Greek'),
      contains('Modern Greek'),
    );
    final english = articleTagCandidates(
      'Economic theory',
      'Milton Friedman discusses assumptions in economic theory.',
      ['PhilofEcon', 'Economics'],
    );
    expect(english, containsAll(['PhilofEcon', 'Economics']));
    expect(english.length, lessThanOrEqualTo(14));
  });

  test('metadata only admits allowed, unique tags up to three', () {
    final draft = ArticleDraft.fromJson(
      {
        'title': 'A title',
        'summary': 'A summary.',
        'tags': [
          'Economics',
          'READ',
          'Economics',
          'PhilofEcon',
          'Capitalism',
          'Power',
        ],
      },
      allowedTags: ['Economics', 'PhilofEcon', 'Capitalism', 'Power'],
    );
    expect(draft.tags, ['Economics', 'PhilofEcon', 'Capitalism']);
    final schema = articleMetadataSchema(['Economics']);
    final tags = (schema['properties'] as Map)['tags'] as Map;
    expect(tags['maxItems'], 3);
    expect((tags['items'] as Map)['enum'], ['Economics']);
  });

  test('the model is given the title an article came with', () {
    expect(articleMetadataBody('Text.', language: 'English', title: 'Bill Gates’s\n African Miracle'),
        'Article language: English\nOriginal title: Bill Gates’s African Miracle\n\nArticle body:\nText.');
    expect(articleMetadataBody('Text.', title: ' '), 'Text.');
    expect(articleMetadataPrompt(const []), contains('original title'));
  });

  test('an article takes the suggested title, never over a name of the reader’s', () {
    LibraryEntry entry(String title, {String? own}) => LibraryEntry(
          id: 'a',
          title: title,
          ownTitle: own,
          authors: const [],
          source: SourceKind.html,
          wordCount: 900,
          sourcePath: '/a/book.html',
          addedAt: DateTime(2026, 12, 23),
        );
    const old = ArticleDraft('Suggested', 'A summary.', []);
    const given = ArticleDraft('Suggested', 'A summary.', [], titled: true);
    expect(ArticleMetadataJobs.takesTitle(entry('Its own'), null), isTrue);
    expect(ArticleMetadataJobs.takesTitle(entry('Mine', own: 'Its own'), null), isFalse);
    expect(ArticleMetadataJobs.takesTitle(entry('Its own'), old), isTrue, reason: 'summarised before titles were given');
    // Written again: the title follows, unless the reader has had a say.
    expect(ArticleMetadataJobs.takesTitle(entry('Suggested', own: 'Its own'), given), isTrue);
    expect(ArticleMetadataJobs.takesTitle(entry('Mine', own: 'Its own'), given), isFalse);
    expect(ArticleMetadataJobs.takesTitle(entry('Its own'), given), isFalse, reason: 'gone back to');
    expect(ArticleDraft.fromJson(given.toJson()).titled, isTrue);
    expect(ArticleDraft.fromJson(old.toJson()).titled, isFalse);
  });

  test('each screen of a folding phone keeps its own page settings', () {
    final prefs = ListeningPrefs(textSize: 20, lineHeight: 1.8, margin: 34);
    expect(prefs.useScreen(ScreenKind.large), isFalse, reason: 'the first screen seen has what was set');
    expect(prefs.toJson().containsKey('looks'), isFalse, reason: 'one screen, one set');
    expect(prefs.useScreen(ScreenKind.small), isTrue);
    expect((prefs.textSize, prefs.lineHeight, prefs.margin), (19, 1.45, 14), reason: 'closer set on the cover');
    prefs
      ..textSize = 16
      ..fullScreen = true;
    // Kept over a restart, and by the screen it was left on.
    final again = ListeningPrefs.fromJson(Map<String, Object?>.from(jsonDecode(jsonEncode(prefs.toJson())) as Map));
    expect(again.useScreen(ScreenKind.small), isFalse);
    expect(again.textSize, 16);
    expect(again.useScreen(ScreenKind.large), isTrue);
    expect((again.textSize, again.lineHeight, again.margin, again.fullScreen), (20, 1.8, 34, false));
    expect(again.useScreen(ScreenKind.small), isTrue);
    expect((again.textSize, again.fullScreen), (16, true));
    // First opened on the cover: the same two sets in the end.
    final cover = ListeningPrefs(lineHeight: 1.8)..useScreen(ScreenKind.small);
    cover.useScreen(ScreenKind.large);
    expect(cover.lineHeight, 1.8);
    cover.useScreen(ScreenKind.small);
    expect(cover.lineHeight, 1.45);
    expect(ScreenKind.of(385), ScreenKind.small);
    expect(ScreenKind.of(722), ScreenKind.large);
  });
}
