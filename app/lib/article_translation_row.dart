import 'dart:async';

import 'package:flutter/material.dart';

import 'article_metadata.dart';
import 'article_models_screen.dart';
import 'library_store.dart';
import 'local_article_model.dart';
import 'relayout.dart' show readTranslated;
import 'theme.dart';
import 'translated_text.dart';
import 'ui.dart';
import 'voices.dart' show languageName;

/// [entry], which is in [language], put into English by the model on the
/// phone; or where the model is had, when it is not here.
Future<void> translateArticle(BuildContext context, LibraryStore store, LibraryEntry entry) async {
  final jobs = ArticleMetadataJobs.instance;
  if (!LocalArticleModel.summaries.ready) {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ArticleModelsScreen(store: store)));
    return;
  }
  final minutes = translationMinutes(entry.wordCount);
  showSnack(
    context,
    'About ${minutes == 1 ? 'a minute' : '$minutes minutes'}, and it goes on with the screen off.'
    '${entry.video?.words ?? false ? ' A machine wrote the captions down, so expect gaps and mistakes.' : ''}',
    long: true,
  );
  await jobs.translate(store, entry);
}

/// On the page of an article in another language than its reader seems to
/// read: English offered, how far it is while it is made, and once it is
/// there, the way from one to the other.
class ArticleTranslationRow extends StatefulWidget {
  const ArticleTranslationRow({super.key, required this.store, required this.entry, required this.language, required this.offer});
  final LibraryStore store;
  final LibraryEntry entry;

  /// What the article was written in.
  final String language;

  /// Whether to offer it, when nothing has come of it yet: an article in a
  /// language its reader reads has it in its menu only.
  final bool offer;

  @override
  State<ArticleTranslationRow> createState() => _ArticleTranslationRowState();
}

class _ArticleTranslationRowState extends State<ArticleTranslationRow> {
  final _jobs = ArticleMetadataJobs.instance;
  bool _changing = false;

  @override
  void initState() {
    super.initState();
    _jobs.addListener(_changed);
  }

  @override
  void dispose() {
    _jobs.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Future<void> _show(bool english) async {
    if (_changing) return;
    setState(() => _changing = true);
    try {
      await readTranslated(widget.store, widget.entry.id, english);
    } on Object catch (e) {
      if (mounted) showSnack(context, 'It is as it was: $e');
    } finally {
      if (mounted) setState(() => _changing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final id = widget.entry.id;
    final kept = widget.store.translationOf(id);
    final tongue = languageName(widget.language);
    final faint = Skin.ui(size: 13.5, weight: FontWeight.w400, color: Skin.inkFaintOn(context));
    if (_jobs.isTranslating(id)) {
      final working = _jobs.activeId == id && _jobs.translating;
      return Row(
        children: [
          Flexible(child: Text(working ? _jobs.phase : 'Its translation waits its turn.', style: faint)),
          TextButton(
            onPressed: () => unawaited(_jobs.stopTranslating(widget.store, id)),
            child: const Text('Stop'),
          ),
        ],
      );
    }
    final problem = _jobs.failedId == id && _jobs.translating ? _jobs.error : null;
    final done = kept?.done ?? false;
    final begun = !done && (kept?.said.isNotEmpty ?? false);
    if (!done && !begun && !widget.offer && problem == null) return const SizedBox.shrink();
    final shown = kept?.shown ?? false;
    final (label, onTap) = done
        ? (shown ? 'Translated from $tongue · show the original' : 'In $tongue · show it in English', () => _show(!shown))
        : (
            begun ? 'Partly translated from $tongue · go on' : 'In $tongue · translate into English',
            () => translateArticle(context, widget.store, widget.entry),
          );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        InkWell(
          borderRadius: BorderRadius.circular(Radii.pill),
          onTap: _changing ? null : () => unawaited(onTap()),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: Gap.xs),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.translate_rounded, size: 18, color: Skin.inkSoftOn(context)),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(label,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Skin.ui(size: 14, weight: FontWeight.w600, color: Skin.inkSoftOn(context))),
                ),
              ],
            ),
          ),
        ),
        if (problem != null) Text(problem, style: faint),
      ],
    );
  }
}
