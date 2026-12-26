import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:tomevoice_document/tomevoice_document.dart' show imageSize, isAvif, isTinyPicture;

import 'article.dart';
import 'sources/net.dart';
import 'x_thread.dart' show wordsPlace;

/// A picture fetched for an article: its bytes, and what they are.
typedef ArticlePicture = ({Uint8List bytes, String extension, String type, int width, int height});

/// What [bytes] are by their own first bytes. A server's label is not asked:
/// some send every picture as "application/octet-stream".
({String extension, String type})? _pictureKind(Uint8List b) {
  if (b.length < 12) return null;
  if (b[0] == 0x89 && b[1] == 0x50 && b[2] == 0x4E && b[3] == 0x47) return (extension: 'png', type: 'image/png');
  if (b[0] == 0xFF && b[1] == 0xD8) return (extension: 'jpg', type: 'image/jpeg');
  if (b[0] == 0x47 && b[1] == 0x49 && b[2] == 0x46) return (extension: 'gif', type: 'image/gif');
  if (b[0] == 0x52 && b[1] == 0x49 && b[2] == 0x46 && b[3] == 0x46 && b[8] == 0x57 && b[9] == 0x45) {
    return (extension: 'webp', type: 'image/webp');
  }
  // Not asked for, but some servers send it whatever they are asked.
  if (isAvif(b)) return (extension: 'avif', type: 'image/avif');
  return null;
}

Future<ArticlePicture?> _pictureOf(Uint8List bytes) async {
  final kind = _pictureKind(bytes);
  final size = kind == null ? null : imageSize(bytes);
  if (kind == null || size == null || size.width <= 2 || size.height <= 2) return null;
  if (kind.extension == 'avif' && !await _opensHere(bytes)) return null;
  return (bytes: bytes, extension: kind.extension, type: kind.type, width: size.width, height: size.height);
}

/// Whether this phone can show [bytes]: Android has known AVIF since 12.
Future<bool> _opensHere(Uint8List bytes) async {
  try {
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    try {
      (await ui.ImageDescriptor.encoded(buffer)).dispose();
      return true;
    } finally {
      buffer.dispose();
    }
  } on Object {
    return false;
  }
}

const _maxPicture = 3 * 1024 * 1024;

/// The one an article is known by may be larger: some sites are shared with
/// the photographer's own file.
const maxLeadPicture = 8 * 1024 * 1024;

/// The first of [pictures] that can be had, other than the one whose bytes
/// are [not]; null when none can.
Future<ArticlePicture?> fetchFirstPicture(List<Uri> pictures, {Uint8List? not}) async {
  for (final url in pictures) {
    final got = await fetchPicture(url, maxBytes: maxLeadPicture);
    // One no larger than an icon does not make a cover.
    if (got == null || got.width < 200 || got.height < 100) continue;
    if (not != null && listEquals(not, got.bytes)) continue;
    return got;
  }
  return null;
}

/// The picture at [url]; null for one that cannot be had or shown.
Future<ArticlePicture?> fetchPicture(
  Uri url, {
  int maxBytes = _maxPicture,
  Duration total = const Duration(seconds: 12),
}) async {
  try {
    final response = await Net.instance.request(
      url.toString(),
      partition: 'article-images',
      headers: const {'Accept': 'image/jpeg,image/png,image/webp,image/gif', 'Accept-Language': 'el,en;q=0.9'},
      maxBytes: maxBytes,
      timeout: const Duration(seconds: 10),
      total: total,
    );
    return response.status == 200 ? await _pictureOf(response.bytes) : null;
  } on Object {
    // The text and the other pictures still make a readable book.
    return null;
  }
}

/// The first of a site's [icons] that can be shown large enough to know the
/// site by.
Future<ArticlePicture?> fetchSiteIcon(List<Uri> icons) async {
  for (final url in icons.take(4)) {
    try {
      final response = await Net.instance.request(
        url.toString(),
        partition: 'article-images',
        headers: const {'Accept': 'image/png,image/jpeg,image/webp,image/*;q=0.5'},
        maxBytes: 512 * 1024,
        timeout: const Duration(seconds: 6),
        total: const Duration(seconds: 8),
      );
      if (response.status != 200) continue;
      final picture = await _pictureOf(response.bytes) ?? await _pictureOf(pngInIcon(response.bytes) ?? Uint8List(0));
      if (picture != null && picture.width >= 32 && picture.height >= 32) return picture;
    } on Object {
      continue;
    }
  }
  return null;
}

/// The largest PNG inside a Windows icon file ([b], a .ico), which the
/// phone does not show as it is; null when it holds only bitmaps.
Uint8List? pngInIcon(Uint8List b) {
  if (b.length < 22 || b[0] != 0 || b[1] != 0 || b[2] != 1 || b[3] != 0) return null;
  final d = ByteData.sublistView(b);
  Uint8List? best;
  for (var i = 0; i < d.getUint16(4, Endian.little); i++) {
    final at = 6 + i * 16;
    if (at + 16 > b.length) break;
    final size = d.getUint32(at + 8, Endian.little);
    final from = d.getUint32(at + 12, Endian.little);
    if (size < 24 || from + size > b.length) continue;
    final png = b[from] == 0x89 && b[from + 1] == 0x50 && b[from + 2] == 0x4E && b[from + 3] == 0x47;
    if (png && (best == null || size > best.length)) best = Uint8List.sublistView(b, from, from + size);
  }
  return best;
}

/// An article is kept with its pictures as a small EPUB. The existing book
/// importer extracts its image files, and backup/sync carry the same source.
/// Unavailable images are dropped so the saved book has no remote requests.
///
/// [words] reads the text in a picture, for an article whose pictures are of
/// text; it goes where the page has a place for it (see wordsPlace).
Future<({String extension, Uint8List bytes})> articleFile(
  Article article, {
  required bool download,
  int most = 12,
  Future<List<String>> Function(Uint8List picture, int nth, int of)? words,
}) => packPage(
      most: most,
      words: words,
      html: article.html,
      images: article.images,
      spare: article.spare,
      title: article.title,
      identifier: article.url.toString(),
      language: article.language,
      download: download,
    );

/// [html], a page whose pictures are named by the keys of [images], as a
/// file to import: an EPUB with the pictures that could be fetched, or the
/// page alone when there are none. [spare] stand in, in turn, for the one
/// over the text (article-0) when that cannot be had, or is only a face. At [most] so many are
/// fetched; [words] as in [articleFile].
Future<({String extension, Uint8List bytes})> packPage({
  required String html,
  required Map<String, Uri> images,
  List<Uri> spare = const [],
  required String title,
  required String identifier,
  String? language,
  required bool download,
  int most = 12,
  Future<List<String>> Function(Uint8List picture, int nth, int of)? words,
}) async {
  final archive = Archive();
  final readable = <String, Uint8List>{};
  final manifest = StringBuffer();
  const maxTotal = 15 * 1024 * 1024;
  final deadline = DateTime.now().add(const Duration(seconds: 45));
  var total = 0;
  var count = 0;
  for (final entry in images.entries) {
    ArticlePicture? picture;
    final lead = entry.key == 'images/article-0';
    for (final url in [entry.value, if (lead) ...spare]) {
      final left = deadline.difference(DateTime.now());
      if (!download || count >= most || total >= maxTotal || left <= Duration.zero) break;
      count++;
      picture = await fetchPicture(
        url,
        maxBytes: math.min(maxTotal - total, lead ? maxLeadPicture : _maxPicture),
        total: left < const Duration(seconds: 12) ? left : const Duration(seconds: 12),
      );
      // Its writer's face, or the site's sign, is not what it is about.
      if (lead && isTinyPicture(picture?.width, picture?.height)) picture = null;
      if (picture != null) break;
    }
    if (picture == null) {
      final img = '<img src="${RegExp.escape(entry.key)}"[^>]*/>';
      // Its caption goes with it; a video's has the link to it, and stays.
      html = html
          .replaceAll(RegExp('<figure><img src="${RegExp.escape(entry.key)}"(?![^>]*data-href)[^>]*/>'
              r'<figcaption>((?!</figcaption>)[\s\S])*</figcaption></figure>'), '')
          .replaceAll(RegExp(img), '');
      continue;
    }
    final path = '${entry.key}.${picture.extension}';
    archive.add(ArchiveFile.bytes('OEBPS/$path', picture.bytes));
    manifest.write('<item id="img$count" href="$path" media-type="${picture.type}"/>');
    html = html.replaceAll('src="${entry.key}"', 'src="$path"');
    total += picture.bytes.length;
    if (words != null && html.contains(wordsPlace(entry.key))) readable[entry.key] = picture.bytes;
  }
  if (words != null) {
    var nth = 0;
    for (final MapEntry(key: key, value: bytes) in readable.entries) {
      final said = await words(bytes, ++nth, readable.length);
      html = html.replaceFirst(
        wordsPlace(key),
        said.isEmpty ? '' : '<blockquote>\n${[for (final p in said) '<p>${escapeHtml(p)}</p>'].join('\n')}\n</blockquote>',
      );
    }
  }
  html = html.replaceAll(RegExp(r'<!--words [^>]*-->\n?'), '');
  html = html.replaceAll('<figure></figure>', '');
  if (manifest.isEmpty) return (extension: 'html', bytes: Uint8List.fromList(utf8.encode(html)));
  String esc(String s) => const HtmlEscape().convert(s);
  // Put mimetype first and uncompressed as required by EPUB.
  final book = Archive()
    ..add(ArchiveFile.string('mimetype', 'application/epub+zip')..compression = CompressionType.none)
    ..add(ArchiveFile.string('META-INF/container.xml',
        '<?xml version="1.0"?><container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">'
        '<rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/>'
        '</rootfiles></container>'))
    ..add(ArchiveFile.string('OEBPS/article.xhtml', html))
    ..add(ArchiveFile.string('OEBPS/nav.xhtml',
        '<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops">'
        '<head><title>Contents</title></head><body><nav epub:type="toc">'
        '<ol><li><a href="article.xhtml">${esc(title)}</a></li></ol></nav></body></html>'))
    ..add(ArchiveFile.string('OEBPS/content.opf',
        '<?xml version="1.0"?><package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="id">'
        '<metadata xmlns:dc="http://purl.org/dc/elements/1.1/">'
        '<dc:identifier id="id">${esc(identifier)}</dc:identifier>'
        '<dc:title>${esc(title)}</dc:title><dc:language>${language ?? 'en'}</dc:language>'
        '<meta property="dcterms:modified">${DateTime.now().toUtc().toIso8601String().split('.').first}Z</meta>'
        '</metadata><manifest><item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>'
        '<item id="article" href="article.xhtml" media-type="application/xhtml+xml"/>$manifest'
        '</manifest><spine><itemref idref="article"/></spine></package>'));
  for (final f in archive) {
    book.add(f);
  }
  return (extension: 'epub', bytes: ZipEncoder().encodeBytes(book));
}
