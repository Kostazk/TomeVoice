// A thread on X as an article: whose posts it is made of, what is taken out
// of their words, what a lone post points to, and what it is called. The
// posts are made up, in the shape FxTwitter answers in.

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_spike/x_thread.dart';

import 'x_posts.dart';

void main() {
  test('the addresses that lead to a post', () {
    for (final a in [
      'https://x.com/ada/status/123',
      'https://twitter.com/ada/status/123?s=20&t=abc',
      'https://mobile.twitter.com/ada/status/123/photo/1',
      'https://x.com/i/status/123',
      'https://x.com/i/web/status/123',
      'https://fxtwitter.com/ada/status/123',
    ]) {
      expect(xPostOf(Uri.parse(a)), '123', reason: a);
    }
    for (final a in [
      'https://x.com/ada',
      'https://x.com/ada/status/',
      'https://x.com/ada/status/12a',
      'https://notx.com/ada/status/123',
      'https://x.com.site.test/ada/status/123',
      'https://site.test/?u=https://x.com/ada/status/123',
    ]) {
      expect(xPostOf(Uri.parse(a)), isNull, reason: a);
    }
  });

  group('a thread', () {
    final posts = [
      post('1', '1/3 The old mill has stood by the river for four hundred years. 🧵'),
      post('2', '2/3 It was built of stone.', to: '1', photos: [
        {'url': 'https://pbs.twimg.com/media/a.jpg?name=orig', 'width': 900, 'height': 1200, 'altText': 'A page'},
      ]),
      post('3', '3/3 And it still turns.', to: '2'),
    ];

    test('is the same whichever of its posts is shared', () {
      for (var i = 0; i < 3; i++) {
        final t = threadOf(posts, i);
        expect([for (final p in t.posts) p.id], ['1', '2', '3']);
        expect(t.broken, isFalse);
        expect('${xArticle(t).url}', 'https://x.com/ada/status/1');
      }
    });

    test('reads on without its counts, headed by who wrote it', () {
      final a = xArticle(threadOf(posts));
      expect(a.title, 'The old mill has stood by the river for four hundred years');
      expect(a.byline, 'Ada Field');
      expect(a.site, 'X');
      expect(a.html, contains('Ada Field on X'));
      expect(a.text, isNot(contains('/3')));
      expect(a.text, contains('It was built of stone.'));
      expect(a.whole, isTrue);
      expect(a.suspicious, isFalse, reason: 'few words, and all of them');
      expect(a.about, 'A thread of 3 posts, with a picture.');
    });

    test('keeps its pictures, at a size to read, with a place for their words', () {
      final a = xArticle(threadOf(posts));
      expect(a.images.values.single.queryParameters['name'], 'large');
      expect(a.html, contains(wordsPlace(a.images.keys.single)));
    });

    test('ends where another begins', () {
      final t = threadOf([
        post('0', 'What do you make of the mill?', by: 'bob', name: 'Bob'),
        post('1', '@bob It is a fine one, and I have been in it.', to: '0'),
        post('2', 'More of that another day.', to: '1'),
        post('3', '@ada Thank you!', by: 'bob', name: 'Bob', to: '2'),
      ], 1);
      expect([for (final p in t.posts) p.id], ['1', '2']);
      expect(t.before.single.name, 'Bob');
      final a = xArticle(t);
      expect(a.html, contains('What do you make of the mill?'));
      expect(a.text, isNot(contains('Thank you')));
      expect(a.text, isNot(contains('@bob')));
      expect(a.title, 'It is a fine one, and I have been in it');
    });

    test('with a post gone says so', () {
      final asked = post('3', 'The last of it.', to: '2');
      final t = readXThread(answer(asked, [post('1', 'The first of it.'), {'type': 'tombstone', 'id': '2'}, asked]), '3')!;
      expect([for (final p in t.posts) p.id], ['1', '3']);
      expect(t.broken, isTrue);
      expect(xArticle(t).about, 'A thread of 2 posts. Part of it could not be had.');
    });
  });

  test('numbers that count nothing are left', () {
    expect(xWordsOf(threadOf([post('1', '9/10 dentists agree.'), post('2', 'The tenth was 50/50 on it.', to: '1')]).posts),
        ['9/10 dentists agree.', 'The tenth was 50/50 on it.']);
    expect(xWordsOf(threadOf([post('1', '1) First things.'), post('2', '2) Second things.', to: '1')]).posts),
        ['First things.', 'Second things.']);
    expect(xWordsOf(threadOf([post('1', '24/7 they work at it.')]).posts), ['24/7 they work at it.']);
  });

  test('lines of tags and dashes are not read, a tag in a sentence is', () {
    expect(xWordsOf(threadOf([post('1', 'The #mill is open.\n—\n#history #rivers')]).posts), ['The #mill is open.']);
  });

  test('a quoted post stands apart, under its writer’s name', () {
    final a = xArticle(threadOf([
      post('1', 'This is right.', quote: post('9', 'Mills matter <a lot>.', by: 'cy', name: 'Cy & Co')),
    ]));
    expect(a.html, contains('<blockquote>'));
    expect(a.html, contains('Cy &amp; Co'));
    expect(a.html, contains('Mills matter &lt;a lot&gt;.'));
    expect(a.html, contains('https://x.com/cy/status/9'));
  });

  test('a video is a link to where it plays', () {
    final a = xArticle(threadOf([
      post('1', 'See it turn.', videos: [{'thumbnail_url': 'https://pbs.twimg.com/v.jpg'}]),
    ]));
    expect(a.html, contains('Video on X'));
    expect(a.images, hasLength(1));
    expect(a.html, isNot(contains('<!--words')));
  });

  group('a post that points to a page', () {
    test('is that page', () {
      final p = xPageOf(threadOf([post('1', 'Worth reading, all of it: https://site.test/mill.')]))!;
      expect('${p.url}', 'https://site.test/mill');
      final carded = xPageOf(threadOf([
        post('1', 'Worth reading https://site.test/mill',
            card: {'url': 'https://site.test/mill', 'title': 'The mill'}),
      ]))!;
      expect(carded.title, 'The mill');
    });

    test('but not one with something of its own', () {
      final link = 'https://site.test/mill';
      expect(xPageOf(threadOf([post('1', 'No link at all.')])), isNull);
      expect(xPageOf(threadOf([post('1', '$link and https://other.test/b')])), isNull);
      expect(xPageOf(threadOf([post('1', '${'word ' * 70}$link')])), isNull);
      expect(xPageOf(threadOf([post('1', link, photos: [{'url': 'https://pbs.twimg.com/a.jpg'}])])), isNull);
      expect(xPageOf(threadOf([post('1', link, quote: post('9', 'Said.', by: 'cy'))])), isNull);
      expect(xPageOf(threadOf([post('1', link), post('2', 'And more.', to: '1')])), isNull);
      expect(xPageOf(threadOf([post('1', 'See https://x.com/cy/status/9')])), isNull);
    });
  });

  test('an article written on X is one, with its headings and its links', () {
    final a = xArticle(threadOf([
      post('1', 'https://x.com/i/article/1', article: {
        'title': 'On mills',
        'content': {
          'blocks': [
            {'type': 'unstyled', 'text': 'A mill is a machine.', 'entityRanges': [{'key': 0, 'offset': 2, 'length': 4}], 'inlineStyleRanges': [{'style': 'Bold', 'offset': 0, 'length': 6}]},
            {'type': 'header-two', 'text': 'Water'},
            {'type': 'unordered-list-item', 'text': 'Wheel'},
            {'type': 'unordered-list-item', 'text': 'Race'},
            {'type': 'unstyled', 'text': 'It turns.'},
          ],
          'entityMap': [
            {'key': '0', 'value': {'type': 'LINK', 'data': {'url': 'https://site.test/mill'}}},
          ],
        },
      }),
    ]));
    expect(a.title, 'On mills');
    expect(a.html, contains('<h2>Water</h2>'));
    expect(a.html, contains('<ul><li>Wheel</li><li>Race</li></ul>'));
    expect(a.html, contains('https://site.test/mill'));
    expect(a.html, isNot(contains('i/article')));
    expect(a.text, contains('A mill is a machine.'));
  });

  test('titles: the first sentence, the start of a long one, or whose it is', () {
    String title(String text) => xArticle(threadOf([post('1', text)])).title;
    expect(title('🚨 #Mills: a short history'), 'Mills: a short history');
    expect(title('Dr. A. Field restored the old mill. ${'It took years and years of work. ' * 4}'), 'Dr. A. Field restored the old mill');
    expect(title('The oldest mill of them all belongs to Dr. Field now, and she runs it. ${'More of it. ' * 4}'),
        'The oldest mill of them all belongs to Dr. Field now, and she runs it');
    expect(title('They sold it to the U.S.'), 'They sold it to the U.S.');
    expect(title('${'the mill by the river and '.trim()} ${'the wheel in it ' * 10}'), endsWith('…'));
    expect(title('https://site.test/a'), 'A post by Ada Field');
  });

  test('nothing is made of no post, or of what is not one', () {
    expect(readXThread('{"code":404,"status":null,"thread":null,"author":null}', '1'), isNull);
    expect(readXThread('<html>', '1'), isNull);
    expect(readXThread('[]', '1'), isNull);
  });

  test('X’s own answer gives one post’s words', () {
    final t = readXPost(jsonEncode({
      'author_name': 'Ada Field',
      'author_url': 'https://twitter.com/ada',
      'html': '<blockquote class="twitter-tweet"><p lang="en" dir="ltr">The mill &amp; the river.<br>It turns. '
          '<a href="https://t.co/x">pic.twitter.com/x</a></p>&mdash; Ada Field (@ada) '
          '<a href="https://twitter.com/ada/status/1">December 23, 2025</a></blockquote>\n',
    }), '1')!;
    expect(t.first.name, 'Ada Field');
    expect(t.first.handle, 'ada');
    expect(t.first.at, DateTime.utc(2025, 12, 23));
    expect(t.first.text, 'The mill & the river.\nIt turns.');
    expect(t.broken, isTrue);
    expect(readXPost('{"html":"<p></p>"}', '1'), isNull);
    expect(readXPost('no', '1'), isNull);
  });
}
