import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'audiobook.dart' show audioFilesAwayText;
import 'book_tint.dart';
import 'greek_text.dart';
import 'library_store.dart';
import 'organise.dart' show wordsLeft;
import 'prefs.dart';
import 'scene.dart';
import 'stats.dart' show dayStartsAtHour;
import 'theme.dart';
import 'ui.dart';
import 'video.dart' show videoLength;
import 'voices.dart';

/// A book's cover: the real one when the file has it, otherwise a cover made
/// from the title, so every book on the shelf is recognisable at a glance.
class BookCover extends StatelessWidget {
  const BookCover({
    super.key,
    required this.entry,
    required this.width,
    this.shadow = true,
    this.titled = true,
    this.framed = true,
    this.siteIcon = true,
    this.decodeWidth,
    this.corners,
    this.faded = false,
  });

  final LibraryEntry entry;
  final double width;
  final bool shadow;

  /// The width its picture is decoded at, when not [width]: a cover in
  /// flight, sized anew each frame, keeps one decode for the whole flight.
  final double? decodeWidth;

  /// In a scene theme, the cover sits in the scene's frame (rusted iron,
  /// wood and vine, neon). A tile frames itself whole instead.
  final bool framed;

  /// Whether a cover made from the title shows the title. Tiles print the
  /// title on their own band, so theirs shows only an initial.
  final bool titled;

  /// Whether an article with no picture shows its site's icon. A tile puts
  /// the icon clear of its words itself (see _TileLayout).
  final bool siteIcon;

  /// Its corners when they are not its own: a tile's, which it fills.
  final BorderRadius? corners;

  /// Most of its colour gone, as a print left in the sun: what has been read
  /// (see [fadedCover]).
  final bool faded;

  /// Whether [entry]'s cover has faded: it is finished, and not one its
  /// reader put in the anthology, which keeps its colours.
  static bool fadedCover(LibraryEntry entry) => entry.finished && !entry.anthology;

  /// A quarter of the colour left, at the same brightness.
  static const _fade = [
    0.4095, 0.5364, 0.0541, 0.0, 0.0, //
    0.1595, 0.7864, 0.0541, 0.0, 0.0, //
    0.1595, 0.5364, 0.3041, 0.0, 0.0, //
    0.0, 0.0, 0.0, 1.0, 0.0,
  ];

  double get height => width * 1.5;

  static const _palette = [
    Color(0xFF2F4A3A), // forest
    Color(0xFF6B4226), // tan leather
    Color(0xFF34454F), // slate
    Color(0xFF4A3446), // plum
    Color(0xFF4C5530), // olive
    Color(0xFF7A3E22), // rust
    Color(0xFF283A4A), // ink blue
  ];

  @override
  Widget build(BuildContext context) {
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final path = entry.shownCover;
    final radius = corners ?? BorderRadius.circular((width * 0.07).clamp(4.0, Radii.chip));
    final generated = _generated(context, radius);
    final scene = framed ? Skin.sceneOf(context) : null;
    final cover = Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: shadow
            ? [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.28),
                  blurRadius: 10,
                  offset: const Offset(0, 4),
                ),
              ]
            : null,
      ),
      // Rounded by what is drawn, not by a clip (see _CoverPicture).
      child: path == null
          ? generated
          : _CoverPicture(
              path: path,
              radius: radius,
              // A full-size cover is megabytes of pixels for a thumbnail.
              decodeWidth: ((decodeWidth ?? width) * dpr).round(),
              under: generated,
              faded: faded,
            ),
    );
    if (scene == null) return cover;
    return CustomPaint(foregroundPainter: CoverFramePainter(scene, radius.topLeft.x), child: cover);
  }

  Widget _generated(BuildContext context, BorderRadius radius) {
    final own = _palette[entry.title.hashCode.abs() % _palette.length];
    final color = faded ? HSLColor.fromColor(own).withSaturation(0.07).toColor() : own;
    if (!titled) {
      final t = entry.title.trim();
      return Container(
        width: width,
        height: height,
        decoration: BoxDecoration(
          borderRadius: radius,
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color.lerp(color, Colors.white, 0.10)!, color],
          ),
        ),
        alignment: const Alignment(0, -0.35),
        child: SiteIcon.of(entry, siteIcon ? width * 0.36 : 0) ??
            Text(
              t.isEmpty ? '?' : inCapitals(t.characters.first),
              style: Skin.title(context,
                  size: width * 0.62, weight: FontWeight.w400, color: Skin.nightInk.withValues(alpha: 0.22)),
            ),
      );
    }
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        borderRadius: radius,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color.lerp(color, Colors.white, 0.08)!, color],
        ),
      ),
      padding: EdgeInsets.all(width * 0.1),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(width: width * 0.22, height: 2, color: Skin.accentOf(context)),
          SizedBox(height: width * 0.08),
          Expanded(
            child: WholeWords(
              entry.title,
              room: width * 0.8,
              maxLines: 4,
              style: Skin.title(context, size: width * 0.15, color: Skin.nightInk)
                  .copyWith(height: 1.1),
            ),
          ),
          if (entry.site case final site?)
            Row(
              children: [
                if (SiteIcon.of(entry, width * 0.17) case final icon?) ...[icon, SizedBox(width: width * 0.05)],
                Expanded(
                  child: Text(
                    site,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Skin.meta(context, color: Skin.nightInk.withValues(alpha: 0.7), size: width * 0.095)
                        .copyWith(height: 1),
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }
}

/// A title in a narrow place, [room] across: a little smaller when its
/// longest word would not fit, which was cut in two with no hyphen
/// ("Distinguishin-g").
class WholeWords extends StatelessWidget {
  const WholeWords(this.text, {super.key, required this.room, required this.maxLines, required this.style});

  final String text;
  final double room;
  final int maxLines;
  final TextStyle style;

  /// Smaller than this of its size, a word is cut after all.
  static const _least = 0.72;

  @override
  Widget build(BuildContext context) {
    var style = this.style;
    final words = TextPainter(
      text: TextSpan(text: text, style: DefaultTextStyle.of(context).style.merge(style)),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    )..layout();
    // A hair to spare: the same letters come out a little wider or narrower
    // at another size.
    final widest = words.minIntrinsicWidth + 0.5;
    words.dispose();
    if (widest > room) {
      final by = math.max(_least, room / widest * 0.99);
      style = style.copyWith(fontSize: style.fontSize! * by, letterSpacing: (style.letterSpacing ?? 0) * by);
    }
    return Text(text, maxLines: maxLines, overflow: TextOverflow.ellipsis, style: style);
  }
}

/// The icon of the site an article with no picture is from.
class SiteIcon extends StatelessWidget {
  const SiteIcon(this.path, {super.key, required this.size});

  final String path;
  final double size;

  /// [entry]'s, or null when it has none; nothing to see at a [size] of 0.
  static Widget? of(LibraryEntry entry, double size) {
    final path = entry.siteIcon;
    if (path == null || path.isEmpty) return null;
    return size <= 0 ? const SizedBox.shrink() : SiteIcon(path, size: size);
  }

  @override
  Widget build(BuildContext context) => ClipRRect(
        borderRadius: BorderRadius.circular(size * 0.2),
        child: Image.file(
          File(path),
          width: size,
          height: size,
          fit: BoxFit.contain,
          cacheWidth: math.max(1, (size * MediaQuery.devicePixelRatioOf(context)).round()),
          errorBuilder: (_, __, ___) => SizedBox(width: size, height: size),
        ),
      );
}

/// A tile's words at its foot, and its site's icon in what they leave free:
/// in the middle, under the badge and the time, smaller when there is less
/// room, and not at all when it would be too small to know. The words grow with the title, so the icon cannot
/// have a place of its own.
class _TileLayout extends MultiChildLayoutDelegate {
  _TileLayout({required this.clear, required this.inset});

  /// How far down the band its first line starts.
  final double clear;

  /// How far in from the tile's edge the badge stands.
  final double inset;

  static const _badge = 20.0;
  static const _gap = 4.0;
  static const _least = 14.0;

  @override
  void performLayout(Size size) {
    final band = layoutChild('band', BoxConstraints.tightFor(width: size.width));
    positionChild('band', Offset(0, size.height - band.height));
    if (!hasChild('icon')) return;
    final under = inset + _badge + _gap;
    final room = size.height - band.height + clear - _gap - under;
    final side = room < _least ? 0.0 : math.min(size.width * 0.36, room);
    layoutChild('icon', BoxConstraints.tight(Size.square(side)));
    final top = ((size.height - side) * 0.325).clamp(under, math.max(under, under + room - side));
    positionChild('icon', Offset((size.width - side) / 2, top.toDouble()));
  }

  @override
  bool shouldRelayout(_TileLayout old) => old.clear != clear || old.inset != inset;
}

/// The dark a tile's words stand on: from nothing at its top to nearly all
/// of it by [clear], where they start, however many lines they take. The site's
/// name comes first there, small and in the theme's colour: at 0.8 it still
/// reads over a white picture (at 0.7 it did not).
class _BandPainter extends CustomPainter {
  const _BandPainter({required this.clear, required this.radius});

  final double clear;
  final BorderRadius radius;

  @override
  void paint(Canvas canvas, Size size) {
    final box = Offset.zero & size;
    canvas.drawRRect(
      RRect.fromRectAndCorners(box, bottomLeft: radius.bottomLeft, bottomRight: radius.bottomRight),
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Colors.black.withValues(alpha: 0),
            Colors.black.withValues(alpha: 0.8),
            Colors.black.withValues(alpha: 0.9),
          ],
          stops: [0, (clear / size.height).clamp(0.0, 0.9), 1],
        ).createShader(box),
    );
  }

  @override
  bool shouldRepaint(_BandPainter old) => old.clear != clear || old.radius != radius;
}

/// A cover's picture, drawn as a rounded rectangle filled with it: rounded
/// with no clip. A clip costs the GPU a fill of what is round it as well, on
/// every frame anything on the screen moves, and a shelf had two a book (the
/// tile's and the cover's), each going back over the whole shelf.
///
/// Decoded as Image.file(cacheWidth:) decodes it, so the two share the
/// picture in memory. It fades in over [under] (the cover made from the
/// title) when it comes after the first frame, shows at once when it was in
/// memory already, and once it shows, [under] is no longer drawn beneath
/// it. A new picture takes the old one's place without a blink.
class _CoverPicture extends StatefulWidget {
  const _CoverPicture(
      {required this.path, required this.radius, required this.decodeWidth, required this.under, this.faded = false});

  final String path;
  final BorderRadius radius;
  final int decodeWidth;
  final Widget under;
  final bool faded;

  @override
  State<_CoverPicture> createState() => _CoverPictureState();
}

class _CoverPictureState extends State<_CoverPicture> with SingleTickerProviderStateMixin {
  late final _fade = AnimationController(vsync: this, duration: Motion.standard);
  late final _listener = ImageStreamListener(_onImage, onError: _onError);
  ImageStream? _stream;
  ImageInfo? _info;
  bool _failed = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _resolve();
  }

  @override
  void didUpdateWidget(_CoverPicture old) {
    super.didUpdateWidget(old);
    if (old.path != widget.path || old.decodeWidth != widget.decodeWidth) _resolve();
  }

  void _resolve() {
    final provider = ResizeImage.resizeIfNeeded(widget.decodeWidth, null, FileImage(File(widget.path)));
    final stream = provider.resolve(createLocalImageConfiguration(context));
    final was = _stream;
    if (was != null && was.key == stream.key) return;
    was?.removeListener(_listener);
    _stream = stream;
    stream.addListener(_listener);
  }

  void _onImage(ImageInfo info, bool synchronousCall) {
    final first = _info == null;
    setState(() {
      _info?.dispose();
      _info = info;
      _failed = false;
    });
    if (synchronousCall || !first || Motion.reduced(context)) {
      _fade.value = 1;
    } else if (!_fade.isAnimating && !_fade.isCompleted) {
      unawaited(_fade.forward());
    }
  }

  void _onError(Object error, StackTrace? stack) {
    if (mounted) setState(() => _failed = true);
  }

  @override
  void dispose() {
    _stream?.removeListener(_listener);
    _info?.dispose();
    _fade.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final info = _info;
    if (_failed || info == null) return widget.under;
    return AnimatedBuilder(
      animation: _fade,
      builder: (context, _) {
        final t = Motion.out.transform(_fade.value);
        return Stack(
          fit: StackFit.passthrough,
          children: [
            if (t < 1) KeyedSubtree(key: const ValueKey('under'), child: widget.under),
            CustomPaint(key: const ValueKey('picture'), painter: _RoundedPicture(info.image, widget.radius, t, widget.faded)),
          ],
        );
      },
    );
  }
}

class _RoundedPicture extends CustomPainter {
  _RoundedPicture(this.image, this.radius, this.opacity, this.faded);

  final ui.Image image;
  final BorderRadius radius;
  final double opacity;
  final bool faded;

  @override
  void paint(Canvas canvas, Size size) {
    if (opacity <= 0 || size.isEmpty) return;
    // Filled as BoxFit.cover fills, centred: scaled to cover the box, what
    // is past its shape simply not drawn.
    final iw = image.width.toDouble();
    final ih = image.height.toDouble();
    final scale = math.max(size.width / iw, size.height / ih);
    final place = Matrix4.translationValues((size.width - iw * scale) / 2, (size.height - ih * scale) / 2, 0)
      ..scaleByDouble(scale, scale, 1, 1);
    canvas.drawRRect(
      radius.toRRect(Offset.zero & size),
      Paint()
        ..color = Color.fromRGBO(0, 0, 0, opacity)
        ..colorFilter = faded ? const ColorFilter.matrix(BookCover._fade) : null
        ..shader = ImageShader(image, TileMode.clamp, TileMode.clamp, place.storage, filterQuality: FilterQuality.medium),
    );
  }

  @override
  bool shouldRepaint(_RoundedPicture old) => old.image != image || old.radius != radius || old.opacity != opacity || old.faded != faded;
}

/// A cover that flies between the shelf and the book's own page, so opening
/// a book reads as the same object coming closer. Only the shelf and the
/// book page use it: a screen must not show two covers of one book with it.
class CoverHero extends StatelessWidget {
  const CoverHero({super.key, required this.entry, required this.child, this.titled = true});

  final LibraryEntry entry;
  final Widget child;

  /// Whether this cover, if made from the title, shows the title (see
  /// [BookCover.titled]); the flight cross-fades between the two looks.
  final bool titled;

  static Object tag(String bookId) => 'cover-$bookId';

  @override
  Widget build(BuildContext context) {
    if (Motion.reduced(context)) return child;
    return Hero(
      tag: tag(entry.id),
      transitionOnUserGestures: true,
      // Straight there, easing to a stop, as everything moves.
      createRectTween: easeOutRectTween,
      flightShuttleBuilder: _flight,
      child: child,
    );
  }

  /// The cover in flight, drawn at whatever size the flight has reached
  /// rather than scaled from either end, so its corners and type stay true.
  static Widget _flight(
    BuildContext flightContext,
    Animation<double> animation,
    HeroFlightDirection direction,
    BuildContext fromContext,
    BuildContext toContext,
  ) {
    final from = fromContext.findAncestorWidgetOfExactType<CoverHero>();
    final to = toContext.findAncestorWidgetOfExactType<CoverHero>();
    // The animation is the upper screen's: 1 is its look, 0 the shelf's.
    final upper = direction == HeroFlightDirection.push ? to : from;
    final lower = direction == HeroFlightDirection.push ? from : to;
    final entry = (upper ?? lower)?.entry;
    if (entry == null) return const SizedBox.shrink();
    // Decoded once, at the larger end's size (the shelf tile's, already in
    // the image cache). At the flight's own size, new every frame, the
    // cover file was read and decoded some twenty times an open and as
    // many on Back: the phone busy for moments after the page came, and
    // the cache, flooded, letting the shelf's covers go to be decoded again
    // at the next switch of shelf.
    double widthOf(BuildContext c) {
      final box = c.findRenderObject();
      return box is RenderBox && box.hasSize ? box.size.width : 0;
    }

    final decode = math.max(widthOf(fromContext), widthOf(toContext));
    return LayoutBuilder(
      builder: (context, c) {
        Widget cover(bool titled) =>
            BookCover(
                entry: entry,
                width: c.maxWidth,
                titled: titled,
                decodeWidth: decode > 0 ? decode : null,
                faded: BookCover.fadedCover(entry));
        final upperTitled = upper?.titled ?? true;
        final lowerTitled = lower?.titled ?? true;
        // A real picture looks the same either way; only a made cover
        // differs, and then the two cross-fade.
        if (upperTitled == lowerTitled || entry.shownCover != null) return cover(upperTitled);
        return Stack(
          fit: StackFit.expand,
          children: [
            cover(lowerTitled),
            FadeTransition(opacity: animation, child: cover(upperTitled)),
          ],
        );
      },
    );
  }
}

/// Listening time for [words] at [speed], as "7 H 40 M": the same 165 words
/// a minute the player's time left counts, so the two agree.
String listenLength(int words, {double speed = 1}) {
  if (words <= 0) return '';
  final minutes = (words / (165 * speed)).round();
  if (minutes < 1) return '< 1 M';
  if (minutes < 60) return '$minutes M';
  final h = minutes ~/ 60, m = minutes % 60;
  return m == 0 ? '$h H' : '$h H $m M';
}

/// How long an article of [words] is at [speed], short enough for the corner
/// of a tile: "8 min", "1h 20m".
String tileTime(int words, {double speed = 1}) {
  if (words <= 0) return '';
  final minutes = math.max(1, (words / (165 * speed)).round());
  if (minutes < 60) return '$minutes min';
  final m = minutes % 60;
  return m == 0 ? '${minutes ~/ 60}h' : '${minutes ~/ 60}h ${m}m';
}

/// How long is left of [e], for the corner of its tile: of its words at
/// [speed], or of a video that is only watched the whole.
String timeLeft(LibraryEntry e, {double speed = 1}) =>
    e.onlyWatched ? videoLength(e.video!.seconds) : tileTime(wordsLeft(e), speed: speed);

/// The speed [entry] is listened at: its own, or the one for its language.
double speedOf(LibraryEntry entry) =>
    (ListeningPrefs.loaded ?? ListeningPrefs.memory).speedFor(entry.id, language: entry.language ?? 'en');

/// "today", "yesterday", "3 days ago", "12 Oct", "12 Oct 2025": calendar
/// days on this phone's clock, with the year when it is not this year.
/// With [startHour] a day begins then instead of at midnight: reading at
/// 2:30 am, with 4 (Stats' day, dayStartsAtHour), was the night before.
String relativeDay(DateTime when, {DateTime? now, int startHour = 0}) {
  final shift = Duration(hours: startHour);
  final w = when.toLocal().subtract(shift);
  final today = (now ?? DateTime.now()).toLocal().subtract(shift);
  // UTC dates, so a clock change in between does not make a day 23 hours.
  final a = DateTime.utc(w.year, w.month, w.day);
  final b = DateTime.utc(today.year, today.month, today.day);
  final days = b.difference(a).inDays;
  if (days <= 0) return 'today';
  if (days == 1) return 'yesterday';
  if (days < 7) return '$days days ago';
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  return '${w.day} ${months[w.month - 1]}${w.year == today.year ? '' : ' ${w.year}'}';
}

/// "34%". A book that has been started never reads "0%".
String percentLabel(double progress) =>
    '${progress <= 0 ? 0 : (progress * 100).round().clamp(1, 100)}%';

/// The chapter the reader is in, by its name. Null when that is only [e]'s own
/// name again, as it is in an article of one part: whole or cut short, and
/// whatever [e] has been called since.
String? placeIn(LibraryEntry e) {
  String plain(String s) => s.trim().replaceAll(RegExp(r'\s+'), ' ').toLowerCase();
  final where = e.where?.trim() ?? '';
  if (where.isEmpty) return null;
  final cut = where.endsWith('…');
  final start = plain(cut ? where.substring(0, where.length - 1) : where);
  for (final name in [e.title, e.ownTitle ?? e.title].map(plain)) {
    if (name == plain(where) || (cut && name.startsWith(start))) return null;
  }
  return where;
}

/// Where the reader stands in [e], in words.
String progressLine(LibraryEntry e) {
  // A backup restored here never brings an audiobook's files.
  if (e.audioAway) return audioFilesAwayText;
  if (e.finished) return 'Finished';
  final where = placeIn(e);
  if (e.openedAt == null || e.progress <= 0) {
    return 'Not started · added ${relativeDay(e.addedAt)}';
  }
  final pct = percentLabel(e.progress);
  return where != null ? '$pct · $where' : '$pct · read ${relativeDay(e.openedAt!, startHour: dayStartsAtHour)}';
}

/// How long an article takes, or what is left of it, as its tile and its page
/// say: "8 min · added today", "35% · 5 min left".
String articleLine(LibraryEntry e, {double speed = 1}) {
  if (e.finished) return progressLine(e);
  if (e.onlyWatched) {
    final long = videoLength(e.video!.seconds);
    final when = e.video!.begun ? 'watched ${relativeDay(e.lastTouched, startHour: dayStartsAtHour)}' : 'added ${relativeDay(e.addedAt)}';
    return long.isEmpty ? 'Video · $when' : '$long video · $when';
  }
  if (e.wordCount <= 0) return progressLine(e);
  final time = tileTime(wordsLeft(e), speed: speed);
  return e.progress <= 0 ? '$time · added ${relativeDay(e.addedAt)}' : '${percentLabel(e.progress)} · $time left';
}

/// One book on the shelf: cover, title, author, what it is and how long it
/// takes to hear, and where you are in it.
class BookRow extends StatelessWidget {
  const BookRow({
    super.key,
    required this.entry,
    required this.onOpen,
    required this.onMenu,
    this.onLongPress,
    this.selected = false,
    this.selecting = false,
    this.articleView = false,
  });

  final LibraryEntry entry;
  final VoidCallback onOpen;
  final VoidCallback onMenu;
  final VoidCallback? onLongPress;
  final bool selected;
  final bool selecting;
  final bool articleView;

  @override
  Widget build(BuildContext context) =>
      BookTint(bookId: entry.id, cover: entry.shownCover, theme: false, child: Builder(builder: _body));

  Widget _body(BuildContext context) {
    final e = entry;
    final away = e.audioAway;
    final byline = [if (e.authorLine.isNotEmpty) e.authorLine, if (e.site != null) e.site!].join(' · ');
    final facts = [
      e.formatLabel,
      if (e.language != null) languageName(e.language!),
      if (e.wordCount > 0) listenLength(e.wordCount, speed: speedOf(e)),
    ];
    final radius = BorderRadius.circular(Radii.row + 4);
    final duration = Motion.of(context, Motion.quick);
    // The fill eases between plain and chosen with the border below.
    return TweenAnimationBuilder<Color?>(
      tween: ColorTween(end: selected ? Skin.accentOf(context).withValues(alpha: 0.14) : Skin.capsuleOn(context)),
      duration: duration,
      curve: Motion.out,
      builder: (context, fill, child) => Material(
        color: fill,
        borderRadius: radius,
        clipBehavior: Clip.antiAlias,
        child: child,
      ),
      child: InkWell(
        onTap: onOpen,
        onLongPress: onLongPress ?? onMenu,
        child: AnimatedContainer(
          duration: duration,
          curve: Motion.out,
          decoration: BoxDecoration(
            borderRadius: radius,
            border: Border.all(
              color: selected ? Skin.accentOf(context) : Skin.outlineOn(context),
              width: selected ? 1.5 : 1,
            ),
          ),
          padding: const EdgeInsets.fromLTRB(Gap.m, Gap.m, Gap.xs, Gap.m),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _SelectableCover(entry: e, width: 62, selected: selected, titled: !articleView),
              const SizedBox(width: 14),
              Expanded(
                child: ConstrainedBox(
                  // Every row the same height as its cover, author or not.
                  constraints: const BoxConstraints(minHeight: 93),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            e.title,
                            maxLines: articleView ? 3 : 2,
                            overflow: TextOverflow.ellipsis,
                            style: Skin.title(context, size: 17.5).copyWith(height: 1.18),
                          ),
                          if (byline.isNotEmpty) ...[
                            const SizedBox(height: 2),
                            Text(
                              byline,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Skin.label(context, size: 13.5),
                            ),
                          ],
                          if (!articleView) ...[
                            const SizedBox(height: Gap.s),
                            Wrap(
                              spacing: 5,
                              runSpacing: 5,
                              children: [for (final f in facts) TagChip(f)],
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: Gap.s),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (e.progress > 0 && !e.finished)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 5, right: Gap.m),
                              child: Progress(e.progress),
                            ),
                          Text(
                            inCapitals(articleView ? articleLine(e, speed: speedOf(e)) : progressLine(e)),
                            maxLines: away ? 2 : 1,
                            overflow: TextOverflow.ellipsis,
                            style: Skin.meta(context, size: 10.5,
                                color: e.finished || away ? Skin.accentInkOf(context) : null),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              AnimatedSwitcher(
                duration: duration,
                switchInCurve: Motion.out,
                switchOutCurve: const Interval(0.5, 1),
                child: selecting
                    ? Padding(
                        key: ValueKey(selected),
                        padding: const EdgeInsets.all(Gap.m),
                        child: Icon(
                          selected ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
                          color: selected ? Skin.accentInkOf(context) : Skin.inkFaintOn(context),
                        ),
                      )
                    : IconButton(
                        key: const ValueKey('more'),
                        tooltip: 'More',
                        onPressed: onMenu,
                        icon: Icon(Icons.more_vert_rounded, color: Skin.inkSoftOn(context)),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// One book in the cover grid: the cover fills the tile, and what the list
/// spells out (title, author, progress) sits on a dark translucent band
/// across its foot, the way novel readers show a shelf. An article's has the
/// site it is from. Format, language and length are on the book's page.
class BookTile extends StatelessWidget {
  const BookTile({
    super.key,
    required this.entry,
    required this.onOpen,
    required this.onLongPress,
    this.selected = false,
    this.articleView = false,
  });

  final LibraryEntry entry;
  final VoidCallback onOpen;
  final VoidCallback onLongPress;
  final bool selected;
  final bool articleView;

  @override
  Widget build(BuildContext context) =>
      BookTint(bookId: entry.id, cover: entry.shownCover, theme: false, child: Builder(builder: _body));

  Widget _body(BuildContext context) {
    final e = entry;
    const white = Colors.white;
    final radius = BorderRadius.circular(Radii.row - 4);
    return Semantics(
      button: true,
      selected: selected,
      label: e.title,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onOpen,
        onLongPress: onLongPress,
        child: LayoutBuilder(
          builder: (context, c) {
            final w = c.maxWidth;
            final small = w < 145;
            // Inside a scene's frame, not over it.
            final inset = Skin.sceneOf(context) == null ? 7.0 : 7 + (w * 0.06).clamp(2.5, 9.0);
            return AnimatedContainer(
              duration: Motion.of(context, Motion.quick),
              curve: Motion.out,
              decoration: BoxDecoration(
                borderRadius: radius,
                border: Border.all(color: selected ? Skin.accentOf(context) : Colors.transparent, width: 2.5),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.25),
                    blurRadius: 12,
                    offset: const Offset(0, 5),
                  ),
                ],
              ),
              // No clip round it all: the cover, the band and the chosen
              // tint each have the tile's corners of their own (see
              // _CoverPicture).
              child: Stack(
                fit: StackFit.expand,
                children: [
                  CoverHero(
                    entry: e,
                    titled: false,
                    child: BookCover(
                        entry: e,
                        width: w,
                        shadow: false,
                        titled: false,
                        framed: false,
                        siteIcon: false,
                        corners: radius,
                        faded: BookCover.fadedCover(e)),
                  ),
                  // The band: clear at the top, and dark enough from its first
                  // line down for white text on any cover, a page of print too.
                  Positioned.fill(
                    child: CustomMultiChildLayout(
                      delegate: _TileLayout(clear: small ? 24 : 34, inset: inset),
                      children: [
                        LayoutId(
                          id: 'band',
                          child: CustomPaint(
                            painter: _BandPainter(clear: small ? 24 : 34, radius: radius),
                            child: Padding(
                              padding: small ? const EdgeInsets.fromLTRB(8, 24, 8, 8) : const EdgeInsets.fromLTRB(10, 34, 10, 10),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (e.site != null)
                                    Padding(
                                      padding: const EdgeInsets.only(bottom: 2),
                                      child: Text(
                                        e.site!,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: Skin.ui(
                                            size: small ? 10.5 : 11.5,
                                            weight: FontWeight.w600,
                                            color: Skin.accentSoftOf(context)),
                                      ),
                                    ),
                                  WholeWords(
                                    e.title,
                                    // Less the border and the band's sides.
                                    room: w - 5 - (small ? 16 : 20),
                                    maxLines: articleView || e.site != null ? 5 : 2,
                                    style: Skin.title(context, size: small ? 13 : 15.5, color: white).copyWith(height: 1.15),
                                  ),
                                  if (e.authorLine.isNotEmpty)
                                    Text(
                                      e.authorLine,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: Skin.ui(
                                          size: small ? 11 : 12, weight: FontWeight.w500, color: white.withValues(alpha: 0.75)),
                                    ),
                                  if (e.audioAway) ...[
                                    const SizedBox(height: 6),
                                    Text(
                                      audioFilesAwayText,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: Skin.ui(size: 11.5, weight: FontWeight.w600, color: white),
                                    ),
                                  ],
                                  if (e.progress > 0 && !e.finished) ...[
                                    const SizedBox(height: 7),
                                    Progress(e.progress,
                                        height: 3, track: white.withValues(alpha: 0.22), color: Skin.accentSoftOf(context)),
                                  ],
                                ],
                              ),
                            ),
                          ),
                        ),
                        if (e.shownCover == null)
                          if (SiteIcon.of(e, w * 0.36) case final icon?) LayoutId(id: 'icon', child: icon),
                      ],
                    ),
                  ),
                  // A scene theme's frame round the whole tile.
                  if (Skin.sceneOf(context) case final scene?)
                    Positioned.fill(
                      child: IgnorePointer(
                        // Kept inside the tile's corners: parts of a frame
                        // reach past its edge.
                        child: CustomPaint(painter: CoverFramePainter(scene, radius.topLeft.x, within: radius)),
                      ),
                    ),
                  Positioned.fill(
                    child: Padding(
                      padding: EdgeInsets.all(inset),
                      child: CustomMultiChildLayout(
                        delegate: _TileCorners(),
                        children: [
                          LayoutId(id: 'left', child: _StatusBadge(entry: e)),
                          // What is left of an article, which is picked by how
                          // long it takes as much as by its name.
                          if (articleView && !e.finished && (e.wordCount > 0 || e.video != null))
                            LayoutId(id: 'right', child: _TileLabel(timeLeft(e, speed: speedOf(e)), video: e.video != null))
                          else if (e.anthology)
                            LayoutId(id: 'right', child: const _AnthologyMark()),
                        ],
                      ),
                    ),
                  ),
                  Positioned.fill(
                    child: _Chosen(
                      selected: selected,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: Skin.accentOf(context).withValues(alpha: 0.30),
                          borderRadius: radius,
                        ),
                        child: const Align(
                          alignment: Alignment(0, -0.4),
                          child: Icon(Icons.check_circle_rounded, color: Colors.white, size: 34),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

/// What stands in the two upper corners of a tile: only the right one, on a
/// tile too narrow for both.
class _TileCorners extends MultiChildLayoutDelegate {
  @override
  void performLayout(Size size) {
    final room = BoxConstraints.loose(size);
    final right = hasChild('right') ? layoutChild('right', room) : Size.zero;
    if (hasChild('right')) positionChild('right', Offset(size.width - right.width, 0));
    final left = layoutChild('left', room);
    final both = right.isEmpty || left.width + 3 + right.width <= size.width;
    // Out of sight, as a child has to be put somewhere.
    positionChild('left', both ? Offset.zero : const Offset(-9999, 0));
  }

  @override
  bool shouldRelayout(_TileCorners old) => false;
}

/// "34%", "NEW" or "DONE", top left of a tile.
class _StatusBadge extends StatelessWidget {
  const _StatusBadge({required this.entry});

  final LibraryEntry entry;

  @override
  Widget build(BuildContext context) {
    final e = entry;
    final loud = e.finished || e.progress <= 0;
    final label = e.finished ? 'DONE' : (e.progress > 0 ? percentLabel(e.progress) : 'NEW');
    return _TileLabel(label, loud: loud);
  }
}

/// A few letters in a pill, at the top of a tile.
class _TileLabel extends StatelessWidget {
  const _TileLabel(this.label, {this.loud = false, this.video = false});

  final String label;
  final bool loud;

  /// Marked as a video.
  final bool video;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
        decoration: BoxDecoration(
          color: loud ? Skin.accentFillOf(context) : Colors.black.withValues(alpha: 0.68),
          borderRadius: BorderRadius.circular(Radii.pill),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (video) ...[
              const Icon(Icons.play_arrow_rounded, size: 13, color: Colors.white, semanticLabel: 'Video'),
              if (label.isNotEmpty) const SizedBox(width: 1),
            ],
            Text(label, style: Skin.meta(context, size: 10, color: loud ? Skin.onAccentOf(context) : Colors.white)),
          ],
        ),
      );
}

/// The star of what is in the anthology, at the top right of its tile.
class _AnthologyMark extends StatelessWidget {
  const _AnthologyMark();

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.68), shape: BoxShape.circle),
        child: Icon(Icons.star_rounded, size: 14, color: Skin.accentSoftOf(context), semanticLabel: 'In your anthology'),
      );
}

class _SelectableCover extends StatelessWidget {
  const _SelectableCover({required this.entry, required this.width, required this.selected, required this.titled});

  final LibraryEntry entry;
  final double width;
  final bool selected;
  final bool titled;

  @override
  Widget build(BuildContext context) => Stack(
        children: [
          CoverHero(
              entry: entry,
              titled: titled,
              child: BookCover(entry: entry, width: width, titled: titled, faded: BookCover.fadedCover(entry))),
          if (entry.finished || entry.anthology)
            Positioned(
              right: 4,
              top: 4,
              child: Container(
                padding: const EdgeInsets.all(2),
                decoration: BoxDecoration(color: Skin.accentFillOf(context), shape: BoxShape.circle),
                child: entry.anthology
                    ? Icon(Icons.star_rounded, size: 12, color: Skin.onAccentOf(context), semanticLabel: 'In your anthology')
                    : Icon(Icons.check_rounded, size: 12, color: Skin.onAccentOf(context)),
              ),
            ),
          Positioned.fill(
            child: _Chosen(
              selected: selected,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: Skin.accentOf(context).withValues(alpha: 0.35),
                  borderRadius: BorderRadius.circular((width * 0.07).clamp(4.0, Radii.chip)),
                  border: Border.all(color: Skin.accentOf(context), width: 2),
                ),
                child: const Center(
                  child: Icon(Icons.check_circle_rounded, color: Colors.white, size: 26),
                ),
              ),
            ),
          ),
        ],
      );
}

/// The mark over a chosen book, fading in and out rather than blinking.
class _Chosen extends StatelessWidget {
  const _Chosen({required this.selected, required this.child});

  final bool selected;
  final Widget child;

  @override
  Widget build(BuildContext context) => IgnorePointer(
        child: AnimatedOpacity(
          opacity: selected ? 1 : 0,
          duration: Motion.of(context, Motion.quick),
          curve: Motion.out,
          child: child,
        ),
      );
}
