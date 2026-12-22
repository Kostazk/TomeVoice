import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_spike/article_metadata.dart';
import 'package:tomevoice_spike/prefs.dart';
import 'package:tomevoice_spike/shared_text.dart' show titleOfText;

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

  test('only a name cut from a long first line gives way to the model’s', () {
    expect(ArticleMetadataJobs.cutShort(titleOfText('${'A very long first line of an essay ' * 5}.')), isTrue);
    expect(ArticleMetadataJobs.cutShort(titleOfText('The First Five-Year Plan\n\nIt began in 1928.')), isFalse);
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
