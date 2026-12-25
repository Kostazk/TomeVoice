import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' show ThemeMode;
import 'package:tomevoice_audio/tomevoice_audio.dart';

import 'backup_server.dart';
import 'folders.dart';
import 'pdf_look.dart';
import 'safe_file.dart';
import 'speakers.dart' show BookCast;
import 'theme.dart';

enum ArticleImages {
  always('Always'), wifi('Wi-Fi only'), off('Off');

  const ArticleImages(this.label);
  final String label;
}

enum LineWidth {
  narrow('Narrow', 55), comfortable('Comfortable', 68), wide('Wide', 82), full('Full', 0);

  const LineWidth(this.label, this.characters);
  final String label;
  final int characters;
}

enum PageLayout {
  auto('Auto'), one('One column'), two('Two columns');

  const PageLayout(this.label);
  final String label;
}

/// A phone's screens, told apart by their narrow side as Android does: a
/// phone's, or a folding phone's cover (small); a tablet's, or the screen
/// inside a folding phone (large).
enum ScreenKind {
  small,
  large;

  static ScreenKind of(double shortestSide) => shortestSide < 600 ? small : large;
}

/// What the reader chose, remembered across books and launches: voice and
/// listening settings, how the page looks, and how the library is shown.
class ListeningPrefs {
  ListeningPrefs({
    this.settings = const PipelineSettings(),
    this.presetId = 'natural',
    Map<String, String>? voiceByLanguage,
    Map<String, String>? voiceByBook,
    Map<String, String>? dialogueByBook,
    Map<String, BookCast>? castByBook,
    Set<String>? narratedBooks,
    Map<String, double>? pitchByVoice,
    Map<String, double>? speedByBook,
    Map<String, double>? speedByLanguage,
    Set<String>? quickBooks,
    Map<String, double>? quickSpeedByLanguage,
    Map<String, int>? highlightOffsetMs,
    this.skipBy = SkipBy.sentence,
    Map<String, bool>? newestFirstByNovel,
    Map<String, bool>? papersBySite,
    Map<String, String>? autoDownloadByNovel,
    this.newestFirst = false,
    this.engineId,
    this.textSize = 19,
    this.pdfPages = false,
    this.pdfCrop = false,
    Map<String, PdfLook>? pdfLookByBook,
    this.bookFont = BookFont.newsreader,
    this.lineHeight = 1.6,
    this.letterSpacing = 0,
    this.textWeight = 400,
    this.ownFont,
    this.margin = 22,
    this.lineWidth = LineWidth.comfortable,
    this.pageLayout = PageLayout.auto,
    this.justify = false,
    this.indent = false,
    this.pages = false,
    this.pageTurn = 'curl',
    this.pageTone = 'app',
    this.tapToTurn = true,
    this.volumeKeys = false,
    this.swipeLeft = 'nothing',
    this.swipeRight = 'nothing',
    this.fullScreen = false,
    this.keepReading = true,
    this.startSound = true,
    this.earAhead = true,
    this.finishSound = true,
    this.notesAloud = false,
    this.keepScreenOn = false,
    this.pageBrightness,
    this.pageWarmth = 0,
    this.autoScrollLines = 24,
    this.autoPageSeconds = 30,
    this.guideShown = false,
    this.aiGuideShown = false,
    this.themeMode = ThemeMode.system,
    this.paletteId = 'paper',
    this.ownPage,
    this.ownAccent,
    this.ownInk,
    this.updateEvery = 'daily',
    this.checkCharging = false,
    this.downloadPace = 'normal',
    this.articleImages = ArticleImages.wifi,
    this.offerCopiedLinks = true,
    this.copiedLinkSeen = 0,
    this.articleSummaries = true,
    this.screen,
    Map<ScreenKind, Map<String, Object?>>? looks,
    this.checkStartedOnly = false,
    this.novelUpdates = false,
    this.gridView = true,
    this.byProgress = true,
    this.journalNotebook = false,
    this.journalQuestions,
    this.journalAsk = false,
    this.journalInterview = false,
    this.moreVoices = false,
    this.aiSpeak = false,
    this.aiRecapDays = 3,
    this.aiLength = 'normal',
    this.aiOwnKnowledge = false,
    this.aiGuardNew = false,
    this.aiAutoNew = true,
    this.aiKeepTalks = true,
    this.aiUseJournal = true,
    this.aiChatRemember = true,
    this.aiChatPast = true,
    this.dictationTold = false,
    this.aiBackground = true,
    this.aiBackgroundWifi = true,
    this.aiBackgroundCharging = false,
    this.sort = LibrarySort.recent,
    this.bookColours = true,
    this.animations = true,
    this.steady60 = false,
    this.glassControls = false,
    this.iconFollowsTheme = false,
    this.sceneOnPage = false,
    this.naturalVoices,
    this.exportFolder,
    this.exportPlain = false,
    this.quoteFolder,
    this.backupEvery = 'off',
    this.backupFolder,
    this.backupChapters = false,
    this.backupSecret = false,
    this.lastBackup,
    this.backupServer,
    this.lastServerBackup,
    this.webdavOn = false,
    this.webdavUrl,
    this.webdavUser,
    this.kosyncOn = false,
    this.kosyncUrl,
    this.kosyncUser,
    List<String>? plainHttpOk,
    List<String>? aiPrompts,
    List<Map<String, Object?>>? catalogues,
    Map<String, String>? catalogueUsers,
  })  : looks = looks ?? {},
        plainHttpOk = plainHttpOk ?? [],
        aiPrompts = aiPrompts ?? [],
        catalogues = catalogues ?? [],
        catalogueUsers = catalogueUsers ?? {},
        voiceByLanguage = voiceByLanguage ?? {},
        voiceByBook = voiceByBook ?? {},
        dialogueByBook = dialogueByBook ?? {},
        castByBook = castByBook ?? {},
        narratedBooks = narratedBooks ?? {},
        pitchByVoice = pitchByVoice ?? {},
        speedByBook = speedByBook ?? {},
        speedByLanguage = speedByLanguage ?? {},
        quickBooks = quickBooks ?? {},
        quickSpeedByLanguage = quickSpeedByLanguage ?? {},
        highlightOffsetMs = highlightOffsetMs ?? {},
        newestFirstByNovel = newestFirstByNovel ?? {},
        papersBySite = papersBySite ?? {},
        autoDownloadByNovel = autoDownloadByNovel ?? {},
        pdfLookByBook = pdfLookByBook ?? {};

  /// Bumped on every change, so the app (theme) and open screens can follow.
  static final revision = ValueNotifier<int>(0);

  PipelineSettings settings;
  String? presetId;

  /// Language code -> voice name. A Bengali book and an English book each
  /// keep their own voice.
  final Map<String, String> voiceByLanguage;

  /// Book id -> voice name, for a book given its own voice on its page.
  final Map<String, String> voiceByBook;

  /// Book id -> the voice its dialogue (words in quotation marks) is read
  /// in, when not the narrator's.
  final Map<String, String> dialogueByBook;

  /// Book id -> its characters and the voices they are read in, for a book
  /// whose characters were given any (see BookCast). Kept here with the
  /// book's other voices, so a backup carries it as it carries them.
  final Map<String, BookCast> castByBook;

  /// Keep [cast] for [book]; one that gives nobody a voice is not kept.
  void setCast(String book, BookCast? cast) {
    if (cast == null || !cast.anyVoice) {
      castByBook.remove(book);
    } else {
      castByBook[book] = cast;
    }
  }

  /// Books read in their own recorded narration (an EPUB's media
  /// overlays) instead of a voice; what the narration leaves out is still
  /// read in the book's voice above.
  final Set<String> narratedBooks;

  /// Whether article [id] is read in the recording its site has made of it,
  /// where it has one: unless a voice was picked for the article since.
  bool inRecording(String id) => narratedBooks.contains(id) || !voiceByBook.containsKey(id);

  /// Voice name -> its pitch in semitones, for the voices given one. Each
  /// voice keeps its own: on Google's voices any pitch but 0 makes Google
  /// switch to an older, rougher model, so a pitch set for one voice must
  /// not follow the reader to the next. Natural voices take no pitch.
  final Map<String, double> pitchByVoice;

  /// [voice]'s own pitch, in semitones; 0 unless it was given one.
  double pitchOf(String? voice) => voice == null ? 0 : pitchByVoice[voice] ?? 0;

  void setPitch(String voice, double semitones) {
    if (semitones == 0) {
      pitchByVoice.remove(voice);
    } else {
      pitchByVoice[voice] = semitones;
    }
  }

  /// The listening settings as [voice] is heard with them in [book]: the
  /// voice's own pitch, and the speed for the book or its language.
  /// A natural voice pauses well at punctuation itself: its pauses are
  /// topped up to the lengths set, not added to (which doubled each comma's).
  PipelineSettings settingsFor(String? voice, {String? book, String? language}) => settings.copyWith(
        pitchSemitones: pitchOf(voice),
        speedScale: speedFor(book, language: language),
        punctuation: (voice?.startsWith('neural:') ?? false) ? settings.punctuation.copyWith(topUp: true) : null,
      );

  /// Book id -> its own speed, for a book given one ("for this book only").
  final Map<String, double> speedByBook;

  /// Primary language -> its last reading speed. Regional variants share it.
  /// An unconfigured language starts at the speed in [settings].
  final Map<String, double> speedByLanguage;

  static String _speedLanguage(String tag) {
    final code = tag.trim().toLowerCase().split(RegExp('[-_]')).first;
    return code.length >= 2 ? code : 'en';
  }

  /// The books read quickly, at a speed of its own for all of them: most
  /// articles, where some want the careful speed.
  final Set<String> quickBooks;

  /// Primary language -> the speed for what is read quickly.
  final Map<String, double> quickSpeedByLanguage;

  bool isQuick(String? book) => book != null && quickBooks.contains(book);

  /// The speed for what is read quickly: faster by a third than [language] is
  /// read otherwise, until it is changed.
  double quickSpeed({String? language}) {
    final own = quickSpeedByLanguage[_speedLanguage(language ?? 'en')];
    if (own != null) return own;
    return ((speedFor(null, language: language) * 1.3 * 20).round() / 20).clamp(0.5, 3.0).toDouble();
  }

  void setQuick(String book, bool quick) {
    if (quick) {
      quickBooks.add(book);
    } else {
      quickBooks.remove(book);
    }
  }

  /// A book's override takes precedence over its language and the default;
  /// one read quickly has the speed for that.
  double speedFor(String? book, {String? language}) =>
      (isQuick(book) ? quickSpeed(language: language) : null) ?? carefulSpeedFor(book, language: language);

  /// The speed for [book] when it is not read quickly.
  double carefulSpeedFor(String? book, {String? language}) =>
      (book == null ? null : speedByBook[book]) ??
      (language == null ? null : speedByLanguage[_speedLanguage(language)]) ??
      settings.speedScale;

  /// Change the speed [book] is read at: the quick one when it is read
  /// quickly, the book's own, otherwise the speed for its language.
  /// Without a language, change the general default.
  void setSpeed(double speed, {String? book, String? language}) {
    if (isQuick(book)) {
      quickSpeedByLanguage[_speedLanguage(language ?? 'en')] = speed;
    } else if (book != null && speedByBook.containsKey(book)) {
      speedByBook[book] = speed;
    } else if (language != null) {
      speedByLanguage[_speedLanguage(language)] = speed;
    } else {
      settings = settings.copyWith(speedScale: speed);
    }
  }

  /// Give [book] a speed of its own at its current speed, or return it to
  /// its language's speed.
  void setOwnSpeed(String book, bool own, {String? language}) {
    if (own) {
      speedByBook[book] = carefulSpeedFor(book, language: language);
    } else {
      speedByBook.remove(book);
    }
  }

  /// What next and previous do on headphones, the lock screen and the
  /// notification.
  SkipBy skipBy;

  /// Route (`bluetooth`, `other`) -> how much later the highlight moves than
  /// the platform says the voice is heard, in ms: the listener's own fix for
  /// a headset whose delay the phone does not know (docs/05 section 5.9).
  final Map<String, int> highlightOffsetMs;

  int highlightOffset(String route) => highlightOffsetMs[route] ?? 0;

  /// Web novel id -> whether its page lists the newest chapter first, as
  /// the reader last turned it.
  final Map<String, bool> newestFirstByNovel;

  /// A site's name -> whether what is saved from it is papers, as the reader
  /// said by moving something from it in To read (library_groups.dart).
  final Map<String, bool> papersBySite;

  /// The order last chosen on any novel's page: a novel not turned yet
  /// opens this way.
  bool newestFirst;

  /// Whether the chapters of novel [id] are listed newest first.
  bool newestFirstFor(String id) => newestFirstByNovel[id] ?? newestFirst;

  void setNewestFirst(String id, bool value) {
    newestFirstByNovel[id] = value;
    newestFirst = value;
    save();
  }

  /// Web novel id -> when its new chapters download by themselves as a
  /// check finds them: "wifi" (on Wi-Fi only) or "any" (on any network).
  /// A novel not here does not (see AutoDownload).
  final Map<String, String> autoDownloadByNovel;

  String? engineId;

  /// The screen the page settings below are for, on a phone with two (a
  /// folding one's cover, and the large one inside); null until it is known.
  ScreenKind? screen;

  /// The page settings of the screen not in use, kept until it is. Empty on
  /// a phone that has only ever had one screen.
  final Map<ScreenKind, Map<String, Object?>> looks;

  /// The app is on a [kind] of screen now: its own page settings take the
  /// place of the other's, which are kept. The first time a phone is known
  /// to have two, both start from what was set, the small one closer set (a
  /// cover screen is narrow, and short of lines). Whether anything changed.
  bool useScreen(ScreenKind kind) {
    final was = screen;
    if (was == kind) return false;
    screen = kind;
    // The first screen seen: the settings are its own.
    if (was == null) return false;
    final now = _look();
    if (looks.isEmpty) {
      looks[ScreenKind.large] = now;
      looks[ScreenKind.small] = {
        ...now,
        'textSize': (textSize - 1).clamp(14, 30).toDouble(),
        'lineHeight': 1.45,
        'letterSpacing': math.min(0.0, letterSpacing),
        'margin': 14.0,
      };
    } else {
      looks[was] = now;
    }
    final next = looks[kind];
    if (next != null) _takeLook(next);
    return true;
  }

  Map<String, Object?> _look() => {
        'textSize': textSize,
        'bookFont': bookFont.name,
        'lineHeight': lineHeight,
        'letterSpacing': letterSpacing,
        'textWeight': textWeight,
        'margin': margin,
        'lineWidth': lineWidth.name,
        'pageLayout': pageLayout.name,
        'justify': justify,
        'indent': indent,
        'pages': pages,
        'fullScreen': fullScreen,
      };

  void _takeLook(Map<String, Object?> look) {
    // Read as the file's own settings are, their limits and all.
    final p = fromJson(look);
    textSize = p.textSize;
    bookFont = p.bookFont;
    lineHeight = p.lineHeight;
    letterSpacing = p.letterSpacing;
    textWeight = p.textWeight;
    margin = p.margin;
    lineWidth = p.lineWidth;
    pageLayout = p.pageLayout;
    justify = p.justify;
    indent = p.indent;
    pages = p.pages;
    fullScreen = p.fullScreen;
  }

  /// Size of the book's text, in logical pixels.
  double textSize;

  /// Show PDFs as their real pages instead of reflowed text.
  bool pdfPages;

  /// The real pages' white margins cut away, so the print is larger (see
  /// page_crop.dart). Off unless chosen: a mark too faint or small to be
  /// found in a margin would go with it. A book given margins of its own
  /// (pdfLookByBook) goes by those; this is the choice last made for any
  /// book, which the books not given theirs follow.
  bool pdfCrop;

  /// Book id -> how its real pages look (their margins, their contrast),
  /// for a book given any of its own (see pdf_look.dart).
  final Map<String, PdfLook> pdfLookByBook;

  /// How [book]'s real pages look; as printed, unless it was given a look.
  PdfLook pdfLookOf(String? book) => (book == null ? null : pdfLookByBook[book]) ?? const PdfLook();

  /// How [book]'s real pages lose their margins.
  PageMargins marginsFor(String? book) => pdfLookOf(book).marginsWith(cropDefault: pdfCrop);

  /// Keep [look] for [book]; one with nothing of its own is not kept. Its
  /// margins cut by TomeVoice or left whole become the choice the books not
  /// given theirs follow, as Crop margins was for every book.
  void setPdfLook(String book, PdfLook look) {
    final was = pdfLookOf(book);
    if (look.margins != was.margins) {
      if (look.margins == PageMargins.auto) pdfCrop = true;
      if (look.margins == PageMargins.off) pdfCrop = false;
    }
    if (look.plain) {
      pdfLookByBook.remove(book);
    } else {
      pdfLookByBook[book] = look;
    }
  }

  /// The typeface of the page.
  BookFont bookFont;

  /// Line height of the page, as a multiple of the text size.
  double lineHeight;

  /// Space added between letters, in logical pixels (none by default; a
  /// little less, or more for eyes that run letters together).
  double letterSpacing;

  /// How heavy the page's type is: 300 light to 600 bold, 400 as designed.
  int textWeight;

  /// The reader's own font (BookFont.own): its file's name in the
  /// library's fonts folder (own_fonts.dart).
  String? ownFont;

  /// Side margin of the page, in logical pixels.
  double margin;
  LineWidth lineWidth;
  PageLayout pageLayout;

  /// Justified text instead of ragged right.
  bool justify;

  /// Paragraphs as in a printed book: the first line indented and no gap
  /// between them, instead of a line's gap.
  bool indent;

  /// The book in pages turned one at a time, instead of one long scroll.
  bool pages;

  /// How a page turns: curl (over like paper), slide, or none (see
  /// PageTurn).
  String pageTurn;

  /// The page under the text: the app's colours, ink, papyrus or dusk (see
  /// PageTone).
  String pageTone;

  /// A tap near the left or right edge turns the page.
  bool tapToTurn;

  /// The volume keys turn pages (while nothing is being read aloud, when
  /// they still change the volume).
  bool volumeKeys;

  /// What a sideways swipe on the scrolling text does, to the left and to
  /// the right (see ScrollSwipe): nothing until the reader picks.
  String swipeLeft;
  String swipeRight;

  /// The phone's status and navigation bars hidden while reading.
  bool fullScreen;

  /// Leaving a book while it is read aloud does not stop it: the voice reads
  /// on, paused from the library's player or the card in the shade.
  bool keepReading;

  /// A few quiet notes as reading aloud begins, over the wait for the voice.
  bool startSound;

  /// Whether what lines up a site's recording with its article is fetched
  /// before one is played (EarModel in recordings.dart): until the reader
  /// takes it off the phone.
  bool earAhead;

  /// A few quiet notes when something has been read to its end.
  bool finishSound;

  /// Footnotes and endnotes read aloud where they stand, instead of only
  /// shown. Off by default; their markers in the text are never read.
  bool notesAloud;

  /// Keep the display awake while a book is open.
  bool keepScreenOn;

  /// The screen's brightness while a book is open, 0 (darker than the phone
  /// goes) to 1 (full); null leaves it as the phone has it (see PageLight).
  double? pageBrightness;

  /// Amber over the page for reading at night, 0 (none) to 1.
  double pageWarmth;

  /// How fast auto-scroll moves the scroll, in lines a minute, and how long
  /// it leaves each page in pages, in seconds (see AutoScroll).
  int autoScrollLines;
  int autoPageSeconds;

  /// The guide to the app has been shown: by itself once, on a new
  /// install's first launch (an update, with a shelf of its own, never
  /// shows it), and again whenever Settings asks.
  bool guideShown;

  /// Whether the guide to the AI and the memory has been shown, on the AI
  /// page's first opening.
  bool aiGuideShown;

  /// Light, dark, or the phone's choice.
  ThemeMode themeMode;

  /// The colour theme: forest, lavender, ocean, black or paper; own, the
  /// reader's own colours; or wallpaper, the phone's (Android 12 and later).
  String paletteId;

  /// The reader's own colours (Settings > Appearance > Your own), as ARGB:
  /// the page and the accent, and the text when they chose one (null for
  /// text made to suit the page). Kept while another theme is chosen, so
  /// they come back as they were.
  int? ownPage;
  int? ownAccent;
  int? ownInk;

  /// How often web novels are checked for new chapters (see UpdateEvery).
  String updateEvery;

  /// The check with TomeVoice closed runs only while the phone charges.
  bool checkCharging;

  /// How quickly web-novel chapters are fetched (see DownloadPace).
  String downloadPace;
  ArticleImages articleImages;

  /// On coming to the library with a link copied, offer to add it.
  bool offerCopiedLinks;

  /// When the last link offered was copied: each is offered once.
  int copiedLinkSeen;

  /// A new article gets its summary and tags by itself, once the model that
  /// writes them is on the phone.
  bool articleSummaries;

  /// Only the web novels already begun are checked for new chapters.
  bool checkStartedOnly;

  /// A link on each web novel's page to find it on NovelUpdates, in the
  /// browser (see NovelUpdates). Off until turned on.
  bool novelUpdates;

  /// The library as a grid of covers instead of a list.
  bool gridView;

  /// The library as what is to read, started and finished, with its tags
  /// beneath, instead of the reader's own shelves.
  bool byProgress;

  /// The journal as a notebook, a page a book, or as a list (its first
  /// look; the notebook only once the reader picks it).
  bool journalNotebook;

  /// The journal's questions as the reader set them (journal.dart's
  /// JournalQuestion, as JSON); null for TomeVoice's own.
  List<Object?>? journalQuestions;

  /// At a chapter's end, a quiet offer to write about it (off unless
  /// turned on).
  bool journalAsk;

  /// Interview me: at a chapter's end the journal's questions are asked
  /// aloud and the answers, spoken, written down.
  bool journalInterview;

  /// The Play build: also list natural voices whose recordings are licensed
  /// for non-commercial use only, or whose licence is not stated.
  bool moreVoices;

  /// Talk's answers said aloud in the reading voice as they come (off
  /// unless turned on, since 22 Nov 2026: it broke into the book being
  /// read, and caught the reader off guard). AI chat never does: an
  /// answer there is read only when Read aloud is tapped.
  bool aiSpeak;

  /// Days away from a book after which opening it offers "Previously…"
  /// (0: never).
  int aiRecapDays;

  /// How long Talk's answers are: short, normal or long.
  String aiLength;

  /// Talk may use what the model knows of the book from elsewhere (off: it
  /// keeps to what TomeVoice gives it).
  bool aiOwnKnowledge;

  /// The spoiler guard turned on for each book whose memory is begun.
  bool aiGuardNew;

  /// A book whose memory is begun builds its new chapters by itself (on),
  /// or only when the reader taps Build (off). Each book can change it.
  bool aiAutoNew;

  /// Talks kept in the book's journal when Talk closes.
  bool aiKeepTalks;

  /// Talk may read the reader's journal entries that bear on a question.
  bool aiUseJournal;

  /// AI chat may keep short notes about the reader (what they like, what
  /// they think of a book), shown and deletable in AI chat.
  bool aiChatRemember;

  /// AI chat may look through earlier chats and talks when they bear on a
  /// question.
  bool aiChatPast;

  /// The reader has been told, before speaking into the journal the first
  /// time, that the phone's speech service hears it.
  bool dictationTold;

  /// Memories built with TomeVoice closed (on unless turned off), only on
  /// Wi-Fi (on), only while charging (off).
  bool aiBackground;
  bool aiBackgroundWifi;
  bool aiBackgroundCharging;

  /// Order of books in the library.
  LibrarySort sort;

  /// Each book's screens take the colour of its cover, and the library the
  /// colour of the book being read, instead of the palette's accent.
  bool bookColours;

  /// Things moving as they change (screens, sheets, presses, the scenes'
  /// life); off: every change at once, as with the phone's own "remove
  /// animations".
  bool animations;

  /// The screen held at 60 Hz while the app is in front (DisplayRate on
  /// the Kotlin side), on a phone that can go faster: books open with fewer
  /// dropped frames, scrolling a little less fluid. Off: the phone chooses.
  bool steady60;

  /// Buttons, pills, toggles and the play discs as liquid glass in any
  /// theme (the glass scene has them always).
  bool glassControls;

  /// The launcher icon in the theme's colours (LauncherIcon), changed as
  /// the app is left; off, as it is at first: the light one.
  bool iconFollowsTheme;

  /// In a scene theme, its painting behind the page being read (under a
  /// dark wash, so the words read), with the app's own page tone; off:
  /// the page plain, as it always was.
  bool sceneOnPage;

  /// Natural voices: null until the reader has been asked, then whether
  /// they want them offered. Declined, the app never suggests them.
  bool? naturalVoices;

  /// Where quotes, bookmarks and the journal were last exported to.
  PickedFolder? exportFolder;

  /// Whether they were last exported as plain text, not Markdown.
  bool exportPlain;

  /// Where the quotes are kept as files, one for each article or book, written
  /// by themselves (quote_files.dart); null while they are not.
  PickedFolder? quoteFolder;

  /// Automatic backups: off, daily or weekly (see BackupEvery), into
  /// [backupFolder], with downloaded chapters only if [backupChapters].
  String backupEvery;
  PickedFolder? backupFolder;
  bool backupChapters;

  /// Whether automatic backups take the secret shelves too: off unless the
  /// reader turns it on, told that whoever has a backup file can open their
  /// books (see secretLeftOut).
  bool backupSecret;

  /// When the last automatic backup was made.
  DateTime? lastBackup;

  /// The reader's own server backups go to as well, or instead
  /// (backup_server.dart), and when one last arrived there.
  BackupServer? backupServer;
  DateTime? lastServerBackup;

  /// Sync through a WebDAV folder of the reader's own (places, quotes,
  /// bookmarks, reading time; never the books). Off until set up. The
  /// password is kept apart, off backups (see Secrets).
  bool webdavOn;
  String? webdavUrl;
  String? webdavUser;

  /// Sync places with KOReader's sync server (koreader-sync-server). Off
  /// until set up; the password's key kept apart, as above.
  bool kosyncOn;
  String? kosyncUrl;
  String? kosyncUser;

  /// Sync addresses on plain http:// out on the internet that the reader
  /// was warned of and chose anyway, as typed: a password goes to those,
  /// and over http otherwise only to this phone or their own network (see
  /// passwordMayGo).
  final List<String> plainHttpOk;

  /// The reader's own questions, offered as buttons in Talk.
  final List<String> aiPrompts;

  /// OPDS catalogues the reader added (see Catalogue), and the user names
  /// they sign in to the built-in ones with: kept with the settings, so a
  /// restore brings them back. Their passwords are kept apart.
  final List<Map<String, Object?>> catalogues;
  final Map<String, String> catalogueUsers;

  static ListeningPrefs? _cached;
  static File? _file;
  static Timer? _saveTimer;

  /// Loaded once; every screen shares the same instance.
  static Future<ListeningPrefs> load(String dir) async {
    final cached = _cached;
    if (cached != null) return cached;
    final file = File('$dir/prefs.json');
    _file = file;
    var prefs = ListeningPrefs();
    try {
      if (await file.exists()) {
        prefs = fromJson(
          Map<String, Object?>.from(jsonDecode(await file.readAsString()) as Map),
        );
      }
    } on Object {
      // A corrupt prefs file is not worth refusing to open a book over; it
      // is kept beside as prefs.json.broken.
      await setAside(file);
    }
    _cached = prefs;
    revision.value++;
    return prefs;
  }

  /// The library's folder the prefs were read from (where the reader's own
  /// fonts are kept, say); null for prefs in memory only.
  static String? get libraryDir => _file?.parent.path;

  /// In-memory prefs for tests and for when storage is unavailable.
  static ListeningPrefs get memory => _cached ??= ListeningPrefs();

  /// The prefs if [load] has run, without creating a default copy that would
  /// stop the saved file from ever being read.
  static ListeningPrefs? get loaded => _cached;

  @visibleForTesting
  static void reset() {
    _saveTimer?.cancel();
    _cached = null;
    _file = null;
  }

  void save() {
    revision.value++;
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 400), () async {
      final file = _file;
      // Not over a backup's settings being restored (see RestoreGate).
      if (file == null || RestoreGate.shut) return;
      try {
        await writeSafely(file, jsonEncode(toJson()));
      } on Object {
        // Next change will try again.
      }
    });
  }

  Map<String, Object?> toJson() => {
        'settings': settingsToJson(settings),
        'presetId': presetId,
        'voiceByLanguage': voiceByLanguage,
        'voiceByBook': voiceByBook,
        'dialogueByBook': dialogueByBook,
        if (castByBook.isNotEmpty) 'castByBook': {for (final e in castByBook.entries) e.key: e.value.toJson()},
        if (narratedBooks.isNotEmpty) 'narratedBooks': [...narratedBooks],
        'pitchByVoice': pitchByVoice,
        'speedByBook': speedByBook,
        'speedByLanguage': speedByLanguage,
        if (quickBooks.isNotEmpty) 'quickBooks': [...quickBooks],
        if (quickSpeedByLanguage.isNotEmpty) 'quickSpeedByLanguage': quickSpeedByLanguage,
        'highlightOffsetMs': highlightOffsetMs,
        'skipBy': skipBy.name,
        'newestFirstByNovel': newestFirstByNovel,
        if (papersBySite.isNotEmpty) 'papersBySite': papersBySite,
        if (autoDownloadByNovel.isNotEmpty) 'autoDownloadByNovel': autoDownloadByNovel,
        'newestFirst': newestFirst,
        'engineId': engineId,
        'textSize': textSize,
        'pdfPages': pdfPages,
        if (pdfCrop) 'pdfCrop': true,
        if (pdfLookByBook.isNotEmpty) 'pdfLookByBook': {for (final e in pdfLookByBook.entries) e.key: e.value.toJson()},
        'bookFont': bookFont.name,
        'lineHeight': lineHeight,
        'letterSpacing': letterSpacing,
        'textWeight': textWeight,
        if (ownFont != null) 'ownFont': ownFont,
        'margin': margin,
        'lineWidth': lineWidth.name,
        'pageLayout': pageLayout.name,
        'justify': justify,
        'indent': indent,
        'pages': pages,
        'pageTurn': pageTurn,
        'pageTone': pageTone,
        'tapToTurn': tapToTurn,
        'volumeKeys': volumeKeys,
        'swipeLeft': swipeLeft,
        'swipeRight': swipeRight,
        'fullScreen': fullScreen,
        'keepReading': keepReading,
        if (!startSound) 'startSound': false,
        if (!earAhead) 'earAhead': false,
        if (!finishSound) 'finishSound': false,
        if (notesAloud) 'notesAloud': true,
        'keepScreenOn': keepScreenOn,
        if (pageBrightness != null) 'pageBrightness': pageBrightness,
        if (pageWarmth > 0) 'pageWarmth': pageWarmth,
        if (autoScrollLines != 24) 'autoScrollLines': autoScrollLines,
        if (autoPageSeconds != 30) 'autoPageSeconds': autoPageSeconds,
        if (guideShown) 'guideShown': true,
        if (aiGuideShown) 'aiGuideShown': true,
        'themeMode': themeMode.name,
        'palette': paletteId,
        if (ownPage != null) 'ownPage': colourToHex(ownPage!),
        if (ownAccent != null) 'ownAccent': colourToHex(ownAccent!),
        if (ownInk != null) 'ownInk': colourToHex(ownInk!),
        'updateEvery': updateEvery,
        if (checkCharging) 'checkCharging': true,
        if (downloadPace != 'normal') 'downloadPace': downloadPace,
        'articleImages': articleImages.name,
        if (!offerCopiedLinks) 'offerCopiedLinks': false,
        if (copiedLinkSeen > 0) 'copiedLinkSeen': copiedLinkSeen,
        if (!articleSummaries) 'articleSummaries': false,
        if (screen != null) 'screen': screen!.name,
        if (looks.isNotEmpty) 'looks': {for (final e in looks.entries) e.key.name: e.value},
        if (checkStartedOnly) 'checkStartedOnly': true,
        if (novelUpdates) 'novelUpdates': true,
        'gridView': gridView,
        if (!byProgress) 'byProgress': false,
        'journalNotebook': journalNotebook,
        if (journalQuestions != null) 'journalQuestions': journalQuestions,
        'journalAsk': journalAsk,
        if (journalInterview) 'journalInterview': true,
        if (moreVoices) 'moreVoices': true,
        if (aiSpeak) 'talkAloud': true,
        'aiRecapDays': aiRecapDays,
        'aiLength': aiLength,
        'aiOwnKnowledge': aiOwnKnowledge,
        if (aiGuardNew) 'aiGuardNew': true,
        if (!aiAutoNew) 'aiAutoNew': false,
        if (!aiKeepTalks) 'aiKeepTalks': false,
        if (!aiUseJournal) 'aiUseJournal': false,
        if (!aiChatRemember) 'aiChatRemember': false,
        if (!aiChatPast) 'aiChatPast': false,
        if (dictationTold) 'dictationTold': true,
        'aiBackground': aiBackground,
        'aiBackgroundWifi': aiBackgroundWifi,
        'aiBackgroundCharging': aiBackgroundCharging,
        'sort': sort.name,
        'bookColours': bookColours,
        if (!animations) 'animations': false,
        if (steady60) 'steady60': true,
        if (glassControls) 'glassControls': true,
        if (iconFollowsTheme) 'iconFollowsTheme': true,
        if (sceneOnPage) 'sceneOnPage': true,
        if (naturalVoices != null) 'naturalVoices': naturalVoices,
        if (exportFolder != null) 'exportFolder': exportFolder!.toJson(),
        if (exportPlain) 'exportPlain': true,
        if (quoteFolder != null) 'quoteFolder': quoteFolder!.toJson(),
        if (backupEvery != 'off') 'backupEvery': backupEvery,
        if (backupFolder != null) 'backupFolder': backupFolder!.toJson(),
        if (backupChapters) 'backupChapters': true,
        if (backupSecret) 'backupSecret': true,
        if (lastBackup != null) 'lastBackup': lastBackup!.toIso8601String(),
        if (backupServer != null) 'backupServer': backupServer!.toJson(),
        if (lastServerBackup != null) 'lastServerBackup': lastServerBackup!.toIso8601String(),
        if (webdavOn) 'webdavOn': true,
        if (webdavUrl != null) 'webdavUrl': webdavUrl,
        if (webdavUser != null) 'webdavUser': webdavUser,
        if (kosyncOn) 'kosyncOn': true,
        if (kosyncUrl != null) 'kosyncUrl': kosyncUrl,
        if (kosyncUser != null) 'kosyncUser': kosyncUser,
        if (plainHttpOk.isNotEmpty) 'plainHttpOk': plainHttpOk,
        if (aiPrompts.isNotEmpty) 'aiPrompts': aiPrompts,
        if (catalogues.isNotEmpty) 'catalogues': catalogues,
        if (catalogueUsers.isNotEmpty) 'catalogueUsers': catalogueUsers,
      };

  static ListeningPrefs fromJson(Map<String, Object?> json) => ListeningPrefs(
        settings: settingsFromJson(
          Map<String, Object?>.from(json['settings'] as Map? ?? const {}),
        ),
        presetId: json['presetId'] as String?,
        voiceByLanguage: {
          for (final e in (json['voiceByLanguage'] as Map? ?? const {}).entries)
            e.key.toString(): e.value.toString(),
        },
        dialogueByBook: {
          for (final e in (json['dialogueByBook'] as Map? ?? const {}).entries)
            e.key.toString(): e.value.toString(),
        },
        voiceByBook: {
          for (final e in (json['voiceByBook'] as Map? ?? const {}).entries)
            e.key.toString(): e.value.toString(),
        },
        castByBook: {
          for (final e in (json['castByBook'] is Map ? json['castByBook'] as Map : const {}).entries)
            if (BookCast.fromJson(e.value) case final cast? when cast.anyVoice) '${e.key}': cast,
        },
        narratedBooks: {
          for (final b in json['narratedBooks'] is List ? json['narratedBooks'] as List : const [])
            if (b is String) b,
        },
        pitchByVoice: {
          for (final e in (json['pitchByVoice'] as Map? ?? const {}).entries)
            if (e.value is num) e.key.toString(): (e.value as num).toDouble().clamp(-12, 12).toDouble(),
        },
        speedByBook: {
          for (final e in (json['speedByBook'] as Map? ?? const {}).entries)
            if (e.value is num) e.key.toString(): (e.value as num).toDouble().clamp(0.5, 3.0).toDouble(),
        },
        speedByLanguage: {
          for (final e in (json['speedByLanguage'] is Map ? json['speedByLanguage'] as Map : const {}).entries)
            if (e.key is String && e.value is num)
              _speedLanguage(e.key as String): (e.value as num).toDouble().clamp(0.5, 3.0).toDouble(),
        },
        quickBooks: {
          for (final id in (json['quickBooks'] is List ? json['quickBooks'] as List : const []))
            if (id is String) id,
        },
        quickSpeedByLanguage: {
          for (final e in (json['quickSpeedByLanguage'] is Map ? json['quickSpeedByLanguage'] as Map : const {}).entries)
            if (e.key is String && e.value is num)
              _speedLanguage(e.key as String): (e.value as num).toDouble().clamp(0.5, 3.0).toDouble(),
        },
        highlightOffsetMs: {
          for (final e in (json['highlightOffsetMs'] as Map? ?? const {}).entries)
            if (e.value is num) e.key.toString(): (e.value as num).toInt().clamp(-300, 500),
        },
        skipBy: SkipBy.values.where((s) => s.name == json['skipBy']).firstOrNull ?? SkipBy.sentence,
        newestFirstByNovel: {
          for (final e in (json['newestFirstByNovel'] as Map? ?? const {}).entries)
            if (e.value is bool) e.key.toString(): e.value as bool,
        },
        papersBySite: {
          for (final e in (json['papersBySite'] is Map ? json['papersBySite'] as Map : const {}).entries)
            if (e.value is bool) e.key.toString(): e.value as bool,
        },
        autoDownloadByNovel: {
          for (final e in (json['autoDownloadByNovel'] is Map ? json['autoDownloadByNovel'] as Map : const {}).entries)
            if (e.value is String) e.key.toString(): e.value as String,
        },
        newestFirst: json['newestFirst'] == true,
        engineId: json['engineId'] as String?,
        textSize: ((json['textSize'] as num?)?.toDouble() ?? 19).clamp(14, 30).toDouble(),
        pdfPages: json['pdfPages'] == true,
        pdfCrop: json['pdfCrop'] == true,
        pdfLookByBook: {
          for (final e in (json['pdfLookByBook'] is Map ? json['pdfLookByBook'] as Map : const {}).entries)
            if (PdfLook.fromJson(e.value) case final look when !look.plain) '${e.key}': look,
        },
        bookFont: BookFont.byName(json['bookFont'] as String?),
        lineHeight: ((json['lineHeight'] as num?)?.toDouble() ?? 1.6).clamp(1.3, 2.0).toDouble(),
        letterSpacing: ((json['letterSpacing'] as num?)?.toDouble() ?? 0).clamp(-0.5, 2.0).toDouble(),
        textWeight: ((json['textWeight'] as num?)?.toInt() ?? 400).clamp(300, 600).toInt(),
        ownFont: json['ownFont'] as String?,
        margin: ((json['margin'] as num?)?.toDouble() ?? 22).clamp(0, 96).toDouble(),
        lineWidth: LineWidth.values.asNameMap()[json['lineWidth']] ?? LineWidth.comfortable,
        pageLayout: PageLayout.values.asNameMap()[json['pageLayout']] ?? PageLayout.auto,
        justify: json['justify'] == true,
        indent: json['indent'] == true,
        pages: json['pages'] == true,
        pageTurn: json['pageTurn'] as String? ?? 'curl',
        pageTone: json['pageTone'] as String? ?? 'app',
        tapToTurn: json['tapToTurn'] != false,
        volumeKeys: json['volumeKeys'] == true,
        swipeLeft: json['swipeLeft'] is String ? json['swipeLeft'] as String : 'nothing',
        swipeRight: json['swipeRight'] is String ? json['swipeRight'] as String : 'nothing',
        fullScreen: json['fullScreen'] == true,
        keepReading: json['keepReading'] != false,
        startSound: json['startSound'] != false,
        earAhead: json['earAhead'] != false,
        finishSound: json['finishSound'] != false,
        notesAloud: json['notesAloud'] == true,
        keepScreenOn: json['keepScreenOn'] == true,
        pageBrightness: (json['pageBrightness'] as num?)?.toDouble().clamp(0.0, 1.0).toDouble(),
        pageWarmth: ((json['pageWarmth'] as num?)?.toDouble() ?? 0).clamp(0.0, 1.0).toDouble(),
        autoScrollLines: ((json['autoScrollLines'] as num?)?.toInt() ?? 24).clamp(4, 120),
        autoPageSeconds: ((json['autoPageSeconds'] as num?)?.toInt() ?? 30).clamp(3, 600),
        guideShown: json['guideShown'] == true,
        aiGuideShown: json['aiGuideShown'] == true,
        themeMode: ThemeMode.values.where((m) => m.name == json['themeMode']).firstOrNull ??
            ThemeMode.system,
        gridView: json['gridView'] as bool? ?? true,
        byProgress: json['byProgress'] != false,
        journalNotebook: json['journalNotebook'] as bool? ?? false,
        journalQuestions: json['journalQuestions'] is List ? List<Object?>.from(json['journalQuestions'] as List) : null,
        journalAsk: json['journalAsk'] as bool? ?? false,
        journalInterview: json['journalInterview'] == true,
        moreVoices: json['moreVoices'] == true,
        aiSpeak: json['talkAloud'] == true,
        aiRecapDays: (json['aiRecapDays'] as num?)?.toInt() ?? 3,
        aiLength: json['aiLength'] as String? ?? 'normal',
        aiOwnKnowledge: json['aiOwnKnowledge'] as bool? ?? false,
        aiGuardNew: json['aiGuardNew'] == true,
        aiAutoNew: json['aiAutoNew'] != false,
        aiKeepTalks: json['aiKeepTalks'] != false,
        aiUseJournal: json['aiUseJournal'] != false,
        aiChatRemember: json['aiChatRemember'] != false,
        aiChatPast: json['aiChatPast'] != false,
        dictationTold: json['dictationTold'] == true,
        aiBackground: json['aiBackground'] as bool? ?? true,
        aiBackgroundWifi: json['aiBackgroundWifi'] as bool? ?? true,
        aiBackgroundCharging: json['aiBackgroundCharging'] as bool? ?? false,
        paletteId: json['palette'] as String? ?? 'paper',
        ownPage: colourFromHex(json['ownPage']),
        ownAccent: colourFromHex(json['ownAccent']),
        ownInk: colourFromHex(json['ownInk']),
        updateEvery: json['updateEvery'] as String? ?? 'daily',
        checkCharging: json['checkCharging'] == true,
        downloadPace: json['downloadPace'] as String? ?? 'normal',
        articleImages: ArticleImages.values.asNameMap()[json['articleImages']] ?? ArticleImages.wifi,
        offerCopiedLinks: json['offerCopiedLinks'] != false,
        copiedLinkSeen: json['copiedLinkSeen'] is int ? json['copiedLinkSeen'] as int : 0,
        articleSummaries: json['articleSummaries'] != false,
        screen: ScreenKind.values.asNameMap()[json['screen']],
        looks: {
          for (final e in (json['looks'] is Map ? json['looks'] as Map : const {}).entries)
            if (ScreenKind.values.asNameMap()['${e.key}'] case final kind? when e.value is Map)
              kind: Map<String, Object?>.from(e.value as Map),
        },
        checkStartedOnly: json['checkStartedOnly'] == true,
        novelUpdates: json['novelUpdates'] == true,
        sort: LibrarySort.values.where((m) => m.name == json['sort']).firstOrNull ??
            LibrarySort.recent,
        bookColours: json['bookColours'] != false,
        animations: json['animations'] != false,
        steady60: json['steady60'] == true,
        glassControls: json['glassControls'] == true,
        iconFollowsTheme: json['iconFollowsTheme'] == true,
        sceneOnPage: json['sceneOnPage'] == true,
        naturalVoices: json['naturalVoices'] as bool?,
        exportFolder: PickedFolder.fromJson(json['exportFolder']),
        exportPlain: json['exportPlain'] == true,
        quoteFolder: PickedFolder.fromJson(json['quoteFolder']),
        backupEvery: json['backupEvery'] as String? ?? 'off',
        backupFolder: PickedFolder.fromJson(json['backupFolder']),
        backupChapters: json['backupChapters'] == true,
        backupSecret: json['backupSecret'] == true,
        lastBackup: DateTime.tryParse(json['lastBackup'] as String? ?? ''),
        backupServer: BackupServer.fromJson(json['backupServer']),
        lastServerBackup: DateTime.tryParse(json['lastServerBackup'] as String? ?? ''),
        webdavOn: json['webdavOn'] == true,
        webdavUrl: json['webdavUrl'] as String?,
        webdavUser: json['webdavUser'] as String?,
        kosyncOn: json['kosyncOn'] == true,
        kosyncUrl: json['kosyncUrl'] as String?,
        kosyncUser: json['kosyncUser'] as String?,
        plainHttpOk: [
          for (final u in json['plainHttpOk'] is List ? json['plainHttpOk'] as List : const [])
            if (u is String) u,
        ],
        aiPrompts: [
          for (final u in json['aiPrompts'] is List ? json['aiPrompts'] as List : const [])
            if (u is String && u.trim().isNotEmpty) u,
        ],
        catalogues: [
          for (final c in json['catalogues'] is List ? json['catalogues'] as List : const [])
            if (c is Map) Map<String, Object?>.from(c),
        ],
        catalogueUsers: {
          for (final e in (json['catalogueUsers'] is Map ? json['catalogueUsers'] as Map : const {}).entries)
            if (e.value is String) '${e.key}': e.value as String,
        },
      );
}

/// An opaque colour as a backup writes it, "#E07B39".
String colourToHex(int argb) => '#${(argb & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';

/// A colour written as "#E07B39" (or "E07B39"), opaque; null for anything
/// else, so a hand-edited or damaged value is as if never set.
int? colourFromHex(Object? v) {
  if (v is! String) return null;
  final m = RegExp(r'^#?([0-9a-fA-F]{6})$').firstMatch(v.trim());
  return m == null ? null : 0xFF000000 | int.parse(m.group(1)!, radix: 16);
}

/// What next and previous do on headphones, the lock screen and the
/// notification. A sentence by default: a whole chapter was lost to an
/// accidental double press.
enum SkipBy {
  sentence('Sentence'),
  seconds('30 seconds'),
  chapter('Chapter');

  const SkipBy(this.label);

  final String label;
}

/// How the library orders books.
enum LibrarySort {
  recent('Last read'),
  added('Date added'),
  title('Title'),
  author('Author'),
  series('Series'),
  progress('Progress'),
  shortest('Shortest');

  const LibrarySort(this.label);

  final String label;
}

Map<String, Object?> settingsToJson(PipelineSettings s) => {
      'wordGapMs': s.wordGapMs,
      'speedScale': s.speedScale,
      'sentencePauseMs': s.sentencePauseMs,
      'paragraphPauseMs': s.paragraphPauseMs,
      'commaMs': s.punctuation.commaMs,
      'clauseMs': s.punctuation.clauseMs,
      'colonMs': s.punctuation.colonMs,
      'dashMs': s.punctuation.dashMs,
      'ellipsisMs': s.punctuation.ellipsisMs,
      'volume': s.volume,
      'trimDb': s.trimDb,
      'normaliseLoudness': s.normaliseLoudness,
      'compression': s.compression.name,
      'pausesFollowSpeed': s.pausesFollowSpeed,
    };

PipelineSettings settingsFromJson(Map<String, Object?> j) {
  const d = PipelineSettings();
  int i(String k, int fallback) => (j[k] as num?)?.toInt() ?? fallback;
  double f(String k, double fallback) => (j[k] as num?)?.toDouble() ?? fallback;
  return d.copyWith(
    wordGapMs: i('wordGapMs', d.wordGapMs),
    speedScale: f('speedScale', d.speedScale),
    sentencePauseMs: i('sentencePauseMs', d.sentencePauseMs),
    paragraphPauseMs: i('paragraphPauseMs', d.paragraphPauseMs),
    punctuation: d.punctuation.copyWith(
      commaMs: i('commaMs', d.punctuation.commaMs),
      clauseMs: i('clauseMs', d.punctuation.clauseMs),
      colonMs: i('colonMs', d.punctuation.colonMs),
      dashMs: i('dashMs', d.punctuation.dashMs),
      ellipsisMs: i('ellipsisMs', d.punctuation.ellipsisMs),
    ),
    volume: f('volume', d.volume),
    trimDb: f('trimDb', d.trimDb),
    normaliseLoudness: j['normaliseLoudness'] as bool? ?? d.normaliseLoudness,
    pausesFollowSpeed: j['pausesFollowSpeed'] as bool? ?? d.pausesFollowSpeed,
    compression: Compression.values.firstWhere(
      (c) => c.name == j['compression'],
      orElse: () => d.compression,
    ),
    // Pitch is each voice's own (ListeningPrefs.pitchByVoice). The one
    // pitch every voice once shared is not carried over: on a Google voice
    // it had switched every voice to Google's older model.
  );
}
