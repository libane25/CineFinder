import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'models.dart';
import 'tv.dart';

const kAccent = Color(0xFF8B5CF6);
const kAccent2 = Color(0xFF6366F1);
const kBg = Color(0xFF07070F);
const kSurface = Color(0xFF12121E);

ButtonStyle _tvFocusStyle() => ButtonStyle(
      overlayColor: WidgetStateProperty.resolveWith((s) =>
          s.contains(WidgetState.focused)
              ? Colors.white.withValues(alpha: 0.30)
              : null),
      backgroundColor: WidgetStateProperty.resolveWith((s) =>
          s.contains(WidgetState.focused)
              ? Colors.white.withValues(alpha: 0.22)
              : null),
      // No border at all on TV: glass fill + glow only.
      side: WidgetStateProperty.all(BorderSide.none),
      shadowColor: WidgetStateProperty.resolveWith((s) =>
          s.contains(WidgetState.focused) ? kAccent : null),
      elevation: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.focused) ? 10 : 0),
      shape: WidgetStateProperty.all(
          RoundedRectangleBorder(borderRadius: BorderRadius.circular(999))),
    );

ThemeData cineTheme() {
  final tv = TvController.instance.isTv;
  final scheme = ColorScheme.fromSeed(
    seedColor: kAccent,
    brightness: Brightness.dark,
  ).copyWith(
    surface: kSurface,
    primary: kAccent,
    secondary: kAccent2,
  );
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: kBg,
    cardTheme: CardThemeData(
      color: kSurface,
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
    ),
    chipTheme: ChipThemeData(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
      side: BorderSide(
          color: tv ? Colors.transparent : Colors.white.withValues(alpha: 0.14)),
      backgroundColor: Colors.white.withValues(alpha: 0.06),
      selectedColor: kAccent.withValues(alpha: 0.85),
      labelStyle: const TextStyle(fontWeight: FontWeight.w600),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: kAccent,
        foregroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
        padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 13),
        textStyle: const TextStyle(fontWeight: FontWeight.w700),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: Colors.white.withValues(alpha: 0.07),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(28),
        borderSide: BorderSide(
            color: tv ? Colors.transparent : Colors.white.withValues(alpha: 0.12)),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(28),
        borderSide: BorderSide(
            color: tv ? Colors.transparent : Colors.white.withValues(alpha: 0.12)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(28),
        borderSide: BorderSide(color: tv ? Colors.transparent : kAccent),
      ),
    ),
    // TV: D-pad focus must be unmistakable on every Material control
    // (buttons, chips, ListTiles, switches, segmented buttons).
    // White, not accent-blue: the blue focus wash/lines around
    // posters and buttons read as a glitch on TV.
    focusColor: TvController.instance.isTv
        ? kAccent.withValues(alpha: 0.30)
        : kAccent.withValues(alpha: 0.35),
    // Material buttons/chips get an unmistakable white focus ring.
    textButtonTheme: TvController.instance.isTv
        ? TextButtonThemeData(style: _tvFocusStyle())
        : null,
    iconButtonTheme: TvController.instance.isTv
        ? IconButtonThemeData(style: _tvFocusStyle())
        : null,
    splashFactory: TvController.instance.isTv ? NoSplash.splashFactory : null,
    listTileTheme: ListTileThemeData(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      selectedTileColor: TvController.instance.isTv
          ? Colors.white.withValues(alpha: 0.14)
          : kAccent.withValues(alpha: 0.25),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
    ),
  );
}

/// Material 3 settings-row icon: rounded/filled glyph inside a tonal
/// squircle container (secondaryContainer / onSecondaryContainer),
/// consistent 40dp size across all settings rows.
class SettingsIcon extends StatelessWidget {
  final IconData icon;
  const SettingsIcon(this.icon, {super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: 40,
      height: 40,
      decoration: BoxDecoration(
        color: scheme.secondaryContainer,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Icon(icon, size: 22, color: scheme.onSecondaryContainer),
    );
  }
}

/// Fake-glass container: translucent gradient fill + hairline border +
/// top highlight. Guardrail: NO BackdropFilter anywhere (player, cards,
/// bars) — real backdrop blur costs a full saveLayer per frame while
/// scrolling/focusing/playing and stutters on phone and 32-bit TV alike.
/// The gradient + border sells the glass look at zero blur cost.
class Glass extends StatelessWidget {
  final Widget child;
  final double radius;
  final EdgeInsetsGeometry? padding;

  /// Dense dark fake glass for floating chrome over scrolling content
  /// (bottom pill): glassy rim/highlight, but near-opaque dark fill so
  /// posters underneath do not show through or wash out labels.
  final bool dense;
  const Glass(
      {super.key,
      required this.child,
      this.radius = 28,
      this.padding,
      this.dense = false});

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: Container(
        padding: padding,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(radius),
          // No white border anywhere on TV; glass gradient only.
          border: Border.all(
              color: TvController.instance.isTv
                  ? Colors.transparent
                  : Colors.white.withValues(alpha: dense ? 0.22 : 0.18)),
          boxShadow: dense
              ? [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.45),
                    blurRadius: 24,
                    offset: const Offset(0, 10),
                  ),
                ]
              : null,
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: dense
                ? const [
                    Color(0xF21C1C22),
                    Color(0xEB141418),
                    Color(0xE60E0E12),
                  ]
                : [
                    Colors.white.withValues(alpha: 0.16),
                    Colors.white.withValues(alpha: 0.07),
                    Colors.white.withValues(alpha: 0.04),
                  ],
            stops: const [0, 0.45, 1],
          ),
        ),
        child: child,
      ),
    );
  }
}

/// Glass top app bar used by secondary screens.
PreferredSizeWidget glassAppBar(BuildContext context, String title,
    {List<Widget>? actions}) {
  return AppBar(
    title: Text(title, style: const TextStyle(fontWeight: FontWeight.w800)),
    backgroundColor: Colors.transparent,
    surfaceTintColor: Colors.transparent,
    elevation: 0,
    actions: actions,
    // Fake glass: translucent fill + hairline, no BackdropFilter.
    flexibleSpace: Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            kBg.withValues(alpha: 0.92),
            kBg.withValues(alpha: 0.78),
          ],
        ),
        border: TvController.instance.isTv
            ? null
            : Border(
                bottom:
                    BorderSide(color: Colors.white.withValues(alpha: 0.10)),
              ),
      ),
    ),
  );
}

/// D-pad focus wrapper: scale + accent glow when focused (TV), plain
/// tap target on phone. Enter/Select/Space activates.
class TvFocusable extends StatefulWidget {
  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onFocus;
  final bool autofocus;
  final double radius;
  final FocusNode? focusNode;

  /// Explicit D-pad overrides (return true = handled). Used for
  /// deterministic rail <-> content movement instead of relying only
  /// on geometric traversal.
  final bool Function()? onArrowRight;
  final bool Function()? onArrowLeft;
  final bool Function()? onArrowUp;
  final bool Function()? onArrowDown;

  /// Home rows handle scrolling themselves (vertical-only row moves,
  /// no horizontal jump); ensureVisible scrolls every ancestor
  /// scrollable, which dragged rows sideways on Up/Down.
  final bool ensureVisibleOnFocus;
  const TvFocusable({
    super.key,
    required this.child,
    this.onTap,
    this.onFocus,
    this.autofocus = false,
    this.radius = 16,
    this.focusNode,
    this.onArrowRight,
    this.onArrowLeft,
    this.onArrowUp,
    this.onArrowDown,
    this.ensureVisibleOnFocus = true,
  });

  @override
  State<TvFocusable> createState() => _TvFocusableState();
}

class _TvFocusableState extends State<TvFocusable> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final tv = TvController.instance.isTv;
    return Focus(
      focusNode: widget.focusNode,
      autofocus: widget.autofocus,
      onFocusChange: (f) {
        setState(() => _focused = f);
        if (f) {
          widget.onFocus?.call();
          if (tv && widget.ensureVisibleOnFocus) {
            // Minimal scroll only: alignment 0.5 re-centered the whole
            // page on every D-pad press (vertical jump + stutter).
            // Instant jump on TV: an animated scroll moves the target
            // while the next D-pad press is already being traversed,
            // so focus lands somewhere the user did not aim at.
            Scrollable.ensureVisible(context,
                alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
                duration: Duration.zero);
          }
        }
      },
      onKeyEvent: (node, event) {
        if (event is KeyDownEvent || event is KeyRepeatEvent) {
          if (event.logicalKey == LogicalKeyboardKey.arrowRight &&
              (widget.onArrowRight?.call() ?? false)) {
            return KeyEventResult.handled;
          }
          if (event.logicalKey == LogicalKeyboardKey.arrowLeft &&
              (widget.onArrowLeft?.call() ?? false)) {
            return KeyEventResult.handled;
          }
          if (event.logicalKey == LogicalKeyboardKey.arrowUp &&
              (widget.onArrowUp?.call() ?? false)) {
            return KeyEventResult.handled;
          }
          if (event.logicalKey == LogicalKeyboardKey.arrowDown &&
              (widget.onArrowDown?.call() ?? false)) {
            return KeyEventResult.handled;
          }
        }
        if (event is KeyDownEvent &&
            (event.logicalKey == LogicalKeyboardKey.enter ||
                event.logicalKey == LogicalKeyboardKey.select ||
                event.logicalKey == LogicalKeyboardKey.space ||
                event.logicalKey == LogicalKeyboardKey.gameButtonA)) {
          widget.onTap?.call();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: GestureDetector(
        onTap: widget.onTap,
        // RepaintBoundary: focus animation repaints only this card,
        // not the whole row/page behind it.
        child: RepaintBoundary(
          child: AnimatedScale(
            scale: tv && _focused ? 1.07 : 1.0,
            duration: Duration(milliseconds: tv ? 160 : 180),
            curve: Curves.easeOut,
            child: AnimatedContainer(
              duration: Duration(milliseconds: tv ? 160 : 180),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(widget.radius),
                // No border line (the old accent border showed as blue
                // lines around posters). Focus = scale + soft white
                // halo fill behind the card, Stremio-style, still
                // zero blur/offscreen cost.
                // Glass selection only: translucent fill + accent
                // glow + scale. No white border anywhere on TV.
                gradient: tv && _focused
                    ? LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [
                          Colors.white.withValues(alpha: 0.22),
                          kAccent.withValues(alpha: 0.28),
                          Colors.white.withValues(alpha: 0.08),
                        ],
                      )
                    : null,
                color: tv && _focused ? null : Colors.transparent,
                boxShadow: tv && _focused
                    ? [
                        BoxShadow(
                            color: kAccent.withValues(alpha: 0.55),
                            blurRadius: 22,
                            spreadRadius: 2)
                      ]
                    : null,
              ),
              child: widget.child,
            ),
          ),
        ),
      ),
    );
  }
}

class PosterImage extends StatelessWidget {
  final String? url;
  final double? width;
  final double? height;
  final double radius;
  final int? maxCacheWidth;
  const PosterImage(
      {super.key,
      this.url,
      this.width,
      this.height,
      this.radius = 16,
      this.maxCacheWidth});

  @override
  Widget build(BuildContext context) {
    final placeholder = Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF1E1B4B), Color(0xFF312E81)],
        ),
      ),
      child: const Icon(Icons.movie_outlined, color: Colors.white38, size: 34),
    );
    if (url == null || url!.isEmpty) return placeholder;
    final tv = TvController.instance.isTv;
    // Decode at display size, not source size: posterLarge/backdrops are
    // full-resolution; decoding dozens at native size is what made TV
    // poster rows stutter and run out of texture memory.
    final dpr = MediaQuery.of(context).devicePixelRatio;
    final cacheW = width != null && width!.isFinite
        ? (width! * dpr).round().clamp(80, tv ? 640 : 1080)
        : (maxCacheWidth ?? (tv ? 640 : 1280));
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: CachedNetworkImage(
        imageUrl: url!,
        width: width,
        height: height,
        fit: BoxFit.cover,
        memCacheWidth: cacheW,
        fadeInDuration: tv ? Duration.zero : const Duration(milliseconds: 300),
        placeholder: (_, __) => placeholder,
        errorWidget: (_, __, ___) => placeholder,
      ),
    );
  }
}

/// Full-screen backdrop that never flashes: the previous image stays
/// up until the next one is fully decoded (precached), then a plain
/// opacity crossfade. The old AnimatedSwitcher + scale zoom swapped
/// to a bright placeholder gradient while the new backdrop loaded
/// (light glitch) and resampled every frame on weak TV GPUs.
class SmoothBackdrop extends StatefulWidget {
  final String? url;
  const SmoothBackdrop({super.key, required this.url});
  @override
  State<SmoothBackdrop> createState() => _SmoothBackdropState();
}

class _SmoothBackdropState extends State<SmoothBackdrop> {
  String? _shown;
  String? _incoming;
  bool _incomingReady = false;

  @override
  void initState() {
    super.initState();
    _load(widget.url);
  }

  @override
  void didUpdateWidget(SmoothBackdrop old) {
    super.didUpdateWidget(old);
    if (old.url != widget.url) _load(widget.url);
  }

  void _load(String? url) {
    if (url == null || url.isEmpty) return;
    if (url == _shown || url == _incoming) return;
    _incoming = url;
    _incomingReady = false;
    precacheImage(CachedNetworkImageProvider(url, maxWidth: 960), context)
        .then((_) {
      if (!mounted || _incoming != url) return;
      setState(() => _incomingReady = true);
      Future.delayed(const Duration(milliseconds: 300), () {
        if (mounted && _incoming == url) {
          setState(() {
            _shown = url;
            _incoming = null;
            _incomingReady = false;
          });
        }
      });
    }).catchError((_) {});
  }

  Widget _layer(String url) => CachedNetworkImage(
        imageUrl: url,
        fit: BoxFit.cover,
        memCacheWidth: 960,
        fadeInDuration: Duration.zero,
        placeholder: (_, __) => const ColoredBox(color: kBg),
        errorWidget: (_, __, ___) => const ColoredBox(color: kBg),
      );

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: kBg,
      child: Stack(fit: StackFit.expand, children: [
        if (_shown != null) Positioned.fill(child: _layer(_shown!)),
        if (_incoming != null && _incoming != _shown)
          Positioned.fill(
            child: AnimatedOpacity(
              opacity: _incomingReady ? 1 : 0,
              duration: const Duration(milliseconds: 260),
              curve: Curves.easeOut,
              child: _layer(_incoming!),
            ),
          ),
      ]),
    );
  }
}

class PosterCard extends StatelessWidget {
  final MetaItem item;
  final VoidCallback onTap;
  final VoidCallback? onFocus;
  final double width;
  final FocusNode? focusNode;
  final bool autofocus;
  final bool Function()? onArrowRight;
  final bool Function()? onArrowLeft;
  final bool Function()? onArrowUp;
  final bool Function()? onArrowDown;
  final bool ensureVisibleOnFocus;
  const PosterCard(
      {super.key,
      required this.item,
      required this.onTap,
      this.onFocus,
      this.width = 128,
      this.focusNode,
      this.autofocus = false,
      this.onArrowRight,
      this.onArrowLeft,
      this.onArrowUp,
      this.onArrowDown,
      this.ensureVisibleOnFocus = true});

  @override
  Widget build(BuildContext context) {
    // Grid callers pass width: double.infinity to fill their cell. Deriving
    // the poster height from that (width * 1.5) gave an infinite height and
    // collapsed the whole grid (blank search results). Resolve a finite
    // width from the incoming constraints instead.
    return LayoutBuilder(builder: (context, constraints) {
      final effectiveWidth = width.isFinite
          ? width
          : (constraints.maxWidth.isFinite ? constraints.maxWidth : 128.0);
      return SizedBox(
        width: effectiveWidth,
        child: TvFocusable(
          onTap: onTap,
          onFocus: onFocus,
          focusNode: focusNode,
          autofocus: autofocus,
          onArrowRight: onArrowRight,
          onArrowLeft: onArrowLeft,
          onArrowUp: onArrowUp,
          onArrowDown: onArrowDown,
          ensureVisibleOnFocus: ensureVisibleOnFocus,
          child: Padding(
            padding: const EdgeInsets.all(3),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Stack(
                  children: [
                    AspectRatio(
                      aspectRatio: 2 / 3,
                      child: PosterImage(
                          url: item.posterLarge,
                          width: effectiveWidth,
                          height: effectiveWidth * 1.5),
                    ),
                    if (item.rating != null)
                      Positioned(
                        top: 6,
                        left: 6,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 7, vertical: 3),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.65),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Row(mainAxisSize: MainAxisSize.min, children: [
                            const Icon(Icons.star,
                                size: 12, color: Color(0xFFFACC15)),
                            const SizedBox(width: 3),
                            Text(item.rating!.toStringAsFixed(1),
                                style: const TextStyle(
                                    fontSize: 11, fontWeight: FontWeight.w700)),
                          ]),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 7),
                Text(item.name,
                    maxLines: TvController.instance.isTv ? 1 : 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: TvController.instance.isTv ? 12.5 : 13.5)),
                if (item.yearLabel.isNotEmpty)
                  Text(item.yearLabel,
                      style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.55),
                          fontSize: 12)),
              ],
            ),
          ),
        ),
      );
    });
  }
}

class SectionRow extends StatefulWidget {
  final String title;
  final List<MetaItem> items;
  final void Function(MetaItem) onTap;
  final void Function(MetaItem)? onFocusItem;
  final VoidCallback? onSeeAll;
  final bool Function(int index)? onArrowUpIndex;
  final bool Function(int index)? onArrowDownIndex;
  final void Function(List<FocusNode> nodes)? onRegisterNodes;

  /// TV home: lets the board reveal a landing card horizontally
  /// (only if not already fully visible) without ensureVisible
  /// dragging the row sideways on vertical moves.
  final void Function(ScrollController controller, double stride,
      double cardWidth, double padding)? onRegisterScroll;

  /// TV: first card takes focus when entering content from the rail,
  /// instead of traversal guessing (filters / See-all landing).
  final bool autofocusFirst;
  /// Mobile genre rows: larger poster cards (Wardhere 2026-12-28).
  /// TV size is unchanged.
  final bool bigPosters;
  const SectionRow({
    super.key,
    required this.title,
    required this.items,
    required this.onTap,
    this.onFocusItem,
    this.onSeeAll,
    this.onArrowUpIndex,
    this.onArrowDownIndex,
    this.onRegisterNodes,
    this.onRegisterScroll,
    this.autofocusFirst = false,
    this.bigPosters = false,
  });

  @override
  State<SectionRow> createState() => _SectionRowState();
}

class _SectionRowState extends State<SectionRow> {
  // One node per card: Left/Right move exactly one card (or stay at
  // the ends) instead of geometric traversal, which on a scrolling
  // row regularly landed two cards away or in the row above.
  List<FocusNode> _nodes = [];
  final _hScroll = ScrollController();

  @override
  void dispose() {
    _hScroll.dispose();
    for (final n in _nodes) {
      n.dispose();
    }
    super.dispose();
  }

  /// Scroll the row the minimum amount so card [i] is fully visible
  /// with the left padding intact; never scroll if already visible.
  void _reveal(int i, double cardWidth) {
    if (!_hScroll.hasClients) return;
    const pad = 36.0;
    final stride = cardWidth + 14;
    final left = pad + i * stride;
    final right = left + cardWidth;
    final pos = _hScroll.position;
    double? target;
    if (left < pos.pixels + pad) {
      target = left - pad;
    } else if (right > pos.pixels + pos.viewportDimension - 24) {
      target = right - pos.viewportDimension + 24;
    }
    if (target != null) {
      _hScroll.animateTo(target.clamp(0, pos.maxScrollExtent),
          duration: const Duration(milliseconds: 240),
          curve: Curves.easeOut);
    }
  }

  List<FocusNode> _syncNodes() {
    if (_nodes.length != widget.items.length) {
      for (final n in _nodes) {
        n.dispose();
      }
      _nodes = List.generate(widget.items.length, (_) => FocusNode());
    }
    return _nodes;
  }

  @override
  Widget build(BuildContext context) {
    if (widget.items.isEmpty) return const SizedBox.shrink();
    final tv = TvController.instance.isTv;
    final cardWidth = tv ? 112.0 : (widget.bigPosters ? 156.0 : 128.0);
    final nodes = tv ? _syncNodes() : const <FocusNode>[];
    if (tv) {
      widget.onRegisterNodes?.call(nodes);
      widget.onRegisterScroll?.call(_hScroll, cardWidth + 14, cardWidth, 36);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(tv ? 36 : 18, tv ? 20 : 22, 8, 10),
          child: Row(children: [
            Expanded(
              child: Text(widget.title,
                  style: TextStyle(
                      fontSize: tv ? 19 : 19, fontWeight: FontWeight.w800)),
            ),
            if (widget.onSeeAll != null)
              // Not a D-pad stop on TV: it sat between rows and stole
              // Up/Down landings. OK on a poster is the TV path.
              ExcludeFocus(
                excluding: tv,
                child: TextButton(
                    onPressed: widget.onSeeAll, child: const Text('See all')),
              ),
          ]),
        ),
        SizedBox(
          height: cardWidth * 1.5 + (tv ? 58 : 64),
          child: ListView.separated(
            clipBehavior: Clip.none,
            controller: tv ? _hScroll : null,
            scrollDirection: Axis.horizontal,
            cacheExtent: tv ? 360 : null,
            padding: EdgeInsets.symmetric(horizontal: tv ? 36 : 18),
            itemCount: widget.items.length,
            separatorBuilder: (_, __) => SizedBox(width: tv ? 14 : 12),
            itemBuilder: (_, i) => PosterCard(
                item: widget.items[i],
                width: cardWidth,
                focusNode: tv ? nodes[i] : null,
                autofocus: tv && widget.autofocusFirst && i == 0,
                ensureVisibleOnFocus: !tv,
                onArrowRight: tv
                    ? () {
                        if (i + 1 < nodes.length) {
                          nodes[i + 1].requestFocus();
                          _reveal(i + 1, cardWidth);
                        }
                        return true;
                      }
                    : null,
                onArrowLeft: tv && i > 0
                    ? () {
                        nodes[i - 1].requestFocus();
                        _reveal(i - 1, cardWidth);
                        return true;
                      }
                    : null,
                onArrowUp: tv && widget.onArrowUpIndex != null
                    ? () => widget.onArrowUpIndex!(i)
                    : null,
                onArrowDown: tv && widget.onArrowDownIndex != null
                    ? () => widget.onArrowDownIndex!(i)
                    : null,
                onTap: () => widget.onTap(widget.items[i]),
                onFocus: () => widget.onFocusItem?.call(widget.items[i])),
          ),
        ),
      ],
    );
  }
}

/// Numbered Top 10 row with big outlined rank numerals.
class Top10Row extends StatelessWidget {
  final List<MetaItem> items;
  final void Function(MetaItem) onTap;
  const Top10Row({super.key, required this.items, required this.onTap});

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(18, 22, 18, 12),
          child: Text('Top 10 Today',
              style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800)),
        ),
        SizedBox(
          height: 196,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            cacheExtent: 700,
            padding: const EdgeInsets.symmetric(horizontal: 18),
            itemCount: items.length,
            separatorBuilder: (_, __) => const SizedBox(width: 6),
            itemBuilder: (_, i) => TvFocusable(
              onTap: () => onTap(items[i]),
              child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                Text(
                  '${i + 1}',
                  style: TextStyle(
                    fontSize: 104,
                    height: 0.95,
                    fontWeight: FontWeight.w900,
                    foreground: Paint()
                      ..style = PaintingStyle.stroke
                      ..strokeWidth = 2.4
                      ..color = kAccent,
                  ),
                ),
                PosterImage(url: items[i].posterLarge, width: 118, height: 177),
              ]),
            ),
          ),
        ),
      ],
    );
  }
}

class SkeletonRow extends StatelessWidget {
  const SkeletonRow({super.key});

  @override
  Widget build(BuildContext context) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Container(
        margin: const EdgeInsets.fromLTRB(18, 22, 0, 12),
        width: 170,
        height: 20,
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(8),
        ),
      ),
      SizedBox(
        height: 192,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 18),
          itemCount: 6,
          separatorBuilder: (_, __) => const SizedBox(width: 12),
          itemBuilder: (_, __) => Container(
            width: 128,
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.06),
              borderRadius: BorderRadius.circular(16),
            ),
          ),
        ),
      ),
    ]);
  }
}

class EmptyState extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? message;
  final Widget? action;
  const EmptyState(
      {super.key,
      required this.icon,
      required this.title,
      this.message,
      this.action});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 54, color: Colors.white38),
          const SizedBox(height: 14),
          Text(title,
              textAlign: TextAlign.center,
              style:
                  const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
          if (message != null) ...[
            const SizedBox(height: 8),
            Text(message!,
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.white.withValues(alpha: 0.6))),
          ],
          if (action != null) ...[const SizedBox(height: 18), action!],
        ]),
      ),
    );
  }
}

/// Text input that is safe with a TV remote.
///
/// A raw [TextField] traps the D-pad: arrow keys move the text cursor
/// instead of focus, so on Providers/Search/Live TV the remote could
/// never leave the field (the "can't go further than the bar" bug).
/// On TV this renders a focusable field look-alike; OK opens a dialog
/// with a real autofocused [TextField] (system keyboard), and closing
/// it returns focus to the field. On phone it is a plain [TextField].
class TvTextField extends StatelessWidget {
  final TextEditingController controller;
  final String hintText;
  final IconData prefixIcon;
  final TextInputType? keyboardType;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  const TvTextField({
    super.key,
    required this.controller,
    required this.hintText,
    required this.prefixIcon,
    this.keyboardType,
    this.onChanged,
    this.onSubmitted,
  });

  Future<void> _edit(BuildContext context) async {
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: kSurface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        title: Text(hintText,
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
        content: TextField(
          controller: controller,
          autofocus: true,
          keyboardType: keyboardType,
          textInputAction: TextInputAction.done,
          onChanged: onChanged,
          onSubmitted: (v) => Navigator.pop(ctx, v),
          decoration:
              InputDecoration(hintText: hintText, prefixIcon: Icon(prefixIcon)),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, controller.text),
              child: const Text('Done')),
        ],
      ),
    );
    if (result != null) onSubmitted?.call(result);
  }

  @override
  Widget build(BuildContext context) {
    if (!TvController.instance.isTv) {
      return TextField(
        controller: controller,
        keyboardType: keyboardType,
        onChanged: onChanged,
        onSubmitted: onSubmitted,
        textInputAction: TextInputAction.search,
        decoration:
            InputDecoration(hintText: hintText, prefixIcon: Icon(prefixIcon)),
      );
    }
    return TvFocusable(
      radius: 28,
      onTap: () => _edit(context),
      child: Container(
        height: 56,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.07),
          borderRadius: BorderRadius.circular(28),
          border: Border.all(color: Colors.transparent),
        ),
        child: Row(children: [
          Icon(prefixIcon, color: Colors.white70),
          const SizedBox(width: 12),
          Expanded(
            child: ValueListenableBuilder<TextEditingValue>(
              valueListenable: controller,
              builder: (_, value, __) => Text(
                value.text.isEmpty ? hintText : value.text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 16,
                  color: value.text.isEmpty
                      ? Colors.white.withValues(alpha: 0.45)
                      : Colors.white,
                ),
              ),
            ),
          ),
          const Icon(Icons.keyboard_outlined, color: Colors.white38),
        ]),
      ),
    );
  }
}
