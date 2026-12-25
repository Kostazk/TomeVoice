import 'dart:async';
import 'dart:isolate';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard;
import 'package:tomevoice_document/tomevoice_document.dart' show countWords;

import 'formed_text.dart';
import 'punctuation.dart';
import 'shared_text.dart';
import 'speech_service.dart';
import 'theme.dart';
import 'transcript.dart';
import 'ui.dart';
import 'video.dart';

// Paste a link or text: what was copied, in a field to look at and change
// (a link with a word too many, a passage with a line to drop) before it
// goes in. A link opens as its page; anything else becomes an article. A
// whole page copied is put right first: its headline found, and its menus
// and lists of other stories left out (formed_text.dart). A transcript loses
// its times, and its lines are put together (transcript.dart).

/// What was copied: its words, and its HTML when it came with a look.
typedef Copied = ({String text, String? html});

/// What the reader chose to add: [text], and [html] when the words are
/// still as they were copied with their look (headings, bold, lists);
/// [title] when one was found or typed, [source] the page they are from.
typedef Pasted = ({String text, String? html, String? title, Uri? source});

/// Longer than this, the copy is shown, not put in the field: a field
/// holding a whole book's words is slow to draw and to type in.
const pasteEditLimit = 20000;

/// The paste sheet: a copied link already in its box, else the box empty
/// (Paste puts copied words in). Null if closed.
Future<Pasted?> askPaste(BuildContext context) async {
  final copied = await clipboardCopy();
  if (!context.mounted) return null;
  return showModalBottomSheet<Pasted>(
    context: context,
    sheetAnimationStyle: sheetMotion(context),
    useSafeArea: true,
    isScrollControlled: true,
    builder: (_) => PasteSheet(initial: copied),
  );
}

/// The clipboard's words and HTML; Flutter's own read (words only) when the
/// platform's cannot be had (a widget test).
Future<Copied?> clipboardCopy() async {
  try {
    final c = await const SpeechService().clipboard();
    if (c != null) return (text: c.text, html: c.html);
  } on Object {
    // Read below.
  }
  try {
    final t = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
    return t == null ? null : (text: t, html: null);
  } on Object {
    return null;
  }
}

/// What the words in the paste sheet will become, said under the field.
String pasteNote(String text, {required bool keepsLook, bool transcript = false}) {
  final t = tidyShared(text);
  if (t.isEmpty) return 'Paste a link to a web page, or any words to read.';
  final link = sharedLink(t);
  if (link != null) {
    final host = link.host.startsWith('www.') ? link.host.substring(4) : link.host;
    return 'A link: Open reads the page on $host as an article (a link to a book file adds that book).';
  }
  final words = countWords(t);
  final n = words == 1 ? '1 word' : '$words words';
  if (transcript) return 'A transcript of $n, in paragraphs, without its times.';
  return keepsLook
      ? 'An article of $n, with the headings, bold and lists it was copied with.'
      : 'An article of $n, to read or listen to.';
}

class PasteSheet extends StatefulWidget {
  const PasteSheet({super.key, this.initial});

  /// What the clipboard held as the sheet opened.
  final Copied? initial;

  @override
  State<PasteSheet> createState() => _PasteSheetState();
}

class _PasteSheetState extends State<PasteSheet> {
  late final TextEditingController _field;
  final _title = TextEditingController();

  /// The field's focus: Clear puts the cursor back in it, to type.
  final _focus = FocusNode();

  /// The copy's words when too long for the field (see [pasteEditLimit]).
  String? _long;

  /// The copy's HTML, and the words it came with: kept only while the
  /// field still holds those words, as copied.
  String? _html;
  String _htmlText = '';

  /// The page the copy says it is from.
  Uri? _source;

  /// The copy as it came, when an article was found in it and the rest,
  /// [_left] words, left out.
  Copied? _whole;
  int _left = 0;

  /// The words are a transcript's, laid out.
  bool _said = false;

  /// What takes a moment: a long page is being looked through, say. Until it
  /// is over nothing can be added, or changed: it would not be what was
  /// pasted.
  String? _doing;

  @override
  void initState() {
    super.initState();
    _field = TextEditingController();
    // A copied link is put in, to look at and put right; copied words wait
    // for Paste, so the box opens clean.
    final first = widget.initial;
    if (first != null && sharedLink(tidyShared(first.text)) != null) _put(first.text, first.html);
    _field.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _field.dispose();
    _title.dispose();
    _focus.dispose();
    super.dispose();
  }

  /// The copy [c]: the article in it, when it is a page's; else as it is.
  Future<void> _take(Copied c) async {
    _whole = null;
    _left = 0;
    _source = null;
    _said = false;
    if (sharedLink(tidyShared(c.text)) != null) return _put(c.text, c.html);
    final spoken = transcriptInWords(c.text);
    if (spoken != null) {
      final said = wantsPunctuation(spoken.lines)
          ? await _while('Adding full stops…', punctuated(spoken.lines))
          : spoken.lines;
      if (!mounted) return;
      final body = transcriptHtml(said);
      _leaveOut(spoken.left, c);
      _title.text = spoken.title ?? '';
      _said = true;
      return _put(wordsOfTranscript(body), body);
    }
    final html = c.html;
    FormedPage? page;
    if (html != null) {
      // Off the screen's own thread when it is a big one.
      page = html.length > 60000 ? await _while('Finding the article…', _articleIn(html)) : articleInCopy(html);
      if (!mounted) return;
    }
    if (page != null) {
      _leaveOut(page.left, c);
      _source = page.source;
      _title.text = page.title ?? '';
      return _put(page.text, page.html);
    }
    final formed = html == null || pastedPage(html, '') == null ? formText(c.text) : null;
    if (formed != null) {
      _leaveOut(formed.left, c);
      _title.text = formed.title ?? '';
      return _put(formed.text, null);
    }
    _title.clear();
    _put(c.text, html);
  }

  /// What [work] comes to, [doing] said meanwhile.
  Future<T> _while<T>(String doing, Future<T> work) async {
    setState(() => _doing = doing);
    try {
      return await work;
    } finally {
      _doing = null;
      if (mounted) setState(() {});
    }
  }

  /// [words] of [c] are left out: said, and to be had back.
  void _leaveOut(int words, Copied c) {
    _left = words;
    _whole = words > 0 ? c : null;
  }

  /// Everything that was copied, after all.
  void _keepAll() {
    final c = _whole;
    if (c == null) return;
    _whole = null;
    _left = 0;
    _said = false;
    _title.clear();
    _put(c.text, c.html);
    setState(() {});
  }

  void _put(String text, String? html) {
    _html = html;
    _htmlText = text;
    if (text.length > pasteEditLimit) {
      _long = text;
      _field.text = '';
    } else {
      _long = null;
      _field.text = text;
      _field.selection = TextSelection.collapsed(offset: text.length);
    }
  }

  String get _text => _long ?? _field.text;

  bool get _keepsLook => _html != null && _text == _htmlText && sharedLink(tidyShared(_text)) == null;

  Future<void> _pasteAgain() async {
    final p = await clipboardCopy();
    if (!mounted) return;
    if (p == null || p.text.trim().isEmpty) {
      showSnack(context, 'Nothing to paste. Copy a link or some text first.');
      return;
    }
    await _take(p);
    if (mounted) setState(() {});
  }

  void _clear() {
    _long = null;
    _html = null;
    _whole = null;
    _left = 0;
    _source = null;
    _title.clear();
    _field.clear();
    setState(() {});
    _focus.requestFocus();
  }

  void _done() {
    final text = _text;
    if (tidyShared(text).isEmpty) return;
    final title = _title.text.trim();
    final link = sharedLink(tidyShared(text)) != null;
    Navigator.pop<Pasted>(context, (
      text: text,
      html: _keepsLook ? _html : null,
      title: link || title.isEmpty ? null : title,
      source: _source,
    ));
  }

  @override
  Widget build(BuildContext context) {
    final text = _text;
    final empty = tidyShared(text).isEmpty;
    final isLink = !empty && sharedLink(tidyShared(text)) != null;
    final faint = Skin.ui(size: 13.5, weight: FontWeight.w400, color: Skin.inkFaintOn(context)).copyWith(height: 1.4);
    final edited = _html != null && !_keepsLook && !isLink;
    return Padding(
      // Above the keyboard.
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SheetHeader('Paste a link or text'),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: Gap.xl),
                // Rounded like a row, not a pill: it holds lines of words.
                child: FormFields(
                        children: [
                          // Its first line, unless it is called something.
                          if (!empty && !isLink)
                            TextField(
                              key: const Key('paste-title'),
                              autofillHints: null,
                              controller: _title,
                              maxLines: 2,
                              minLines: 1,
                              textCapitalization: TextCapitalization.sentences,
                              style: Skin.ui(size: 16.5, weight: FontWeight.w600, color: Skin.inkOn(context)),
                              decoration: InputDecoration(labelText: 'Title', hintText: titleOfText(text)),
                            ),
                          if (_long != null)
                            _LongCopy(text: _long!)
                          else
                            TextField(
                              key: const Key('paste-words'),
                              autofillHints: null, // nothing to autofill (it offered a phone number)
                              controller: _field,
                              focusNode: _focus,
                              readOnly: _doing != null,
                              autofocus: _field.text.isEmpty,
                              minLines: isLink ? 1 : 3,
                              maxLines: 8,
                              keyboardType: TextInputType.multiline,
                              textCapitalization: TextCapitalization.sentences,
                              style: Skin.ui(size: 15.5, weight: FontWeight.w500, color: Skin.inkOn(context)),
                              decoration: InputDecoration(
                                hintText: 'https://… or the words to read',
                                suffixIcon: empty || _doing != null
                                    ? null
                                    : IconButton(
                                        tooltip: 'Clear',
                                        icon: const Icon(Icons.close_rounded),
                                        onPressed: _clear,
                                      ),
                              ),
                            ),
                        ],
                      ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(Gap.xl, Gap.m, Gap.xl, 0),
                child: Text(
                  _doing ??
                      [
                          pasteNote(text, keepsLook: _keepsLook, transcript: _said && _keepsLook),
                          if (edited) 'Changed here, so it goes in as plain words.',
                          if (_whole != null) 'The page round it is left out ($_left ${_left == 1 ? 'word' : 'words'}).',
                        ].join(' '),
                  style: faint,
                ),
              ),
              if (_whole != null)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: Gap.m),
                  child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: TextButton(onPressed: _keepAll, child: const Text('Keep everything')),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(Gap.xl, Gap.l, Gap.xl, Gap.m),
                // Side by side when they fit; on a narrow screen or with a
                // large font, the main button goes under, to the right.
                child: OverflowBar(
                  alignment: MainAxisAlignment.spaceBetween,
                  overflowAlignment: OverflowBarAlignment.end,
                  overflowSpacing: Gap.s,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        TextButton.icon(
                          onPressed: _doing != null ? null : () => unawaited(_pasteAgain()),
                          icon: const Icon(Icons.content_paste_rounded, size: 20),
                          label: const Text('Paste'),
                        ),
                        if (_long != null) TextButton(onPressed: _doing != null ? null : _clear, child: const Text('Clear')),
                      ],
                    ),
                    FilledButton.icon(
                      onPressed: empty || _doing != null ? null : _done,
                      icon: Icon(isLink ? Icons.public_rounded : Icons.add_rounded, size: 20),
                      label: Text(isLink ? 'Open' : 'Add'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// Top-level, so what is sent to the isolate is the page alone.
Future<FormedPage?> _articleIn(String html) => Isolate.run(() => articleInCopy(html));

/// A copy too long for the field: its start, and how much more there is.
class _LongCopy extends StatelessWidget {
  const _LongCopy({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final start = text.substring(0, 600).trimRight();
    final words = countWords(text);
    return Container(
      padding: const EdgeInsets.all(Gap.l),
      decoration: BoxDecoration(
        color: Skin.inkOn(context).withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('$start…',
              maxLines: 8,
              overflow: TextOverflow.ellipsis,
              style:
                  Skin.ui(size: 14.5, weight: FontWeight.w400, color: Skin.inkSoftOn(context)).copyWith(height: 1.4)),
          const SizedBox(height: Gap.s),
          Text('Too long to change here: all $words words go in as they are.', style: Skin.meta(context)),
        ],
      ),
    );
  }
}
