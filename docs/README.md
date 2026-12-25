# Documentation

- **[How Anagnost works](how-it-works.md)**: each part that is ours, what was tried, what it stands on and
  where it stops.
- **[Privacy](privacy.md)**: what leaves the phone, when, and to whom.
- **[Changelog](../CHANGELOG.md)**: what each version changed.

## TomeVoice's design documents

Anagnost was made from TomeVoice, whose design documents hold for what it took over: the audio, the
voices, the reader, the book formats, the AI companion. They are as TomeVoice wrote them for its 2.17.0
and earlier, with a line here and there where Anagnost differs, and where they speak of releases, the
website, Google Play or plans, those are TomeVoice's.

| # | Document | What it answers |
|---|---|---|
| 01 | [Vision & Scope](01-vision-and-scope.md) | What we are building, for whom, explicitly what we are not building, and where it stands |
| 02 | [Architecture](02-architecture.md) | Layers, the two contracts everything hangs off, the pipeline and scheduler as built, each technology choice (comics, audiobooks, dictionaries, Premium marks among them), where the code is |
| 03 | [Document Pipeline](03-document-pipeline.md) | How every format (`.doc` and DjVu drawn for OCR among them), a web page and a web novel's chapter become one readable and speakable model; OCR; a TXT book's own chapters; replacing a book's file; catalogues; the NovelDokusha import; comics and the reader's own audiobooks |
| 04 | [TTS Engine Contract](04-tts-engine-contract.md) | The phone's voices, natural voices, voices on your own key and a book's own narration; word timings; what was measured on the phone; what is not a voice (audiobooks) |
| 05 | [TTS Controls Spec](05-tts-controls-spec.md) | Every knob as specified, and as built: speed, pitch, word gap, pauses, pronunciation, what is skipped; the audiobook player's controls |
| 06 | [Voice Catalog & Licensing](06-voice-catalog-and-licensing.md) | The natural voices on offer, their recordings' licences, and every library's licence (libarchive and the DjVuLibre ports among them) |
| 07 | [Platform: Android](07-platform-android.md) | Background playback (audiobooks too), the media session and browser, foreground services, battery killers, files and what opens in TomeVoice, size, accessibility, the Play build, launcher icons, steady 60 Hz, widgets |
| 08 | [Platform: Windows](08-platform-windows.md) | **Not started.** The research, kept for if it comes |
| 09 | [Challenges & Solutions](09-challenges-and-solutions.md) | **Every known risk**, its severity, the chosen mitigation, and how it turned out |
| 10 | [Decision Log (ADRs)](10-decisions-adr.md) | Every architectural decision, what superseded it, and what to re-check when upstream changes |
| 11 | [Data Model & Storage](11-data-model-and-storage.md) | The files on the phone, writing safely, places, backups (and what they leave out: voices, dictionaries, audiobooks' audio), secret shelves, tags and series, the journal, your own fonts, comics' and audiobooks' files |
| 12 | [Roadmap & Milestones](12-roadmap-and-milestones.md) | What shipped in each release, where it is published, what is next, the owner's comics decisions, what is not planned, and the known limits |
| 13 | [Testing & QA](13-testing-and-qa.md) | What is tested where, the CI jobs and build variants, the emulator job, reproducible builds and the test app, phone checks, and the audio spike's measurements |
| 14 | [AI Companion](14-ai-companion.md) | Released in 2.0, described as of 2.12.0 (the composer, time limits, Ask again). The nineteen providers and the key ring, what is sent, each book's `memory.db`, building and keeping it up, web-novel chapters for it, answering, Who's who and the graph, AI chat, series |
