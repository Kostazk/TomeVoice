// Reading lists as their files give them: an OPML file that names some, and
// each a JSON Feed. The lists here are made up.

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_spike/reading_list.dart';

final _at = Uri.parse('https://lists.example/all/feeds.opml');

ReadingList _list(Map<String, Object?> json) => readingFile(jsonEncode(json), _at) as ReadingList;

ReadingPiece _only(Map<String, Object?> item) => _list({'title': 'L', 'items': [item]}).pieces.single;

Matcher _refused(String words) => throwsA(isA<ListProblem>().having((p) => p.message, 'message', contains(words)));

void main() {
  test('an OPML file names its lists, whatever it calls them', () {
    final index = readingFile('''
<?xml version="1.0" encoding="UTF-8"?>
<opml version="2.0"><head><title>Lists</title></head><body>
  <outline text="Folder">
    <outline type="rss" text="Weekly" title="The weekly" xmlUrl="weekly.json" htmlUrl="https://lists.example/weekly"/>
  </outline>
  <outline type="rss" text="Bees &amp; hives" xmlUrl="https://bees.example/list.json"/>
  <outline type="rss" text="Again" xmlUrl="https://bees.example/list.json"/>
  <outline type="rss" text="A file of its own" xmlUrl="file:///sdcard/secret.json"/>
</body></opml>''', _at) as ReadingIndex;
    expect([for (final l in index.lists) ('${l.address}', l.title)], [
      ('https://lists.example/all/weekly.json', 'The weekly'),
      ('https://bees.example/list.json', 'Bees & hives'),
    ]);
  });

  test('what is no list is said so, in words', () {
    expect(() => readingFile('<!doctype html><html><body><p>Hello<br>there</body></html>', _at), _refused('web page'));
    expect(() => readingFile('<html><body><p>Hello</p></body></html>', _at), _refused('web page'));
    expect(() => readingFile('<rss version="2.0"><channel/></rss>', _at), _refused('news feed'));
    expect(() => readingFile('<opml version="2.0"><body/></opml>', _at), _refused('names no lists'));
    expect(() => readingFile('<opml version="2.0"><body><outline', _at), _refused('damaged'));
    expect(() => readingFile('{"title": "L", "items": [{"id"', _at), _refused('damaged'));
    expect(() => readingFile('{"title": "L"}', _at), _refused('no reading list'));
    expect(() => readingFile('Not found', _at), _refused('no reading list'));
    expect(() => readingFile('', _at), _refused('no reading list'));
  });

  test('its sections are in its own order, with what is in none after them', () {
    final list = _list({
      'title': 'Weekly',
      'description': 'What to read.',
      '_anagnost': {
        'sections': [
          {'id': 'w2', 'title': 'Second week', 'note': 'A quiet one.'},
          {'id': 'w1', 'title': 'First week'},
          {'id': 'w0', 'title': 'Nothing in it'},
          {'title': 'No id'},
        ],
      },
      'items': [
        {'id': 'a', 'url': 'https://a.example/1', 'title': 'A', '_anagnost': {'section': 'w1'}},
        {'id': 'b', 'url': 'https://a.example/2', 'title': 'B', '_anagnost': {'section': 'w2'}},
        {'id': 'c', 'url': 'https://a.example/3', 'title': 'C', '_anagnost': {'section': 'gone'}},
        {'id': 'd', 'url': 'https://a.example/4', 'title': 'D', '_anagnost': {'section': 'w2'}},
        // The same one twice, and one with nowhere to go.
        {'id': 'd', 'url': 'https://a.example/5', 'title': 'D again'},
        {'id': 'e', 'title': 'No address'},
        'not an item',
      ],
    });
    expect((list.title, list.description), ('Weekly', 'What to read.'));
    expect([for (final s in list.sections) (s.title, s.note, s.pieces.map((p) => p.title).join())], [
      ('Second week', 'A quiet one.', 'BD'),
      ('First week', '', 'A'),
      ('Others', '', 'C'),
    ]);
  });

  test('all a list says of a piece', () {
    final p = _only({
      'id': 'u1',
      'url': 'https://www.journal.example/bees',
      'title': 'The  hive\nmind',
      'authors': [{'name': 'Ada Reed'}, {'name': 'Bo Lind'}],
      'content_text': 'Because it is short.\n\n\nAnd clear.',
      'date_published': '2026-12-26T00:00:00Z',
      '_anagnost': {
        'venue': 'Journal of Bees',
        'published': 'Fall 2026',
        'minutes': 45,
        'label': 'Essay',
        'paywalled': true,
        'optional': true,
        'endorsed': true,
        'endorsedBy': 'Taught on two courses.',
        'evidence': [
          {'title': 'A course', 'url': 'https://uni.example/course.pdf'},
          {'title': 'No link', 'url': 'javascript:alert(1)'},
        ],
      },
    });
    expect((p.title, p.byline, p.site), ('The hive mind', 'Ada Reed and Bo Lind', 'journal.example'));
    expect(p.why, 'Because it is short.\n\nAnd clear.');
    expect((p.venue, p.published, p.minutes, p.label), ('Journal of Bees', 'Fall 2026', 45, 'Essay'));
    expect((p.paywalled, p.optional, p.endorsed, p.endorsedBy), (true, true, true, 'Taught on two courses.'));
    expect([for (final e in p.evidence) e.title], ['A course']);
    expect(p.readable, isFalse);
  });

  test('any JSON Feed is a list, and what it does not say is not made up', () {
    final list = _list({
      'version': 'https://jsonfeed.org/version/1.1',
      'title': 'A blog',
      'items': [
        {'id': 'https://blog.example/one', 'content_html': '<p>Some <b>bold</b> words.</p>', 'date_published': '2026-03-04T10:00:00Z'},
        {'id': 2, 'external_url': 'https://blog.example/two', 'title': 'Two', 'author': {'name': 'Cy'}, '_anagnost': 'nonsense'},
      ],
    });
    expect(list.sections.single.title, isEmpty);
    final [one, two] = [...list.pieces];
    expect((one.title, one.why, one.published), ('Some bold words.', 'Some bold words.', '4 Mar 2026'));
    expect((one.paywalled, one.minutes, one.label, one.byline), (null, null, null, null));
    expect((two.id, two.byline, one.readable), ('2', 'Cy', true));
  });

  test('a fuller line of authors is taken, many are counted, a code is no label', () {
    Map<String, Object?> by(int n, [Map<String, Object?> more = const {}]) => {
          'id': 'a',
          'url': 'https://a.example/1',
          'title': 'A',
          'authors': [for (var i = 1; i <= n; i++) {'name': 'N$i'}],
          '_anagnost': more,
        };
    expect(_only(by(3)).byline, 'N1, N2 and N3');
    expect(_only(by(7)).byline, 'N1, N2, N3 and 4 others');
    expect(_only(by(1, {'byline': 'N1, with fifty replies'})).byline, 'N1, with fifty replies');
    expect(_only(by(1, {'label': 'strand c'})).label, isNull);
    expect(_only(by(1, {'label': 'strand a/d'})).label, isNull);
    expect(_only(by(1, {'label': 'Must'})).label, 'Must');
    // A book's page is most often its publisher's.
    expect(_only(by(1, {'label': 'Book'})).readable, isFalse);
    expect(_only(by(1, {'paywalled': false})).readable, isTrue);
  });

  test('of a paper on arXiv, where the whole of it is; of any other page, itself', () {
    List<String> of(String at) => [for (final u in wholeOf(Uri.parse(at))) '$u'];
    const whole = ['https://arxiv.org/html/2401.01234', 'https://arxiv.org/pdf/2401.01234'];
    for (final at in [
      'https://arxiv.org/abs/2401.01234',
      'http://www.arxiv.org/abs/2401.01234/',
      'https://export.arxiv.org/abs/2401.01234?context=cs',
      'https://arxiv.org/pdf/2401.01234.pdf',
      'https://arxiv.org/html/2401.01234',
      'https://doi.org/10.48550/arXiv.2401.01234',
    ]) {
      expect(of(at), whole, reason: at);
    }
    expect(of('https://arxiv.org/abs/2401.01234v2').first, 'https://arxiv.org/html/2401.01234v2');
    expect(of('https://arxiv.org/abs/hep-th/9901001').last, 'https://arxiv.org/pdf/hep-th/9901001');
    for (final at in [
      'https://arxiv.org/list/cs.AI/recent',
      'https://notarxiv.org/abs/2401.01234',
      'https://doi.org/10.1000/182',
      'https://a.example/abs/2401.01234',
    ]) {
      expect(of(at), [at]);
    }
  });
}
