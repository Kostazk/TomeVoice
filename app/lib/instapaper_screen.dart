import 'dart:async';

import 'package:flutter/material.dart';

import 'article.dart' show dateLabel;
import 'instapaper.dart';
import 'library_store.dart';
import 'speech_service.dart';
import 'theme.dart';
import 'ui.dart';

/// Settings > Instapaper: articles saved there come here.
class InstapaperScreen extends StatefulWidget {
  const InstapaperScreen({super.key, required this.store, this.instapaper});
  final LibraryStore store;

  /// One of a test's own.
  final Instapaper? instapaper;

  @override
  State<InstapaperScreen> createState() => _InstapaperScreenState();
}

class _InstapaperScreenState extends State<InstapaperScreen> {
  final _token = TextEditingController();
  late final _paper = widget.instapaper ?? Instapaper.instance;
  bool _asking = false;
  String? _problem;

  @override
  void initState() {
    super.initState();
    _paper.addListener(_changed);
    unawaited(_paper.open(widget.store));
  }

  @override
  void dispose() {
    _paper.removeListener(_changed);
    _token.dispose();
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Future<void> _connect() async {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _asking = true;
      _problem = null;
    });
    try {
      await _paper.connect(widget.store, _token.text);
      _token.clear();
    } on InstapaperProblem catch (e) {
      _problem = e.message;
    } on Object {
      _problem = 'Could not reach Instapaper. Check the internet connection.';
    }
    if (mounted) setState(() => _asking = false);
  }

  Future<void> _disconnect() async {
    if (!await confirm(
      context,
      title: 'Disconnect Instapaper?',
      body: 'Nothing more comes from it. The articles that came stay here, and there. '
          'To connect again you need a new token, or the one you kept.',
      action: 'Disconnect',
    )) {
      return;
    }
    await _paper.disconnect(widget.store);
  }

  @override
  Widget build(BuildContext context) {
    final soft = Skin.label(context, size: 14.5);
    return Scaffold(
      body: DecoratedBox(
        decoration: Skin.groundDecoration(context),
        child: SafeArea(
          bottom: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ScreenTopBar(title: 'Instapaper', onBack: () => Navigator.of(context).maybePop()),
              Expanded(
                child: ListView(
                  padding: EdgeInsets.fromLTRB(
                      Gap.page, 0, Gap.page, Gap.xl + MediaQuery.viewPaddingOf(context).bottom),
                  children: [
                    Text(
                      'Save an article with Instapaper on your computer, and it is here when you open the app. It is '
                      'read from its own page, or from Instapaper’s copy when the site will not let the app in.',
                      style: soft,
                    ),
                    const SizedBox(height: Gap.xl),
                    if (_paper.account == null) ..._connecting(context) else ..._connected(context),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _connecting(BuildContext context) {
    final faint = Skin.label(context, size: 14, color: Skin.inkFaintOn(context));
    return [
      const SectionTitle('Connect your account'),
      Text(
        '1. On Instapaper’s developer page, make an app with any name. Only you can use it.\n'
        '2. On that app’s page, press Generate access token, and copy it.\n'
        '3. Paste it here.',
        style: Skin.label(context, size: 14.5).copyWith(height: 1.5),
      ),
      const SizedBox(height: Gap.m),
      TextField(
        key: const Key('instapaper-token'),
        controller: _token,
        obscureText: true,
        autocorrect: false,
        enableSuggestions: false,
        decoration: const InputDecoration(hintText: 'Access token'),
        onSubmitted: (_) => unawaited(_connect()),
      ),
      const SizedBox(height: Gap.s),
      Text('It is kept on this phone, and not in backups.', style: faint),
      if (_problem case final problem?) ...[
        const SizedBox(height: Gap.s),
        Text(problem, style: faint.copyWith(color: Skin.dangerOn(context))),
      ],
      const SizedBox(height: Gap.s),
      Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: Gap.m,
        runSpacing: Gap.s,
        children: [
          TextButton(
            onPressed: () => unawaited(const SpeechService().openUrl('https://www.instapaper.com/developers/applications')),
            child: const Text('Open the developer page'),
          ),
          FilledButton(
            onPressed: _asking ? null : () => unawaited(_connect()),
            child: Text(_asking ? 'Checking…' : 'Connect'),
          ),
        ],
      ),
    ];
  }

  List<Widget> _connected(BuildContext context) {
    final line = Skin.label(context, size: 15);
    final faint = Skin.label(context, size: 14, color: Skin.inkFaintOn(context));
    final missed = _paper.missed;
    return [
      Row(
        children: [
          Expanded(child: Text('Connected: ${_paper.account}', style: line)),
          TextButton(onPressed: () => unawaited(_disconnect()), child: const Text('Disconnect')),
        ],
      ),
      Row(
        children: [
          Expanded(
            child: Text(
              _paper.busy
                  ? 'Looking for new articles…'
                  : _paper.problem ?? 'Checked ${_ago(_paper.checked)}. It looks each time you open the app.',
              style: faint,
            ),
          ),
          TextButton(
            onPressed: _paper.busy ? null : () => unawaited(_paper.syncNow(widget.store, again: true)),
            child: const Text('Check now'),
          ),
        ],
      ),
      const SizedBox(height: Gap.s),
      SwitchRow(
        title: 'Archive there what you finish here',
        subtitle: 'An article that came from Instapaper goes to its archive the next time the app looks',
        value: _paper.archives,
        padding: const EdgeInsets.symmetric(vertical: Gap.s),
        onChanged: (v) => unawaited(_paper.archiveFinished(widget.store, on: v)),
      ),
      SwitchRow(
        title: 'Highlight there what you quote here',
        subtitle: 'In articles that came from Instapaper. It takes five a month from a free account',
        value: _paper.highlights,
        padding: const EdgeInsets.symmetric(vertical: Gap.s),
        onChanged: (v) => unawaited(_paper.highlightQuotes(widget.store, on: v)),
      ),
      if (_paper.highlights && _paper.waiting > 0)
        Text(_waiting(_paper.waiting, _paper.resting), style: faint),
      if (_paper.before > 0) ...[
        const SizedBox(height: Gap.xl),
        const SectionTitle('Saved there before'),
        Row(
          children: [
            Expanded(
              child: Text(
                _paper.before == 1
                    ? 'One article from before is not here.'
                    : '${_paper.before} articles from before are not here.',
                style: line,
              ),
            ),
            TextButton(
              onPressed: _paper.busy ? null : () => unawaited(_paper.bringEarlier(widget.store)),
              child: Text(_paper.before > 20 ? 'Add the last 20' : 'Add'),
            ),
          ],
        ),
      ],
      if (missed.isNotEmpty) ...[
        const SizedBox(height: Gap.xl),
        const SectionTitle('Could not be read here'),
        const SizedBox(height: Gap.s),
        for (final k in missed)
          Padding(
            padding: const EdgeInsets.only(bottom: Gap.m),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(k.name, style: line),
                      if (k.why case final why?)
                        Padding(padding: const EdgeInsets.only(top: Gap.xs), child: Text(why, style: faint)),
                      if (k.url case final url?)
                        TextButton(
                          style: TextButton.styleFrom(padding: EdgeInsets.zero),
                          onPressed: () => unawaited(const SpeechService().openUrl('$url')),
                          child: const Text('Open the page'),
                        ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Leave it out',
                  icon: const Icon(Icons.close_rounded),
                  onPressed: () => unawaited(_paper.dismiss(k.id)),
                ),
              ],
            ),
          ),
      ],
    ];
  }

  /// How many quotes wait to be highlighted there, and for what.
  static String _waiting(int n, DateTime? until) {
    final quotes = n == 1 ? 'One quote waits' : '$n quotes wait';
    if (until == null) return '$quotes to be sent.';
    final day = dateLabel((year: until.year, month: until.month, day: until.day));
    return 'This month’s are used up. $quotes for $day.';
  }

  static String _ago(DateTime? at) {
    if (at == null) return 'never';
    final d = DateTime.now().difference(at);
    if (d.inMinutes < 1) return 'just now';
    if (d.inMinutes < 60) return '${d.inMinutes} min ago';
    if (d.inHours < 24) return '${d.inHours} h ago';
    return d.inDays == 1 ? 'yesterday' : '${d.inDays} days ago';
  }
}
