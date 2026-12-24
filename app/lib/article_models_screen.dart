import 'dart:async';

import 'package:flutter/material.dart';

import 'article_metadata.dart';
import 'library_store.dart';
import 'local_article_model.dart';
import 'shared_text.dart' show isArticlesShelf;
import 'theme.dart';
import 'ui.dart';

/// Settings > Article models: what writes the tags and the summaries on the
/// phone, each with what it is for and takes, to download or remove.
class ArticleModelsScreen extends StatefulWidget {
  const ArticleModelsScreen({super.key, required this.store});
  final LibraryStore store;

  @override
  State<ArticleModelsScreen> createState() => _ArticleModelsScreenState();
}

class _ArticleModelsScreenState extends State<ArticleModelsScreen> {
  static final _models = [LocalArticleModel.tags, LocalArticleModel.summaries];
  final _jobs = ArticleMetadataJobs.instance;
  bool _known = false;
  String? _problem;

  @override
  void initState() {
    super.initState();
    for (final m in _models) {
      m.addListener(_changed);
    }
    _jobs.addListener(_changed);
    unawaited(_load());
  }

  @override
  void dispose() {
    for (final m in _models) {
      m.removeListener(_changed);
    }
    _jobs.removeListener(_changed);
    super.dispose();
  }

  Future<void> _load() async {
    try {
      for (final m in _models) {
        await m.initialise();
      }
      if (mounted) setState(() => _known = true);
    } on Object catch (e) {
      if (mounted) setState(() => _problem = e is StateError ? e.message : '$e');
    }
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  /// The tag model, once here, goes over the articles that have no tags.
  Future<void> _download(LocalArticleModel model) async {
    final store = widget.store;
    await model.download();
    if (model != LocalArticleModel.tags || !model.ready) return;
    final index = await store.index();
    await _jobs.tagUntagged(store, {for (final c in index.categories) if (isArticlesShelf(c)) c.id});
  }

  Future<void> _remove(LocalArticleModel model) async {
    final tags = model == LocalArticleModel.tags;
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

  @override
  Widget build(BuildContext context) => Scaffold(
        body: DecoratedBox(
          decoration: Skin.groundDecoration(context),
          child: SafeArea(
            bottom: false,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ScreenTopBar(title: 'Article models', onBack: () => Navigator.of(context).maybePop()),
                Expanded(
                  child: ListView(
                    padding: EdgeInsets.fromLTRB(
                        Gap.page, 0, Gap.page, Gap.xl + MediaQuery.viewPaddingOf(context).bottom),
                    children: [
                      Text(
                        'They run on the phone: no article is sent anywhere. Both come from Hugging Face, under '
                        'the Apache 2.0 licence.',
                        style: Skin.label(context, size: 14.5),
                      ),
                      const SizedBox(height: Gap.l),
                      if (_problem case final problem?)
                        Text(problem, style: Skin.label(context, size: 14.5))
                      else if (_known) ...[
                        _model(context, LocalArticleModel.tags, 'Tags', 'Tags every article you add, in seconds.'),
                        const SizedBox(height: Gap.m),
                        _model(context, LocalArticleModel.summaries, 'Summaries',
                            'Writes summaries and chapter names for long articles, and titles for pasted text, in minutes.'),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );

  Widget _model(BuildContext context, LocalArticleModel model, String title, String what) {
    final Widget action;
    if (model.downloading) {
      action = TextButton(onPressed: model.pauseDownload, child: const Text('Pause'));
    } else if (model.ready) {
      // Not from under an article being read by it.
      action = TextButton(
          onPressed: _jobs.activeId != null ? null : () => unawaited(_remove(model)), child: const Text('Remove'));
    } else {
      action = FilledButton(onPressed: () => unawaited(_download(model)), child: const Text('Download'));
    }
    final state = model.downloading
        ? 'Downloading, ${(model.progress * 100).round()}% of ${model.size}'
        : model.ready
            ? 'On the phone, ${model.size}'
            : model.size;
    return Material(
      color: Skin.capsuleOn(context),
      shape: Skin.cardShape(context, Radii.row + 4),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(Gap.l, Gap.m, Gap.m, Gap.m),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: Skin.ui(size: 16, weight: FontWeight.w600, color: Skin.inkOn(context))),
                      const SizedBox(height: 2),
                      Text('$state · ${model.name}', style: Skin.label(context, size: 13.5)),
                    ],
                  ),
                ),
                const SizedBox(width: Gap.s),
                action,
              ],
            ),
            const SizedBox(height: Gap.xs),
            Text(what, style: Skin.label(context, size: 14, color: Skin.inkFaintOn(context))),
            if (model.downloading) ...[
              const SizedBox(height: Gap.m),
              Progress(model.progress, height: 4),
            ],
            if (model.error case final error?) ...[
              const SizedBox(height: Gap.s),
              Text(error, style: Skin.label(context, size: 13.5)),
            ],
          ],
        ),
      ),
    );
  }
}
