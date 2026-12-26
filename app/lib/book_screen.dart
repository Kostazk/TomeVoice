import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:tomevoice_document/tomevoice_document.dart';

import 'ai/memory/memory_db.dart' show MemoryDb;
import 'ai/memory/memory_section.dart';
import 'article_headings.dart';
import 'article_metadata.dart';
import 'article_metadata_section.dart';
import 'article_translation_row.dart';
import 'article_translations.dart';
import 'greek_text.dart';
import 'local_article_model.dart';
import 'book_actions.dart';
import 'book_card.dart';
import 'book_replace.dart';
import 'book_search.dart';
import 'book_tint.dart';
import 'cast.dart';
import 'cast_sheet.dart';
import 'comic_reader.dart' show openComic;
import 'chapter_finder.dart';
import 'export_audio_sheet.dart';
import 'found_via.dart';
import 'fast_scroller.dart';
import 'journal.dart' show JournalStamp, JournalStore;
import 'journal_page.dart';
import 'journal_screen.dart';
import 'library_groups.dart' show groupable;
import 'library_store.dart';
import 'novel_move.dart' show chapterNumberOf;
import 'listening_session.dart' show BackgroundReading;
import 'novel_screen.dart';
import 'ocr_jobs.dart';
import 'ocr_sheet.dart';
import 'organise.dart' show seriesLine, wordsLeft;
import 'organise_sheets.dart';
import 'pdf_look_sheet.dart' show pdfColumnsLabel, showPdfColumns;
import 'saved_screen.dart';
import 'listen_sheet.dart';
import 'prefs.dart';
import 'premium.dart';
import 'reader_screen.dart';
import 'reading_lists_screen.dart' show WhyReadSection;
import 'relayout.dart';
import 'rules_screen.dart';
import 'shared_text.dart' show lookForRecording;
import 'speakers.dart' show Character;
import 'speech_service.dart';
import 'text_chapters_sheet.dart';
import 'stats.dart';
import 'theme.dart';
import 'translated_text.dart' show languageOf, translationLanguages;
import 'ui.dart';
import 'video.dart' show SavedVideo, videoLength;
import 'voices.dart';
import 'skeleton.dart';
import 'rolling_text.dart';

/// A book's own page, the way NovelDokusha shows a novel: cover and facts,
/// its category and voice, Play to continue where you stopped, and every
/// chapter, any of which opens the reader right there.
class BookScreen extends StatefulWidget {
  const BookScreen({super.key, required this.store, required this.entry});

  final LibraryStore store;
  final LibraryEntry entry;

  @override
  State<BookScreen> createState() => _BookScreenState();
}

class _BookScreenState extends State<BookScreen> with WhenShown<BookScreen> {
  late LibraryEntry _entry = widget.entry;

  /// Its file is being replaced (Replace the file): the book going from
  /// the library is not this page closing.
  bool _replacing = false;

  /// When the chapters first showed: those in view then cascade in (see
  /// [Entrance]).
  DateTime? _chaptersAt;
  LibraryIndex? _index;
  ReadingLayout? _layout;
  ReadingCursor _cursor = ReadingCursor.zero;
  Object? _error;
  bool _blurbOpen = false;

  /// Read from a page, or pasted. What a book's page says of a book (its
  /// format, its shelf, a day to finish it by) says nothing about one, so it
  /// is left out; what can still be changed is in the menu.
  late bool _article = _entry.site != null || _store.isPasted(_entry);

  /// The AI companion has notes on it.
  bool _remembered = false;

  /// Who the book's speech tags name, once found (none for a book with no
  /// dialogue, or not in English).
  List<Character> _people = const [];

  /// The list holding the chapters, for the fast scroller beside them.
  final _scroll = ScrollController();
  final _catalog = VoiceCatalog.instance;

  ListeningPrefs get _prefs => ListeningPrefs.loaded ?? ListeningPrefs.memory;
  LibraryStore get _store => widget.store;

  @override
  void initState() {
    super.initState();
    _store.changes.addListener(_refreshEntry);
    _store.placeChanges.addListener(_placeSaved);
    _catalog.addListener(_rebuild);
    ListeningPrefs.revision.addListener(_rebuild);
    ArticleMetadataJobs.instance.addListener(_readSummary);
    ArticleTranslations.instance.addListener(_takeTranslation);
    JournalStore.instance.changes.addListener(_rebuild);
    unawaited(_catalog.ensureLoaded());
    unawaited(_load());
    unawaited(_readSummary());
  }

  @override
  void dispose() {
    _store.changes.removeListener(_refreshEntry);
    _store.placeChanges.removeListener(_placeSaved);
    _catalog.removeListener(_rebuild);
    ListeningPrefs.revision.removeListener(_rebuild);
    ArticleMetadataJobs.instance.removeListener(_readSummary);
    ArticleTranslations.instance.removeListener(_takeTranslation);
    JournalStore.instance.changes.removeListener(_rebuild);
    _scroll.dispose();
    super.dispose();
  }

  void _rebuild() {
    if (mounted) setState(() {});
  }

  /// What was written with the article's summary, for the title suggested in
  /// it (under the article's own).
  ArticleDraft? _summary;

  /// An article's headings, listed on its page (none for any other book).
  List<ArticleHeading> _headings = const [];

  List<ArticleHeading> _headingsOf(ReadingLayout l, LibraryEntry e) => _article
      ? articleHeadings(l, titles: [e.title, if (e.ownTitle != null) e.ownTitle!])
      : const [];

  /// The language an article was written in; and whether another is offered
  /// for it, its reader not seeming to read that one.
  String? _written;
  bool _offersTranslation = false;

  /// Its translation is finished: read by it from now on.
  void _takeTranslation() {
    if (_store.translationOf(_entry.id)?.waits ?? false) whenShown(_loadAgain);
  }

  Future<void> _readSummary() async {
    if (!localArticleBuild) return;
    final got = await ArticleMetadataJobs.instance.read(_store, _entry.id);
    if (mounted && (got?.title != _summary?.title || got?.summary != _summary?.summary)) setState(() => _summary = got);
  }

  bool get _summarised => _summary?.summary.isNotEmpty ?? false;

  /// The page it was read from.
  String? get _address => _layout == null ? null : addressOf(_layout!.book);

  Future<void> _load() async {
    try {
      await takeArticleParts(_store, _entry.id);
      await takeTranslation(_store, _entry.id);
      // The place is read after the layout: loading may re-parse the book and
      // carry the saved place over to the new structure first.
      final layout = await _store.loadLayout(_entry.id);
      final cursor = await _store.cursorFor(_entry.id);
      final idx = await _store.index();
      // The chapters and the description open in once the page is in place,
      // not in the frames of its arrival.
      await arrived();
      if (!mounted) return;
      setState(() {
        _layout = layout;
        _article = isArticleBook(layout.book) || _store.isPasted(_entry);
        _remembered = File(MemoryDb.pathIn(_store.bookDir(_entry.id))).existsSync();
        _headings = _headingsOf(layout, _entry);
        _written = !_article ? null : _store.translationOf(_entry.id)?.from ?? languageOf(layout.book);
        _offersTranslation =
            _written != null && _written != offeredLanguage && !readerReads(_written!, idx, except: _entry.id);
        _cursor = cursor;
        _index = idx;
      });
      if (_article) {
        final translated = _store.translationOf(_entry.id)?.shown ?? false;
        if (Uri.tryParse(_address ?? '') case final address?
            when !translated && (address.isScheme('https') || address.isScheme('http'))) {
          unawaited(lookForRecording(_store, _entry, address));
        }
        // Those an article quotes are not its characters.
        return;
      }
      // Who speaks in it, found off the screen's isolate: the Characters
      // entry appears when anyone does.
      final people = await bookCharacters(_entry.id, layout);
      if (mounted && people.isNotEmpty) setState(() => _people = people);
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  /// A place saved, most often by the reader opened from here, which covers
  /// this page: it catches up when it shows again.
  void _placeSaved() => whenShown(_refreshEntry);

  /// Where the story is, for the journal: the voice's sentence when it
  /// reads this book in the background, else the place.
  JournalStamp _stampNow() {
    final bg = BackgroundReading.current.value;
    if (bg != null && bg.bookId == _entry.id) {
      return stampAt(bg.layout, bg.unit,
          numberOf: (c) => chapterNumberOf(bg.layout.chapterTitle(c))?.floor() ?? c + 1);
    }
    final l = _layout;
    if (l == null || l.isEmpty) return const JournalStamp(at: ReadingCursor.zero, chapter: 0);
    return stampAt(l, l.unitForCursor(_cursor, saved: true));
  }

  Future<void> _refreshEntry() async {
    final idx = await _store.index();
    final fresh = idx.entries.where((e) => e.id == _entry.id).firstOrNull;
    final cursor = await _store.cursorFor(_entry.id);
    if (!mounted) return;
    if (fresh == null) {
      // Its file being replaced: the new book's page takes this one's place
      // (see 'replace'). Popped here, the page under it was replaced
      // instead, and the library was gone from under the reader.
      if (_replacing) return;
      // Removed from the library.
      Navigator.of(context).maybePop();
      return;
    }
    // A scan OCR has read meanwhile is made again: its words, its voice, its
    // chapters are the new book's, not the pages it was; and again once the
    // rest of its pages are read.
    // (addedAt: read again in the same language, all else is the same.)
    final remade = !_splitting &&
        (fresh.scan != _entry.scan ||
            fresh.ocr != _entry.ocr ||
            fresh.ocrLeft != _entry.ocrLeft ||
            (fresh.ocr != null && fresh.addedAt != _entry.addedAt));
    // A PDF read again in other columns from the reader opened from here:
    // its chapters are the new text's once the page shows again. (Read
    // again from here, the page has the new layout already.)
    final columns = fresh.pdfColumns != _entry.pdfColumns && !_splitting;
    // Renamed, or its name undone, while the page was open: the layout the
    // page opened with goes by the name it has now, as Read, Save as audio
    // and the rest take it from here.
    final l = _layout;
    setState(() {
      _entry = fresh;
      _index = idx;
      _cursor = cursor;
      if (l != null) _layout = _store.namedLayout(l, fresh);
    });
    if (remade) {
      await _load();
    } else if (columns || (l != null && !_splitting && _store.isOutdated(_entry.id, l))) {
      // (Outdated: an article's parts named with its summary, too.)
      whenShown(_loadAgain);
    }
  }

  /// The layout loaded again (see [_refreshEntry]): one tear-off, so asked
  /// for twice while covered it is loaded once.
  void _loadAgain() => unawaited(_load());

  String get _language {
    final t = (_layout?.book.metadata.language ?? _entry.language ?? 'en').toLowerCase();
    final p = t.split(RegExp('[-_]')).first;
    return p.length >= 2 ? p : 'en';
  }

  int get _currentChapter {
    final l = _layout;
    if (l == null || l.isEmpty) return 0;
    return l.chapterOfUnit(l.unitForCursor(_cursor, saved: true));
  }

  /// A comic: its words are its pictures', read only as it is listened to.
  bool get _comic => _entry.source == SourceKind.comic;

  /// Set while a book is being opened: a second tap does nothing.
  bool _opening = false;

  /// With [go], the place moves to what was picked, not only the page.
  Future<void> _read({required bool play, int? chapter, int? unit, bool go = false}) async {
    final l = _layout;
    if (l == null || _opening) return;
    _opening = true;
    try {
      await _open(l, play: play, chapter: chapter, unit: unit, go: go);
    } finally {
      _opening = false;
    }
  }

  /// Opened at [at] (a place Talk cited, from the memory graph): back to
  /// this page first, then the book looking at it.
  void _readAt(ReadingCursor at) {
    final l = _layout;
    final here = ModalRoute.of(context);
    if (l == null || here == null) return;
    Navigator.of(context).popUntil((r) => r == here);
    unawaited(_open(l, play: false, at: at));
  }

  Future<void> _open(ReadingLayout l,
      {required bool play, int? chapter, int? unit, ReadingCursor? at, bool go = false}) async {
    // A comic: its pages, in its own reader, at its page.
    if (_entry.source == SourceKind.comic) {
      await openComic(context, _store, _entry, autoplay: play);
      await _refreshEntry();
      return;
    }
    final cursor = await _store.cursorFor(_entry.id);
    // A chapter or a sentence picked is looked at; the place stays (see
    // ReaderScreen.lookAt). Play on it reads from there. An article's
    // chapter is gone to: it is short, and picked to be read. A finished one
    // stays finished.
    final look = at ??
        (l.isEmpty
            ? null
            : unit != null
                ? cursorOf(l.units[unit.clamp(0, l.units.length - 1)])
                : chapter != null
                    ? cursorOf(l.units[l.chapterFirstUnit[chapter]])
                    : null);
    if (!mounted) return;
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => BookTint(
        bookId: _entry.id,
        cover: _entry.shownCover,
        // A PDF whose text is its own opens through BookLoader, as from the
        // library: its Read settings can read it again in other columns,
        // and the reader is built anew on the new text.
        child: _entry.columnsCanChange
            ? BookLoader(store: _store, entry: _entry, autoplay: play, layout: l, lookAt: look)
            : ReaderScreen(
                layout: l,
                store: _store,
                initialCursor: cursor,
                lookAt: look,
                goThere: look != null && !_entry.finished && (go || (chapter != null && isArticleBook(l.book))),
                autoplay: play,
                bookDir: _store.bookDir(_entry.id),
                sourcePath: _entry.sourcePath,
                scanned: _entry.scan || _entry.ocr != null,
              ),
      ),
    ));
    await _refreshEntry();
  }

  ListenController get _listen => ListenController(
        prefs: _prefs,
        language: _language,
        bookId: _entry.id,
        bookTitle: _entry.title,
        article: _article,
        onChanged: ({required bool restart}) => _rebuild(),
        onPreview: _preview,
        narration: _layout?.book.narration != null,
        recording: _store.recordingOf(_entry.id),
      );

  Future<void> _preview(String voiceName) async {
    final l = _layout;
    var text = 'This is how I will sound reading ${_entry.title}.';
    if (l != null && !l.isEmpty) {
      final u = l.unitForCursor(_cursor, saved: true);
      final first = l.units[u].text;
      if (first.length >= 30) text = first.length > 200 ? '${first.substring(0, 200)}…' : first;
    }
    try {
      await speakSample(
        voiceName: voiceName,
        text: text,
        settings: _prefs.settingsFor(voiceName, book: _entry.id, language: _language),
        engineId: _prefs.engineId ?? _catalog.engineId,
      );
    } on Object catch (e) {
      debugPrint('Voice sample failed: $e');
      if (mounted) showSnack(context, 'That voice could not play a sample. Try another.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = _layout;
    final e = _entry;
    final idx = _index;
    final category =
        idx?.categories.where((c) => c.id == e.categoryIn(idx.categories, idx.defaultCategory)).firstOrNull;
    final chapters = l == null ? const <int>[] : [for (var c = 0; c < l.chapters.length; c++) c];
    final headings = _headings;
    if (l != null) _chaptersAt ??= DateTime.now();
    final list = l == null
        ? null
        : ChapterList(
            layout: l,
            chapters: chapters,
            current: e.progress > 0 ? _currentChapter : -1,
            onPick: (c) => _read(play: false, chapter: c),
          );
    final size = MediaQuery.sizeOf(context);
    final wide = size.width > size.height && size.width >= 720 && !_article;
    final bottomGap = SliverToBoxAdapter(child: SizedBox(height: Gap.xxl + MediaQuery.viewPaddingOf(context).bottom));
    Widget fast(Widget list, {double top = 0}) => FastScroller(
          controller: _scroll,
          top: top,
          bottom: Gap.m + MediaQuery.viewPaddingOf(context).bottom,
          labelAt: (f) => l == null || chapters.isEmpty
              ? null
              : l.chapterTitle(chapters[(f * (chapters.length - 1)).round()]),
          child: list,
        );
    final info = <Widget>[
      PinnedBar(child: _topBar(context)),
      SliverPadding(
        padding: const EdgeInsets.fromLTRB(Gap.page, Gap.s, Gap.page, 0),
        sliver: SliverToBoxAdapter(child: _article ? _articleHero(context) : _hero(context, category)),
      ),
      SliverPadding(
        padding: const EdgeInsets.fromLTRB(Gap.page, Gap.xl, Gap.page, 0),
        sliver: SliverToBoxAdapter(child: _actions(context)),
      ),
      // An article's says only where it is from, which is under its title.
      if (!_article) SliverPadding(
        padding: const EdgeInsets.fromLTRB(Gap.page, 0, Gap.page, 0),
        sliver: SliverToBoxAdapter(
          child: growIn(
            context,
            l?.book.metadata.description == null
                ? null
                : Padding(
                    padding: const EdgeInsets.only(top: Gap.xl),
                    child: _blurb(context, l!.book.metadata.description!),
                  ),
          ),
        ),
      ),
      if (!_article) SliverPadding(
        padding: const EdgeInsets.fromLTRB(Gap.page, Gap.xl, Gap.page, 0),
        sliver: SliverToBoxAdapter(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // A scan not read yet has no voice to pick: OCR first.
              if (e.scan) _scanRow(context) else _voice(context),
              // Pages left for OCR, or OCR reading the book from its menu.
              if (!e.scan)
                ListenableBuilder(
                  listenable: OcrJobs.instance,
                  builder: (context, _) => e.ocrLeft > 0 || OcrJobs.instance.jobs.any((j) => j.id == e.id)
                      ? Padding(padding: const EdgeInsets.only(top: Gap.s), child: _scanRow(context))
                      : const SizedBox.shrink(),
                ),
              growIn(
                context,
                _people.isEmpty
                    ? null
                    : Padding(padding: const EdgeInsets.only(top: Gap.s), child: _characters(context)),
              ),
              // A TXT file's chapters are only what TomeVoice could find in
              // it: its reader can say where they start.
              if (e.source == SourceKind.text)
                Padding(padding: const EdgeInsets.only(top: Gap.s), child: _textChapters(context)),
              // A PDF's columns are what TomeVoice found on its pages: its
              // reader can say one or two. Not a scan's, whose text OCR read.
              if (e.columnsCanChange)
                Padding(padding: const EdgeInsets.only(top: Gap.s), child: _pdfColumns(context)),
            ],
          ),
        ),
      ),
      SliverPadding(
        padding: const EdgeInsets.symmetric(horizontal: Gap.page),
        sliver: SliverToBoxAdapter(child: WhyReadSection(store: _store, entry: e)),
      ),
      if (localArticleBuild && l != null && !l.isEmpty &&
          (e.source == SourceKind.html || e.source == SourceKind.text || e.source == SourceKind.markdown ||
              // An article kept with its pictures is an EPUB.
              isArticleBook(l.book)))
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: Gap.page),
          sliver: SliverToBoxAdapter(child: ArticleMetadataSection(store: _store, entry: e)),
        ),
      if (headings.isNotEmpty)
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(Gap.page, Gap.xl, Gap.page, 0),
          sliver: SliverToBoxAdapter(
            child: ArticleHeadingsSection(
              headings: headings,
              at: l == null || e.progress <= 0 || e.finished ? null : l.unitForCursor(_cursor, saved: true),
              onPick: (unit) => _read(play: false, unit: unit, go: true),
            ),
          ),
        ),
      SliverPadding(
        padding: const EdgeInsets.fromLTRB(Gap.page, Gap.xl, Gap.page, 0),
        sliver: SliverToBoxAdapter(child: BookSavedSection(store: _store, entry: _entry)),
      ),
      // On an article's page, once there is something in it: Write in the
      // journal is in the menu.
      if (!_article || JournalStore.instance.forBook(e.id).isNotEmpty) SliverPadding(
        padding: const EdgeInsets.fromLTRB(Gap.page, Gap.xl, Gap.page, 0),
        sliver: SliverToBoxAdapter(
          child: BookJournalSection(
            bookId: _entry.id,
            bookTitle: _entry.title,
            stampNow: _stampNow,
            chapters: () => _layout == null ? const [] : journalChaptersOf(_layout!),
            onSeeAll: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => BookJournalScreen(
                  store: _store,
                  bookId: _entry.id,
                  bookTitle: _entry.title,
                  stampNow: _stampNow,
                  chapters: () => _layout == null ? const [] : journalChaptersOf(_layout!),
                ),
              ),
            ),
          ),
        ),
      ),
      if (!e.scan && !_comic && (!_article || _remembered))
      SliverPadding(
        padding: const EdgeInsets.fromLTRB(Gap.page, Gap.xl, Gap.page, 0),
        sliver: SliverToBoxAdapter(
          child: BookMemorySection(
            bookId: _entry.id,
            bookTitle: _entry.title,
            secret: _store.isSecret(_entry.id),
            onRead: _readAt,
          ),
        ),
      ),
    ];
    // A comic has pages, not chapters: how many, and no list (its reader
    // has them all, with its slider).
    final pageCount = _comic ? l?.book.sections.firstOrNull?.blocks.length : null;
    final problem = SliverPadding(
      padding: const EdgeInsets.all(Gap.page),
      sliver: SliverToBoxAdapter(child: Text('$_error', style: Skin.label(context, size: 14))),
    );
    // An article's chapters are its headings, listed above; one with none
    // has nothing to list.
    final chapterList = _article
        ? <Widget>[if (_error != null) problem]
        : _comic
        ? <Widget>[
            if (pageCount != null)
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(Gap.page, Gap.xxl, Gap.page, Gap.s),
                sliver: SliverToBoxAdapter(
                  child: SectionTitle('Pages', note: '$pageCount ${pageCount == 1 ? 'page' : 'pages'}'),
                ),
              ),
          ]
        : <Widget>[
      SliverPadding(
        padding: const EdgeInsets.fromLTRB(Gap.page, Gap.xxl, Gap.page, Gap.s),
        sliver: SliverToBoxAdapter(
          child: SectionTitle(
            'Chapters',
            note: l == null ? null : '${l.chapters.length} ${l.chapters.length == 1 ? 'chapter' : 'chapters'}',
          ),
        ),
      ),
      if (_error != null)
        problem
      else if (list == null)
        // The chapters' shape while they are read from the book.
        const SliverToBoxAdapter(child: Skeleton.rows(count: 8, leading: 0))
      else
        // The chapters in view cascade in, one a beat after another.
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: Gap.xs),
          sliver: SliverFixedExtentList(
            itemExtent: 56,
            delegate: SliverChildBuilderDelegate(
              childCount: chapters.length,
              (context, i) => Entrance(index: i, since: _chaptersAt, child: list.chapterRow(context, chapters[i])),
            ),
          ),
        ),
    ];
    return shownGate(Scaffold(
      body: Ground(
        child: SafeArea(
          bottom: false,
          // Landscape on a phone: details beside the chapters, each scrolling
          // on its own, instead of one long column of which little shows.
          child: wide
              ? Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: 420,
                      child: CustomScrollView(slivers: [...info, bottomGap]),
                    ),
                    Expanded(child: fast(CustomScrollView(controller: _scroll, slivers: [...chapterList, bottomGap]))),
                  ],
                )
              : fast(CustomScrollView(controller: _scroll, slivers: [...info, ...chapterList, bottomGap]),
                  top: PinnedBar.height),
        ),
      ),
    ));
  }

  /// Find a chapter by its number or words from its title, and read it.
  Future<void> _findChapter() async {
    final l = _layout;
    if (l == null || l.isEmpty) return;
    final picked = await showChapterFinder(
      context,
      titles: [for (var c = 0; c < l.chapters.length; c++) l.chapterTitle(c)],
      current: _currentChapter,
      heading: 'Find a chapter',
      autofocus: true,
    );
    if (picked != null && mounted) await _read(play: false, chapter: picked);
  }

  /// Find a line or a quote remembered, anywhere in the book, and read from it.
  Future<void> _findPassage() async {
    final l = _layout;
    if (l == null || l.isEmpty) return;
    await showBookSearch(
      context,
      layout: l,
      chapter: 0,
      wholeBook: true,
      onPick: (hits, i, _) => _read(play: false, unit: hits[i].unit),
    );
  }

  /// The article asked for again at [address], where it came from.
  Future<void> _getAgain(Uri address) => _replaceWith(() => getArticleAgain(context, _store, _entry, address));

  /// What [change] makes this into, on a page of its own in this one's place;
  /// nothing when it makes nothing.
  Future<void> _replaceWith(Future<LibraryEntry?> Function() change) async {
    if (_replacing) return;
    final nav = Navigator.of(context);
    _replacing = true;
    LibraryEntry? fresh;
    try {
      fresh = await change();
    } finally {
      // Replaced, this page is going: it stays out of the way until it has (a
      // check of the library still under way must not pop the new book's page).
      if (fresh == null) _replacing = false;
    }
    // The book is another now: its page, in this one's place.
    if (fresh case final now? when mounted) {
      unawaited(nav.pushReplacement(MaterialPageRoute<void>(builder: (_) => BookScreen(store: _store, entry: now))));
    }
  }

  Widget _topBar(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(Gap.m, Gap.s, Gap.m, 0),
        child: Row(
          children: [
            RoundButton(
              icon: Icons.arrow_back_rounded,
              tooltip: 'Back',
              onTap: () => Navigator.of(context).maybePop(),
            ),
            const Spacer(),
            if (_layout?.isEmpty == false && !_article) ...[
              RoundButton(icon: Icons.search_rounded, tooltip: 'Find a chapter', onTap: _findChapter),
              const SizedBox(width: Gap.s),
            ],
            PopupMenuButton<String>(
              popUpAnimationStyle: sheetMotion(context),
              tooltip: _article ? 'Article options' : 'Book options',
              position: PopupMenuPosition.under,
              onSelected: (v) async {
                switch (v) {
                  case 'original':
                    if (_address case final address?) await openOriginal(context, address);
                  case 'chapters':
                    await _changeChapters();
                  case 'summarise':
                    unawaited(ArticleMetadataJobs.instance.summarise(_store, _entry));
                  case 'translate-en':
                    await translateArticle(context, _store, _entry, 'en');
                  case 'translate-el':
                    await translateArticle(context, _store, _entry, 'el');
                  case 'passage':
                    await _findPassage();
                  case 'audio':
                    final l = _layout;
                    if (l == null) break;
                    await showSaveAsAudio(
                      context,
                      layout: l,
                      bookId: _entry.id,
                      title: _entry.title,
                      author: _entry.authorLine,
                      cover: _entry.shownCover,
                      chapter: _currentChapter,
                      preferBook: true,
                      secret: _store.isSecret(_entry.id),
                    );
                  case 'ocr':
                    // A scan not read yet, or its pages left, as its row asks.
                    await askForOcr(context, _store, _entry, again: !_entry.scan && _entry.ocrLeft == 0);
                  case 'ownWords':
                    await _useOwnWords();
                  case 'rules':
                    await Navigator.of(context).push(MaterialPageRoute<void>(
                      builder: (_) => RulesScreen(
                        bookTitles: {for (final e in _index?.entries ?? const <LibraryEntry>[]) e.id: e.title},
                        bookId: _entry.id,
                        bookTitle: _entry.title,
                        article: _article,
                      ),
                    ));
                  case 'journal':
                    await openJournal(context, bookId: _entry.id, bookTitle: _entry.title, stampNow: _stampNow);
                  case 'via':
                    await _askVia();
                  case 'recording':
                    await _store.recordingOf(_entry.id)?.remove();
                    // Not wanted: or it would come again with the next Play.
                    if (_listen.voiceName case final voice?) _listen.chooseVoice(voice);
                    if (context.mounted) {
                      showSnack(context, 'The recording is off the phone. A voice reads the article.');
                    }
                  case 'cover':
                    await changeCover(context, _store, _entry);
                  case 'rename':
                    await renameBook(context, _store, _entry);
                  case 'replace':
                    await _replaceWith(() => askReplaceBookFile(context, _store, _entry));
                  case 'again':
                    if (Uri.tryParse(_address ?? '') case final address? when _address != null) await _getAgain(address);
                  case 'move':
                    await moveBook(context, _store, _entry);
                  case 'group':
                    if (await changeGroup(context, _store, _entry)) await _refreshEntry();
                  case 'organise':
                    await editTagsAndSeries(context, _store, _entry);
                  case 'anthology':
                    await _store.setAnthology({_entry.id}, !_entry.anthology);
                    await _refreshEntry();
                  case 'restart':
                    // One tap from the menu: the place it had is one tap away.
                    final was = _entry;
                    // The book's own place file, which a re-read book's place
                    // reaches first.
                    final place = await _store.cursorFor(was.id);
                    await _store.saveCursor(_entry.id, ReadingCursor.zero, 0);
                    await _refreshEntry();
                    if (!context.mounted) break;
                    // Long enough to reach: the place is otherwise gone.
                    showSnack(context, 'Back to the beginning.', long: true, actionLabel: 'Undo', onAction: () async {
                      await _store.saveCursor(was.id, place, was.progress, where: was.where);
                      await _refreshEntry();
                    });
                  case 'remove':
                    final nav = Navigator.of(context);
                    if (await removeBook(context, _store, _entry)) await nav.maybePop();
                }
              },
              itemBuilder: (_) => [
                if (_address != null) const PopupMenuItem(value: 'original', child: Text('Open the original')),
                if (_article && _address != null && !_store.isPasted(_entry))
                  PopupMenuItem(
                    value: 'again',
                    child: Text(_entry.onlyWatched && _entry.video!.wordsAt != null ? 'Get its words' : 'Get it again from the site'),
                  ),
                if (_layout?.isEmpty == false && !_comic) const PopupMenuItem(value: 'passage', child: Text('Find a passage')),
                if (_layout?.isEmpty == false && !_entry.scan && !_comic)
                  const PopupMenuItem(value: 'audio', child: Text('Save as audio…')),
                // Any PDF: the words inside one can be wrong (an old font, a
                // poor scan's own text) where its pages look right.
                if (_entry.source == SourceKind.pdf && !_splitting)
                  PopupMenuItem(
                    value: 'ocr',
                    child: Text(_entry.ocr != null && _entry.ocrLeft == 0 ? 'Read with OCR again…' : 'Read with OCR…'),
                  ),
                if (_entry.ocrOver && !_splitting)
                  const PopupMenuItem(value: 'ownWords', child: Text('Use the PDF’s own words')),
                // On a book's page, each has its own row.
                if (_article) ...[
                  if (_entry.source == SourceKind.text && !_splitting)
                    const PopupMenuItem(value: 'chapters', child: Text('Chapters…')),
                  if (localArticleBuild && LocalArticleModel.summaries.ready && !_summarised)
                    const PopupMenuItem(value: 'summarise', child: Text('Summarise')),
                  if (_written != null && !ArticleTranslations.instance.isTranslating(_entry.id))
                    for (final to in translationLanguages)
                      // The one it has is on the page itself.
                      if (to != _written && !(_store.translationOf(_entry.id)?.to == to && _store.hasTranslation(_entry.id, to)))
                        PopupMenuItem(value: 'translate-$to', child: Text('Translate into ${languageName(to)}')),
                  const PopupMenuItem(value: 'via', child: Text('Found via…')),
                  if (_store.recordingOf(_entry.id)?.here ?? false)
                    const PopupMenuItem(value: 'recording', child: Text('Remove the recording')),
                ],
                const PopupMenuItem(value: 'rules', child: Text('Reading rules')),
                const PopupMenuItem(value: 'cover', child: Text('Change cover')),
                const PopupMenuItem(value: 'rename', child: Text('Rename…')),
                // A file's book only: a web novel's chapters are the site's.
                if (!_entry.isWeb && !_comic && !_article && _entry.sourcePath.isNotEmpty)
                  const PopupMenuItem(value: 'replace', child: Text('Replace the file…')),
                if ((ListeningPrefs.loaded ?? ListeningPrefs.memory).byProgress && groupable(_entry))
                  const PopupMenuItem(value: 'group', child: Text('Change its group…')),
                const PopupMenuItem(value: 'move', child: Text('Move to…')),
                const PopupMenuItem(value: 'organise', child: Text('Tags and series…')),
                if (_entry.finished || _entry.anthology)
                  PopupMenuItem(
                    value: 'anthology',
                    child: Text(_entry.anthology ? 'Remove from anthology' : 'Add to anthology'),
                  ),
                const PopupMenuItem(value: 'journal', child: Text('Write in the journal')),
                if (_entry.progress > 0)
                  const PopupMenuItem(value: 'restart', child: Text('Start from the beginning')),
                const PopupMenuItem(value: 'remove', child: Text('Remove from library')),
              ],
              child: const IgnorePointer(child: RoundButton(icon: Icons.more_vert_rounded)),
            ),
          ],
        ),
      );

  /// An article's title, whole, with who wrote it, where, and its tags. Its
  /// picture stands beside them; one with none would only show its title
  /// again, small.
  Widget _articleHero(BuildContext context) {
    final e = _entry;
    final roomy = MediaQuery.sizeOf(context).width >= 480;
    final from = _layout == null ? e.site : sourceLineOf(_layout!.book, site: e.site);
    final address = _address;
    final title = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(e.title, style: Skin.title(context, size: roomy ? 27 : 24).copyWith(height: 1.15)),
        if (ArticleMetadataJobs.subtitleOf(e, _summary) case final subtitle?) ...[
          const SizedBox(height: 6),
          Text(subtitle,
              style: Skin.ui(size: 15.5, weight: FontWeight.w500, color: Skin.inkSoftOn(context)).copyWith(height: 1.3)),
        ],
      ],
    );
    final about = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (e.authorLine.isNotEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Text(e.authorLine, maxLines: 2, overflow: TextOverflow.ellipsis, style: Skin.label(context, size: 15)),
          ),
        if (from != null)
          address == null
              ? Text(from, style: Skin.label(context, size: 14))
              : Tooltip(
                  message: 'Open the original',
                  child: _detail(
                    context,
                    icon: Icons.public_rounded,
                    label: from,
                    onTap: () => unawaited(openOriginal(context, address)),
                    more: Icons.open_in_new_rounded,
                  ),
                ),
        if (_written case final language?)
          ArticleTranslationRow(store: _store, entry: e, language: language, offer: _offersTranslation),
        if (_store.recordingOf(e.id) case final recording?)
          ListenableBuilder(
            listenable: recording,
            builder: (context, _) => _detail(
              context,
              icon: Icons.headphones_rounded,
              label: recording.fetching || (recording.problem != null && !recording.waitsForWifi)
                  ? recordingLine(recording)
                  : [
                      _listen.narrated ? recordingTitle : 'Has a recording',
                      if (recording.about.seconds case final s?) '${math.max(1, (s / 60).round())} min',
                    ].join(' · '),
              onTap: () => showVoicePicker(context, _listen),
              more: Icons.chevron_right_rounded,
            ),
          ),
        if (_store.foundVia(e.id) case final via?)
          _detail(
            context,
            icon: Icons.forum_outlined,
            label: 'Found via ${via.name}',
            onTap: () => unawaited(via.url == null ? _askVia() : openOriginal(context, '${via.url}')),
            more: via.url == null ? Icons.edit_outlined : Icons.open_in_new_rounded,
          ),
        if (e.tags.isNotEmpty)
          _detail(
            context,
            icon: Icons.sell_outlined,
            label: e.tags.join(' · '),
            onTap: () => editTagsAndSeries(context, _store, _entry),
          ),
        if (e.seriesName != null)
          _detail(
            context,
            icon: Icons.collections_bookmark_outlined,
            label: seriesLine(e),
            onTap: _showSeries,
            more: Icons.chevron_right_rounded,
          ),
      ],
    );
    final picture = e.shownCover == null
        ? null
        : GestureDetector(
            onTap: () => changeCover(context, _store, _entry),
            child: CoverHero(entry: e, child: BookCover(entry: e, width: roomy ? 112 : 84)),
          );
    const gap = SizedBox(height: Gap.m);
    if (picture == null) {
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [title, gap, about]);
    }
    // Beside the picture on a narrow screen, a title was cut short.
    return roomy
        ? Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              picture,
              const SizedBox(width: Gap.l),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [title, gap, about])),
            ],
          )
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(children: [picture, const SizedBox(width: Gap.l), Expanded(child: about)]),
              const SizedBox(height: Gap.l),
              title,
            ],
          );
  }

  Widget _hero(BuildContext context, Category? category) {
    final e = _entry;
    final facts = [
      e.formatLabel,
      if (e.language != null) languageName(e.language!),
      if (e.wordCount > 0) listenLength(e.wordCount, speed: _prefs.speedFor(e.id, language: _language)),
    ];
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        GestureDetector(
          onTap: () => changeCover(context, _store, _entry),
          child: CoverHero(entry: e, child: BookCover(entry: e, width: 112)),
        ),
        const SizedBox(width: Gap.l),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(e.title,
                  maxLines: 8,
                  overflow: TextOverflow.ellipsis,
                  style: Skin.title(context, size: e.title.length > 60 ? 21 : 25).copyWith(height: 1.12)),
              if (ArticleMetadataJobs.subtitleOf(e, _summary) case final subtitle?) ...[
                const SizedBox(height: Gap.xs),
                Text(subtitle,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: Skin.ui(size: 15.5, weight: FontWeight.w500, color: Skin.inkOn(context)).copyWith(height: 1.3)),
              ],
              if (e.authorLine.isNotEmpty) ...[
                const SizedBox(height: Gap.xs),
                Text(e.authorLine,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Skin.label(context, size: 15)),
              ],
              const SizedBox(height: Gap.m),
              Wrap(spacing: 5, runSpacing: 5, children: [for (final f in facts) TagChip(f)]),
              // A scan whose words OCR read (ocr.dart).
              if (e.ocr != null) ...[
                const SizedBox(height: Gap.s),
                Text('Read by OCR: may contain errors', style: Skin.label(context, size: 13)),
              ],
              if (category != null) ...[
                const SizedBox(height: Gap.m),
                _detail(
                  context,
                  icon: Icons.folder_outlined,
                  label: category.name,
                  onTap: () => moveBook(context, _store, _entry),
                ),
              ],
              // Its series, in order, a tap away; and its tags.
              if (e.seriesName != null)
                _detail(
                  context,
                  icon: Icons.collections_bookmark_outlined,
                  label: seriesLine(e),
                  onTap: _showSeries,
                  more: Icons.chevron_right_rounded,
                ),
              _detail(
                context,
                icon: Icons.sell_outlined,
                label: e.tags.isEmpty ? 'Add tags' : e.tags.join(' · '),
                faint: e.tags.isEmpty,
                onTap: () => editTagsAndSeries(context, _store, _entry),
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// One quiet line of the book's details under its facts: its shelf, its
  /// series, its tags, each opening what changes it.
  Widget _detail(
    BuildContext context, {
    required IconData icon,
    required String label,
    required VoidCallback onTap,
    IconData more = Icons.arrow_drop_down_rounded,
    bool faint = false,
  }) {
    final color = faint ? Skin.inkFaintOn(context) : Skin.inkSoftOn(context);
    return InkWell(
      borderRadius: BorderRadius.circular(Radii.pill),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: Gap.xs),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 18, color: color),
            const SizedBox(width: 6),
            Flexible(
              child: Text(label,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Skin.ui(size: 14, weight: FontWeight.w600, color: color)),
            ),
            if (more == Icons.open_in_new_rounded) const SizedBox(width: 5),
            Icon(more, size: more == Icons.open_in_new_rounded ? 16 : null, color: color),
          ],
        ),
      ),
    );
  }

  /// Where this article was found, as its reader puts it.
  Future<void> _askVia() async {
    final via = _store.foundVia(_entry.id);
    final said = await showDialog<String>(
      context: context,
      animationStyle: sheetMotion(context),
      builder: (_) => _ViaDialog(via: via),
    );
    if (said == null) return;
    await _store.noteFoundVia(_entry.id, FoundVia.of(said));
    if (mounted) setState(() {});
  }

  /// The book's series in its order; another of them opens its own page.
  Future<void> _showSeries() async {
    final name = _entry.seriesName;
    if (name == null) return;
    final books = (await _store.index()).entries;
    if (!mounted) return;
    final picked = await showSeriesBooks(context, name: name, books: books, current: _entry.id);
    if (picked == null || picked.id == _entry.id || !mounted) return;
    if (picked.isAudiobook) {
      await openBook(context, _store, picked);
      return;
    }
    if (picked.isWeb) {
      await NovelScreen.openEntry(context, _store, picked);
      return;
    }
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => BookTint(
        bookId: picked.id,
        cover: picked.shownCover,
        child: BookScreen(store: _store, entry: picked),
      ),
    ));
  }

  Widget _actions(BuildContext context) {
    final e = _entry;
    final started = e.progress > 0 && !e.finished;
    final speed = _prefs.speedFor(e.id, language: _language);
    final words = wordsLeft(e);
    final video = e.video;
    final watched = e.onlyWatched;
    final left = watched
        ? videoLength(video!.seconds)
        : e.wordCount == 0 ? '' : _article ? tileTime(words, speed: speed) : listenLength(words, speed: speed);
    final line = !_article
        ? [progressLine(e), if (left.isNotEmpty && !e.finished) '$left left'].join(' · ')
        // An article's bar says how far.
        : e.finished
            ? 'Finished'
            : started && left.isNotEmpty && !watched
                ? '$left left'
                : left;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (e.progress > 0) ...[
          Progress(e.progress, height: 4),
          const SizedBox(height: 6),
        ],
        if (e.progress > 0 || (_article && line.isNotEmpty)) ...[
          // Its figures roll as they change (the voice reading on in the
          // background).
          RollingText(
            inCapitals(line),
            style: Skin.meta(context, size: 10.5),
          ),
          const SizedBox(height: Gap.l),
        ],
        Row(
          children: [
            Expanded(
              flex: 3,
              child: FilledButton.icon(
                // A scan's Listen: OCR, which it needs first.
                onPressed: _layout == null
                    ? null
                    : watched
                        ? () => unawaited(watchVideo(context, _store, _entry))
                        : e.scan
                            ? () => unawaited(askForOcr(context, _store, _entry))
                            : () => _read(play: true),
                icon: Icon(watched ? Icons.smart_display_rounded : Icons.play_arrow_rounded, size: watched ? 22 : 26),
                label: Text(watched
                    ? (e.finished ? 'Watch again' : 'Watch')
                    : started
                        ? 'Continue'
                        : (e.finished ? 'Listen again' : 'Listen')),
              ),
            ),
            const SizedBox(width: Gap.m),
            Expanded(
              flex: 2,
              child: OutlinedButton.icon(
                onPressed: _layout == null ? null : () => _read(play: false),
                icon: const Icon(Icons.menu_book_rounded, size: 20),
                label: const Text('Read'),
              ),
            ),
          ],
        ),
        if (video != null) _videoActions(context, video),
        // A day to finish by is for a book.
        if (!e.finished && e.wordCount > 0 && (!_article || StatsStore.instance.finishBy[e.id] != null))
          ValueListenableBuilder<int>(
            valueListenable: StatsStore.instance.changes,
            builder: (context, _, __) => _finishBy(context),
          ),
      ],
    );
  }

  /// What else can be done with a video: watched where it plays, once its
  /// words are what the big button reads; its words had, when it has captions;
  /// and said to be finished, as watching it elsewhere tells the app nothing.
  Widget _videoActions(BuildContext context, SavedVideo video) {
    final e = _entry;
    final long = videoLength(video.seconds);
    final some = [
      if (video.words)
        TextButton.icon(
          onPressed: () => unawaited(watchVideo(context, _store, e)),
          icon: const Icon(Icons.smart_display_outlined, size: 18),
          label: Text(['Watch on ${e.site ?? video.url.host}', if (long.isNotEmpty) long].join(' · ')),
        )
      else if (video.wordsAt != null)
        TextButton.icon(
          onPressed: _replacing ? null : () => unawaited(_getAgain(video.url)),
          icon: const Icon(Icons.subject_rounded, size: 18),
          label: const Text('Get its words'),
        ),
      if (!video.words && video.begun && !e.finished)
        TextButton.icon(
          onPressed: () async {
            await _store.markFinished({e.id});
            await _refreshEntry();
          },
          icon: const Icon(Icons.check_rounded, size: 18),
          label: const Text('Mark as finished'),
        ),
    ];
    if (some.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: Gap.s),
      child: Wrap(alignment: WrapAlignment.center, spacing: Gap.s, children: some),
    );
  }

  /// A day to finish the book by, and what that asks of each day: the
  /// words left at the reader's own listening pace (words heard a minute,
  /// measured), shared over the days to it.
  Widget _finishBy(BuildContext context) {
    final e = _entry;
    final stats = StatsStore.instance;
    final by = stats.finishBy[e.id];
    Future<void> pick() async {
      final now = DateTime.now();
      final shown = by == null ? now.add(const Duration(days: 30)) : dayOf(by);
      final day = await showDatePicker(
        context: context,
        firstDate: now,
        lastDate: now.add(const Duration(days: 730)),
        initialDate: shown.isBefore(now) ? now : shown,
        helpText: 'Finish by',
      );
      if (day != null) await stats.setFinishBy(e.id, day);
    }

    if (by == null) {
      return Padding(
        padding: const EdgeInsets.only(top: Gap.s),
        child: Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: () => unawaited(pick()),
            icon: const Icon(Icons.flag_outlined, size: 18),
            label: const Text('Set a day to finish by'),
          ),
        ),
      );
    }
    final measured = stats.wordsPerMinute();
    final wpm = measured ?? 165 * _prefs.speedFor(e.id, language: _language);
    final wordsLeft = (e.wordCount * (1 - e.progress)).round();
    final plan = finishPlan(wordsLeft: wordsLeft, by: dayOf(by), wpm: wpm);
    final today = stats.minutesToday(e.id);
    final date = dayOf(by);
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    final when = '${date.day} ${months[date.month - 1]}';
    final String line;
    final String detail;
    if (plan == null) {
      line = 'The day to finish by, $when, has passed';
      detail = 'Pick another, or take it off.';
    } else {
      line = 'Finish by $when: about ${plan.minutesPerDay} min a day';
      final pace = measured != null ? 'at your own pace, ${measured.round()} words a minute' : 'at about ${wpm.round()} words a minute';
      final left = plan.daysLeft == 1 ? 'today is the last day' : '${plan.daysLeft} days left';
      detail = today >= plan.minutesPerDay
          ? "Today's done ($today min) · $left"
          : '$today of ${plan.minutesPerDay} min today · $left · $pace';
    }
    return Padding(
      padding: const EdgeInsets.only(top: Gap.m),
      child: Material(
        color: Skin.capsuleOn(context),
        shape: Skin.cardShape(context, Radii.row),
        child: InkWell(
          customBorder: Skin.cardShape(context, Radii.row),
          onTap: () => unawaited(pick()),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(Gap.l, Gap.m, Gap.s, Gap.m),
            child: Row(
              children: [
                Icon(plan != null && today >= plan.minutesPerDay ? Icons.flag_rounded : Icons.flag_outlined,
                    size: 20, color: Skin.accentInkOf(context)),
                const SizedBox(width: Gap.m),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(line, style: Skin.label(context, size: 14.5, color: Skin.inkOn(context))),
                      const SizedBox(height: 2),
                      Text(detail, style: Skin.meta(context, size: 10.5)),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'No day to finish by',
                  onPressed: () => unawaited(stats.setFinishBy(e.id, null)),
                  icon: const Icon(Icons.close_rounded, size: 18),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _blurb(BuildContext context, String text) => GestureDetector(
        onTap: () => setState(() => _blurbOpen = !_blurbOpen),
        child: AnimatedSize(
          duration: Motion.of(context, const Duration(milliseconds: 200)),
          alignment: Alignment.topCenter,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                text,
                maxLines: _blurbOpen ? null : 4,
                overflow: _blurbOpen ? TextOverflow.visible : TextOverflow.ellipsis,
                style: Skin.page(context, size: 16, font: _prefs.bookFont, height: 1.5)
                    .copyWith(color: Skin.inkSoftOn(context)),
              ),
              const SizedBox(height: Gap.xs),
              Text(_blurbOpen ? 'Less' : 'More',
                  style: Skin.ui(size: 14, weight: FontWeight.w700, color: Skin.accentInkOf(context))),
            ],
          ),
        ),
      );

  /// A scan's row in place of its voice: its pages are pictures, and OCR is
  /// what lets it be listened to; how far OCR is while it reads them.
  Widget _scanRow(BuildContext context) => ListenableBuilder(
        listenable: OcrJobs.instance,
        builder: (context, _) {
          final jobs = OcrJobs.instance;
          final job = jobs.jobs.where((j) => j.id == _entry.id).firstOrNull;
          final reading = job != null && (jobs.running == job.id || jobs.waiting.contains(job.id));
          final line = job == null
              ? _entry.ocrLeft > 0
                  ? 'OCR has read its first pages. ${_entry.ocrLeft} ${_entry.ocrLeft == 1 ? 'is' : 'are'} left: tap to read the rest.'
                  : 'Its pages open as they are. To listen, OCR reads their words first.'
              : jobs.making == job.id
                  ? 'Read: being made ready to listen to…'
                  : reading
                      ? 'OCR is reading its pages: ${job.done} of ${job.pages.length}'
                      : 'OCR stopped at page ${job.done} of ${job.pages.length}. Tap to go on.';
          return Material(
            color: Skin.capsuleOn(context),
            shape: Skin.cardShape(context, Radii.row + 4),
            child: InkWell(
              borderRadius: BorderRadius.circular(Radii.row + 4),
              onTap: () => unawaited(askForOcr(context, _store, _entry)),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: Gap.l, vertical: 14),
                child: Row(
                  children: [
                    Icon(Icons.document_scanner_outlined, color: Skin.accentInkOf(context)),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Eyebrow(_entry.scan || _entry.ocrLeft > 0 ? 'Scanned pages' : 'Reading with OCR'),
                          const SizedBox(height: 2),
                          Text(
                            line,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: Skin.ui(size: 15.5, weight: FontWeight.w600, color: Skin.inkOn(context)),
                          ),
                          if (reading && job.pages.isNotEmpty) ...[
                            const SizedBox(height: 8),
                            Progress(job.done / job.pages.length, height: 4),
                          ],
                        ],
                      ),
                    ),
                    if (job == null) ...[
                      const SizedBox(width: Gap.m),
                      Text('OCR', style: Skin.ui(size: 14, weight: FontWeight.w700, color: Skin.accentInkOf(context))),
                    ],
                  ],
                ),
              ),
            ),
          );
        },
      );

  Widget _voice(BuildContext context) {
    final controller = _listen;
    final v = _catalog.byName(controller.voiceName);
    // This book's own speed, when it has one ("For this book only").
    final speed = trimSpeed(_prefs.speedFor(_entry.id, language: _language));
    return Material(
      color: Skin.capsuleOn(context),
      shape: Skin.cardShape(context, Radii.row + 4),
      child: InkWell(
        borderRadius: BorderRadius.circular(Radii.row + 4),
        onTap: () => showVoicePicker(context, controller),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: Gap.l, vertical: 14),
          child: Row(
            children: [
              Icon(Icons.record_voice_over_rounded, color: Skin.accentInkOf(context)),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Eyebrow('Voice for this book'),
                    const SizedBox(height: 2),
                    Text(
                      controller.narrated
                          ? '${controller.recording == null ? "Book's own narration" : recordingTitle} · $speed×'
                          : !_catalog.loaded
                          ? 'Loading voices…'
                          : v == null
                              ? 'No ${languageName(_language)} voice yet'
                              : '${v.languageLabel} · ${_catalog.friendlyName(v)} · $speed×',
                      style: Skin.ui(size: 15.5, weight: FontWeight.w600, color: Skin.inkOn(context)),
                    ),
                  ],
                ),
              ),
              Text('Change', style: Skin.ui(size: 14, weight: FontWeight.w700, color: Skin.accentInkOf(context))),
            ],
          ),
        ),
      ),
    );
  }

  /// How a TXT book is cut into chapters, under its voice: found by
  /// TomeVoice, or as its reader said (see showTextChapters).
  Widget _textChapters(BuildContext context) => Material(
        color: Skin.capsuleOn(context),
        shape: Skin.cardShape(context, Radii.row + 4),
        child: InkWell(
          borderRadius: BorderRadius.circular(Radii.row + 4),
          onTap: _layout == null ? null : _changeChapters,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: Gap.l, vertical: 14),
            child: Row(
              children: [
                Icon(Icons.format_list_numbered_rounded, color: Skin.accentInkOf(context)),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Eyebrow('Chapters'),
                      const SizedBox(height: 2),
                      Text(
                        _splitting ? 'Splitting the book…' : textChaptersLabel(_entry.textChapters),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: Skin.ui(size: 15.5, weight: FontWeight.w600, color: Skin.inkOn(context)),
                      ),
                    ],
                  ),
                ),
                Text('Change', style: Skin.ui(size: 14, weight: FontWeight.w700, color: Skin.accentInkOf(context))),
              ],
            ),
          ),
        ),
      );

  /// Set while the book is being split again.
  bool _splitting = false;

  /// The book cut into chapters another way: split again, its place, its
  /// bookmarks and quotes carried with their words (see splitTextBook).
  Future<void> _changeChapters() async {
    final was = _layout;
    if (was == null || _splitting) return;
    final rule = await showTextChapters(
      context,
      title: _entry.title,
      current: _entry.textChapters,
      load: () => _store.textOf(_entry.id),
    );
    if (rule == null || !mounted) return;
    // The chapters go while it is split, and nothing opens meanwhile.
    setState(() {
      _splitting = true;
      _layout = null;
    });
    try {
      final layout = await splitTextBook(_store, _entry.id, rule);
      final cursor = await _store.cursorFor(_entry.id);
      if (!mounted) return;
      setState(() {
        _layout = layout;
        _cursor = cursor;
      });
      await _refreshEntry();
      if (!mounted) return;
      final n = layout.chapters.length;
      showSnack(context,
          'Split into $n ${n == 1 ? 'chapter' : 'chapters'}. Your place, bookmarks and quotes are where they were.');
    } on Object catch (e) {
      debugPrint('Splitting the book failed: $e');
      if (!mounted) return;
      setState(() => _layout = was);
      showSnack(context, e is RestoreInProgress ? '$e' : 'The book could not be split again. It is as it was.');
    } finally {
      if (mounted) setState(() => _splitting = false);
    }
  }

  /// How a PDF's lines side by side are read, under its voice: found by
  /// TomeVoice, or as its reader said (see showPdfColumns).
  Widget _pdfColumns(BuildContext context) => Material(
        color: Skin.capsuleOn(context),
        shape: Skin.cardShape(context, Radii.row + 4),
        child: InkWell(
          borderRadius: BorderRadius.circular(Radii.row + 4),
          onTap: _layout == null ? null : _changeColumns,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: Gap.l, vertical: 14),
            child: Row(
              children: [
                Icon(Icons.view_column_outlined, color: Skin.accentInkOf(context)),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Eyebrow('Columns'),
                      const SizedBox(height: 2),
                      Text(
                        _splitting ? 'Reading the book again…' : pdfColumnsLabel(_entry.pdfColumns),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: Skin.ui(size: 15.5, weight: FontWeight.w600, color: Skin.inkOn(context)),
                      ),
                    ],
                  ),
                ),
                Text('Change', style: Skin.ui(size: 14, weight: FontWeight.w700, color: Skin.accentInkOf(context))),
              ],
            ),
          ),
        ),
      );

  /// The PDF read in other columns: its text read again from its file, its
  /// place, bookmarks and quotes carried with their words (see
  /// readPdfAgain).
  Future<void> _changeColumns() async {
    final was = _layout;
    if (was == null || _splitting) return;
    final columns = await showPdfColumns(context, title: _entry.title, current: _entry.pdfColumns);
    if (columns == null || !mounted) return;
    // The chapters go while it is read again, and nothing opens meanwhile.
    setState(() {
      _splitting = true;
      _layout = null;
    });
    try {
      final layout = await readPdfAgain(_store, _entry.id, columns);
      final cursor = await _store.cursorFor(_entry.id);
      if (!mounted) return;
      setState(() {
        _layout = layout;
        _cursor = cursor;
      });
      await _refreshEntry();
      if (!mounted) return;
      showSnack(context, pdfReadAgainSaid(columns));
    } on Object catch (e) {
      debugPrint('Reading the PDF again failed: $e');
      if (!mounted) return;
      setState(() => _layout = was);
      showSnack(context, pdfNotReadAgainSaid(e));
    } finally {
      if (mounted) setState(() => _splitting = false);
    }
  }

  /// What OCR read of the PDF put away, and its own words read again (see
  /// readOwnWords).
  Future<void> _useOwnWords() async {
    final was = _layout;
    if (was == null || _splitting) return;
    if (OcrJobs.instance.jobs.any((j) => j.id == _entry.id)) {
      showSnack(context, 'OCR is still reading this book. Stop it and discard what it read first.', long: true);
      return;
    }
    setState(() {
      _splitting = true;
      _layout = null;
    });
    try {
      final layout = await readOwnWords(_store, _entry.id);
      final cursor = await _store.cursorFor(_entry.id);
      if (!mounted) return;
      setState(() {
        _layout = layout;
        _cursor = cursor;
      });
      await _refreshEntry();
      if (!mounted) return;
      showSnack(context, 'Read by the PDF’s own words again. Your place, bookmarks and quotes came with it.');
    } on Object catch (e) {
      debugPrint('Going back to the PDF\'s own words failed: $e');
      if (!mounted) return;
      setState(() => _layout = was);
      await _refreshEntry();
      if (mounted) showSnack(context, pdfNotReadAgainSaid(e));
    } finally {
      if (mounted) setState(() => _splitting = false);
    }
  }

  /// The book's characters, and the voices their lines are read in: under
  /// its voice, once its speech tags have named anyone.
  Widget _characters(BuildContext context) {
    final summary = castSummary(_prefs.castByBook[_entry.id]);
    final n = _people.length;
    return Material(
      color: Skin.capsuleOn(context),
      shape: Skin.cardShape(context, Radii.row + 4),
      child: InkWell(
        borderRadius: BorderRadius.circular(Radii.row + 4),
        onTap: () => showCastSheet(
          context,
          bookId: _entry.id,
          title: _entry.title,
          people: _people,
          listen: _listen,
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: Gap.l, vertical: 14),
          child: Row(
            children: [
              Icon(Icons.groups_outlined, color: Skin.accentInkOf(context)),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // A voice for each character is Premium's.
                    const WithPremiumMark(size: 13, gap: 5, child: Eyebrow('Characters')),
                    const SizedBox(height: 2),
                    Text(
                      summary ?? '$n ${n == 1 ? 'speaks' : 'speak'}, all in the dialogue voice',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Skin.ui(size: 15.5, weight: FontWeight.w600, color: Skin.inkOn(context)),
                    ),
                  ],
                ),
              ),
              Text('Change', style: Skin.ui(size: 14, weight: FontWeight.w700, color: Skin.accentInkOf(context))),
            ],
          ),
        ),
      ),
    );
  }
}

/// Where an article was found: a link to the post, a name, or both. Pops
/// what was written, nothing for one to be forgotten, or null (Cancel).
class _ViaDialog extends StatefulWidget {
  const _ViaDialog({required this.via});

  final FoundVia? via;

  @override
  State<_ViaDialog> createState() => _ViaDialogState();
}

class _ViaDialogState extends State<_ViaDialog> {
  late final TextEditingController _words = TextEditingController(
    text: [if (widget.via != null) widget.via!.name, if (widget.via?.url != null) '${widget.via!.url}'].join(' '),
  );

  @override
  void dispose() {
    _words.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Found via'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'A link to the post you found it in, or the name of whoever sent it.',
              style: Skin.ui(size: 14, weight: FontWeight.w400, color: Skin.inkSoftOn(context)).copyWith(height: 1.45),
            ),
            const SizedBox(height: Gap.l),
            TextField(
              key: const Key('via-words'),
              autofillHints: null,
              controller: _words,
              autofocus: true,
              minLines: 1,
              maxLines: 4,
              style: Skin.ui(size: 16, weight: FontWeight.w500, color: Skin.inkOn(context)),
              decoration: const InputDecoration(hintText: 'https://… or a name'),
            ),
          ],
        ),
        actions: [
          if (widget.via != null)
            TextButton(onPressed: () => Navigator.pop(context, ''), child: const Text('Remove')),
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, _words.text), child: const Text('Save')),
        ],
      );
}
