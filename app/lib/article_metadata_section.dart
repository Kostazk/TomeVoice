import 'dart:async';

import 'package:flutter/material.dart';
import 'package:tomevoice_document/tomevoice_document.dart' show ReadingLayout;

import 'article_metadata.dart';
import 'library_store.dart';
import 'local_article_model.dart';
import 'theme.dart';
import 'ui.dart';

/// The article's summary and suggestions are on its details page, leaving
/// the library tiles and the reader free of extra badges.
class ArticleMetadataSection extends StatefulWidget {
  const ArticleMetadataSection({
    super.key,
    required this.store,
    required this.entry,
    required this.layout,
  });
  final LibraryStore store;
  final LibraryEntry entry;
  final ReadingLayout layout;

  @override
  State<ArticleMetadataSection> createState() => _ArticleMetadataSectionState();
}

class _ArticleMetadataSectionState extends State<ArticleMetadataSection> {
  final _model = LocalArticleModel.instance;
  final _jobs = ArticleMetadataJobs.instance;
  ArticleDraft? _draft;
  String? _problem;
  bool _initialised = false;

  @override
  void initState() {
    super.initState();
    _model.addListener(_changed);
    _jobs.addListener(_jobChanged);
    unawaited(_load());
  }

  @override
  void dispose() {
    _model.removeListener(_changed);
    _jobs.removeListener(_jobChanged);
    super.dispose();
  }

  Future<void> _load() async {
    try {
      await _model.initialise();
      final draft = await _jobs.read(widget.store, widget.entry.id);
      if (mounted) {
        setState(() {
          _draft = draft;
          _initialised = true;
        });
      }
    } on Object catch (e) {
      if (mounted) setState(() => _problem = e.toString());
    }
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  void _jobChanged() {
    if (!mounted) return;
    if (_jobs.activeId == null) {
      unawaited(_load());
    } else {
      setState(() {});
    }
  }

  /// The summary put in the reader's own words; its tags are changed where
  /// every book's are, above it on the page.
  Future<void> _edit() async {
    final draft = _draft;
    if (draft == null) return;
    final summary = TextEditingController(text: draft.summary);
    try {
      final saved = await showModalBottomSheet<bool>(
        context: context,
        useSafeArea: true,
        isScrollControlled: true,
        builder: (context) => Padding(
          padding: EdgeInsets.fromLTRB(
            Gap.xl,
            Gap.m,
            Gap.xl,
            Gap.xl + MediaQuery.viewInsetsOf(context).bottom,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SheetHeader('Edit summary'),
                TextField(controller: summary, minLines: 3, maxLines: 10),
                const SizedBox(height: Gap.l),
                FilledButton(
                  onPressed: () => Navigator.pop(context, true),
                  child: const Text('Save'),
                ),
              ],
            ),
          ),
        ),
      );
      final text = summary.text.trim();
      if (saved != true || !mounted || text.isEmpty) return;
      final updated = ArticleDraft(draft.title, text, draft.tags, titled: draft.titled);
      await _jobs.save(widget.store, widget.entry.id, updated);
      if (mounted) setState(() => _draft = updated);
    } on Object catch (e) {
      if (mounted) showSnack(context, 'Could not save the summary: $e');
    } finally {
      summary.dispose();
    }
  }

  Future<void> _removeModel() async {
    if (!await confirm(
      context,
      title: 'Remove the summary model?',
      body: 'This frees $localModelSize on the phone. Summaries already written stay; new ones need it downloaded again.',
      action: 'Remove',
    )) {
      return;
    }
    await _model.remove();
  }

  @override
  Widget build(BuildContext context) {
    final working = _jobs.activeId == widget.entry.id;
    final busy = _jobs.activeId != null;
    final waiting = _jobs.isWaiting(widget.entry.id);
    final draft = _draft;
    final problem =
        _problem ??
        (_jobs.failedId == widget.entry.id ? _jobs.error : null) ??
        _model.error;
    final faint = Skin.ui(size: 13.5, weight: FontWeight.w400, color: Skin.inkFaintOn(context));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionTitle('Summary'),
        const SizedBox(height: Gap.s),
        if (draft != null)
          Text(
            draft.summary,
            style: Skin.ui(size: 15, weight: FontWeight.w400, color: Skin.inkOn(context)).copyWith(height: 1.45),
          ),
        if (widget.store.hasArticleParts(widget.entry.id)) ...[
          const SizedBox(height: Gap.s),
          Text('The article has no headings of its own: its chapters were named with the summary.', style: faint),
        ],
        if (!_initialised && problem == null) const LinearProgressIndicator(),
        if (problem != null)
          Text(problem, style: Skin.ui(size: 14, color: Skin.inkFaintOn(context))),
        if (_model.downloading) ...[
          Text('Downloading the summary model… ${(_model.progress * 100).round()}%'),
          LinearProgressIndicator(value: _model.progress),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: _model.pauseDownload,
              child: const Text('Pause download'),
            ),
          ),
        ] else if (_initialised && !_model.ready) ...[
          const Text(
            'Summaries and tags can be written on the phone, with no account or cloud service. '
            'The model takes $localModelSize (Qwen3.5 4B, Apache 2.0).',
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: FilledButton(
              onPressed: _model.download,
              child: const Text('Download model'),
            ),
          ),
        ] else if (_model.ready) ...[
          if (working) ...[
            const SizedBox(height: Gap.s),
            const LinearProgressIndicator(),
            const SizedBox(height: Gap.s),
            Text(_jobs.phase, style: faint),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(onPressed: _jobs.cancel, child: const Text('Cancel')),
            ),
          ] else if (waiting)
            Text('Waiting for its turn.', style: faint)
          else
            Wrap(
              spacing: Gap.s,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (draft == null)
                  FilledButton(onPressed: busy ? null : _generate, child: const Text('Summarise'))
                else ...[
                  TextButton(onPressed: busy ? null : _generate, child: const Text('Write again')),
                  TextButton(onPressed: _edit, child: const Text('Edit')),
                ],
                TextButton(
                  onPressed: busy ? null : _removeModel,
                  child: const Text('Remove model ($localModelSize)'),
                ),
              ],
            ),
          if (busy && !working && !waiting)
            Text('Another article is being summarised.', style: faint),
        ],
      ],
    );
  }

  void _generate() => unawaited(_jobs.generate(widget.store, widget.entry, widget.layout));
}
