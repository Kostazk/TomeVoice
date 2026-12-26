import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart' show MethodChannel;
import 'package:tomevoice_document/tomevoice_document.dart'
    show BookMetadata, LegacyEncodingException, bookIdOf, countWords;

import 'article.dart';
import 'article_images.dart';
import 'article_recording.dart';
import 'auto_download.dart' show onWifi;
import 'formed_text.dart';
import 'found_via.dart';
import 'library_groups.dart' show shortWords;
import 'library_store.dart';
import 'punctuation.dart';
import 'recordings.dart' show EarModel;
import 'safe_file.dart';
import 'sources/net.dart';
import 'speech_service.dart' show PickedFile;
import 'transcript.dart';
import 'video.dart';
import 'x_thread.dart';

// Reading anything: a link or words shared to TomeVoice (Chrome's Share,
// chosen text) or pasted from the clipboard. A link to a web page becomes
// an article on the Articles shelf; a link to a book file imports that
// book; any other words become a book named from their first line. Each
// comes once: shared again, it opens the book it already is.

/// What a share came to.
sealed class SharedOutcome {
  const SharedOutcome();
}

class SharedCancelled extends SharedOutcome {
  const SharedCancelled();
}

enum ArticleAction { save, browser, cancel }

typedef ArticlePreview = Future<ArticleAction> Function(Article? article, String? problem, Uri url);

/// Shows the page at [url] in the app, and gives what the reader had taken
/// from it: the article, or, for its [words], what is said in the video there.
typedef ArticleBrowser = Future<FetchedPage?> Function(Uri url, {bool words});

/// A book in the library: made now, or [existing] (it came before).
class SharedBook extends SharedOutcome {
  const SharedBook(this.entry, {this.existing = false, this.note});

  final LibraryEntry entry;
  final bool existing;

  /// What was left out of it, for the reader to know.
  final String? note;
}

/// Reads the words in the pictures of an article that is made of them.
abstract interface class PictureReader {
  /// How much is to be fetched before the first can be read; 0 once it has
  /// been.
  int toFetch(String? language);

  /// The paragraphs in [picture]; none in one that is not of text.
  Future<List<String>> read(Uint8List picture, {String? language});

  /// No more to read for now.
  void done();
}

/// The book file a link led to, downloaded for the usual import (a PDF's
/// text is read by the platform, with its progress).
class SharedFile extends SharedOutcome {
  const SharedFile(this.file);

  final PickedFile file;
}

/// A share the platform kept for the app (see MainActivity.takeSharedText).
typedef PendingShare = ({String id, String text, String? subject});

const _channel = MethodChannel('tomevoice/tts');

/// The share that started the app, if one is waiting: taken once.
Future<PendingShare?> takePendingShare() async {
  try {
    final raw = await _channel.invokeMapMethod<String, Object?>('pendingShare');
    return raw == null ? null : shareOf(raw);
  } on Object {
    return null;
  }
}

/// When what is on the clipboard was copied, if it looks to be a link: the
/// phone's own guess, which does not read it (reading it is said on screen).
/// Null when it is none, or nothing is.
Future<int?> copiedLinkAt() async {
  try {
    return await _channel.invokeMethod<int>('copiedLinkAt');
  } on Object {
    return null;
  }
}

/// A sharedText event, or a pending share, as a share; null when it has
/// no words.
PendingShare? shareOf(Map<Object?, Object?> raw) {
  final text = raw['text']?.toString() ?? '';
  if (text.trim().isEmpty) return null;
  final subject = raw['subject']?.toString().trim() ?? '';
  return (id: raw['id']?.toString() ?? '', text: text, subject: subject.isEmpty ? null : subject);
}

/// A link to save, and what it was in.
typedef LinkToSave = ({String address, FoundVia? via});

final _toSave = StreamController<LinkToSave>.broadcast();

/// Links chosen in a book to be saved as articles, which the library does,
/// with the book still open over it.
Stream<LinkToSave> get linksToSave => _toSave.stream;

/// Whether the library is there to save one.
bool get savesLinks => _toSave.hasListener;

void saveLink(String address, {FoundVia? via}) => _toSave.add((address: address, via: via));

/// One share at a time: two at once could each make an Articles shelf.
Future<void> _queue = Future<void>.value();

/// Forget a share still holding the queue (between widget tests).
@visibleForTesting
void resetShareQueue() => _queue = Future<void>.value();

/// Read [text], shared or pasted: a link as an article (or the book file it
/// leads to), anything else as a book. [subject] is what the sharing app
/// called it, used when a page has no title of its own. [legacy] decodes a
/// page in an East Asian legacy encoding (the platform's, by default).
/// [html] is the same words as copied with their look (headings, bold,
/// lists): words that are not a link become a book of it, kept as they
/// were. [title] is what they are to be called and [source] the page they
/// are from, where these are known. A transcript is laid out as one, without
/// its times, unless the words are to go in [asTheyAre]. [via] is where the link was found, and
/// [words] reads the pictures of a thread; how far it has come is told to
/// [progress].
///
/// Throws [ArticleProblem] in words for the reader, and what an import
/// throws (a ParseException, say).
Future<SharedOutcome> readShared(
  LibraryStore store,
  String text, {
  String? subject,
  String? html,
  String? title,
  Uri? source,
  bool asTheyAre = false,
  CharsetDecoder? legacy,
  ArticlePreview? preview,
  ArticleBrowser? browser,
  bool downloadImages = false,
  Future<bool> Function()? mayDownloadImages,
  FoundVia? via,
  PictureReader? words,
  void Function(String said)? progress,
}) {
  final run = _queue.then((_) => _read(store, text, via: via, words: words, progress: progress, subject: subject, html: html, title: title, source: source, asTheyAre: asTheyAre, legacy: legacy ?? _platformCharset,
      preview: preview, browser: browser, downloadImages: downloadImages, mayDownloadImages: mayDownloadImages));
  _queue = run.then<void>((_) {}, onError: (Object _) {});
  return run;
}

/// The page at [link], saved in another app or picked from a reading list, as
/// an article: read from its own page, or from [copy], what that app has of
/// it as a page, when the site will not let this one in or shows it much
/// less. Added without asking: it was chosen there. Throws as [readShared]
/// does. With a [browser], from the page as it is shown there, which the
/// reader looks over first ([preview]): its site is known to let nothing else
/// in, and is not asked.
Future<SharedOutcome> readKept(
  LibraryStore store,
  Uri link, {
  Future<String?> Function()? copy,
  String? title,
  CharsetDecoder? legacy,
  bool downloadImages = false,
  Future<bool> Function()? mayDownloadImages,
  PictureReader? words,
  ArticlePreview? preview,
  ArticleBrowser? browser,
}) {
  var shown = false;
  final run = _queue.then((_) => _readLink(store, link, words: words, subject: title, legacy: legacy ?? _platformCharset, copy: copy,
      shut: browser != null,
      browser: browser,
      preview: preview == null
          ? null
          : (article, problem, url) async {
              // First the page itself: until then there is nothing to look over.
              if (shown) return await preview(article, problem, url);
              shown = true;
              return ArticleAction.browser;
            },
      downloadImages: downloadImages, mayDownloadImages: mayDownloadImages));
  _queue = run.then<void>((_) {}, onError: (Object _) {});
  return run;
}

/// Article [old] asked for again at [link] and, once it has been shown and
/// said yes to ([preview]), put in its place under the same name: the site may
/// say more now, or this reader take more of it than it did.
Future<SharedOutcome> readAgain(
  LibraryStore store,
  LibraryEntry old,
  Uri link, {
  CharsetDecoder? legacy,
  ArticlePreview? preview,
  ArticleBrowser? browser,
  bool downloadImages = false,
  Future<bool> Function()? mayDownloadImages,
  PictureReader? words,
  void Function(String said)? progress,
}) {
  final run = _queue.then((_) => _readLink(store, link, renew: old, words: words, progress: progress, legacy: legacy ?? _platformCharset, preview: preview,
      browser: browser, downloadImages: downloadImages, mayDownloadImages: mayDownloadImages));
  _queue = run.then<void>((_) {}, onError: (Object _) {});
  return run;
}

Future<SharedOutcome> _read(
  LibraryStore store,
  String raw, {
  String? subject,
  String? html,
  String? title,
  Uri? source,
  bool asTheyAre = false,
  required CharsetDecoder legacy,
  ArticlePreview? preview,
  ArticleBrowser? browser,
  required bool downloadImages,
  Future<bool> Function()? mayDownloadImages,
  FoundVia? via,
  PictureReader? words,
  void Function(String said)? progress,
}) async {
  final text = tidyShared(raw);
  if (text.isEmpty) throw const ArticleProblem('There is nothing to read in that.');
  final link = sharedLink(text);
  return link == null
      ? _readText(store, text,
          html: html, given: title, from: source, asTheyAre: asTheyAre, legacy: legacy, downloadImages: downloadImages, mayDownloadImages: mayDownloadImages)
      : _readLink(store, link, via: via, words: words, progress: progress, subject: subject, legacy: legacy, preview: preview, browser: browser, downloadImages: downloadImages, mayDownloadImages: mayDownloadImages);
}

/// Words as a book named from their first line, on the shelf new books go
/// to: as a page of [html] when they came with their look, else as plain
/// text. The same words again are the same book (its id is their hash, as
/// a file's is). The pictures copied with them come too when they may be
/// fetched; words with none take the picture of the page they came from,
/// when a link among them says which it is. [given] is their title, known:
/// it stands over them, and no other is made up for them.
Future<SharedOutcome> _readText(
  LibraryStore store,
  String text, {
  String? html,
  String? given,
  Uri? from,
  bool asTheyAre = false,
  required CharsetDecoder legacy,
  required bool downloadImages,
  Future<bool> Function()? mayDownloadImages,
}) async {
  final id = bookIdOf(Uint8List.fromList(utf8.encode(text)));
  final known = await _known(store, id);
  if (known != null) return SharedBook(known, existing: true);
  final words = withoutBareLinks(text);
  final said = html == null && !asTheyAre ? transcriptInWords(text) : null;
  if (said != null) {
    html = transcriptHtml(await punctuated(said.lines));
    given ??= said.title;
  }
  final plain = said != null ? wordsOfTranscript(html!) : (words.text.isEmpty ? text : words.text);
  final named = given?.replaceAll(RegExp(r'\s+'), ' ').trim() ?? '';
  var title = named.isEmpty ? titleOfText(plain) : bookTitle(named);
  var look = html;
  if (named.isNotEmpty) {
    final body = html ?? bodyOfText(words.text);
    look = _opensWith(body, named) ? body : '<h1>${escapeHtml(named)}</h1>\n$body';
  }
  final page = look == null ? null : pastedPage(look, title);
  final made = page == null ? null : await _pasted(page, title, from);
  if (made != null && named.isEmpty) title = bookTitle(made.title);
  final source = from ?? made?.source ?? words.source;
  final fetch = downloadImages && ((made?.images.isNotEmpty ?? false) || source != null) &&
      (mayDownloadImages == null || await mayDownloadImages());
  final details = source == null
      ? null
      : BookMetadata(title: title, publisher: hostName(source), identifier: '$source', description: 'From ${hostName(source)}\n$source');
  LibraryEntry entry;
  var pictured = false;
  if (page != null && made != null) {
    // As it was copied, unless there is something to put right or to fetch.
    final file = made.changed || (fetch && made.images.isNotEmpty)
        ? await packPage(html: made.html, images: made.images, title: title, identifier: '${source ?? id}',
            language: made.language, download: fetch)
        : (extension: 'html', bytes: Uint8List.fromList(utf8.encode(page)));
    pictured = file.extension == 'epub';
    entry = await store.importMade(id: id, name: '$title.${file.extension}', bytes: file.bytes, details: details);
  } else {
    entry = await store.importMade(
      id: id,
      name: '$title.txt',
      bytes: Uint8List.fromList(utf8.encode(plain)),
      details: details,
    );
  }
  await store.notePasted(entry.id, titled: named.isNotEmpty);
  if (fetch && source != null) {
    entry = await _dressFromPage(store, entry, source, legacy, pictured: pictured);
  }
  return SharedBook(entry);
}

/// Whether the words of [html] begin with [title].
bool _opensWith(String html, String title) {
  String plain(String s) => s.toLowerCase().replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), '');
  final said = plain(html.substring(0, math.min(html.length, 4000)).replaceAll(RegExp(r'<[^>]*>'), ' '));
  return said.startsWith(plain(title));
}

Future<({String html, String title, Map<String, Uri> images, Uri? source, String? language, bool changed})> _pasted(
        String page, String title, Uri? from) =>
    Isolate.run(() => pastedDocument(page, title, from: from));

/// [entry], words pasted from the page at [url], with that page's picture
/// as its cover, or its site's icon on it, unless it is [pictured] already;
/// and its site by its name, not its address. As it was when none can be had.
Future<LibraryEntry> _dressFromPage(LibraryStore store, LibraryEntry entry, Uri url, CharsetDecoder legacy,
    {bool pictured = false}) async {
  if (xPostOf(url) != null) return entry; // X's page gives its logo.
  var now = entry;
  try {
    final got = await fetchLink(url, incoming: Directory('${store.root.path}/incoming'), legacy: legacy);
    if (got is! FetchedPage) return now;
    final html = got.html;
    final at = got.url;
    final found = await Isolate.run(() => pagePictures(html, at));
    if (now.site == hostName(url) && found.site != now.site) now = await store.nameSite(entry.id, found.site) ?? now;
    if (pictured) return now;
    final picture = await fetchFirstPicture(found.pictures);
    if (picture != null) {
      return await store.keepPicture(entry.id, picture.bytes, picture.extension) ?? now;
    }
    final icon = await fetchSiteIcon(found.icons);
    return icon == null ? now : await store.keepSiteIcon(entry.id, icon.bytes, icon.extension) ?? now;
  } on Object {
    return now;
  }
}

/// Articles on the shelves [on] with no picture, or only their writer's face,
/// or one their site puts on all of its pages: the site each is from noted
/// and, with [fetch], its page asked again for one, or for the site's icon
/// when it has none to give. They were saved away from Wi-Fi, pasted, or
/// added before pictures were looked for as hard. A few at a start, and each
/// page only until it has answered, or failed to three times.
Future<void> dressArticles(LibraryStore store, Set<String> on, {required bool fetch, CharsetDecoder? legacy}) async {
  if (on.isEmpty) return;
  final file = File('${store.root.path}/article-pictures.json');
  final asked = <String, int>{};
  try {
    for (final e in (jsonDecode(await file.readAsString()) as Map).entries) {
      asked['${e.key}'] = (e.value as num).toInt();
    }
  } on Object {
    // None asked yet.
  }
  final faces = store.readOnly ? const <String>{} : await store.mendFaces(on);
  final same = store.readOnly ? const <String>{} : await store.sameCovers(on);
  final want = await store.noteSites(on, also: {...faces, ...same}, except: {for (final e in asked.entries) if (e.value >= 3) e.key});
  if (!fetch || store.readOnly) return;
  // Not X: the picture its pages give is its own logo.
  for (final MapEntry(key: id, value: url) in want.entries.where((e) => xPostOf(e.value) == null).take(20)) {
    final entry = await _known(store, id);
    // The reader may have chosen a cover, or none, since.
    if (entry == null || entry.coverMode != CoverMode.auto) continue;
    if (entry.shownCover != null && !faces.contains(id) && !same.contains(id)) continue;
    var answered = false;
    try {
      final got = await fetchLink(url, incoming: Directory('${store.root.path}/incoming'), legacy: legacy ?? _platformCharset);
      if (got is FetchedPage) {
        final html = got.html;
        final at = got.url;
        final found = await Isolate.run(() => pagePictures(html, at));
        final not = same.contains(id) ? await File(entry.shownCover!).readAsBytes() : null;
        final picture = await fetchFirstPicture(found.pictures, not: not);
        if (picture != null) {
          await store.keepPicture(id, picture.bytes, picture.extension);
          answered = true;
        } else {
          answered = found.pictures.isEmpty || not != null;
          if (entry.siteIcon == null && not == null) await _keepIcon(store, id, found.icons);
        }
      }
    } on Object {
      if (entry.siteIcon == null) {
        await _keepIcon(store, id, [url.resolve('/apple-touch-icon.png'), url.resolve('/favicon.ico')]);
      }
    }
    asked[id] = answered ? 3 : (asked[id] ?? 0) + 1;
    try {
      await writeSafely(file, jsonEncode(asked));
    } on Object {
      // Asked again at the next start.
    }
  }
}

Future<void> _keepIcon(LibraryStore store, String id, List<Uri> icons) async {
  final icon = await fetchSiteIcon(icons);
  if (icon != null) await store.keepSiteIcon(id, icon.bytes, icon.extension);
}

/// "jacobin.com" for a page on www.jacobin.com.
String hostName(Uri url) => url.host.startsWith('www.') ? url.host.substring(4) : url.host;

/// [html], as copied from a page or a document, as a page of its own
/// called [title]; null when it holds no words worth keeping its look for
/// (then the plain words are the book). A whole page copied stays as it
/// is; a piece of one goes in a body.
String? pastedPage(String html, String title) {
  final h = html.trim();
  if (h.isEmpty) return null;
  // Tags that give the words a look; with none of them, plain text says
  // the same (a copied line in a span with only a font).
  if (!RegExp(r'<(h[1-6]|p|li|ul|ol|b|strong|i|em|blockquote|br|table|pre)\b', caseSensitive: false).hasMatch(h)) {
    return null;
  }
  if (RegExp(r'<html[\s>]', caseSensitive: false).hasMatch(h)) return h;
  final t = title.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;');
  return '<!DOCTYPE html>\n<html><head><meta charset="utf-8"><title>$t</title></head>\n<body>\n$h\n</body></html>\n';
}

/// A page as an article on the Articles shelf, or the book file a link
/// leads to. An article's id is its address, so the same link again opens
/// it at once, without the network.
Future<SharedOutcome> _readLink(
  LibraryStore store,
  Uri link, {
  String? subject,
  required CharsetDecoder legacy,
  ArticlePreview? preview,
  ArticleBrowser? browser,
  Future<String?> Function()? copy,
  LibraryEntry? renew,
  required bool downloadImages,
  Future<bool> Function()? mayDownloadImages,
  FoundVia? via,
  PictureReader? words,
  void Function(String said)? progress,
  bool shut = false,
}) async {
  // One asked for again is known, under this address or another of its own.
  Future<LibraryEntry?> held(Uri url) async => renew == null ? await _known(store, articleIdOf(url)) : null;
  // One here already keeps where it was first found; that it could not be
  // noted (a backup is being restored) is no reason not to open it.
  SharedBook here(LibraryEntry e) {
    if (via case final found? when store.foundVia(e.id) == null) unawaited(store.noteFoundVia(e.id, found).catchError((Object _) {}));
    return SharedBook(e, existing: true);
  }

  final known = await held(link);
  if (known != null) return here(known);
  Article? article;
  String? problem;
  var address = cleanUrl(link);

  // The page the article was read from: it may have a recording of it.
  FetchedPage? source;

  // The video the page is there to show, when it is.
  VideoPage? video;

  // The page a post is there to point to, and the post.
  Uri? pointed;
  FoundVia? byPost;

  /// Reads the article at [url]; or gives what that came to instead.
  Future<SharedOutcome?> open(Uri url, String? subject) async {
    final got = await fetchLink(url, incoming: Directory('${store.root.path}/incoming'), legacy: legacy);
    if (got case FetchedFile(:final path, :final name, :final mime)) {
      if (renew != null) throw const ArticleProblem('That address leads to a file now, not to an article.');
      return SharedFile(PickedFile(path: path, name: name, mime: mime));
    }
    final page = got as FetchedPage;
    address = cleanUrl(page.url);
    final again = await held(address);
    if (again != null) return here(again);
    ArticleProblem? none;
    try {
      article = await _bestOf(page.html, address, subject, downloadImages, preview != null);
    } on ArticleProblem catch (e) {
      none = e;
    }
    source = page;
    // A page with hardly any words may be there to show a video. One that
    // wants to see a browser first (Vimeo's) may still say which.
    if ((article?.words ?? 0) < _fewWords) video = await _shownOn(page.html, address, subject);
    if (video case final shown?) {
      article = videoArticle(shown);
    } else if (none != null) {
      throw none;
    }
    return null;
  }

  try {
    if (shut) {
      problem = 'This site lets only a browser in.';
    } else if (xPostOf(link) case final post?) {
      final (:thread, :through) = await _threadAt(post, whole: renew != null);
      final page = renew == null ? xPageOf(thread) : null;
      if (page != null) {
        // A post that is there to point to an article: that is what is read.
        final before = via;
        byPost = FoundVia('${thread.first.name} on X', thread.first.url);
        via = byPost;
        try {
          final had = await held(page.url);
          if (had != null) return here(had);
          if (await open(page.url, page.title) case final other?) return other;
          article = article?.saying('Found via ${byPost.name}.');
        } on Object {
          article = null;
        }
        if (article == null) {
          via = before;
          pointed = page.url;
          problem = 'The page this post links to could not be read. This is the post itself.';
        }
      }
      if (article == null) {
        var made = xArticle(thread);
        if (thread.pictures == 0) {
          // Nothing to say of them.
        } else if (!downloadImages) {
          made = made.saying('Its pictures, and any words in them, are left out: “Download article images” is off in Settings.');
        } else if (mayDownloadImages != null && !await mayDownloadImages()) {
          made = made.saying('Without Wi-Fi its pictures, and any words in them, are left out.');
        } else if (words != null) {
          final more = words.toFetch(made.language);
          made = made.saying('Any words in its pictures are read out as well, on top of that time.'
              '${more == 0 ? '' : ' What reads them is fetched the first time (${(more / 1e6).ceil()} MB).'}');
        }
        article = made.saying(through);
        address = made.url;
      }
    } else if (youtubeVideoOf(link) case final id?) {
      final had = await held(youtubeAddress(id));
      if (had != null) return here(had);
      video = await _youtubeAt(id, legacy, store);
      article = videoArticle(video!);
      address = article!.url;
    } else if (await open(link, subject) case final other?) {
      return other;
    }
    if ((renew?.video?.words ?? false) && article?.video?.words == false) {
      article = article!.saying('The words you have of it now go, unless you get them again here.');
    }
  } on ArticleProblem catch (e) {
    if (preview == null && copy == null) rethrow;
    problem = e.message;
  } on Object {
    if (preview == null && copy == null) rethrow;
    problem = 'The page could not be extracted. Open it in the browser to try again.';
  }
  // Of a post, what Instapaper has is X's own page, which says only that it
  // cannot be shown: never in place of the thread.
  final kept = xPostOf(link) == null && video == null ? await copy?.call() : null;
  if (kept != null) {
    try {
      final theirs = await _extract(kept, address, subject, downloadImages, false, false);
      if (theirs.words > (article?.words ?? 0) * 1.5) article = theirs;
    } on Object {
      // The site's own page, if it gave one.
    }
  }
  for (;;) {
    final found = article;
    if (found != null) {
      final again = await held(found.url);
      if (again != null) return here(again);
    }
    if (preview == null) break;
    final action = await preview(article, problem, article?.url ?? address);
    if (action == ArticleAction.cancel) return const SharedCancelled();
    if (action == ArticleAction.save && article != null) break;
    if (action != ArticleAction.browser || browser == null) return const SharedCancelled();
    try {
      final forWords = article?.video?.wordsAt;
      final rendered = await browser(forWords ?? pointed ?? article?.url ?? address, words: forWords != null);
      if (rendered == null) {
        // Its words were not got: the video can still be kept as it is.
        if (article?.video != null) continue;
        return const SharedCancelled();
      }
      final id = youtubeVideoOf(rendered.url);
      if (id != null || (forWords != null && video != null)) {
        // Its page had gone on to another, whose words are not this one's.
        final own = youtubeVideoOf(link);
        if (id == null ? !_samePage(rendered.url, video!.url) : renew != null && own != null && own != id) {
          throw const ArticleProblem('The page was showing another video by then. Try again, and stay on this one.');
        }
        var said = await _transcriptOn(rendered.html);
        if (said.isEmpty) {
          // It may be an article after all, that its page shows only in a
          // browser.
          final written = id == null ? await _writtenOn(rendered, subject, downloadImages) : null;
          if (written != null) {
            (article, video, source, problem) = (written, null, rendered, null);
            address = written.url;
            continue;
          }
          throw ArticleProblem('${id == null ? 'Its page' : 'YouTube'} showed no transcript of this video. It can still be kept, to watch.');
        }
        final shown = id == null || video?.url == youtubeAddress(id) ? video! : await _youtubeAt(id, legacy, store);
        video = shown;
        if (wantsPunctuation(said)) progress?.call('Adding full stops…');
        said = await punctuated(said);
        article = videoArticle(shown, said: said);
        address = article!.url;
        problem = null;
        continue;
      }
      address = cleanUrl(rendered.url);
      article = await _extract(rendered.html, address, subject, downloadImages, true, true);
      source = rendered;
      if (pointed != null) via = byPost;
      problem = null;
    } on ArticleProblem catch (e) {
      problem = e.message;
    } on Object catch (_) {
      problem = 'The browser could not extract this page. You can try again.';
    }
  }
  final accepted = article;
  if (accepted == null) throw ArticleProblem(problem ?? 'There is no article on that page to read.');
  final url = cleanUrl(accepted.url);
  final title = bookTitle(accepted.title);
  final fetch = downloadImages && (mayDownloadImages == null || await mayDownloadImages());
  // Words that are only in a picture, in a thread most often: read out of it.
  final reader = accepted.whole && accepted.video == null ? words : null;
  var unread = false;
  final file = await articleFile(
    accepted,
    download: fetch,
    // A thread's pictures are what it is made of.
    most: accepted.whole ? 40 : 12,
    words: reader == null
        ? null
        : (picture, nth, of) async {
            progress?.call(of == 1 ? 'Reading the words in its picture…' : 'Reading the words in its pictures, $nth of $of…');
            try {
              return await reader.read(picture, language: accepted.language);
            } on Object {
              unread = true;
              return const <String>[];
            }
          },
  );
  reader?.done();
  final date = accepted.published;
  var entry = await store.importMade(
    id: renew?.id ?? articleIdOf(url),
    name: '$title.${file.extension}',
    bytes: file.bytes,
    category: await articleShelf(store),
    // The posts of a journal's blog, and the notices of a paper that is not
    // on its page, say they are one too.
    paper: accepted.scholarly && accepted.words >= shortWords ? true : null,
    video: accepted.video,
    details: BookMetadata(
      title: title,
      authors: [if (accepted.byline != null) accepted.byline!],
      publisher: accepted.site,
      identifier: url.toString(),
      language: accepted.language,
      publicationDate: date == null ? null : DateTime.utc(date.year, date.month, date.day).toIso8601String().split('T').first,
      description: '${accepted.dateline}\n$url',
    ),
  );
  if (fetch && file.extension != 'epub') {
    // No picture of its own: the site's icon stands on its cover.
    final icon = await fetchSiteIcon(accepted.icons);
    if (icon != null) entry = await store.keepSiteIcon(entry.id, icon.bytes, icon.extension) ?? entry;
  }
  if (via case final found? when renew == null) await store.noteFoundVia(entry.id, found);
  if (source case final page? when !accepted.whole) unawaited(_findRecording(store, entry.id, page, accepted));
  return SharedBook(
    entry,
    note: !accepted.whole || accepted.video != null || accepted.images.isEmpty
        ? null
        : downloadImages && !fetch
            ? 'Its pictures, and any words in them, were left out: they wait for Wi-Fi. '
                'Then “Get it again from the site” has them.'
            : unread
                ? 'The words in its pictures could not be read. “Get it again from the site” tries again.'
                : null,
  );
}

/// Fewer words than this on a page that calls itself a video's are what is
/// said of the video.
const _fewWords = 300;

/// The video that the page [html] is there to show, if it is.
Future<VideoPage?> _shownOn(String html, Uri url, String? subject) async {
  final shown = await Isolate.run(() => videoPage(html, url: url, fallbackTitle: subject));
  final card = shown?.card;
  return card == null ? shown : shown!.carded(await _cardAt(card));
}

/// Video [id] of YouTube: from its page, or, when that says nothing of it (it
/// asks for consent first), from what YouTube says of it to pages that show it.
Future<VideoPage> _youtubeAt(String id, CharsetDecoder legacy, LibraryStore store) async {
  Object? trouble;
  try {
    final got = await fetchLink(youtubeSource(id), incoming: Directory('${store.root.path}/incoming'), legacy: legacy);
    if (got case FetchedPage(:final html)) {
      final shown = await Isolate.run(() => readYoutube(html, id));
      if (shown != null) return shown;
    }
  } on ArticleProblem catch (e) {
    if (!e.browse) rethrow;
    trouble = e;
  }
  final card = await _cardAt(youtubeCardSource(id));
  final shown = VideoPage(url: youtubeAddress(id), title: '', site: 'YouTube').carded(card);
  if (shown.title.isNotEmpty) return shown;
  if (trouble != null) throw trouble;
  throw const ArticleProblem('YouTube did not say what that video is just now. Try again in a while.');
}

/// What a site says at [url] of a video it shows, for pages that show it too.
Future<Object?> _cardAt(Uri url) async {
  try {
    final got = await Net.instance.request('$url',
        headers: {'Accept': 'application/json'}, timeout: const Duration(seconds: 15), maxBytes: 1 << 18);
    return got.ok ? jsonDecode(got.text('utf-8')) : null;
  } on Object {
    return null;
  }
}

/// Where YouTube is asked (tests stand in for both).
@visibleForTesting
Uri Function(String id) youtubeSource = youtubeAddress;
@visibleForTesting
Uri Function(String id) youtubeCardSource = youtubeCard;

Future<List<VideoLine>> _transcriptOn(String html) => Isolate.run(() => wordsOnPage(html));

/// The article that [page], shown in the browser, turns out to have; null when
/// it has none to speak of.
Future<Article?> _writtenOn(FetchedPage page, String? subject, bool images) async {
  try {
    final found = await _extract(page.html, cleanUrl(page.url), subject, images, true, true);
    return found.words < _fewWords ? null : found;
  } on ArticleProblem {
    return null;
  }
}

/// Whether [a] and [b] are the page of one video: a site may show what is said
/// in it at an address under its own ("/talks/mills/transcript").
bool _samePage(Uri a, Uri b) {
  String path(Uri u) => '${u.path.replaceFirst(RegExp(r'/+$'), '')}/';
  return path(a).startsWith(path(b)) || path(b).startsWith(path(a));
}

/// Looks for the recording of article [entry], whose page is at [url], if
/// nobody has yet: one saved before the app knew of them. Once, as its page in
/// the app is opened, and on Wi-Fi, since the site's page is fetched for it.
Future<void> lookForRecording(LibraryStore store, LibraryEntry entry, Uri url) async {
  final id = entry.id;
  if (entry.finished || entry.video != null || xPostOf(url) != null || youtubeVideoOf(url) != null) return;
  if (store.recordingLookedFor(id) || !_lookingFor.add(id)) return;
  try {
    if (!await onWifi()) return;
    final got = await fetchLink(url, incoming: Directory('${store.root.path}/incoming'), legacy: _platformCharset);
    if (got is FetchedPage) await _noteRecording(store, id, got.html, cleanUrl(got.url), entry.wordCount);
  } on Object {
    // Another time, then.
  } finally {
    _lookingFor.remove(id);
  }
}

final _lookingFor = <String>{};

/// Notes the recording the site has made of article [id], read from [page].
Future<void> _findRecording(LibraryStore store, String id, FetchedPage page, Article article) =>
    _noteRecording(store, id, page.html, article.url, article.suspicious ? null : article.words);

/// Notes the recording that the page [html] at [url] has of article [id], of
/// [words] words, or that it has none: it is fetched when the reader asks for
/// it. A site's player that keeps it to itself is asked whether there is one,
/// so none is offered in vain.
Future<void> _noteRecording(LibraryStore store, String id, String html, Uri url, int? words) async {
  try {
    var found = await _recordingIn(html, url, words);
    if (found?.ask case final ask?) {
      final said = await Net.instance.request('$ask',
          headers: {'Accept': 'application/json'}, timeout: const Duration(seconds: 15), maxBytes: 1 << 20);
      final sound = said.ok ? soundSaidBy(jsonDecode(said.text('utf-8'))) : null;
      found = sound == null ? null : found!.at(sound);
    }
    await store.noteRecording(id, found);
    if (store.recordingOf(id) != null) unawaited(EarModel.instance.prepare());
  } on Object {
    // The article is read by a voice, as any other.
  }
}

/// Apart, so the closure sent to the other isolate takes only these.
Future<ArticleRecording?> _recordingIn(String html, Uri url, int? words) =>
    Isolate.run(() => recordingIn(html, url, words: words));

/// Where threads are asked for (tests stand in for both).
@visibleForTesting
Uri Function(String post) xThreadSource = xThreadAddress;
@visibleForTesting
Uri Function(String post) xPostSource = xPostAddress;

/// The thread with [post] in it, and what is to be said of how it was had.
/// When only the one post can be had, that is it, unless the [whole] is
/// wanted: an article asked for again is not to lose the rest of itself.
Future<({XThread thread, String through})> _threadAt(String post, {required bool whole}) async {
  Future<NetResponse> ask(Uri url) => Net.instance.request('$url',
      headers: {'Accept': 'application/json'}, timeout: const Duration(seconds: 20),
      total: const Duration(seconds: 30), maxBytes: 4 << 20);
  Object? trouble;
  var gone = false;
  try {
    final got = await ask(xThreadSource(post));
    final thread = got.ok ? readXThread(got.text('utf-8'), post) : null;
    if (thread != null) {
      return (thread: thread, through: 'It comes by way of FxTwitter, as X shows threads only on its own pages.');
    }
    gone = got.ok || got.status == 404 || got.status == 401;
  } on Object catch (e) {
    trouble = e;
  }
  try {
    final got = await ask(xPostSource(post));
    final thread = got.ok ? readXPost(got.text('utf-8'), post) : null;
    if (thread != null) {
      if (whole) throw const ArticleProblem('X gave only a part of it just now, so nothing was changed. Try again later.');
      return (thread: thread, through: 'X gave only the words of this one post just now, without the rest of its thread or any pictures.');
    }
    gone = gone && (got.status == 404 || got.status == 403);
  } on ArticleProblem {
    rethrow;
  } on Object catch (e) {
    trouble ??= e;
    gone = false;
  }
  throw ArticleProblem(
    gone
        ? 'That post is gone, or only those its writer lets in can see it.'
        : trouble == null
            ? 'X did not give that post just now. Try again in a while.'
            : friendlyError(trouble),
    browse: true,
  );
}

/// The article in [html], read three times: by the app's own reader, by
/// Mozilla's and by Defuddle, and the one taken that the others bear out.
Future<Article> _bestOf(String html, Uri url, String? subject, bool images, bool allowStub) async {
  final others = _otherReadings(html, url);
  Article? own;
  Object? problem;
  StackTrace? trace;
  try {
    own = await _extract(html, url, subject, images, false, allowStub);
  } on ArticleProblem catch (e, s) {
    // A sign-in or a browser check says so itself; no reader gets past it.
    if (e.browse) rethrow;
    (problem, trace) = (e, s);
  } on Object catch (e, s) {
    (problem, trace) = (e, s);
  }
  final read = <Article>[];
  for (final content in await others) {
    try {
      read.add(await _extract(pageWithArticle(html, content), url, subject, images, false, allowStub));
    } on Object {
      // One reading is enough.
    }
  }
  final best = agreedArticle(own, read);
  if (best != null) return best;
  Error.throwWithStackTrace(problem!, trace!);
}

/// The article as Mozilla's Readability and as Defuddle pick it out of
/// [html], in a web view nobody sees that loads nothing; without those that
/// find none or cannot run.
Future<List<String>> _otherReadings(String html, Uri url) async {
  // Copying a page this long to the web view would be slow.
  if (html.length > 3000000) return const [];
  try {
    final found = await _channel
        .invokeListMethod<String>('articleReader', {'html': html, 'url': '$url'}).timeout(const Duration(seconds: 15));
    return found ?? const [];
  } on Object {
    return const [];
  }
}

// Top-level, so the closure sent to the isolate holds only these arguments.
Future<Article> _extract(String html, Uri url, String? subject, bool images, bool webView, bool allowStub) =>
    Isolate.run(() => extractArticle(html, url: url, fallbackTitle: subject, includeImages: images, webView: webView, allowStub: allowStub));

Future<LibraryEntry?> _known(LibraryStore store, String id) async =>
    (await store.index(all: true)).entries.where((e) => e.id == id).firstOrNull;

/// The open Articles shelf, identified the same way when adding and displaying articles.
bool isArticlesShelf(Category category) => !category.secret && category.name.trim().toLowerCase() == 'articles';

/// The Articles shelf, made the first time an article comes. A secret shelf
/// with that name is passed over.
Future<String> articleShelf(LibraryStore store) async {
  final idx = await store.index(all: true);
  for (final c in idx.categories) {
    if (isArticlesShelf(c)) return c.id;
  }
  return (await store.addCategory('Articles')).id;
}

Future<String> _platformCharset(Uint8List bytes, String charset) async {
  final text = await _channel.invokeMethod<String>('decodeCharset', {'bytes': bytes, 'charset': charset});
  if (text == null) throw LegacyEncodingException(charset);
  return text;
}

// ------------------------------------------------------------------- words

/// [raw] as shared: line ends made one kind, a byte order mark and the
/// space around it gone.
String tidyShared(String raw) =>
    raw.replaceAll('\r\n', '\n').replaceAll('\r', '\n').replaceAll(String.fromCharCode(0xFEFF), '').trim();

final _linkPattern = RegExp(
  r'''https?://[^\s<>"'`{}|\\^\[\]]+|(?<![\w@/.])www\.[^\s<>"'`{}|\\^\[\]]+''',
  caseSensitive: false,
);

/// The http(s) link [text] is, or holds with little else (a title, a
/// quote, "Have a look"). Null for none, for two or more, and for a
/// passage that only mentions one: that is read as words.
Uri? sharedLink(String text) {
  final found = <String, Uri>{};
  var rest = text;
  for (final m in _linkPattern.allMatches(text)) {
    final raw = _trimLink(m[0]!);
    final uri = Uri.tryParse(raw.toLowerCase().startsWith('www.') ? 'https://$raw' : raw);
    if (uri == null || uri.host.isEmpty) continue;
    found.putIfAbsent(normalUrl(uri), () => uri);
    rest = rest.replaceFirst(m[0]!, ' ');
  }
  if (found.length != 1 || countWords(rest) > 60) return null;
  return found.values.single;
}

/// Characters that end a sentence around a link, not the link: . , ; : ! ?
/// quotes, and » ” ’ >.
const _afterLink = {0x2E, 0x2C, 0x3B, 0x3A, 0x21, 0x3F, 0x27, 0x22, 0xBB, 0x201D, 0x2019, 0x3E};

String _trimLink(String s) {
  var t = s;
  while (t.isNotEmpty) {
    final last = t.codeUnitAt(t.length - 1);
    // A closing bracket is the link's own when it opened one too
    // (Wikipedia's "Python_(programming_language)").
    final unbalanced = (last == 0x29 && '('.allMatches(t).length < ')'.allMatches(t).length) ||
        (last == 0x7D && '{'.allMatches(t).length < '}'.allMatches(t).length);
    if (!_afterLink.contains(last) && !unbalanced) break;
    t = t.substring(0, t.length - 1);
  }
  return t;
}

/// Tracking tags a share adds to an address; the page is the same without.
const _tracking = {
  'fbclid', 'gclid', 'dclid', 'gbraid', 'wbraid', 'msclkid', 'igshid', 'mc_cid', 'mc_eid', 'smid', 'ref_src',
  'cmpid', 'ocid', '_ga', 'yclid', 'twclid', 'mkt_tok', '_hsenc', '_hsmi',
};

/// [url] as one page however it was written: http or https, with www. or
/// m. or neither, a trailing slash or not, tracking tags or not.
String normalUrl(Uri url) {
  var host = url.host.toLowerCase();
  for (final p in const ['www.', 'm.']) {
    if (host.startsWith(p)) host = host.substring(p.length);
  }
  var path = url.path.isEmpty ? '/' : url.path;
  if (path.length > 1 && path.endsWith('/')) path = path.substring(0, path.length - 1);
  final query = [
    for (final part in url.query.split('&'))
      if (part.isNotEmpty && !_isTracking(part.split('=').first)) part,
  ].join('&');
  final port = url.hasPort && url.port != 80 && url.port != 443 ? ':${url.port}' : '';
  return '$host$port$path${query.isEmpty ? '' : '?$query'}';
}

bool _isTracking(String key) {
  final k = key.toLowerCase();
  return k.startsWith('utm_') || k.startsWith('mc_') || _tracking.contains(k);
}

/// [url] without its tracking tags and its #fragment: the address kept
/// with the article.
Uri cleanUrl(Uri url) {
  final query = [
    for (final part in url.query.split('&'))
      if (part.isNotEmpty && !_isTracking(part.split('=').first)) part,
  ].join('&');
  return Uri(
    scheme: url.scheme,
    userInfo: url.userInfo.isEmpty ? null : url.userInfo,
    host: url.host,
    port: url.hasPort ? url.port : null,
    path: url.path,
    query: query.isEmpty ? null : query,
  );
}

/// An article's book id: the same for the same page however its address
/// was written (see [normalUrl]).
String articleIdOf(Uri url) => bookIdOf(Uint8List.fromList(utf8.encode('article ${normalUrl(url)}')));

/// A book named from [text]'s first line: the line itself, or the start of
/// a long one.
String titleOfText(String text) {
  for (final line in text.split('\n')) {
    var t = line.replaceAll(RegExp(r'\s+'), ' ').trim().replaceFirst(RegExp(r'^#{1,6}\s+'), '');
    if (t.isEmpty) continue;
    if (t.length > 80) {
      final cut = t.substring(0, 60);
      final space = cut.lastIndexOf(' ');
      t = '${(space > 30 ? cut.substring(0, space) : cut).trimRight()}${String.fromCharCode(0x2026)}';
    }
    return bookTitle(t);
  }
  return 'Shared text';
}

/// [title] as it comes back from the book's file name, which is where a
/// book parsed again takes it from (titleFromFilename): no slashes (one
/// that looks the same instead), no underscores (they read as spaces), no
/// control characters.
String bookTitle(String title) {
  final t = title
      .replaceAll(RegExp(r'[\\/]'), String.fromCharCode(0x2215))
      .replaceAll('_', ' ')
      .replaceAll(RegExp(r'[\x00-\x1F\x7F]'), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  return t.isEmpty ? 'Untitled' : t;
}

/// What the import card calls a share: the site a link is on, or the
/// words' first line.
String shareName(String text) {
  final t = tidyShared(text);
  final link = sharedLink(t);
  if (link == null) return titleOfText(t);
  return link.host.startsWith('www.') ? link.host.substring(4) : link.host;
}
