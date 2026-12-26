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

  test('any article can be tagged, whatever words it uses', () {
    final choices = articleTagChoices('Kenya: outbreak over', 'No new cases for weeks.', ['health', 'READ', 'Ilyenkov']);
    expect(choices, containsAll(['Politics', 'health', 'Science']));
    expect(choices, isNot(contains('Health')), reason: 'as the library spells it');
    expect(choices, isNot(contains('READ')));
    expect(choices, isNot(contains('Ilyenkov')), reason: 'not in the text');
    expect(articleTagChoices('On Ilyenkov', 'Ilyenkov wrote.', ['Ilyenkov']), contains('Ilyenkov'));
    expect(choices, isNot(contains('Greece')), reason: 'a place is offered only where it is named');
    expect(articleTagChoices('A vote', 'Greece votes in May.', const []), contains('Greece'));
    expect(articleTagSchema(choices)['required'], ['tags']);
    expect(articleTagPrompt(choices), contains('Politics; '));
  });

  test('a tag the title names is not passed over', () {
    final all = articleTagChoices('x', 'y', const []);
    expect(articleTags(['Science', 'Technology', 'Science'], all, 'NASA plans a space walk'), ['Science', 'Technology', 'Space']);
    expect(articleTags(['Space', 'Made up'], all, 'NASA plans a space walk'), ['Space']);
    expect(articleTags(['Health'], all, 'The Art of Aging'), ['Health']);
    expect(articleTags(null, all, 'A walk'), isEmpty);
  });

  test('only the opening is read for tags', () {
    final opening = articleOpening('A title', List.filled(2000, 'word').join(' '));
    expect(opening, startsWith('Title: A title'));
    expect(opening.split(RegExp(r'\s+')).length, 353);
  });

  test('an article with tags alone is kept, but the model must write what it was asked for', () {
    final kept = ArticleDraft.fromJson(const ArticleDraft('', '', ['History']).toJson());
    expect(kept.tags, ['History']);
    expect(kept.summary, isEmpty);
    expect(() => ArticleDraft.fromJson({'title': 'T', 'summary': '', 'tags': <String>[]}, allowedTags: const []),
        throwsFormatException);
  });

  test('of what is mostly quoted, the model says first whose words it is', () {
    const quoted = 'Quoted: The page argues at some length that the harbour was never meant to be a port at all.';
    expect(mostlyQuoted('Reading this again.\n\n$quoted\n\n$quoted'), isTrue);
    expect(mostlyQuoted('[Part 1]\n$quoted\n\n[Part 2]\nReading this again.'), isTrue);
    expect(mostlyQuoted('${'My own view of the harbour is another one, and it goes on for longer. ' * 3}\n\n$quoted'), isFalse);
    expect(mostlyQuoted(''), isFalse);
    expect(articleMetadataPrompt(const [], quoted: true), allOf(contains('quoted_from'), contains('Quoted:')));
    expect(articleMetadataPrompt(const []), allOf(isNot(contains('quoted_from')), contains('Quoted:')));
    expect((articleMetadataSchema(const [], quoted: true)['properties']! as Map).keys.first, 'quoted_from');
    expect(articleMetadataSchema(const [], quoted: true)['required'], contains('quoted_from'));
    expect((articleMetadataSchema(const [])['properties']! as Map).keys, isNot(contains('quoted_from')));
  });

  test('the model is given the title an article came with', () {
    expect(articleMetadataBody('Text.', language: 'English', title: 'Bill Gates’s\n African Miracle'),
        'Article language: English\nOriginal title: Bill Gates’s African Miracle\n\nArticle body:\nText.');
    expect(articleMetadataBody('Text.', title: ' '), 'Text.');
    expect(articleMetadataPrompt(const []), contains('original title'));
    // For a reader who does not read Spanish.
    expect(articleMetadataPrompt(const [], language: 'Spanish', english: true),
        allOf(contains('in English, though the text'), isNot(contains('Prefer Spanish'))));
    expect(articleMetadataPrompt(const [], language: 'Spanish'), contains('Prefer Spanish'));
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

  test('a suggested title stands under the article’s own, unless it says the same', () {
    final entry = LibraryEntry(
      id: 'a',
      title: 'A Blurry Picture of the Web',
      authors: const [],
      source: SourceKind.html,
      wordCount: 3000,
      sourcePath: '/a/book.html',
      addedAt: DateTime(2026, 12, 23),
    );
    String? under(String title) => ArticleMetadataJobs.subtitleOf(entry, ArticleDraft(title, 'A summary.', const []));
    expect(under('How  models compress what they read'), 'How models compress what they read');
    expect(under('A blurry picture of the web.'), isNull);
    expect(under(''), isNull);
    expect(ArticleMetadataJobs.subtitleOf(entry, null), isNull);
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
