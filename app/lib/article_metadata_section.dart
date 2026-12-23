import 'dart:async';

import 'package:flutter/material.dart';
import 'package:tomevoice_document/tomevoice_document.dart' show ReadingLayout;

import 'article_metadata.dart';
import 'library_store.dart';
import 'local_article_model.dart';
import 'shared_text.dart' show isArticlesShelf;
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
  final _tagger = LocalArticleModel.tags;
  final _writer = LocalArticleModel.summaries;
  final _jobs = ArticleMetadataJobs.instance;
  ArticleDraft? _draft;
  String? _problem;
  bool _initialised = false;

  @override
  void initState() {
    super.initState();
    _tagger.addListener(_changed);
    _writer.addListener(_changed);
    _jobs.addListener(_jobChanged);
    unawaited(_load());
  }

  @override
  void dispose() {
    _tagger.removeListener(_changed);
    _writer.removeListener(_changed);
    _jobs.removeListener(_jobChanged);
    super.dispose();
  }

  Future<void> _load() async {
    try {
      await _tagger.initialise();
      await _writer.initialise();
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

  Future<void> _remove(LocalArticleModel model) async {
    final tags = model == _tagger;
    if (!await confirm(
      context,
      title: tags ? 'Remove the tag model?' : 'Remove the summary model?',
      body: 'This frees ${model.size} on the phone. '
          '${tags ? 'Tags already chosen stay; new articles need it downloaded again.' : 'Summaries already written stay; new ones need it downloaded again.'}',
      action: 'Remove',
    )) {
      return;
    }
    await model.remove();
  }

  /// The tag model, once here, goes over the articles that have no tags.
  Future<void> _download(LocalArticleModel model) async {
    final store = widget.store;
    await model.download();
    if (model != _tagger || !model.ready) return;
    final index = await store.index();
    await _jobs.tagUntagged(store, {for (final c in index.categories) if (isArticlesShelf(c)) c.id});
  }

  /// [model]'s download: offered, with [what] it is for, or under way.
  List<Widget> _offer(LocalArticleModel model, String what, String action) => [
        const SizedBox(height: Gap.s),
        if (model.downloading) ...[
          Text('Downloading ${model.name}… ${(model.progress * 100).round()}%'),
          LinearProgressIndicator(value: model.progress),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(onPressed: model.pauseDownload, child: const Text('Pause download')),
          ),
        ] else ...[
          Text('$what The model takes ${model.size} (${model.name}, Apache 2.0).'),
          Align(
            alignment: Alignment.centerLeft,
            child: FilledButton(onPressed: () => unawaited(_download(model)), child: Text(action)),
          ),
        ],
      ];

  @override
  Widget build(BuildContext context) {
    final working = _jobs.activeId == widget.entry.id;
    final busy = _jobs.activeId != null;
    final waiting = _jobs.isWaiting(widget.entry.id);
    final summary = _draft?.summary ?? '';
    final written = summary.isNotEmpty;
    final problem =
        _problem ??
        (_jobs.failedId == widget.entry.id ? _jobs.error : null) ??
        _tagger.error ??
        _writer.error;
    final faint = Skin.ui(size: 13.5, weight: FontWeight.w400, color: Skin.inkFaintOn(context));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionTitle('Summary'),
        const SizedBox(height: Gap.s),
        if (written)
          Text(
            summary,
            style: Skin.ui(size: 15, weight: FontWeight.w400, color: Skin.inkOn(context)).copyWith(height: 1.45),
          ),
        if (widget.store.hasArticleParts(widget.entry.id)) ...[
          const SizedBox(height: Gap.s),
          Text('The article has no headings of its own: its chapters were named with the summary.', style: faint),
        ],
        if (!_initialised && problem == null) const LinearProgressIndicator(),
        if (problem != null)
          Text(problem, style: Skin.ui(size: 14, color: Skin.inkFaintOn(context))),
        if (_initialised && !_tagger.ready)
          ..._offer(_tagger, 'Tags for every article can be chosen on the phone, in seconds.', 'Download tag model'),
        if (_initialised && !_writer.ready)
          ..._offer(
              _writer,
              'Summaries and chapter names for long articles, and titles for pasted text, can be written on the phone, '
              'in minutes.',
              'Download summary model'),
        if (_initialised && (_tagger.ready || _writer.ready)) ...[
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
                if (!written)
                  FilledButton(
                    onPressed: busy ? null : _generate,
                    child: Text(_writer.ready ? 'Summarise' : 'Choose tags'),
                  )
                else ...[
                  if (_writer.ready)
                    TextButton(onPressed: busy ? null : _generate, child: const Text('Write again')),
                  TextButton(onPressed: _edit, child: const Text('Edit')),
                ],
                if (_writer.ready)
                  TextButton(
                    onPressed: busy ? null : () => _remove(_writer),
                    child: Text('Remove summary model (${_writer.size})'),
                  ),
                if (_tagger.ready)
                  TextButton(
                    onPressed: busy ? null : () => _remove(_tagger),
                    child: Text('Remove tag model (${_tagger.size})'),
                  ),
              ],
            ),
          if (busy && !working && !waiting)
            Text('Another article is being summarised.', style: faint),
        ],
      ],
    );
  }

  void _generate() => unawaited(_jobs.generate(widget.store, widget.entry, widget.layout, byHand: true));
}
