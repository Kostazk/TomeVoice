import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show PlatformException;

import 'folders.dart';
import 'library_store.dart';
import 'prefs.dart';
import 'quote_files.dart';
import 'theme.dart';
import 'ui.dart';

/// Where the quotes are kept as files, as Settings says it.
String quoteFilesLine(ListeningPrefs prefs) => switch (prefs.quoteFolder) {
      final folder? => 'On: in ${folder.name}, one for each article',
      null => 'Off. One for each article, written by themselves in a folder of yours',
    };

/// The quotes as files (quote_files.dart): their folder, their kind, and how
/// it last went.
Future<void> showQuoteFiles(BuildContext context, LibraryStore store) => showModalBottomSheet<void>(
      context: context,
      sheetAnimationStyle: sheetMotion(context),
      useSafeArea: true,
      isScrollControlled: true,
      builder: (_) => SafeArea(child: SingleChildScrollView(child: _QuoteFilesSheet(store: store))),
    );

class _QuoteFilesSheet extends StatefulWidget {
  const _QuoteFilesSheet({required this.store});

  final LibraryStore store;

  @override
  State<_QuoteFilesSheet> createState() => _QuoteFilesSheetState();
}

class _QuoteFilesSheetState extends State<_QuoteFilesSheet> {
  ListeningPrefs get _prefs => ListeningPrefs.loaded ?? ListeningPrefs.memory;
  final _files = QuoteFiles.instance;
  bool _writing = false;

  @override
  void initState() {
    super.initState();
    if (_prefs.quoteFolder != null) unawaited(_write());
  }

  Future<void> _write() async {
    _writing = true;
    await _files.write(widget.store);
    if (mounted) setState(() => _writing = false);
  }

  Future<void> _pick() async {
    final PickedFolder? folder;
    try {
      folder = await const Folders().pick();
    } on PlatformException catch (e) {
      if (mounted) showSnack(context, 'The folder could not be used: ${e.message ?? e.code}');
      return;
    }
    if (folder == null || !mounted) return;
    setState(() => _prefs.quoteFolder = folder);
    _prefs.save();
    await _write();
  }

  void _stop() {
    _prefs.quoteFolder = null;
    _prefs.save();
    _files.problem.value = null;
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final folder = _prefs.quoteFolder;
    final faint = Skin.label(context, size: 14, color: Skin.inkFaintOn(context));
    final problem = _files.problem.value;
    final count = _files.count.value;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SheetHeader(
          'Quotes as files',
          subtitle: 'A file for each article or book you quote from, with your notes, for any notes app or your computer. '
              'It is written again when its quotes change.',
        ),
        if (folder != null) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(Gap.page, 0, Gap.page, Gap.m),
            child: ChoiceRow<bool>(
              options: const [(false, 'Markdown'), (true, 'Plain text')],
              value: _prefs.exportPlain,
              onChanged: (plain) {
                setState(() => _prefs.exportPlain = plain);
                _prefs.save();
                unawaited(_write());
              },
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(Gap.page, 0, Gap.page, Gap.s),
            child: Text(
              _writing
                  ? 'Writing…'
                  : problem ??
                      switch (count) {
                        null || 0 => 'Nothing is quoted yet. Hold a sentence as you read to quote it.',
                        1 => 'One file. Keep notes of your own in another: this one is written over.',
                        _ => '$count files. Keep notes of your own in others: these are written over.',
                      },
              style: problem == null || _writing ? faint : faint.copyWith(color: Skin.dangerOn(context)),
            ),
          ),
        ],
        SheetAction(
          icon: Icons.folder_outlined,
          label: folder == null ? 'Choose a folder' : folder.name,
          logName: folder == null ? null : 'Change the folder of the quotes',
          detail: folder == null ? 'On your phone, or in one that Drive or another app keeps' : 'Change the folder',
          onTap: () => unawaited(_pick()),
        ),
        if (folder != null)
          SheetAction(
            icon: Icons.close_rounded,
            label: 'Stop',
            detail: 'The files stay where they are',
            onTap: _stop,
          ),
        const SizedBox(height: Gap.s),
      ],
    );
  }
}
