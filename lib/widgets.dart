import 'dart:ui';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'models.dart';
import 'tv.dart';

const kAccent = Color(0xFF8B5CF6);
const kAccent2 = Color(0xFF6366F1);
const kBg = Color(0xFF07070F);
const kSurface = Color(0xFF12121E);

ThemeData cineTheme() {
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
      side: BorderSide(color: Colors.white.withValues(alpha: 0.14)),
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
        borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.12)),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(28),
        borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.12)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(28),
        borderSide: const BorderSide(color: kAccent),
      ),
    ),
    focusColor: kAccent.withValues(alpha: 0.35),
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

/// Frosted-glass container: blur + translucent fill + hairline highlight,
/// the "iOS 27 glassy" look applied to Material 3 surfaces.
class Glass extends StatelessWidget {
  final Widget child;
  final double radius;
  final EdgeInsetsGeometry? padding;
  const Glass({super.key, required this.child, this.radius = 28, this.padding});

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
        child: Container(
          padding: padding,
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(radius),
            border: Border.all(color: Colors.white.withValues(alpha: 0.18)),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                Colors.white.withValues(alpha: 0.14),
                Colors.white.withValues(alpha: 0.04),
              ],
            ),
          ),
          child: child,
        ),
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
    flexibleSpace: ClipRect(
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
        child: Container(
          decoration: BoxDecoration(
            color: kBg.withValues(alpha: 0.55),
            border: Border(
              bottom: BorderSide(color: Colors.white.withValues(alpha: 0.10)),
            ),
          ),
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
  const TvFocusable({
    super.key,
    required this.child,
    this.onTap,
    this.onFocus,
    this.autofocus = false,
    this.radius = 16,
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
      autofocus: widget.autofocus,
      onFocusChange: (f) {
        setState(() => _focused = f);
        if (f) {
          widget.onFocus?.call();
          if (tv) {
            Scrollable.ensureVisible(context,
                alignment: 0.5,
                duration: const Duration(milliseconds: 260),
                curve: Curves.easeOut);
          }
        }
      },
      onKeyEvent: (node, event) {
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
        child: AnimatedScale(
          scale: tv && _focused ? 1.07 : 1.0,
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(widget.radius),
              border: Border.all(
                color: tv && _focused ? kAccent : Colors.transparent,
                width: 3,
              ),
              boxShadow: tv && _focused
                  ? [
                      BoxShadow(
                          color: kAccent.withValues(alpha: 0.55),
                          blurRadius: 22,
                          spreadRadius: 2)
                    ]
                  : const [],
            ),
            child: widget.child,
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
  const PosterImage(
      {super.key, this.url, this.width, this.height, this.radius = 16});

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
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: CachedNetworkImage(
        imageUrl: url!,
        width: width,
        height: height,
        fit: BoxFit.cover,
        placeholder: (_, __) => placeholder,
        errorWidget: (_, __, ___) => placeholder,
      ),
    );
  }
}

class PosterCard extends StatelessWidget {
  final MetaItem item;
  final VoidCallback onTap;
  final VoidCallback? onFocus;
  final double width;
  const PosterCard(
      {super.key,
      required this.item,
      required this.onTap,
      this.onFocus,
      this.width = 128});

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
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontWeight: FontWeight.w600, fontSize: 13.5)),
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

class SectionRow extends StatelessWidget {
  final String title;
  final List<MetaItem> items;
  final void Function(MetaItem) onTap;
  final void Function(MetaItem)? onFocusItem;
  final VoidCallback? onSeeAll;
  const SectionRow({
    super.key,
    required this.title,
    required this.items,
    required this.onTap,
    this.onFocusItem,
    this.onSeeAll,
  });

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) return const SizedBox.shrink();
    final tv = TvController.instance.isTv;
    final cardWidth = tv ? 176.0 : 128.0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(tv ? 28 : 18, tv ? 30 : 22, 8, 12),
          child: Row(children: [
            Expanded(
              child: Text(title,
                  style: TextStyle(
                      fontSize: tv ? 25 : 19, fontWeight: FontWeight.w800)),
            ),
            if (onSeeAll != null)
              TextButton(onPressed: onSeeAll, child: const Text('See all')),
          ]),
        ),
        SizedBox(
          height: cardWidth * 1.5 + 64,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: EdgeInsets.symmetric(horizontal: tv ? 28 : 18),
            itemCount: items.length,
            separatorBuilder: (_, __) => SizedBox(width: tv ? 18 : 12),
            itemBuilder: (_, i) => PosterCard(
                item: items[i],
                width: cardWidth,
                onTap: () => onTap(items[i]),
                onFocus: () => onFocusItem?.call(items[i])),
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
