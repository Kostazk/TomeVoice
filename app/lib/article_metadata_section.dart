import 'dart:async';

import 'package:flutter/material.dart';
import 'package:tomevoice_document/tomevoice_document.dart';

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

  Future<void> _review() async {
    final draft = _draft;
    if (draft == null) return;
    final title = TextEditingController(text: draft.title);
    final summary = TextEditingController(text: draft.summary);
    final chosen = draft.tags.toSet();
    var rename =
        widget.entry.source == SourceKind.text && !widget.entry.isRenamed;
    try {
      final result = await showModalBottomSheet<bool>(
        context: context,
        useSafeArea: true,
        isScrollControlled: true,
        builder: (context) => StatefulBuilder(
          builder: (context, change) => Padding(
            padding: EdgeInsets.fromLTRB(
              20,
              12,
              20,
              20 + MediaQuery.viewInsetsOf(context).bottom,
            ),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SheetHeader('Review generated metadata'),
                  TextField(
                    controller: title,
                    decoration: const InputDecoration(
                      labelText: 'Suggested title',
                    ),
                  ),
                  CheckboxListTile(
                    value: rename,
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Use this title in the library'),
                    onChanged: (v) => change(() => rename = v ?? false),
                  ),
                  TextField(
                    controller: summary,
                    minLines: 3,
                    maxLines: 8,
                    decoration: const InputDecoration(labelText: 'Summary'),
                  ),
                  const SizedBox(height: 16),
                  const Text('Suggested tags'),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      for (final tag in draft.tags)
                        FilterChip(
                          label: Text(tag),
                          selected: chosen.contains(tag),
                          onSelected: (yes) => change(
                            () => yes ? chosen.add(tag) : chosen.remove(tag),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  FilledButton(
                    onPressed: () => Navigator.pop(context, true),
                    child: const Text('Save'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      if (result != true || !mounted) return;
      final updated = ArticleDraft(
        title.text.trim().isEmpty ? draft.title : title.text.trim(),
        summary.text.trim().isEmpty ? draft.summary : summary.text.trim(),
        draft.tags,
      );
      await _jobs.save(widget.store, widget.entry.id, updated);
      for (final tag in chosen) {
        await widget.store.tagBooks({widget.entry.id}, tag);
      }
      if (rename && title.text.trim().isNotEmpty) {
        await widget.store.renameBook(widget.entry.id, title.text);
      }
      if (mounted) {
        setState(() => _draft = updated);
        showSnack(context, 'Article metadata saved.');
      }
    } on Object catch (e) {
      if (mounted) showSnack(context, 'Could not save metadata: $e');
    } finally {
      title.dispose();
      summary.dispose();
    }
  }

  @override
  Widget build(BuildContext context) {
    final working = _jobs.activeId == widget.entry.id;
    final busy = _jobs.activeId != null;
    final draft = _draft;
    final problem =
        _problem ??
        (_jobs.failedId == widget.entry.id ? _jobs.error : null) ??
        _model.error;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionTitle('Article metadata', note: 'On-device'),
        if (draft != null) ...[
          Text(
            draft.summary,
            style: Skin.ui(
              size: 15,
              weight: FontWeight.w400,
              color: Skin.inkOn(context),
            ),
          ),
          const SizedBox(height: 10),
          Text('Suggested title: ${draft.title}'),
          if (draft.tags.isNotEmpty) Text(draft.tags.join(' · ')),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: working ? null : _review,
              child: const Text('Review title, summary and tags'),
            ),
          ),
        ],
        if (!_initialised && problem == null) const LinearProgressIndicator(),
        if (problem != null)
          Text(
            problem,
            style: Skin.ui(size: 14, color: Skin.inkFaintOn(context)),
          ),
        if (_model.downloading) ...[
          Text('Downloading Qwen3.5 4B… ${(_model.progress * 100).round()}%'),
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
            'Optional 2.74 GB model. Generates metadata locally, using no account or cloud service. Qwen3.5 4B, Apache 2.0.',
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
            const LinearProgressIndicator(),
            Text(_jobs.phase),
            const Text(
              'You can leave this page and continue reading or listening.',
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: _jobs.cancel,
                child: const Text('Cancel generation'),
              ),
            ),
          ] else
            Wrap(
              spacing: 8,
              children: [
                FilledButton(
                  onPressed: busy
                      ? null
                      : () => unawaited(
                          _jobs.generate(
                            widget.store,
                            widget.entry,
                            widget.layout,
                          ),
                        ),
                  child: Text(
                    draft == null
                        ? 'Generate summary and tags'
                        : 'Regenerate metadata',
                  ),
                ),
                TextButton(
                  onPressed: busy ? null : _model.remove,
                  child: const Text('Remove model'),
                ),
              ],
            ),
          if (busy && !working)
            const Text('Another article is being processed.'),
        ],
      ],
    );
  }
}
