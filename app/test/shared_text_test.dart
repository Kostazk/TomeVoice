// Read anything: a link or words shared to TomeVoice, or pasted, read as
// an article on the Articles shelf, as the book file a link leads to, or as
// a book of the words; each one once. Pages come from a local server.
//
// No test binding here: with one, every HttpClient answers 400.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_document/tomevoice_document.dart';
import 'package:tomevoice_spike/article.dart';
import 'package:tomevoice_spike/article_images.dart';
import 'package:tomevoice_spike/book_replace.dart';
import 'package:tomevoice_spike/found_via.dart';
import 'package:tomevoice_spike/library_store.dart';
import 'package:tomevoice_spike/marks.dart';
import 'package:tomevoice_spike/recordings.dart';
import 'package:tomevoice_spike/shared_text.dart';
import 'package:tomevoice_spike/sources/bridge.dart';
import 'package:tomevoice_spike/sources/net.dart';
import 'package:tomevoice_spike/transcript.dart';
import 'package:tomevoice_spike/video.dart';
import 'package:tomevoice_spike/x_thread.dart';

import 'article_pages.dart';
import 'video_pages.dart';
import 'x_posts.dart';

/// windows-1251 for "Пример текста", a few times over: Russian bytes no UTF-8
/// reader could take for UTF-8.
List<int> _cp1251(String ascii, int times) {
  const word = [0xCF, 0xF0, 0xE8, 0xEC, 0xE5, 0xF0, 0x20, 0xF2, 0xE5, 0xEA, 0xF1, 0xF2, 0xE0];
  return [
    ...latin1.encode('<html><head><title>T</title></head><body><article>'),
    for (var i = 0; i < times; i++) ...[...latin1.encode('<p>'), for (var k = 0; k < 4; k++) ...[...word, 0x2E, 0x20], ...latin1.encode('$ascii</p>')],
    ...latin1.encode('</article></body></html>'),
  ];
}

/// Says of every picture the same, or fails at it.
class _Reader implements PictureReader {
  _Reader(this.said);

  final List<String>? said;
  final languages = <String?>[];
  var finished = 0;

  @override
  int toFetch(String? language) => 4100000;

  @override
  Future<List<String>> read(Uint8List picture, {String? language}) async {
    languages.add(language);
    return said ?? (throw StateError('no data'));
  }

  @override
  void done() => finished++;
}

/// The start of a PNG of [width] by [height], which is all that is looked at.
Uint8List _picture(int width, int height) {
  List<int> be32(int v) => [v >> 24 & 0xFF, v >> 16 & 0xFF, v >> 8 & 0xFF, v & 0xFF];
  return Uint8List.fromList([
    ...const [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A],
    ...be32(13),
    ...ascii.encode('IHDR'),
    ...be32(width),
    ...be32(height),
    ...const [8, 0, 0, 0, 0, 0, 0, 0, 0],
  ]);
}

class _Site {
  late HttpServer server;
  final hits = <String, int>{};
  late Uint8List epub;

  /// What is answered at an address, for one test.
  final answers = <String, String>{};

  /// The addresses that turn away whatever calls itself a browser.
  final wary = <String>{};

  String get base => 'http://127.0.0.1:${server.port}';

  Future<void> start() async {
    epub = File('assets/starter/pride-and-prejudice.epub').readAsBytesSync();
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      final path = req.uri.path;
      hits[path] = (hits[path] ?? 0) + 1;
      final res = req.response;
      if (wary.contains(path) && '${req.headers.value('user-agent')}'.startsWith('Mozilla')) {
        res.statusCode = HttpStatus.tooManyRequests;
        await res.close();
        return;
      }
      if (answers[path] case final said?) {
        res.headers.contentType = said.startsWith('<') ? ContentType.html : ContentType.json;
        res.write(said);
        await res.close();
        return;
      }
      switch (path) {
        case '/preview' || '/article':
          res.headers.contentType = ContentType.html;
          res.write(File('test/fixtures/articles/english.html').readAsStringSync());
        case '/garden.png':
          res.headers.contentType = ContentType('image', 'png');
          res.add(File('test/fixtures/articles/garden.png').readAsBytesSync());
        case '/face.png':
          res.headers.contentType = ContentType('image', 'png');
          res.add(_picture(96, 96));
        case '/harbour.png':
          res.headers.contentType = ContentType('image', 'png');
          res.add(_picture(800, 500));
        case '/own.png':
          res.headers.contentType = ContentType('image', 'png');
          res.add(_picture(640, 400));
        case '/news' || '/news/':
          res.headers.contentType = ContentType.html;
          res.write(newsPage);
        case '/medium':
          res.headers.contentType = ContentType.html;
          res.write(mediumPage);
        case '/short':
          res.statusCode = 302;
          res.headers.set('location', '/news');
        case '/cookies':
          res.statusCode = 302;
          res.cookies.add(Cookie('gate', 'open')..path = '/');
          res.headers.set('location', '/cookies/ok');
        case '/cookies/ok':
          final gate = req.cookies.where((c) => c.name == 'gate').firstOrNull?.value;
          if (gate != 'open') {
            res.statusCode = 403;
          } else {
            res.headers.contentType = ContentType.html;
            res.write(blogPage);
          }
        case '/cf':
          res.statusCode = 403;
          res.headers.set('cf-mitigated', 'challenge');
          res.headers.set('server', 'cloudflare');
          res.headers.contentType = ContentType.html;
          res.write('<!DOCTYPE html><html><head><title>Just a moment...</title></head><body></body></html>');
        case '/missing':
          res.statusCode = 404;
        case '/photo.jpg':
          res.headers.contentType = ContentType('image', 'jpeg');
          res.add([0xFF, 0xD8, 0xFF, 0xE0]);
        case '/login':
          res.headers.contentType = ContentType.html;
          res.write('<html><body><form><input name="u"><input type="password"></form>'
              '<p>Log in to keep reading this story.</p></body></html>');
        case '/books/pride.epub':
          res.headers.contentType = ContentType('application', 'epub+zip');
          res.add(epub);
        case '/download':
          res.headers.contentType = ContentType('application', 'octet-stream');
          res.headers.set('content-disposition', 'attachment; filename="Pride.epub"');
          res.add(epub);
        case '/paper':
          res.headers.contentType = ContentType('application', 'pdf');
          res.add(latin1.encode('%PDF-1.4\n%fake\n'));
        case '/russian':
          res.headers.set('content-type', 'text/html; charset=windows-1251');
          res.add(_cp1251(' and so on.', 4));
        case '/latin':
          res.headers.set('content-type', 'text/html');
          res.add(latin1.encode('<html><head><meta charset="iso-8859-1"><title>Café</title></head><body><article>'
              '${'<p>Un café crème, s’il vous plaît, avec un croissant et le journal.</p>'.replaceAll('’', "'") * 4}'
              '</article></body></html>'));
        default:
          res.statusCode = 404;
      }
      await res.close();
    });
  }
}

void main() {
  late Directory tmp;
  late LibraryStore store;
  final site = _Site();

  setUpAll(site.start);
  tearDownAll(() => site.server.close(force: true));

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('tv_shared');
    store = LibraryStore(tmp);
    site.hits.clear();
    site.answers.clear();
  });

  tearDown(() => tmp.deleteSync(recursive: true));

  Future<Category> shelfOf(LibraryEntry e) async {
    final idx = await store.index(all: true);
    return idx.categories.firstWhere((c) => c.id == e.categoryIn(idx.categories, idx.defaultCategory));
  }

  test('a site that turns away browsers it does not believe is asked by the app\'s own name', () async {
    site.wary.add('/news');
    addTearDown(site.wary.clear);
    final got = await readShared(store, '${site.base}/news') as SharedBook;
    expect(got.entry.title, contains('rice'));
    expect(site.hits['/news'], 2);
  });

  test('an article asked for again takes its own place, with what its reader did to it', () async {
    final url = Uri.parse('${site.base}/news');
    final entry = (await readShared(store, '$url') as SharedBook).entry;
    final before = await store.loadLayout(entry.id);
    final at = before.units[before.units.length ~/ 2];
    final place = ReadingCursor(sectionIndex: at.sectionIndex, blockIndex: at.blockIndex, sentenceIndex: at.sentenceIndex);
    await store.saveCursor(entry.id, place, .5);
    await store.tagBooks({entry.id}, 'Rice');
    await store.noteFoundVia(entry.id, const FoundVia('Maria'));
    expect((await readShared(store, '$url') as SharedBook).existing, isTrue);

    final got = await readAgain(store, entry, url) as SharedBook;
    expect((got.existing, got.entry.id), (false, entry.id));
    expect(got.entry.tags, ['Rice']);
    expect(site.hits['/news'], 2, reason: 'the site was asked again');
    final old = (await store.list(all: true)).single;
    final now = await settleArticle(store, old, got.entry, before, place);
    final after = await store.loadLayout(entry.id);
    expect(unitAtCursor(after.units, await store.cursorFor(entry.id)), before.units.length ~/ 2);
    expect(now.progress, .5);
    expect(store.foundVia(entry.id)!.name, 'Maria');
    await expectLater(readAgain(store, entry, Uri.parse('${site.base}/missing')), throwsA(isA<ArticleProblem>()));
    expect(await store.list(all: true), hasLength(1));
  });

  test("the site's own recording is noted as an article is saved, and stays when it is got again", () async {
    final url = Uri.parse('${site.base}/spoken');
    const line = 'The harbour opens before dawn, and the boats go out one after another in the dark.';
    String page(String player) => '<html><head><title>Harbour</title></head><body>$player<article><h1>Harbour</h1>'
        '${'<p>$line $line $line</p>' * 8}</article></body></html>';
    site.answers['/spoken'] = page('<audio controls src="/tts/harbour.mp3"></audio>');
    final entry = (await readShared(store, '$url') as SharedBook).entry;
    Future<void> until(bool Function() what) async {
      for (var i = 0; i < 200 && !what(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    }

    await until(() => store.recordingOf(entry.id) != null);
    final r = store.recordingOf(entry.id)!;
    expect('${r.about.url}', '${site.base}/tts/harbour.mp3');
    expect(r.here, isFalse, reason: 'it is fetched when it is asked for');
    expect(site.hits['/tts/harbour.mp3'], isNull);

    // On the phone by now, and the page has it no more.
    File('${store.bookDir(entry.id)}/recording/sound')
      ..createSync(recursive: true)
      ..writeAsBytesSync([1, 2, 3]);
    Recordings.instance.forget(entry.id);
    site.answers['/spoken'] = page('');
    await readAgain(store, entry, url);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(store.recordingOf(entry.id)!.here, isTrue);

    // It goes once the article is finished, and may come again.
    expect(await store.clearRecordings(), isFalse);
    expect(store.recordingOf(entry.id)!.here, isTrue, reason: 'it is still to be heard');
    await store.markFinished({entry.id});
    await store.clearRecordings();
    expect(store.recordingOf(entry.id)!.here, isFalse);
    expect(Directory('${store.bookDir(entry.id)}/recording').existsSync(), isFalse);
    await store.remove(entry.id);
    expect(Recordings.instance[entry.id], isNull);
  });

  test('one for an article saved before any was looked for, once, and on Wi-Fi', () async {
    var wifi = false;
    SourcesBridge.relay = (method, _) async => method == 'unmetered' ? wifi : null;
    addTearDown(() => SourcesBridge.relay = null);
    final url = Uri.parse('${site.base}/spoken');
    const line = 'The harbour opens before dawn, and the boats go out one after another in the dark.';
    String page(String player) => '<html><head><title>Harbour</title></head><body>$player<article><h1>Harbour</h1>'
        '${'<p>$line $line $line</p>' * 8}</article></body></html>';
    site.answers['/spoken'] = page('');
    final entry = (await readShared(store, '$url') as SharedBook).entry;
    for (var i = 0; i < 200 && !store.recordingLookedFor(entry.id); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(store.recordingLookedFor(entry.id), isTrue);
    expect(store.recordingOf(entry.id), isNull);
    final asked = site.hits['/spoken'];
    wifi = true;
    site.answers['/spoken'] = page('<audio controls src="/tts/harbour.mp3"></audio>');
    await lookForRecording(store, entry, url);
    expect(site.hits['/spoken'], asked, reason: 'it was looked for as it was saved');

    // As one from before is: with nothing noted of it.
    File('${store.bookDir(entry.id)}/recording.json').deleteSync();
    Recordings.instance.forget(entry.id);
    wifi = false;
    await lookForRecording(store, entry, url);
    expect((site.hits['/spoken'], store.recordingLookedFor(entry.id)), (asked, false));
    wifi = true;
    await lookForRecording(store, entry, url);
    expect('${store.recordingOf(entry.id)!.about.url}', '${site.base}/tts/harbour.mp3');
  });

  group("the writer's face", () {
    const words = 'The harbour opens before dawn, and the boats go out one after another in the dark.';
    String page() => '<html><head><title>Harbour</title><meta property="og:site_name" content="The Pier">'
        '<meta property="og:image" content="${site.base}/harbour.png"></head><body><article><h1>Harbour</h1>'
        '<img src="/face.png" alt="Ada Field"><h6>4 Dec 2025 - 12:03am 7 mins</h6>${'<p>$words $words $words</p>' * 6}'
        '</article></body></html>';

    setUp(() {
      final old = Net.allowPrivateAddresses;
      Net.allowPrivateAddresses = true;
      addTearDown(() => Net.allowPrivateAddresses = old);
      site.answers['/harbour'] = page();
    });

    ({int width, int height})? shown(LibraryEntry e) => imageSize(File(e.shownCover!).readAsBytesSync());

    test('over an article is not its picture, though nothing on the page says so', () async {
      final got = await readShared(store, '${site.base}/harbour', downloadImages: true) as SharedBook;
      expect(site.hits['/face.png'], 1);
      expect(shown(got.entry)?.width, 800);
      final l = await store.loadLayout(got.entry.id);
      expect([for (final i in l.items) if (i.isImage) i.block!.imageWidth], [800]);
      expect(l.units.any((u) => u.text.contains('7 mins')), isFalse);
    });

    test('a caption goes with a picture that will not come, but not the link to a video', () async {
      final file = await packPage(
        html: '<html xmlns="http://www.w3.org/1999/xhtml"><head><title>Harbour</title></head><body><p>$words</p>'
            '<figure><img src="images/article-1" alt=""/><figcaption>The pier at noon.</figcaption></figure>'
            '<figure><img src="images/article-2" alt="" data-href="https://video.test/1"/>'
            '<figcaption><a href="https://video.test/1">Video</a></figcaption></figure></body></html>',
        images: {for (final n in [1, 2]) 'images/article-$n': Uri.parse('${site.base}/none-$n.png')},
        title: 'Harbour',
        identifier: '${site.base}/harbour',
        download: true,
      );
      expect(utf8.decode(file.bytes), allOf(isNot(contains('The pier at noon')), contains('<a href="https://video.test/1">Video</a>')));
    });

    test('goes from one saved before, and the page is asked for its own picture', () async {
      final url = Uri.parse('${site.base}/harbour');
      // As it was kept: the face and the date over the text.
      final file = await packPage(
        html: '<html xmlns="http://www.w3.org/1999/xhtml"><head><title>Harbour</title></head><body><h1>Harbour</h1>'
            '<figure><img src="images/article-9" alt="Ada Field"/></figure><h6>4 Dec 2025 - 12:03am 7 mins</h6>'
            '${[for (var i = 0; i < 6; i++) '<p>Sentence $i of it begins here. $words</p>'].join()}</body></html>',
        images: {'images/article-9': Uri.parse('${site.base}/face.png')},
        title: 'Harbour',
        identifier: '$url',
        download: true,
      );
      final entry = await store.importMade(
        id: articleIdOf(url),
        name: 'Harbour.${file.extension}',
        bytes: file.bytes,
        details: BookMetadata(title: 'Harbour', publisher: 'The Pier', identifier: '$url', description: 'From The Pier'),
      );
      expect(shown(entry)?.width, 96);
      final read = Book.fromJson(Map<String, Object?>.from(
          (jsonDecode(File('${store.bookDir(entry.id)}/parsed.json').readAsStringSync()) as Map)['book'] as Map));
      final before = ReadingLayout.build(read, displayOnly: true);
      final at = before.units.indexWhere((u) => u.text.startsWith('Sentence 4'));
      final u = before.units[at];
      await store.saveCursor(entry.id, cursorOf(u), .6);

      await dressArticles(store, {(await shelfOf(entry)).id}, fetch: true);
      final now = (await store.list()).single;
      expect(shown(now)?.width, 800);
      final l = await store.loadLayout(entry.id);
      expect(l.items.where((i) => i.isImage), isEmpty);
      expect(l.units.any((u) => u.text.contains('7 mins')), isFalse);
      expect(l.units[l.unitForCursor(await store.cursorFor(entry.id), saved: true)].text, startsWith('Sentence 4'));

      // Once: its reader's own choice of cover is left alone after that.
      site.hits.clear();
      await store.setCover(entry.id, CoverMode.plain);
      await dressArticles(store, {(await shelfOf(entry)).id}, fetch: true);
      expect(site.hits, isEmpty);
    });

    test('a picture two articles of a site both stand under is the site\'s, and each gets its own', () async {
      String page(String title, String own) => '<html><head><title>$title</title><meta property="og:site_name" content="The Pier">'
          '<meta property="og:image" content="${site.base}/harbour.png"></head><body><article><h1>$title</h1>'
          '<p>$title. $words $words</p>${'<p>$words $words $words</p>' * 6}$own</article></body></html>';
      site.answers['/one'] = page('One', '<img src="/own.png" width="900" height="600">');
      site.answers['/two'] = page('Two', '');
      final one = (await readShared(store, '${site.base}/one', downloadImages: true) as SharedBook).entry;
      final shelf = {(await shelfOf(one)).id};
      Future<int?> width(String id) async => shown((await store.list()).firstWhere((e) => e.id == id))?.width;

      await dressArticles(store, shelf, fetch: true);
      expect(await width(one.id), 800, reason: 'nothing says yet that it is not the article\'s');
      final two = (await readShared(store, '${site.base}/two', downloadImages: true) as SharedBook).entry;
      await dressArticles(store, shelf, fetch: true);
      expect(await width(one.id), 640);
      expect(await width(two.id), 800, reason: 'its page has no other');

      // And each page is asked once.
      site.hits.clear();
      await dressArticles(store, shelf, fetch: true);
      expect(site.hits, isEmpty);
    });
  });

  group('a video', () {
    const captions = [
      {'languageCode': 'en', 'kind': 'asr'},
    ];
    const link = 'https://youtu.be/abcdefghijk?si=x';

    setUp(() {
      final old = Net.allowPrivateAddresses;
      Net.allowPrivateAddresses = true;
      youtubeSource = (id) => Uri.parse('${site.base}/video/$id');
      youtubeCardSource = (id) => Uri.parse('${site.base}/card/$id');
      addTearDown(() {
        Net.allowPrivateAddresses = old;
        youtubeSource = youtubeAddress;
        youtubeCardSource = youtubeCard;
      });
    });

    Future<LibraryEntry> kept(String id) async => (await store.list(all: true)).singleWhere((e) => e.id == id);

    test('is kept to watch, once, and gets its words when they are asked for', () async {
      site.answers['/video/abcdefghijk'] = youtubePage(about: 'A walk to the mill.', captions: captions);
      Article? shown;
      final got = await readShared(store, link, preview: (a, problem, url) async {
        shown = a;
        expect(problem, isNull);
        return ArticleAction.save;
      }) as SharedBook;
      expect(shown!.about, contains('A video of 30 min on YouTube.'));
      final e = await kept(got.entry.id);
      expect((e.title, e.site, e.authorLine), ('The mill by the river', 'YouTube', 'Ada Field'));
      expect((e.video!.seconds, e.onlyWatched), (1805, true));
      expect((await shelfOf(e)).name, 'Articles');
      final again = await readShared(store, 'https://www.youtube.com/watch?v=abcdefghijk&t=5s') as SharedBook;
      expect(again.existing, isTrue);

      // Watched, it is started, and stays so when its words come.
      await store.setWatched({e.id});
      expect((await kept(e.id)).video!.begun, isTrue);
      Uri? opened;
      final asked = <Article?>[];
      await readAgain(store, await kept(e.id), Uri.parse('https://www.youtube.com/watch?v=abcdefghijk'),
          preview: (a, problem, url) async {
            asked.add(a);
            return asked.length == 1 ? ArticleAction.browser : ArticleAction.save;
          },
          browser: (url, {words = false}) async {
            opened = url;
            return FetchedPage(
                url: Uri.parse('https://www.youtube.com/watch?app=desktop&v=abcdefghijk'),
                html: transcriptPage([('', 'Chapter 1: The mill'), ('0:00', 'And now the mill.'), ('0:04', 'It still turns.')]));
          });
      expect('$opened', 'https://www.youtube.com/watch?app=desktop&v=abcdefghijk&hl=en&persist_hl=1');
      final now = await kept(e.id);
      expect((now.onlyWatched, now.video!.words, now.video!.begun), (false, true, true));
      final said = [for (final u in (await store.loadLayout(e.id)).units) u.text];
      expect(said, containsAll(['And now the mill.', 'It still turns.']));
      expect(said, isNot(contains('A walk to the mill.')));
      // When each was said is kept with it.
      final times = await SaidTimes.kept(now.sourcePath);
      expect((times!.when('It still turns.'), times.when('And now the mill.')), (4, 0));
    });

    test('asked for its words, it does not take those of another its page has gone on to', () async {
      site.answers['/video/abcdefghijk'] = youtubePage(captions: captions);
      final e = await kept((await readShared(store, link) as SharedBook).entry.id);
      final problems = <String?>[];
      await readAgain(store, e, e.video!.url,
          preview: (a, problem, url) async {
            problems.add(problem);
            return problems.length == 1 ? ArticleAction.browser : ArticleAction.cancel;
          },
          browser: (url, {words = false}) async => FetchedPage(
              url: Uri.parse('https://www.youtube.com/watch?v=bbbbbbbbbbb'),
              html: transcriptPage([('0:00', 'Another altogether.'), ('0:04', 'And more of it.')])));
      expect(problems, [null, contains('another video')]);
      expect((await kept(e.id)).onlyWatched, isTrue);
    });

    test('shared as a transcript is laid out, unless it is wanted as it is', () async {
      final copy = [for (var i = 0; i < 6; i++) '0:${'${i * 9}'.padLeft(2, '0')} the miller walked down to the river, day $i.'].join('\n');
      final got = await readShared(store, copy) as SharedBook;
      String all(List<Speakable> units) => [for (final u in units) u.text].join(' ');
      expect(all((await store.loadLayout(got.entry.id)).units),
          [for (var i = 0; i < 6; i++) 'the miller walked down to the river, day $i.'].join(' '));
      await store.remove(got.entry.id);
      final whole = await readShared(store, copy, asTheyAre: true) as SharedBook;
      expect(all((await store.loadLayout(whole.entry.id)).units), contains('0:09'));
    });

    test('is still kept when its words cannot be had', () async {
      site.answers['/video/abcdefghijk'] = youtubePage(captions: captions);
      final problems = <String?>[];
      final got = await readShared(store, link,
          preview: (a, problem, url) async {
            problems.add(problem);
            expect(a, isNotNull);
            return problems.length < 3 ? ArticleAction.browser : ArticleAction.save;
          },
          // Closed; then a page that shows none.
          browser: (url, {words = false}) async => problems.length == 1 ? null : FetchedPage(url: url, html: '<html><body>Sign in</body></html>'))
          as SharedBook;
      expect(problems, [null, null, contains('no transcript')]);
      expect((await kept(got.entry.id)).onlyWatched, isTrue);
    });

    test('is known by its card when its page says nothing; and said to be gone when it is', () async {
      site.answers['/video/abcdefghijk'] = '<html><body>Before you continue to YouTube</body></html>';
      site.answers['/card/abcdefghijk'] = jsonEncode({'title': 'The mill', 'author_name': 'Ada Field'});
      final got = await readShared(store, link) as SharedBook;
      expect((got.entry.title, got.entry.video!.seconds), ('The mill', 0));

      site.answers['/video/bbbbbbbbbbb'] = youtubePage(instead: {
        'playabilityStatus': {'status': 'ERROR', 'reason': 'This video is private'},
      });
      await expectLater(readShared(store, 'https://youtu.be/bbbbbbbbbbb'),
          throwsA(isA<ArticleProblem>().having((e) => e.message, 'message', contains('This video is private'))));
    });

    test('of another site is known by its page', () async {
      site.answers['/talk'] = '<html lang="en"><head><title>On mills</title><meta property="og:type" content="video.other"/>'
          '<meta property="og:title" content="On mills"/><meta property="og:video:duration" content="600"/>'
          '<meta property="og:description" content="A talk of ten minutes."/></head><body><p>Watch</p></body></html>';
      final got = await readShared(store, '${site.base}/talk') as SharedBook;
      expect((got.entry.title, got.entry.video!.seconds, got.entry.onlyWatched), ('On mills', 600, true));
    });

    test('of another site gets its words from what its page shows, or has', () async {
      site.answers['/talk'] = talkPage();
      final e = await kept((await readShared(store, '${site.base}/talk') as SharedBook).entry.id);
      expect((e.onlyWatched, '${e.video!.wordsAt}'), (true, '${site.base}/talk'));
      final problems = <String?>[];
      final asked = <(Uri, bool)>[];
      Future<FetchedPage?> browse(Uri url, {bool words = false}) async {
        asked.add((url, words));
        return switch (asked.length) {
          1 => FetchedPage(url: Uri.parse('${site.base}/other'), html: transcriptPage([('0:00', 'Another altogether.')])),
          2 => FetchedPage(url: url, html: '<html><body><p>Watch</p></body></html>'),
          _ => FetchedPage(
              url: Uri.parse('${site.base}/talk/transcript?language=en'),
              html: transcriptPage([('0:00', 'And now the mill.'), ('0:04', 'It still turns.')])),
        };
      }

      await readAgain(store, e, e.video!.url, browser: browse, preview: (a, problem, url) async {
        problems.add(problem);
        return a!.video!.words ? ArticleAction.save : ArticleAction.browser;
      });
      expect(problems, [null, contains('another video'), contains('no transcript'), null]);
      expect(asked.toSet(), {(Uri.parse('${site.base}/talk'), true)});
      final now = await kept(e.id);
      expect((now.onlyWatched, now.video!.words), (false, true));
      expect([for (final u in (await store.loadLayout(e.id)).units) u.text], containsAll(['And now the mill.', 'It still turns.']));

      // Or it was an article all along, which its page shows only in a browser.
      site.answers['/essay'] = talkPage();
      final taken = await kept((await readShared(store, '${site.base}/essay') as SharedBook).entry.id);
      await readAgain(store, taken, taken.video!.url,
          browser: (url, {words = false}) async => FetchedPage(
              url: url,
              html: '<html><head><title>On mills</title></head><body><article>'
                  '${'<p>The mill turned slowly all that winter, and nobody in the village minded it at all.</p>' * 30}'
                  '</article></body></html>'),
          preview: (a, problem, url) async => a!.video == null ? ArticleAction.save : ArticleAction.browser);
      expect((await kept(taken.id)).video, isNull);

      // One that has it all written out needs no looking for.
      site.answers['/said'] = talkPage(said: 'The mill turned slowly, and nobody minded that at all. ' * 50);
      final whole = await readShared(store, '${site.base}/said') as SharedBook;
      expect((await kept(whole.entry.id)).onlyWatched, isFalse);
    });

    test('is kept, though its page wants to see a browser first', () async {
      site.answers['/check'] = '<html><head><title>Just a moment...</title><meta property="og:type" content="video.other"/>'
          '<meta property="og:title" content="On mills"/></head><body><noscript>Enable JavaScript and cookies to continue</noscript>'
          '<div id="challenge-form"></div></body></html>';
      final got = await readShared(store, '${site.base}/check') as SharedBook;
      expect((got.entry.title, got.entry.onlyWatched), ('On mills', true));
    });
  });

  group('a post on X', () {
    setUp(() {
      final old = Net.allowPrivateAddresses;
      Net.allowPrivateAddresses = true;
      xThreadSource = (id) => Uri.parse('${site.base}/thread/$id');
      xPostSource = (id) => Uri.parse('${site.base}/post/$id');
      addTearDown(() {
        Net.allowPrivateAddresses = old;
        xThreadSource = xThreadAddress;
        xPostSource = xPostAddress;
      });
    });

    void thread(List<Map<String, Object?>> posts) {
      for (final p in posts) {
        site.answers['/thread/${p['id']}'] = answer(p, posts);
      }
    }

    String own(String words) => jsonEncode({
          'author_name': 'Ada Field',
          'author_url': 'https://twitter.com/ada',
          'html': '<blockquote><p>$words</p></blockquote>',
        });

    test('is its whole thread, once, with the words in its pictures', () async {
      thread([
        post('1', 'The old mill has stood by the river for years.', photos: [{'url': '${site.base}/garden.png'}]),
        post('2', 'And it still turns.', to: '1', photos: [{'url': '${site.base}/garden.png?b'}]),
      ]);
      final reader = _Reader(['Read out of the picture.']);
      final told = <String>[];
      Article? shown;
      final got = await readShared(store, 'https://x.com/ada/status/2?s=20',
          downloadImages: true, words: reader, progress: told.add, preview: (a, problem, url) async {
        shown = a;
        expect(problem, isNull);
        return ArticleAction.save;
      }) as SharedBook;
      expect(shown!.about, allOf(contains('A thread of 2 posts, with 2 pictures.'), contains('5 MB'), contains('FxTwitter')));
      expect(got.entry.title, 'The old mill has stood by the river for years');
      expect(got.entry.site, 'X');
      expect(got.note, isNull);
      expect((await shelfOf(got.entry)).name, 'Articles');
      final l = await store.loadLayout(got.entry.id);
      final said = [for (final u in l.units) u.text];
      expect(said.where((s) => s == 'Read out of the picture.'), hasLength(2));
      expect(said.indexOf('Read out of the picture.'), lessThan(said.indexOf('And it still turns.')));
      expect(l.items.where((i) => i.isImage), hasLength(2));
      expect(told, ['Reading the words in its pictures, 1 of 2…', 'Reading the words in its pictures, 2 of 2…']);
      expect((reader.languages, reader.finished).toString(), '([en, en], 1)');
      // Another of its posts is the same article.
      final again = await readShared(store, 'https://twitter.com/ada/status/1') as SharedBook;
      expect((again.existing, again.entry.id), (true, got.entry.id));
    });

    test('whose pictures could not be read, or were not fetched, says so', () async {
      thread([post('1', 'The old mill by the river.', photos: [{'url': '${site.base}/garden.png'}])]);
      final got = await readShared(store, 'https://x.com/ada/status/1', downloadImages: true, words: _Reader(null)) as SharedBook;
      expect(got.note, contains('could not be read'));
      expect((await store.loadLayout(got.entry.id)).items.where((i) => i.isImage), hasLength(1));

      thread([post('5', 'The new mill by the river.', photos: [{'url': '${site.base}/garden.png'}])]);
      final reader = _Reader(['Not asked for.']);
      final off = await readShared(store, 'https://x.com/ada/status/5',
          downloadImages: true, mayDownloadImages: () async => false, words: reader) as SharedBook;
      expect(off.note, contains('Wi-Fi'));
      expect(reader.languages, isEmpty);
      expect([for (final u in (await store.loadLayout(off.entry.id)).units) u.text].join(), isNot(contains('<!--')));
    });

    test('kept in Instapaper is the thread, not X’s own page as it has it', () async {
      thread([post('1', 'The old mill has stood by the river for years.')]);
      final junk = '<h1>X</h1>${'<p>JavaScript is not available. We have seen that it is off in this browser.</p>' * 9}';
      final got = await readKept(store, Uri.parse('https://x.com/ada/status/1'), copy: () async => junk) as SharedBook;
      expect(got.entry.title, startsWith('The old mill'));
      final said = [for (final u in (await store.loadLayout(got.entry.id)).units) u.text];
      expect(said.join(' '), isNot(contains('JavaScript')));

      // Nor is X asked for a picture for it later: it has only its logo.
      await dressArticles(store, {(await shelfOf(got.entry)).id}, fetch: true);
      expect(File('${tmp.path}/article-pictures.json').existsSync(), isFalse);
    });

    test('that points to an article is that article, found via the post', () async {
      thread([post('1', 'Worth reading: ${site.base}/news')]);
      final got = await readShared(store, 'https://x.com/ada/status/1') as SharedBook;
      expect(got.entry.id, articleIdOf(Uri.parse('${site.base}/news')));
      expect(got.entry.site, 'The Daily Planet');
      final via = store.foundVia(got.entry.id)!;
      expect((via.name, '${via.url}'), ('Ada Field on X', 'https://x.com/ada/status/1'));
      // Shared again by another, it keeps where it was first found.
      thread([post('7', 'And I say so too: ${site.base}/news', by: 'bob', name: 'Bob')]);
      final again = await readShared(store, 'https://x.com/bob/status/7') as SharedBook;
      expect((again.existing, store.foundVia(again.entry.id)!.name), (true, 'Ada Field on X'));
      await store.noteFoundVia(again.entry.id, null);
      expect(store.foundVia(again.entry.id), isNull);
    });

    test('that points to a page that cannot be read is itself, and the page can be opened', () async {
      thread([post('1', 'Worth reading, every word of it: ${site.base}/missing')]);
      final got = await readShared(store, 'https://x.com/ada/status/1', preview: (a, problem, url) async {
        expect(problem, contains('could not be read'));
        return ArticleAction.save;
      }) as SharedBook;
      expect(got.entry.site, 'X');
      expect(store.foundVia(got.entry.id), isNull, reason: 'it was not found via itself');

      thread([post('2', 'This one too, every word: ${site.base}/missing')]);
      Uri? opened;
      var asked = 0;
      final page = await readShared(store, 'https://x.com/ada/status/2',
          preview: (a, problem, url) async => asked++ == 0 ? ArticleAction.browser : ArticleAction.save,
          browser: (url, {words = false}) async {
            opened = url;
            return FetchedPage(url: Uri.parse('${site.base}/found'), html: newsPage);
          }) as SharedBook;
      expect('$opened', '${site.base}/missing');
      expect(store.foundVia(page.entry.id)!.name, 'Ada Field on X');
    });

    test('is the words X gives of it when the thread cannot be had', () async {
      site.answers['/post/1'] = own('The old mill by the river.');
      Article? shown;
      final got = await readShared(store, 'https://x.com/ada/status/1', preview: (a, problem, url) async {
        shown = a;
        return ArticleAction.save;
      }) as SharedBook;
      expect(shown!.about, contains('only the words of this one post'));
      expect(got.entry.title, 'The old mill by the river');
      // What is here whole is not made less by asking for it again.
      await expectLater(readAgain(store, got.entry, Uri.parse('https://x.com/ada/status/1')),
          throwsA(isA<ArticleProblem>().having((e) => e.message, 'message', contains('nothing was changed'))));
    });

    test('that is gone says so', () async {
      await expectLater(readShared(store, 'https://x.com/ada/status/404'),
          throwsA(isA<ArticleProblem>().having((e) => e.message, 'message', contains('gone'))));
      expect(await store.list(all: true), isEmpty);
    });
  });

  group('what was shared', () {
    test('a link, alone or with a little around it', () {
      expect(sharedLink('https://news.example/a/b'), Uri.parse('https://news.example/a/b'));
      expect(sharedLink('Rice news\nhttps://news.example/a'), Uri.parse('https://news.example/a'));
      expect(sharedLink('"The surprise was how little the plants cared"\nhttps://news.example/a#:~:text=The%20surprise')?.path,
          '/a', reason: "Chrome's share of chosen text");
      expect(sharedLink('Read this: https://news.example/a.'), Uri.parse('https://news.example/a'));
      expect(sharedLink('(https://en.wikipedia.org/wiki/Python_(programming_language))')?.path,
          '/wiki/Python_(programming_language)');
      expect(sharedLink('www.news.example/a'), Uri.parse('https://www.news.example/a'));
      expect(sharedLink('https://news.example/a and again https://news.example/a/'), isNotNull,
          reason: 'one page, twice');
    });

    test('words, not a link: none, two, or a passage that mentions one', () {
      expect(sharedLink('Buy seeds before the frost.'), isNull);
      expect(sharedLink('https://a.example/x https://b.example/y'), isNull);
      expect(sharedLink('${'A long passage about gardens and the weather in spring. ' * 8} See https://a.example/x'), isNull);
      expect(sharedLink('ftp://files.example/book.epub'), isNull);
    });

    test('one page however its address is written', () {
      final id = articleIdOf(Uri.parse('https://www.news.example/a/story'));
      for (final same in [
        'http://news.example/a/story',
        'https://news.example/a/story/',
        'https://m.news.example/a/story?utm_source=share&utm_medium=x',
        'https://news.example/a/story?fbclid=123#comments',
      ]) {
        expect(articleIdOf(Uri.parse(same)), id, reason: same);
      }
      expect(articleIdOf(Uri.parse('https://news.example/a/story?page=2')), isNot(id));
      expect(articleIdOf(Uri.parse('https://news.example/a/other')), isNot(id));
    });

    test('a book of words is named from the first line', () {
      expect(titleOfText('\n\n# Shopping list\n- eggs\n- flour'), 'Shopping list');
      expect(titleOfText('AC/DC_live notes\nmore'), 'AC${String.fromCharCode(0x2215)}DC live notes');
      final long = titleOfText('${'word ' * 40}end');
      expect(long.length, lessThanOrEqualTo(61));
      expect(long, endsWith(String.fromCharCode(0x2026)));
      // The title survives as the file name a parse takes it from again.
      expect(titleFromFilename('${titleOfText('Notes: v2.0 / final_draft')}.txt'), titleOfText('Notes: v2.0 / final_draft'));
    });
  });

  group('a shared link', () {
    test('preview warns about a stub and cancel saves nothing', () async {
      final result = await readShared(store, '${site.base}/preview', preview: (a, problem, url) async {
        expect(a!.suspicious, isTrue);
        expect(a.expectedWords, 450);
        expect(a.url.path, '/article');
        expect(await store.list(all: true), isEmpty);
        return ArticleAction.cancel;
      });
      expect(result, isA<SharedCancelled>());
      expect(await store.list(all: true), isEmpty);
    });

    test('browser preview and canonical ID keep one article with offline pictures', () async {
      final old = Net.allowPrivateAddresses;
      Net.allowPrivateAddresses = true;
      addTearDown(() => Net.allowPrivateAddresses = old);
      var shown = 0;
      final got = await readShared(store, '${site.base}/preview', downloadImages: true,
        browser: (url, {words = false}) async => FetchedPage(
          url: url, html: File('test/fixtures/articles/english.html').readAsStringSync()),
        preview: (a, problem, url) async {
          shown++;
          if (shown == 1) {
            expect(a!.webView, isFalse);
            return ArticleAction.browser;
          }
          expect(a!.webView, isTrue);
          return ArticleAction.save;
        },
      ) as SharedBook;
      expect(shown, 2);
      final entry = got.entry;
      final layout = await store.loadLayout(entry.id);
      expect(entry.id, articleIdOf(Uri.parse('${site.base}/article')));
      expect(layout.book.metadata.identifier, '${site.base}/article');
      expect(layout.book.metadata.publicationDate, '2026-07-14');
      expect((await shelfOf(entry)).name, 'Articles');
      final picture = layout.items.firstWhere((i) => i.isImage).block!;
      expect(File('${store.bookDir(entry.id)}/img/${imageFileName(picture.image!)}').existsSync(), isTrue);
      expect(site.hits['/garden.png'], 1);
      expect(site.hits['/pixel.gif'], isNull);
      final again = await readShared(store, '${site.base}/article?mc_campaign=a&gclid=b') as SharedBook;
      expect(again.existing, isTrue);
      expect(again.entry.id, entry.id);
      expect(await store.list(all: true), hasLength(1));
    });

    test('becomes an article on the Articles shelf, made for it, and comes once', () async {
      final got = await readShared(store, 'Rice\n${site.base}/news?utm_source=share');
      expect(got, isA<SharedBook>().having((b) => b.existing, 'existing', false));
      final e = (got as SharedBook).entry;
      expect(e.site, 'The Daily Planet');
      expect(e.title, 'Scientists find a quieter way to grow rice');
      expect(e.authors, ['Jane Doe']);
      expect(e.formatLabel, 'HTML');
      final shelf = await shelfOf(e);
      expect(shelf.name, 'Articles');
      expect(shelf.secret, isFalse);
      final layout = await store.loadLayout(e.id);
      expect(layout.book.metadata.description, 'From The Daily Planet · 3 March 2026\n${site.base}/news',
          reason: 'the address kept without its tracking tags');
      expect(layout.book.metadata.publisher, 'The Daily Planet');

      // Shared again (another way of writing it): the same book, not fetched.
      for (final again in ['${site.base}/news', '${site.base}/news/', 'Look ${site.base}/news#top']) {
        final second = await readShared(store, again);
        expect(second, isA<SharedBook>().having((b) => b.existing, 'existing', true), reason: again);
        expect((second as SharedBook).entry.id, e.id);
      }
      expect(site.hits['/news'], 1);
      expect(await store.list(all: true), hasLength(1));
      final idx = await store.index(all: true);
      expect(idx.categories.where((c) => c.name == 'Articles'), hasLength(1), reason: 'the shelf is made once');
    });

    test('that redirects is the article where it lands', () async {
      final first = await readShared(store, '${site.base}/short') as SharedBook;
      expect(first.entry.id, articleIdOf(Uri.parse('${site.base}/news')));
      final second = await readShared(store, '${site.base}/news') as SharedBook;
      expect(second.existing, isTrue);
      expect(site.hits['/news'], 1, reason: 'known by its own address, no fetch');
      // The short link again: fetched to learn where it goes, then known.
      final third = await readShared(store, '${site.base}/short') as SharedBook;
      expect(third.existing, isTrue);
      expect(await store.list(all: true), hasLength(1));
    });

    test('sends back the cookies a redirect set', () async {
      final got = await readShared(store, '${site.base}/cookies') as SharedBook;
      // From 127.0.0.1 nothing says "Jane's Allotment" is the site's name,
      // so it stays in the title.
      expect(got.entry.title, startsWith('Notes from a slow garden'));
      expect(Directory('${tmp.path}/incoming').existsSync() ? Directory('${tmp.path}/incoming').listSync() : const [],
          isEmpty);
    });

    test('never goes to a secret shelf, even one called Articles', () async {
      final secret = await store.addCategory('Articles', secret: true);
      final got = await readShared(store, '${site.base}/medium') as SharedBook;
      final shelf = await shelfOf(got.entry);
      expect(shelf.id, isNot(secret.id));
      expect(shelf.name, 'Articles');
      expect(shelf.secret, isFalse);
      expect(store.isSecret(got.entry.id), isFalse);

      // The store itself will not put a made book on a secret shelf.
      final made = await store.importMade(
        id: bookIdOf(Uint8List.fromList(utf8.encode('x'))),
        name: 'Words.txt',
        bytes: Uint8List.fromList(utf8.encode('Words for a book that asked for the secret shelf.')),
        category: secret.id,
      );
      expect(made.category, isNot(secret.id));
      expect(store.isSecret(made.id), isFalse);
    });

    test('to a book file imports that book', () async {
      final got = await readShared(store, '${site.base}/books/pride.epub');
      expect(got, isA<SharedFile>());
      final file = (got as SharedFile).file;
      expect(file.name, 'pride.epub');
      expect(file.path, contains('/incoming/'));
      final e = await store.importFile(file);
      expect(e.title, 'Pride and Prejudice');
      expect(File(file.path).existsSync(), isFalse, reason: 'the download goes once imported');

      final named = await readShared(store, '${site.base}/download?id=7') as SharedFile;
      expect(named.file.name, 'Pride.epub', reason: "the server's name for it");
      final pdf = await readShared(store, '${site.base}/paper') as SharedFile;
      expect(pdf.file.name, 'paper.pdf', reason: 'named for its type');
      expect(pdf.file.mime, 'application/pdf');
    });

    test('that will not be read says why', () async {
      Future<ArticleProblem> problem(String path) async {
        try {
          await readShared(store, '${site.base}$path');
        } on ArticleProblem catch (e) {
          return e;
        }
        fail('$path was read');
      }

      final cf = await problem('/cf');
      expect(cf.message, browserCheckMessage);
      expect(cf.message, 'This site wants a browser check; open it in your browser instead.');
      expect(cf.browse, isTrue);
      expect((await problem('/missing')).message, 'That page was not found (error 404).');
      expect((await problem('/photo.jpg')).message, 'That link is a picture, not a page to read.');
      expect((await problem('/login')).message, startsWith('That page asks you to sign in first'));
      expect((await problem('/login')).browse, isTrue);
      expect(await store.list(all: true), isEmpty);
      final idx = await store.index(all: true);
      expect(idx.categories.where((c) => c.name == 'Articles'), isEmpty, reason: 'no shelf for nothing');
    });

    test('is read in the encoding the page is in', () async {
      final ru = await readShared(store, '${site.base}/russian') as SharedBook;
      final ruText = (await store.loadLayout(ru.entry.id)).units.map((u) => u.text).join(' ');
      expect(ruText, contains('Пример текста'));
      final fr = await readShared(store, '${site.base}/latin') as SharedBook;
      expect(fr.entry.title, 'Café', reason: 'its meta charset, no header');
      final frText = (await store.loadLayout(fr.entry.id)).units.map((u) => u.text).join(' ');
      expect(frText, contains('Un café crème'));
    });

    test('keeps its site and address when the book is parsed again', () async {
      final got = await readShared(store, '${site.base}/medium') as SharedBook;
      final parsed = File('${store.bookDir(got.entry.id)}/parsed.json');
      final raw = Map<String, Object?>.from(jsonDecode(parsed.readAsStringSync()) as Map);
      // As an older TomeVoice wrote it: parsed again from its file on open.
      parsed.writeAsStringSync(jsonEncode({...raw, 'v': 1}));
      final layout = await LibraryStore(tmp).loadLayout(got.entry.id);
      final m = layout.book.metadata;
      expect(m.title, 'The quiet joy of reading aloud');
      expect(m.authors, ['Sam Rivera']);
      expect(m.description, startsWith('From Medium · 14 February 2026\n'));
      expect(m.identifier, '${site.base}/medium');
      expect((jsonDecode(parsed.readAsStringSync()) as Map)['v'], isNot(1), reason: 'it was parsed again');
    });
  });

  group('shared words', () {
    const note = 'A note to self\n\nBuy seeds before the frost comes. The beans want sowing in March, '
        'and the sweet peas want a cane to climb.';

    test('become a book named from the first line, on the shelf new books go to, once', () async {
      final got = await readShared(store, note) as SharedBook;
      expect(got.existing, isFalse);
      expect(got.entry.title, 'A note to self');
      expect(got.entry.category, (await store.index()).defaultCategory);
      final again = await readShared(store, '\r\n$note\r\n') as SharedBook;
      expect(again.existing, isTrue, reason: 'the same words, whatever the line ends');
      expect(again.entry.id, got.entry.id);
      expect(await store.list(all: true), hasLength(1));
      expect(site.hits, isEmpty);
    });

    test('that only mention a link are read, not fetched', () async {
      final passage = '${'The garden in spring is a busy place, with work for every dry day. ' * 6}'
          'More at ${site.base}/news';
      final got = await readShared(store, passage) as SharedBook;
      expect(got.entry.title, startsWith('The garden in spring'));
      expect(site.hits, isEmpty);
    });

    test('copied with a picture keep it, on the page and as the cover', () async {
      final old = Net.allowPrivateAddresses;
      Net.allowPrivateAddresses = true;
      addTearDown(() => Net.allowPrivateAddresses = old);
      const text = 'The first plan\n\nIt began in the autumn, with more hope in it than bricks, and ended early.';
      final got = await readShared(store, text, downloadImages: true,
          html: '<h1>The first plan</h1><img src="${site.base}/garden.png"><p>It began in the autumn, with more hope in it '
              'than bricks, and ended early.</p>') as SharedBook;
      expect(got.entry.title, 'The first plan');
      expect(got.entry.sourcePath, endsWith('.epub'));
      expect(File(got.entry.cover!).existsSync(), isTrue);
      expect((await store.loadLayout(got.entry.id)).items.where((i) => i.isImage), hasLength(1));
      // Pictures not to be fetched: the words as they were copied.
      final plain = await readShared(store, '$text Again.',
          html: '<h1>The first plan</h1><img src="${site.base}/garden.png"><p>Again.</p>') as SharedBook;
      expect(plain.entry.sourcePath, endsWith('.html'));
    });

    test('under the address of their page know their site, and its address is not read out', () async {
      final got = await readShared(store, 'Opening words of the piece, some way before its next part begins.\n'
          '${site.base}/news\nFrom Harvests to Bouillon\n“When a plan fails,” they said, “it is made larger.” ${'More words. ' * 60}') as SharedBook;
      final said = [for (final u in (await store.loadLayout(got.entry.id)).units) u.text];
      expect(said.join(' '), isNot(contains('http')));
      expect(said, contains('From Harvests to Bouillon'));
      expect(got.entry.site, '127.0.0.1');
      expect(site.hits, isEmpty, reason: 'pictures not asked for');
    });

    test('are called by the name of their site, not its address, once its page is asked for', () async {
      final old = Net.allowPrivateAddresses;
      Net.allowPrivateAddresses = true;
      addTearDown(() => Net.allowPrivateAddresses = old);
      final got = await readShared(store, 'Opening words of the piece, some way before its next part begins.\n'
          '${site.base}/news\nFrom Harvests to Bouillon\n${'More words. ' * 60}', downloadImages: true) as SharedBook;
      expect(got.entry.site, 'The Daily Planet');
      expect((await store.list()).single.site, 'The Daily Planet');
      final book = (await store.loadLayout(got.entry.id)).book;
      expect(sourceLineOf(book, site: got.entry.site), 'The Daily Planet');
    });

    test('with nothing in them are refused', () async {
      await expectLater(readShared(store, ' \n\t '), throwsA(isA<ArticleProblem>()));
    });
  });
}
