import 'dart:async';

import 'package:flutter/material.dart';

import 'auto_backup.dart';
import 'backup_server.dart';
import 'library_store.dart';
import 'prefs.dart';
import 'secrets.dart';
import 'sync.dart' show withScheme;
import 'theme.dart';
import 'ui.dart';

/// A server of the reader's own for backups (WebDAV): where it is, and the
/// user name and password for it, tried before they are kept. Pops true once
/// one is set up. [restoring]: only to fetch a backup from it, so none is made
/// of a library that may still be empty.
class BackupServerScreen extends StatefulWidget {
  const BackupServerScreen({super.key, required this.store, this.restoring = false});

  final LibraryStore store;
  final bool restoring;

  @override
  State<BackupServerScreen> createState() => _BackupServerScreenState();
}

class _BackupServerScreenState extends State<BackupServerScreen> {
  ListeningPrefs get _prefs => ListeningPrefs.loaded ?? ListeningPrefs.memory;

  late final _url = TextEditingController(text: _prefs.backupServer?.url ?? '');
  late final _user = TextEditingController(text: _prefs.backupServer?.user ?? '');
  late final _folder = TextEditingController(text: _prefs.backupServer?.folder ?? BackupServer.usualFolder);
  final _password = TextEditingController();

  /// Whether a password is kept already: it is never shown again.
  bool _kept = false;
  bool _busy = false;
  String? _problem;

  @override
  void initState() {
    super.initState();
    unawaited(Secrets.of(widget.store.root).then((s) {
      if (mounted) setState(() => _kept = (s[BackupServer.secret] ?? '').isNotEmpty);
    }));
  }

  @override
  void dispose() {
    for (final c in [_url, _user, _folder, _password]) {
      c.dispose();
    }
    super.dispose();
  }

  /// The server as it is typed; null while its address is none.
  BackupServer? get _typed {
    final url = withScheme(_url.text);
    final uri = Uri.tryParse(url);
    if (uri == null || !(uri.isScheme('http') || uri.isScheme('https')) || uri.host.isEmpty) return null;
    return BackupServer(
      url: url,
      user: _user.text.trim().isEmpty ? null : _user.text.trim(),
      folder: BackupServer.folderNamed(_folder.text),
    );
  }

  Future<void> _connect() async {
    final server = _typed;
    if (server == null) {
      setState(() => _problem = 'Give the server’s web address.');
      return;
    }
    final url = server.url;
    setState(() {
      _busy = true;
      _problem = null;
    });
    ServerBackups? there;
    try {
      final secrets = await Secrets.of(widget.store.root);
      // The one kept is only for the server it was given for.
      final same = _prefs.backupServer?.url == url && _prefs.backupServer?.user == server.user;
      final password = _password.text.isNotEmpty || !same ? _password.text : secrets[BackupServer.secret] ?? '';
      there = await AutoBackup.openServer(widget.store, server, password: password);
      await there.open();
      await secrets.set(BackupServer.secret, password);
      if (!same || _prefs.backupServer?.folder != server.folder) _prefs.lastServerBackup = null;
      _prefs.backupServer = server;
      if (!widget.restoring && BackupEvery.byName(_prefs.backupEvery) == BackupEvery.off) {
        _prefs.backupEvery = BackupEvery.daily.name;
      }
      _prefs.save();
      AutoBackup.serverProblem.value = null;
      if (!widget.restoring) unawaited(AutoBackup.backUpNow(widget.store, toFolder: false));
      if (mounted) Navigator.pop(context, true);
    } on Object catch (e) {
      if (mounted) setState(() => _problem = AutoBackup.serverSaid(e));
    } finally {
      there?.close();
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _stop() async {
    await (await Secrets.of(widget.store.root)).set(BackupServer.secret, '');
    _prefs
      ..backupServer = null
      ..lastServerBackup = null;
    // With nowhere left to go, there are none.
    if (_prefs.backupFolder == null) _prefs.backupEvery = BackupEvery.off.name;
    _prefs.save();
    AutoBackup.serverProblem.value = null;
    if (mounted) Navigator.pop(context, false);
  }

  @override
  Widget build(BuildContext context) {
    final faint = Skin.ui(size: 13.5, weight: FontWeight.w400, color: Skin.inkFaintOn(context)).copyWith(height: 1.45);
    final problem = _problem;
    return Scaffold(
      body: DecoratedBox(
        decoration: Skin.groundDecoration(context),
        child: SafeArea(
          bottom: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ScreenTopBar(title: 'Your own server', onBack: () => Navigator.of(context).maybePop()),
              Expanded(
                child: ListView(
                  padding:
                      EdgeInsets.fromLTRB(Gap.page, 0, Gap.page, Gap.xxl + MediaQuery.viewPaddingOf(context).bottom),
                  children: [
                    Text(
                      widget.restoring
                          ? 'Where your backups are: a storage box, Nextcloud, a NAS or any other WebDAV server.'
                          : 'Backups go to a storage box, Nextcloud, a NAS or any other WebDAV server, and nowhere else. '
                              'A backup is a plain file with your books in it.',
                      style: Skin.ui(size: 14, weight: FontWeight.w400, color: Skin.inkSoftOn(context))
                          .copyWith(height: 1.45),
                    ),
                    const SizedBox(height: Gap.l),
                    AutofillGroup(
                      child: FormFields(children: [
                        TextField(
                          controller: _url,
                          keyboardType: TextInputType.url,
                          autocorrect: false,
                          decoration: const InputDecoration(
                            labelText: 'WebDAV address',
                            hintText: 'https://storage.example.org',
                          ),
                        ),
                        TextField(
                          controller: _user,
                          autocorrect: false,
                          autofillHints: const [AutofillHints.username],
                          decoration: const InputDecoration(labelText: 'User name'),
                        ),
                        TextField(
                          controller: _password,
                          obscureText: true,
                          autocorrect: false,
                          enableSuggestions: false,
                          autofillHints: const [AutofillHints.password],
                          decoration: InputDecoration(
                            labelText: 'Password',
                            hintText: _kept ? 'Kept (type to change)' : null,
                          ),
                        ),
                        TextField(
                          controller: _folder,
                          autocorrect: false,
                          decoration: const InputDecoration(
                            labelText: 'Folder of their own there',
                            hintText: BackupServer.usualFolder,
                          ),
                        ),
                      ]),
                    ),
                    const SizedBox(height: Gap.m),
                    // Where they go is said in full: whose server it is may
                    // have asked that nothing be put beside its folders.
                    ListenableBuilder(
                      listenable: Listenable.merge([_url, _folder]),
                      builder: (context, _) => Text(
                        '${switch (_typed) {
                          final server? when !widget.restoring =>
                            'Everything goes in ${server.where}, made if it is not there, and never beside it. ',
                          _ => 'They are in a folder of their own there. ',
                        }}Nothing outside it is read or changed. '
                        'Your password stays on this phone, and is never in a backup.',
                        style: faint,
                      ),
                    ),
                    if (problem != null) ...[
                      const SizedBox(height: Gap.m),
                      Semantics(
                        liveRegion: true,
                        child: Text(problem, style: faint.copyWith(color: Skin.dangerOn(context))),
                      ),
                    ],
                    const SizedBox(height: Gap.l),
                    Wrap(
                      spacing: Gap.s,
                      runSpacing: Gap.s,
                      children: [
                        FilledButton(
                          onPressed: _busy ? null : () => unawaited(_connect()),
                          child: Text(_busy
                              ? 'Signing in…'
                              : widget.restoring
                                  ? 'Sign in'
                                  : 'Sign in and back up'),
                        ),
                        if (_prefs.backupServer != null && !widget.restoring)
                          OutlinedButton(
                            onPressed: _busy ? null : () => unawaited(_stop()),
                            child: const Text('Stop using it'),
                          ),
                      ],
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
