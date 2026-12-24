import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart' show MethodChannel;
import 'package:tomevoice_document/tomevoice_document.dart' show ComicLine;

import 'ocr.dart';
import 'picture_text.dart';
import 'shared_text.dart' show PictureReader;

/// The words in an article's pictures, read on the phone as a comic's are
/// (ComicOcr.kt): in the article's own language, and in English when that
/// makes nothing of one.
class PhonePictureReader implements PictureReader {
  PhonePictureReader(Directory root) {
    OcrData.instance.attach(root);
  }

  static const _channel = MethodChannel('tomevoice/tts');

  /// The longest one picture may take.
  static const _limit = Duration(seconds: 60);

  static final _english = ocrLanguageByCode('eng')!;

  static OcrLanguage _of(String? language) => ocrLanguageForIso(language) ?? _english;

  @override
  int toFetch(String? language) => OcrData.instance.installed(_of(language)) ? 0 : _of(language).bytes;

  @override
  Future<List<String>> read(Uint8List picture, {String? language}) async {
    for (final l in {_of(language), _english}) {
      // A few megabytes, once.
      await OcrData.instance.ensure([l]);
      final found = await _channel.invokeMapMethod<String, Object?>('comicOcr', {
        'bytes': picture,
        'languages': l.code,
        'data': OcrData.instance.dataDir.path,
      }).timeout(_limit, onTimeout: () {
        unawaited(_channel.invokeMethod<void>('comicOcrStop').catchError((Object _) {}));
        throw TimeoutException('The picture took too long to read.', _limit);
      });
      final lines = [
        for (final o in found?['lines'] as List? ?? const [])
          if (ComicLine.fromJson(o) case final line?) line,
      ];
      final said = pageTextOf(lines, width: (found?['width'] as num?)?.round() ?? 0);
      if (said.isNotEmpty) return said;
    }
    return const [];
  }

  @override
  void done() => unawaited(_channel.invokeMethod<void>('comicOcrRelease').catchError((Object _) {}));
}
