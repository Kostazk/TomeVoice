# AGENTS.md

Instructions for coding agents (Codex, Cursor, Gemini CLI, Copilot, Claude Code and others) working in
this repository. `CLAUDE.md` and `GEMINI.md` point here.

## What Anagnost is

A free, GPL-3.0 Android app (Flutter/Dart, with Kotlin for the Android side) for articles: saved from
links, pasted pages, X threads, videos and Instapaper, tagged and summarised by models on the phone,
translated by DeepL with the reader's key, read aloud, and kept in an anthology. It opens books and documents too. There is no server and no
account.

It was made from [TomeVoice](https://github.com/Sayandeep1013/TomeVoice) 2.17.0 and is an app of its own.
TomeVoice's changes can still be merged in, so keep ours apart from its code where that costs nothing.

- [`docs/how-it-works.md`](docs/how-it-works.md) says what each part that is ours does and why.
- [`docs/privacy.md`](docs/privacy.md) says what leaves the phone. Change it with anything that changes that.
- Where a reader sees the app's name it is Anagnost. After merging TomeVoice, run
  `python tools/brand/our_name.py`; it says what must go on saying TomeVoice, and why.
- The app id, `app.tomevoice.followup`, never changes: every library is filed under it. The package names
  (`tomevoice_document`, `tomevoice_audio`, `tomevoice_spike`) stay TomeVoice's, for the merging.
- `app/lib/our_app.dart` says where updates and the source are. Nothing of ours goes to TomeVoice's issues
  or releases.

## What holds everywhere

- **On the phone.** Nothing about an article is sent anywhere to be worked on, but to DeepL when its reader
  asks for a translation. The models on the phone do not translate: the owner's decision.
- **By shape, not by site.** No rule that names a website, unless it is for a service we ask on purpose
  (X by way of FxTwitter, Instapaper).
- **No upkeep by the month.** Nothing that breaks whenever a site is redesigned. Lean on projects that are
  kept up (Readability, Defuddle, llama.cpp, sherpa-onnx).
- **Not round a paywall, a sign-in or a robot check.** The browser inside the app is for the reader's own
  sign-in.

## Versions and releases

- `app/pubspec.yaml` `version:` is the app's version (`X.Y.Z+versionCode`), counted from 1.0.0. The version
  code only goes up. Tags that contain `-anagnost` are from before, and no phone is offered them.
- `CHANGELOG.md` has one `## X.Y.Z (YYYY-MM-DD)` heading per release, newest first, in plain words about
  what a reader sees. Work not released yet goes under `## Unreleased`. TomeVoice's own releases are at
  its foot.
- A release is a tag `vX.Y.Z` with the signed APK of that commit's build.

## Repository map

| Path | What it is |
|---|---|
| `app/lib/` | The Flutter app (package name `tomevoice_spike`), one file per feature. Articles: `article*`, `shared_text`, `formed_text`, `set_apart`, `x_thread`, `video`, `transcript`, `translated_text`, `recordings`, `instapaper`, `quote_files`, `backup_server*`. The rest: `reader_*`, `library_*`, `book_*`, `novel_*`, `ocr*`, `comic_*`, `audiobook*`, `journal*`, `scene*`, `settings_screen.dart` |
| `app/lib/ai/` | TomeVoice's AI companion, on the reader's own key |
| `app/lib/sources/`, `app/lib/dictionary/` | Web-novel sources; dictionaries |
| `app/test/` | Widget and unit tests, run on CI |
| `app/android_overlay/` | All Kotlin and Android resources. There is **no committed `android/`**: CI runs `flutter create` and lays this over it |
| `packages/tomevoice_document/` | Pure Dart: every format, and articles, to one readable model |
| `packages/tomevoice_audio/` | Pure Dart: word gaps, pauses, loudness |
| `docs/` | How it works, privacy, and TomeVoice's design documents |
| `tools/` | `prepare_android.py` (patches the generated Android project), `prepare_local_ai.py` (llama.cpp), `brand/` (the logo and the name), and TomeVoice's own |
| `mobile-qa/` | Emulator flows, run by CI |

`/private/` is git-ignored local notes. It is not part of the project: never commit it or quote it.

## Testing

The development laptop is small. **Do not run full test suites, Flutter or Gradle builds or emulators on
it, and never use WSL.** Verification runs on GitHub Actions, for a push to `main` and by hand:

```bash
gh workflow run build.yml --ref <branch> -f variant=check   # analyse, and all tests
gh workflow run build.yml --ref <branch> -f variant=test    # and the test app's APK
```

The analyser fails on hints too. When CI fails, read the whole failing test and fix every broken
assumption at once. A pubspec change needs its lockfiles made again: `-f relock=true`.

Tests use made-up or public-domain text, never a real site's article. Anything risky on a phone is done in
the test app, `app.tomevoice.test`, which has a library of its own.

## Two builds

The default build has everything. `--dart-define=TV_STORE=play` sets `playBuild`
(`app/lib/store_build.dart`), TomeVoice's build for Google Play, which leaves out what Play does not allow.
We do not publish it, but keep it working, as its tests are in the same suite.

## Writing style (README, changelog, docs, the app)

- Plain words about what the reader sees and does, not features or internals. British spelling.
- Say what does not work as plainly as what does. No invented numbers, no superlatives.
- No emoji. Every animation respects the Animations switch.
- Comments say why, in sentences.
- Real UTF-8 characters in files, not `\u` escapes.

## Licensing

- **GPL-3.0.** Every new dependency must be compatible; `app/pubspec.yaml` notes each one's licence.
- Natural voices come from an audited list; each shows its recordings' licence (docs/06).
- **Left out on purpose:** Coqui XTTS (non-commercial), `edge-tts` (an unsanctioned endpoint), books with
  DRM, any account or server of ours, and an interface in other languages.
- Keys stay on the phone and out of backups. Never commit secrets.
