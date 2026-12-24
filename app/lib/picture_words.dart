import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart' show MethodChannel;
import 'package:tomevoice_document/tomevoice_document.dart' show ComicLine;

import 'greek_text.dart';
import 'ocr.dart';
import 'picture_text.dart';
import 'shared_text.dart' show PictureReader;

/// The words in an article's pictures, read on the phone as a comic's are
/// (ComicOcr.kt): in the article's own language, and in English when that
/// makes nothing of one. A page in Greek is read once more with the English
/// data beside it when it seems to have names in Latin letters.
class PhonePictureReader implements PictureReader {
  PhonePictureReader(Directory root) {
    OcrData.instance.attach(root);
  }

  static const _channel = MethodChannel('tomevoice/tts');

  /// The longest one picture may take.
  static const _limit = Duration(seconds: 60);

  static final _english = ocrLanguageByCode('eng')!;

  static final _greek = ocrLanguageByCode('ell')!;

  static OcrLanguage _of(String? language) => ocrLanguageForIso(language) ?? _english;

  @override
  int toFetch(String? language) => [
        for (final l in {_of(language), if (_of(language) == _greek) _english})
          if (!OcrData.instance.installed(l)) l.bytes,
      ].fold(0, (n, bytes) => n + bytes);

  @override
  Future<List<String>> read(Uint8List picture, {String? language}) async {
    for (final l in {_of(language), _english}) {
      var (:lines, :width) = await _lines(picture, [l]);
      if (l == _greek) {
        // Not worth a second reading unless the first made a page of it.
        if (_greekPage(lines, width).isEmpty) continue;
        if (mayHaveLatin(lines)) {
          try {
            lines = withLatinNames(lines, (await _lines(picture, [l, _english])).lines);
          } on Object {
            // Its names as the first reading has them.
          }
        }
        return _greekPage(lines, width);
      }
      final said = pageTextOf(lines, width: width);
      if (said.isNotEmpty) return said;
    }
    return const [];
  }

  /// A page of Greek, which Tesseract is less sure of than of English even
  /// where it has it right. Tried on 54 pages: all it was this sure of had
  /// four words in five right or more, and those it was less sure of had not.
  static List<String> _greekPage(List<ComicLine> lines, int width) => pageTextOf(
        [for (final l in lines) l.saying(modernGreek(l.text))],
        width: width,
        sureFrom: 72,
      );

  Future<({List<ComicLine> lines, int width})> _lines(Uint8List picture, List<OcrLanguage> languages) async {
    // A few megabytes, once.
    await OcrData.instance.ensure(languages);
    final found = await _channel.invokeMapMethod<String, Object?>('comicOcr', {
      'bytes': picture,
      'languages': [for (final l in languages) l.code].join('+'),
      'data': OcrData.instance.dataDir.path,
    }).timeout(_limit, onTimeout: () {
      unawaited(_channel.invokeMethod<void>('comicOcrStop').catchError((Object _) {}));
      throw TimeoutException('The picture took too long to read.', _limit);
    });
    return (
      lines: [
        for (final o in found?['lines'] as List? ?? const [])
          if (ComicLine.fromJson(o) case final line?) line,
      ],
      width: (found?['width'] as num?)?.round() ?? 0,
    );
  }

  @override
  void done() => unawaited(_channel.invokeMethod<void>('comicOcrRelease').catchError((Object _) {}));
}
