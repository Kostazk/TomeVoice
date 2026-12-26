// Reading lists: read from their address, looked at again for what is new,
// kept for when they cannot be, and what is picked from them read into the
// library. The lists and the pages are a local server's here.
//
// No test binding here: with one, every HttpClient answers 400.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_spike/article.dart' show FetchedPage;
import 'package:tomevoice_spike/library_store.dart';
import 'package:tomevoice_spike/reading_list.dart';
import 'package:tomevoice_spike/reading_lists.dart';
import 'package:tomevoice_spike/safe_file.dart';
import 'package:tomevoice_spike/shared_text.dart';
import 'package:tomevoice_spike/sources/net.dart';

import 'reading_lists_site.dart';

void main() {
  late Directory tmp;
  late LibraryStore store;
  late ReadingLists lists;
  late ListSite site;

  setUp(() async {
    Net.allowPrivateAddresses = true;
    tmp = Directory.systemTemp.createTempSync('tv_lists');
    store = LibraryStore(tmp);
    site = ListSite();
    await site.start();
    lists = ReadingLists.forTests();
    site
      ..put('weekly', 'The weekly', {
        'First week': [site.piece('a', '/news', why: 'It is short.'), site.piece('b', '/medium')],
      })
      ..put('course', 'A course', {
        'Unit 1': [site.piece('c', '/short')],
        'Unit 2': [site.piece('d', '/shut')],
      })
      ..name(['weekly', 'course']);
  });

  tearDown(() async {
    await safeWritesSettled();
    await site.stop();
    tmp.deleteSync(recursive: true);
    Net.allowPrivateAddresses = false;
  });

  Future<List<LibraryEntry>> books() => store.list(all: true);
  Matcher refused(String words) => throwsA(isA<ListProblem>().having((p) => p.message, 'message', contains(words)));

  test('the lists a file names are read, and nothing on them is news at first', () async {
    await lists.connect(store, ' ${site.base}/all.opml\n');
    expect([for (final l in lists.lists) l.list.title], ['The weekly', 'A course']);
    expect((lists.news, lists.problem), (null, null));
    expect(await books(), isEmpty, reason: 'nothing is added by itself');

    // Kept: the app opened again has them before it has asked for anything.
    final asked = site.asked.length;
    final again = ReadingLists.forTests();
    await again.open(store);
    expect([for (final l in again.lists) l.list.pieces.length], [2, 2]);
    expect(site.asked, hasLength(asked));
    await again.disconnect(store);
    expect(again.address, isNull);
    expect(again.lists, isEmpty);
    final later = ReadingLists.forTests();
    await later.open(store);
    expect(later.address, isNull);
    expect(later.lists, isEmpty);
  });

  test('one list by itself is read too', () async {
    await lists.connect(store, '${site.base}/weekly.json');
    expect(lists.lists.single.list.title, 'The weekly');
    site.put('weekly', 'The weekly', {
      'Second week': [site.piece('e', '/short')],
      'First week': [site.piece('a', '/news'), site.piece('b', '/medium')],
    });
    await lists.refresh(store);
    expect(lists.news?.title, 'Second week');
  });

  test('what is not a list is refused, and the lists there are stay', () async {
    await lists.connect(store, '${site.base}/all.opml');
    await expectLater(lists.connect(store, ''), refused('Paste the address'));
    await expectLater(lists.connect(store, 'my lists'), refused('does not look like an address'));
    await expectLater(lists.connect(store, 'file:///etc/hosts'), refused('does not look like an address'));
    await expectLater(lists.connect(store, '${site.base}/news'), refused('web page'));
    await expectLater(lists.connect(store, '${site.base}/nowhere.opml'), refused('nothing at that address'));
    expect((lists.address?.path, lists.lists.length), ('/all.opml', 2));
  });

  test('a new week is news until it has been looked at', () async {
    await lists.connect(store, '${site.base}/all.opml');
    await lists.refresh(store);
    expect(lists.news, isNull);
    site.put('weekly', 'The weekly', {
      'Second week': [site.piece('e', '/short'), site.piece('f', '/shut')],
      'First week': [site.piece('a', '/news'), site.piece('b', '/medium')],
    });
    await lists.refresh(store);
    expect(lists.news, (title: 'Second week', about: 'The weekly · 2 new pieces', list: Uri.parse('${site.base}/weekly.json')));

    // Still so when the app is opened again, and nothing has changed since.
    final again = ReadingLists.forTests();
    await again.refresh(store);
    expect(again.news?.title, 'Second week');
    await again.seen(Uri.parse('${site.base}/course.json'));
    expect(again.news?.title, 'Second week', reason: 'another list was looked at');
    await again.seen(Uri.parse('${site.base}/weekly.json'));
    expect(again.news, isNull);
    await again.refresh(store);
    expect(again.news, isNull);
  });

  test('news of more than a week is said as such, and so is a new list', () async {
    await lists.connect(store, '${site.base}/all.opml');
    site
      ..put('bees', 'On bees', {'All': [for (var i = 0; i < 3; i++) site.piece('$i', '/bees/$i')]})
      ..name(['weekly', 'course', 'bees']);
    await lists.refresh(store);
    expect((lists.news?.title, lists.news?.about), ('On bees', 'A new reading list · 3 pieces'));
    site.put('weekly', 'The weekly', {
      'First week': [site.piece('a', '/news'), site.piece('b', '/medium'), site.piece('late', '/short')],
    });
    await lists.refresh(store);
    expect((lists.news?.title, lists.news?.about), ('New on your reading lists', '4 new pieces, on 2 of them'));
    await lists.seen(Uri.parse('${site.base}/bees.json'));
    expect((lists.news?.title, lists.news?.about), ('First week', 'The weekly · 1 new piece'));
    // One no longer named is gone, with its news.
    site.name(['course']);
    await lists.refresh(store);
    expect([for (final l in lists.lists) l.list.title], ['A course']);
    expect(lists.news, isNull);
  });

  test('one that cannot be read is kept as it was', () async {
    await lists.connect(store, '${site.base}/all.opml');
    site.files['/weekly.json'] = '{"title": "The weekly", "items": [{"id": "a"';
    await lists.refresh(store);
    final [weekly, course] = lists.lists;
    expect(weekly.list.pieces, hasLength(2));
    expect(weekly.problem, contains('damaged'));
    expect((course.list.pieces.length, course.problem, lists.problem), (2, null, null));

    site.files['/all.opml'] = 500;
    await lists.refresh(store);
    expect(lists.lists, hasLength(2));
    expect(lists.problem, contains('error (500)'));

    site.name(['weekly', 'course']);
    site.put('weekly', 'The weekly', {'First week': [site.piece('a', '/news')]});
    await lists.refresh(store);
    expect((lists.lists.first.list.pieces.length, lists.lists.first.problem, lists.problem), (1, null, null));
  });

  test('a piece is added from its own page, with why it is on the list', () async {
    await lists.connect(store, '${site.base}/all.opml');
    final weekly = lists.lists.first;
    final [a, b] = [...weekly.list.pieces];
    await lists.add(store, weekly, [a]);
    final entry = (await books()).single;
    expect((lists.adding(a), lists.entryIdOf(a)), (null, entry.id));
    expect(lists.entryIdOf(b), isNot(entry.id));
    expect(lists.reasonOf(store, entry.id), (why: 'It is short.', list: 'The weekly', page: a.url));

    // The list lets go of it: the reason stays with the article.
    site.put('weekly', 'The weekly', {'Second week': [site.piece('e', '/short')]});
    final again = ReadingLists.forTests();
    await again.refresh(store);
    expect(again.reasonOf(store, entry.id)?.why, 'It is short.');
    // With its book's folder, so with a backup.
    expect(File('${store.bookDir(entry.id)}/why.json').existsSync(), isTrue);
  });

  test('one that came another way is known by its address', () async {
    final got = await readShared(store, '${site.base}/news?utm_source=x') as SharedBook;
    await lists.connect(store, '${site.base}/all.opml');
    expect(lists.entryIdOf(lists.lists.first.list.pieces.first), got.entry.id);
    expect(lists.reasonOf(store, got.entry.id)?.why, 'It is short.');
  });

  test('a whole week is added in turn, and what could not be says why', () async {
    site.put('weekly', 'The weekly', {
      'First week': [
        site.piece('a', '/news'),
        site.piece('d', '/broken'),
        site.piece('b', '/medium'),
      ],
    });
    await lists.connect(store, '${site.base}/weekly.json');
    final weekly = lists.lists.single;
    final pieces = [...weekly.list.pieces];
    final work = lists.add(store, weekly, pieces);
    expect([for (final p in pieces) lists.adding(p)?.now], [true, false, false]);
    // Asked for twice, it is added once.
    await lists.add(store, weekly, pieces.take(1));
    await work;
    expect(await books(), hasLength(2));
    expect(site.asked.where((p) => p == '/news'), hasLength(1));
    expect(lists.adding(pieces[1])?.problem, contains('had a problem (error 500)'));
    // Tried again, it comes.
    site.files['/broken'] = site.files['/short']!;
    await lists.add(store, weekly, [pieces[1]]);
    expect((await books()).length, 3);
    expect(lists.adding(pieces[1]), isNull);
  });

  test('a site that lets only a browser in is known for one, and its page is saved from there', () async {
    site.put('weekly', 'The weekly', {
      'First week': [
        site.piece('d', '/shut', title: 'On locks', why: 'For the last page.'),
        site.piece('a', '/news'),
      ],
    });
    await lists.connect(store, '${site.base}/weekly.json');
    final weekly = lists.lists.single;
    final [d, a] = [...weekly.list.pieces];
    expect((lists.onlyInBrowser(d), lists.onlyInBrowser(a)), (false, false));
    await lists.add(store, weekly, [d]);
    expect(lists.adding(d), isNull);
    expect(await books(), isEmpty);
    // Nor is another page of the site promised.
    expect((lists.onlyInBrowser(d), lists.onlyInBrowser(a)), (true, true));
    final again = ReadingLists.forTests();
    await again.open(store);
    expect(again.onlyInBrowser(d), isTrue);

    // In the browser, and thought better of.
    final shown = <Uri>[];
    var looked = 0;
    Future<void> see(FetchedPage? page) => lists.addSeen(store, weekly, d,
        browser: (url, {words = false}) async {
          shown.add(url);
          return page;
        },
        preview: (article, problem, url) async {
          looked++;
          return article == null ? ArticleAction.cancel : ArticleAction.save;
        });
    final asked = site.asked.length;
    await see(null);
    expect((lists.adding(d), looked), (null, 0));
    expect(await books(), isEmpty);
    // Its article, as the browser had it: looked over, then kept.
    await see(FetchedPage(url: d.url, html: '<html><head><title>On locks</title></head><body><article>${paragraphs(9)}</article></body></html>'));
    expect(shown, [d.url, d.url]);
    expect(looked, 1);
    expect(site.asked.skip(asked), isNot(contains('/shut')), reason: 'the site is not asked for what it will not give');
    final entry = (await books()).single;
    expect((entry.title, lists.entryIdOf(d)), ('On locks', entry.id));
    expect(lists.reasonOf(store, entry.id)?.why, 'For the last page.');

    // A page of it that does come says that the site is open after all.
    await lists.add(store, weekly, [a]);
    expect(await books(), hasLength(2));
    expect((lists.onlyInBrowser(d), lists.onlyInBrowser(a)), (true, false));
  });

  test('the whole of a paper is added: its page, or else its file', () async {
    lists = ReadingLists.forTests(
        whole: (page) => [for (final kind in const ['html', 'pdf']) page.replace(path: '/$kind${page.path}')]);
    site.files.addAll({
      '/html/one': '<html><head><title>One</title></head><body><article>${paragraphs(12)}</article></body></html>',
      '/pdf/one': 500,
      '/pdf/two': [for (var i = 0; i < 40; i++) 'What the second paper says, in its line $i, at some length.'].join('\n\n'),
    });
    site.put('weekly', 'The weekly', {
      'First week': [
        site.piece('1', '/one', title: 'Paper one'),
        site.piece('2', '/two', title: 'Paper two', why: 'It answers the first.'),
        site.piece('3', '/three', title: 'Paper three'),
      ],
    });
    await lists.connect(store, '${site.base}/weekly.json');
    final weekly = lists.lists.single;
    final [one, two, three] = [...weekly.list.pieces];
    site.asked.clear();
    await lists.add(store, weekly, [one, two, three]);
    expect(site.asked.where((p) => p != '/favicon.ico'), ['/html/one', '/html/two', '/pdf/two', '/html/three', '/pdf/three']);
    final got = {for (final e in await books()) e.id: e.title};
    expect(got[lists.entryIdOf(one)], 'One');
    expect(got[lists.entryIdOf(two)], 'Paper two');
    expect(lists.reasonOf(store, lists.entryIdOf(two))?.why, 'It answers the first.');
    expect(lists.adding(three)?.problem, contains('not found'));
  });

  test('those whose turn has not come can be left out', () async {
    await lists.connect(store, '${site.base}/weekly.json');
    final weekly = lists.lists.single;
    final work = lists.add(store, weekly, weekly.list.pieces);
    lists.stop();
    await work;
    expect(await books(), hasLength(1));
    expect(lists.adding(weekly.list.pieces.last), isNull);
  });

  test('a file is added as a book, called what the list calls it', () async {
    site.put('weekly', 'The weekly', {
      'First week': [site.piece('t', '/files/83689414.txt', title: 'A table of tides', why: 'For the harbour.')],
    });
    await lists.connect(store, '${site.base}/weekly.json');
    final weekly = lists.lists.single;
    await lists.add(store, weekly, weekly.list.pieces);
    expect(lists.adding(weekly.list.pieces.single)?.problem, isNull);
    final entry = (await books()).single;
    expect((entry.title, lists.entryIdOf(weekly.list.pieces.single)), ('A table of tides', entry.id));
    expect(lists.reasonOf(store, entry.id)?.page, weekly.list.pieces.single.url);
    // Known again by the same address when the app is opened again.
    final again = ReadingLists.forTests();
    await again.open(store);
    expect(again.entryIdOf(again.lists.single.list.pieces.single), entry.id);
  });
}
