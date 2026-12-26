import 'dart:async';

import 'package:flutter/material.dart';

import 'deepl.dart';
import 'library_store.dart';
import 'speech_service.dart';
import 'theme.dart';
import 'ui.dart';

/// Settings > Translation: the DeepL account that puts articles into English
/// or Greek.
class DeepLScreen extends StatefulWidget {
  const DeepLScreen({super.key, required this.store, this.deepl, this.asked = false});
  final LibraryStore store;

  /// One of a test's own.
  final DeepL? deepl;

  /// Opened because a translation was asked for: once it is connected, back
  /// to that, with true.
  final bool asked;

  @override
  State<DeepLScreen> createState() => _DeepLScreenState();
}

class _DeepLScreenState extends State<DeepLScreen> {
  final _key = TextEditingController();
  late final _deepl = widget.deepl ?? DeepL.instance;
  bool _asking = false;
  String? _problem;

  @override
  void initState() {
    super.initState();
    _deepl.addListener(_changed);
    unawaited(_open());
  }

  @override
  void dispose() {
    _deepl.removeListener(_changed);
    _key.dispose();
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Future<void> _open() async {
    await _deepl.open(widget.store.root);
    if (!_deepl.connected) return;
    try {
      await _deepl.refreshUsage();
    } on DeepLProblem catch (e) {
      if (mounted) setState(() => _problem = e.message);
    }
  }

  Future<void> _connect() async {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _asking = true;
      _problem = null;
    });
    try {
      await _deepl.connect(widget.store.root, _key.text);
      _key.clear();
      if (widget.asked && mounted) return Navigator.of(context).pop(true);
    } on DeepLProblem catch (e) {
      _problem = e.message;
    }
    if (mounted) setState(() => _asking = false);
  }

  Future<void> _disconnect() async {
    if (!await confirm(
      context,
      title: 'Forget the DeepL key?',
      body: 'What is translated already stays. To translate more you paste a key again.',
      action: 'Forget it',
    )) {
      return;
    }
    setState(() => _problem = null);
    await _deepl.disconnect();
  }

  @override
  Widget build(BuildContext context) {
    final soft = Skin.label(context, size: 14.5);
    final faint = Skin.label(context, size: 14, color: Skin.inkFaintOn(context));
    return Scaffold(
      body: DecoratedBox(
        decoration: Skin.groundDecoration(context),
        child: SafeArea(
          bottom: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ScreenTopBar(title: 'Translation', onBack: () => Navigator.of(context).maybePop()),
              Expanded(
                child: ListView(
                  padding: EdgeInsets.fromLTRB(Gap.page, 0, Gap.page, Gap.xl + MediaQuery.viewPaddingOf(context).bottom),
                  children: [
                    Text(
                      'DeepL puts an article, or the words of a video, into English or Greek when you ask for it on its page. '
                      'The words of that article and its title are sent to DeepL; nothing else is.',
                      style: soft,
                    ),
                    const SizedBox(height: Gap.xl),
                    if (_deepl.connected)
                      ..._connected(soft, faint)
                    else
                      ..._connecting(faint),
                    if (_problem case final problem?) ...[
                      const SizedBox(height: Gap.s),
                      Text(problem, style: faint.copyWith(color: Skin.dangerOn(context))),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _connecting(TextStyle faint) => [
        const SectionTitle('Your DeepL key'),
        Text(
          'It is in your DeepL account, under API keys. DeepL has a free plan for this, with so many characters a month. '
          'Its terms say what each plan keeps of what is sent.',
          style: Skin.label(context, size: 14.5).copyWith(height: 1.5),
        ),
        const SizedBox(height: Gap.m),
        TextField(
          key: const Key('deepl-key'),
          controller: _key,
          obscureText: true,
          autocorrect: false,
          enableSuggestions: false,
          decoration: const InputDecoration(hintText: 'Paste the key here'),
          onSubmitted: (_) => unawaited(_connect()),
        ),
        const SizedBox(height: Gap.s),
        Text('It is kept on this phone, and not in backups.', style: faint),
        const SizedBox(height: Gap.s),
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: Gap.m,
          runSpacing: Gap.s,
          children: [
            TextButton(
              onPressed: () => unawaited(const SpeechService().openUrl('https://www.deepl.com/your-account/keys')),
              child: const Text('Open DeepL’s keys page'),
            ),
            FilledButton(
              onPressed: _asking ? null : () => unawaited(_connect()),
              child: Text(_asking ? 'Checking…' : 'Connect'),
            ),
          ],
        ),
      ];

  List<Widget> _connected(TextStyle soft, TextStyle faint) => [
        Row(
          children: [
            Expanded(child: Text(_deepl.free ? 'Connected: the free plan' : 'Connected', style: Skin.label(context, size: 15))),
            TextButton(onPressed: () => unawaited(_disconnect()), child: const Text('Forget the key')),
          ],
        ),
        if (_deepl.usage case (:final used, :final most))
          // A plan with no limit says a million million.
          Text(
            most <= 0 || most >= 1000000000000
                ? '${inThousands(used)} characters used this month.'
                : '${inThousands(used)} of ${inThousands(most)} characters used this month. '
                    'A long essay takes about 40,000.',
            style: faint,
          ),
      ];
}
