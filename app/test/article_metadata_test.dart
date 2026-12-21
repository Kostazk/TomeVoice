import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_spike/article_metadata.dart';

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
}
