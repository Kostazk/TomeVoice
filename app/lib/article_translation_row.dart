import 'dart:async';

import 'package:flutter/material.dart';

import 'article_translations.dart';
import 'deepl.dart';
import 'deepl_screen.dart';
import 'library_store.dart';
import 'relayout.dart' show readTranslated, turnTranslation;
import 'theme.dart';
import 'ui.dart';
import 'voices.dart' show languageName;

/// [entry] put into the language [to] by DeepL; first, when that has no key
/// yet, the page to give it one.
Future<void> translateArticle(BuildContext context, LibraryStore store, LibraryEntry entry, String to) async {
  if (store.hasTranslation(entry.id, to)) {
    try {
      await turnTranslation(store, entry.id, to);
    } on Object catch (e) {
      if (context.mounted) showSnack(context, 'It is as it was: $e');
      return;
    }
    // Nothing is asked for, unless the article says more by now.
    if (store.hasTranslation(entry.id, to)) return ArticleTranslations.instance.translate(store, entry, to: to);
    if (!context.mounted) return;
  }
  await DeepL.instance.open(store.root);
  if (!context.mounted) return;
  if (!DeepL.instance.connected) {
    final ready = await Navigator.of(context)
        .push(MaterialPageRoute<bool>(builder: (_) => DeepLScreen(store: store, asked: true)));
    if (ready != true || !context.mounted) return;
  }
  if (entry.video?.words ?? false) {
    showSnack(context, 'A machine wrote the captions down, so expect gaps and mistakes.', long: true);
  }
  try {
    await turnTranslation(store, entry.id, to);
  } on Object catch (e) {
    if (context.mounted) showSnack(context, 'It is as it was: $e');
    return;
  }
  await ArticleTranslations.instance.translate(store, entry, to: to);
}

/// On the page of an article in another language than its reader seems to
/// read: one it may read offered ([offeredLanguage]), how far it is while it is made, and once it is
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
  final _jobs = ArticleTranslations.instance;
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

  Future<void> _show(bool translated) async {
    if (_changing) return;
    setState(() => _changing = true);
    try {
      await readTranslated(widget.store, widget.entry.id, translated);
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
    final to = kept?.to ?? offeredLanguage;
    final faint = Skin.ui(size: 13.5, weight: FontWeight.w400, color: Skin.inkFaintOn(context));
    if (_jobs.isTranslating(id)) {
      return Row(
        children: [
          Flexible(child: Text(_jobs.phaseOf(id), style: faint)),
          TextButton(onPressed: () => _jobs.stop(id), child: const Text('Stop')),
        ],
      );
    }
    final problem = _jobs.problemOf(id);
    final done = kept?.done ?? false;
    final begun = !done && (kept?.said.isNotEmpty ?? false);
    if (!done && !begun && !widget.offer && problem == null) return const SizedBox.shrink();
    final shown = kept?.shown ?? false;
    final (label, onTap) = done
        ? (shown ? 'Translated from $tongue · show the original' : 'In $tongue · show it in ${languageName(to)}', () => _show(!shown))
        : (
            begun ? 'Partly translated from $tongue · go on' : 'In $tongue · translate into ${languageName(to)}',
            () => translateArticle(context, widget.store, widget.entry, to),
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
