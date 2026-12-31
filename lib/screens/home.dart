import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../api.dart';
import '../islamic_kids.dart';
import '../kids.dart';
import '../models.dart';
import '../store.dart';
import '../tv.dart';
import '../widgets.dart';
import 'detail.dart';
import 'player.dart';

/// Phone hero height: never more than 52% of the screen, and never
/// taller than ~1.08x the card width (aspect cap), so S24 Ultra,
/// Pixel 9 Pro and iPhone all get the same proportions instead of a
/// fixed 460dp block eating smaller screens. 520 caps tablets.
double heroCarouselHeight(Size size) {
  final byScreen = size.height * 0.52;
  final byAspect = math.max(0.0, size.width - 32) * 1.08;
  return math.min(math.min(byScreen, byAspect), 520);
}

class _Section {
  final String title;
  final List<MetaItem> items;
  const _Section(this.title, this.items);
}

/// Home with genuinely different sections.
///
/// Every row is fetched from a different catalogue slice (different sort
/// catalogue, genre extra and/or skip offset) AND deduped against every
/// row above it by id, so the same title never repeats down the page —
/// the iOS home bug this replaces.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  static final _genres = kKidsMode
      ? ['Animation', 'Family', 'Comedy', 'Adventure', 'Fantasy', 'Sci-Fi']
      : [
          'Action',
          'Comedy',
          'Drama',
          'Sci-Fi',
          'Horror',
          'Animation',
          'Crime',
          'Romance',
        ];

  bool _loading = true;
  String? _error;
  List<MetaItem> _hero = [];
  List<_Section> _sections = [];
  List<MetaItem> _top10 = [];
  String _filter = 'All';
  List<MetaItem>? _genreGrid;
  bool _genreLoading = false;
  int _heroIndex = 0;
  // TV: hero follows D-pad focus via a notifier so moving focus only
  // rebuilds the hero, never the poster rows below (stutter source).
  final _focusedItem = ValueNotifier<MetaItem?>(null);
  Timer? _heroFocusTimer;
  final _heroController = PageController();
  final _scrollController = ScrollController();
  // Deterministic TV row navigation: row key -> card focus nodes,
  // in display order. Up/Down move exactly one row (same column),
  // first row Up scrolls back to the hero. Geometric traversal
  // trapped focus in Continue Watching / never returned to top.
  final _rowNodes = <String, List<FocusNode>>{};
  // Row key -> (controller, stride, cardWidth, padding) for minimal
  // horizontal reveal of a landing card.
  final _rowScroll = <String, (ScrollController, double, double, double)>{};
  List<String> _rowOrder = [];
  List<FocusNode> _continueNodes = [];
  final _continueScroll = ScrollController();
  Timer? _heroTimer;

  @override
  void initState() {
    super.initState();
    _load();
    _heroTimer = Timer.periodic(const Duration(seconds: 6), (_) {
      if (!mounted ||
          TvController.instance.isTv ||
          _hero.length < 2 ||
          !_heroController.hasClients) {
        return;
      }
      final next = (_heroIndex + 1) % _hero.length;
      _heroController.animateToPage(next,
          duration: const Duration(milliseconds: 650), curve: Curves.easeOut);
    });
  }

  @override
  void dispose() {
    _heroTimer?.cancel();
    _heroFocusTimer?.cancel();
    _heroController.dispose();
    _scrollController.dispose();
    _continueScroll.dispose();
    for (final n in _continueNodes) {
      n.dispose();
    }
    _focusedItem.dispose();
    super.dispose();
  }

  Future<List<MetaItem>> _safe(Future<List<MetaItem>> f) async {
    try {
      return await f;
    } catch (_) {
      return const [];
    }
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      // Distinct slices per section: sort catalogue + genre + skip offset.
      final results = await Future.wait([
        _safe(Api.catalog('movie', 'top')), // trending movies
        _safe(Api.catalog('series', 'top')), // trending series
        _safe(Api.catalog('movie', 'top', skip: 50)), // popular movies
        _safe(Api.catalog('series', 'top', skip: 50)), // popular series
        _safe(Api.catalog('movie', 'imdbRating')), // top rated
        _safe(Api.catalog('movie', 'year')), // new releases
        for (final g in _genres) _safe(Api.catalog('movie', 'top', genre: g)),
        // Kids build only: curated Islamic Kids row ([] otherwise).
        _safe(loadIslamicKidsRow()),
      ]);
      if (!mounted) return;

      final islamicKids = results[6 + _genres.length];
      // Islamic Kids ids are claimed first so no title repeats in
      // the hero or any row below it.
      final seen = <String>{for (final m in islamicKids) m.id};
      List<MetaItem> dedupe(List<MetaItem> items, {int take = 20}) {
        final out = <MetaItem>[];
        for (final m in items) {
          if (seen.add(m.id)) out.add(m);
          if (out.length >= take) break;
        }
        return out;
      }

      // Trending interleaves movies + series so it differs from both
      // Popular rows below it.
      final trending = <MetaItem>[];
      final tm = results[0], ts = results[1];
      for (var i = 0; i < tm.length || i < ts.length; i++) {
        if (i < tm.length) trending.add(tm[i]);
        if (i < ts.length) trending.add(ts[i]);
      }

      // Kids: the big hero posters are Islamic Kids titles only.
      // The Islamic Kids row below still shows the full row.
      final hero = (kKidsMode && islamicKids.isNotEmpty)
          ? islamicKids
              .where((m) =>
                  (m.background != null && m.background!.isNotEmpty) ||
                  (m.poster != null && m.poster!.isNotEmpty))
              .take(6)
              .toList()
          : dedupe(trending.where((m) => m.background != null).toList(),
              take: 6);
      final trendingRow = dedupe(trending);
      final popularMovies = dedupe(results[2]);
      // Kids: Top-10 big posters are Islamic Kids titles only too.
      final top10 = (kKidsMode && islamicKids.isNotEmpty)
          ? islamicKids.take(10).toList()
          : popularMovies.take(10).toList();
      final popularSeries = dedupe(results[3]);

      final topRatedRaw = List<MetaItem>.of(results[4])
        ..sort((a, b) => (b.rating ?? 0).compareTo(a.rating ?? 0));
      final topRated =
          dedupe(topRatedRaw.where((m) => (m.rating ?? 0) >= 7).toList());

      final newRaw = List<MetaItem>.of(results[5])
        ..sort((a, b) => (b.yearInt ?? 0).compareTo(a.yearInt ?? 0));
      final newReleases = dedupe(newRaw);

      final sections = <_Section>[
        // First row on Kids home; absent in the standard build.
        if (kKidsMode && islamicKids.isNotEmpty)
          _Section('Islamic Kids', islamicKids),
        _Section('Trending Now', trendingRow),
        _Section('Popular Movies', popularMovies),
        _Section('Popular Series', popularSeries),
        _Section('Top Rated', topRated),
        _Section('New Releases', newReleases),
      ];
      for (var i = 0; i < _genres.length; i++) {
        var row = dedupe(results[6 + i]);
        if (row.length < 8) {
          // Top up from the next slice of the same genre, still deduped.
          final more = await _safe(
              Api.catalog('movie', 'top', genre: _genres[i], skip: 50));
          row = [...row, ...dedupe(more, take: 20 - row.length)];
        }
        sections.add(_Section(_genres[i], row));
      }

      setState(() {
        _hero = hero;
        _top10 = top10;
        _sections = sections
            .where((s) => s.title == 'Islamic Kids'
                ? s.items.isNotEmpty
                : s.items.length >= 4)
            .toList();
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Could not load the catalogue. Check your connection.';
      });
    }
  }

  Future<void> _setFilter(String filter) async {
    setState(() {
      _filter = filter;
      _genreGrid = null;
    });
    if (_genres.contains(filter)) {
      setState(() => _genreLoading = true);
      final both = await Future.wait([
        _safe(Api.catalog('movie', 'top', genre: filter)),
        _safe(Api.catalog('series', 'top', genre: filter)),
      ]);
      if (!mounted || _filter != filter) return;
      final seen = <String>{};
      final grid =
          [...both[0], ...both[1]].where((m) => seen.add(m.id)).toList();
      setState(() {
        _genreGrid = grid;
        _genreLoading = false;
      });
    }
  }

  void _heroFollow(MetaItem m) {
    if (!TvController.instance.isTv || _focusedItem.value?.id == m.id) return;
    // Immediate follow (was 90ms debounce + precache + 500ms fade,
    // which read as ~2s lag). SmoothBackdrop still waits for decode
    // before crossfading, so there is no flash.
    _heroFocusTimer?.cancel();
    _focusedItem.value = m;
  }

  double? _centerX(FocusNode node) {
    final ctx = node.context;
    if (ctx == null) return null;
    final box = ctx.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return null;
    return box.localToGlobal(Offset(box.size.width / 2, 0)).dx;
  }

  /// Minimal horizontal reveal: scroll the target row only if the
  /// landing card is not already fully visible. Vertical moves must
  /// never drag a row sideways (the diagonal-jump bug).
  void _revealRow(String key, int index) {
    final info = key == 'continue'
        ? (_continueScroll, 244.0, 232.0, 36.0)
        : _rowScroll[key];
    if (info == null) return;
    final (controller, stride, cardWidth, pad) = info;
    if (!controller.hasClients) return;
    final left = pad + index * stride;
    final right = left + cardWidth;
    final pos = controller.position;
    double? target;
    if (left < pos.pixels + pad) {
      target = left - pad;
    } else if (right > pos.pixels + pos.viewportDimension - 24) {
      target = right - pos.viewportDimension + 24;
    }
    if (target != null) {
      controller.animateTo(target.clamp(0, pos.maxScrollExtent),
          duration: const Duration(milliseconds: 240),
          curve: Curves.easeOut);
    }
  }

  bool _rowArrow(String key, int index, int dir) {
    final r = _rowOrder.indexOf(key);
    if (r < 0) return false;
    if (dir < 0 && r == 0) {
      // Back to the top hero; focus stays on the first row.
      if (_scrollController.hasClients) {
        _scrollController.animateTo(0,
            duration: const Duration(milliseconds: 320), curve: Curves.easeOut);
      }
      return true;
    }
    final target = r + dir;
    if (target < 0 || target >= _rowOrder.length) return true;
    final targetKey = _rowOrder[target];
    final nodes = _rowNodes[targetKey] ?? const <FocusNode>[];
    if (nodes.isEmpty) return true;
    // Column-preserving: land on the card whose on-screen centre is
    // closest to the source card's centre, so Up/Down go straight
    // down/up even between wide Continue cards and poster rows, and
    // even when rows are scrolled by different amounts. Same-index
    // landing + ensureVisible used to jump diagonally right.
    final sourceNodes = _rowNodes[key] ?? const <FocusNode>[];
    final sourceX =
        index < sourceNodes.length ? _centerX(sourceNodes[index]) : null;
    var landing = index.clamp(0, nodes.length - 1);
    if (sourceX != null) {
      var best = double.infinity;
      for (var i = 0; i < nodes.length; i++) {
        final x = _centerX(nodes[i]);
        if (x == null) continue;
        final d = (x - sourceX).abs();
        if (d < best) {
          best = d;
          landing = i;
        }
      }
    }
    final node = nodes[landing];
    node.requestFocus();
    _revealRow(targetKey, landing);
    // Vertical-only scroll: bring the focused row to the top of the
    // bottom viewport by animating the page controller directly.
    // Scrollable.ensureVisible also scrolled the horizontal row.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.hasClients) return;
      final ctx = node.context;
      if (ctx == null) return;
      final box = ctx.findRenderObject() as RenderBox?;
      if (box == null || !box.hasSize) return;
      final size = MediaQuery.sizeOf(context);
      final viewportTop = size.height * 0.46;
      // Row title sits ~49px above the cards; keep it visible.
      final cardTop = box.localToGlobal(Offset.zero).dy;
      final delta = (cardTop - 49) - (viewportTop + 4);
      if (delta.abs() < 2) return;
      final pos = _scrollController.position;
      _scrollController.animateTo(
          (pos.pixels + delta).clamp(0, pos.maxScrollExtent),
          duration: const Duration(milliseconds: 320),
          curve: Curves.easeOut);
    });
    return true;
  }

  void _open(MetaItem item) {
    if (!TvController.instance.isTv) {
      Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => DetailScreen(item: item)),
      );
      return;
    }
    // TV: smooth cinematic fade into the detail backdrop (Stremio-like),
    // instead of the abrupt Material slide.
    Navigator.push(
      context,
      PageRouteBuilder(
        transitionDuration: const Duration(milliseconds: 300),
        reverseTransitionDuration: const Duration(milliseconds: 200),
        pageBuilder: (_, __, ___) => DetailScreen(item: item),
        transitionsBuilder: (_, animation, __, child) => FadeTransition(
          opacity: CurvedAnimation(parent: animation, curve: Curves.easeOut),
          child: SlideTransition(
            position: Tween<Offset>(
                    begin: const Offset(0, 0.025), end: Offset.zero)
                .animate(
                    CurvedAnimation(parent: animation, curve: Curves.easeOut)),
            child: child,
          ),
        ),
      ),
    );
  }

  List<_Section> get _visibleSections {
    if (_filter == 'Movies') {
      return _sections
          .map((s) => _Section(
              s.title, s.items.where((m) => m.type == 'movie').toList()))
          .where((s) => s.items.length >= 4)
          .toList();
    }
    if (_filter == 'Series') {
      return _sections
          .map((s) => _Section(
              s.title, s.items.where((m) => m.type == 'series').toList()))
          .where((s) => s.items.length >= 4)
          .toList();
    }
    return _sections;
  }

  @override
  Widget build(BuildContext context) {
    final filters = ['All', 'Movies', 'Series', ..._genres];
    final tv = TvController.instance.isTv;
    final scroll = CustomScrollView(
      controller: _scrollController,
      cacheExtent: tv ? 320 : null,
      physics: const AlwaysScrollableScrollPhysics(),
      slivers: [
        if (!tv)
          SliverAppBar(
            pinned: true,
            backgroundColor: Colors.transparent,
            surfaceTintColor: Colors.transparent,
            elevation: 0,
            title: Row(children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(10),
                  gradient: const LinearGradient(
                      colors: [Color(0xFF1E1B4B), kAccent]),
                ),
                child: const Icon(Icons.play_arrow, size: 20),
              ),
              const SizedBox(width: 10),
              const Text('CineFinder',
                  style: TextStyle(fontWeight: FontWeight.w900, fontSize: 21)),
            ]),
            // Fake glass: translucent fill, no BackdropFilter.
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
                border: Border(
                  bottom:
                      BorderSide(color: Colors.white.withValues(alpha: 0.10)),
                ),
              ),
            ),
          ),
        SliverToBoxAdapter(child: _buildBody(filters)),
        SliverToBoxAdapter(child: SizedBox(height: tv ? 40 : 120)),
      ],
    );
    if (tv) {
      // Stremio-TV board: backdrop + meta are FIXED on top, rows
      // scroll in the clipped bottom viewport only. Going down hides
      // the previous row above the viewport; the big background
      // poster of the focused title always takes the top place.
      final size = MediaQuery.sizeOf(context);
      return Stack(children: [
        if (_hero.isNotEmpty) Positioned.fill(child: _tvBackdrop()),
        Positioned(
          left: 0,
          right: 0,
          top: size.height * 0.46,
          bottom: 0,
          child: scroll,
        ),
        if (_hero.isNotEmpty) _tvMetaOverlay(),
      ]);
    }
    return RefreshIndicator(onRefresh: _load, color: kAccent, child: scroll);
  }

  Widget _buildBody(List<String> filters) {
    if (_loading) {
      return Column(children: [
        Container(
          height: TvController.instance.isTv
              ? 300
              : heroCarouselHeight(MediaQuery.sizeOf(context)),
          margin: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.06),
            borderRadius: BorderRadius.circular(28),
          ),
        ),
        const SkeletonRow(),
        const SkeletonRow(),
        const SkeletonRow(),
      ]);
    }
    if (_error != null && _sections.isEmpty) {
      return Padding(
        padding: const EdgeInsets.only(top: 120),
        child: EmptyState(
          icon: Icons.cloud_off_outlined,
          title: 'Catalogue unavailable',
          message: _error,
          action: FilledButton(onPressed: _load, child: const Text('Retry')),
        ),
      );
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (_hero.isNotEmpty && !TvController.instance.isTv) _heroCarousel(),
      SizedBox(height: TvController.instance.isTv ? 2 : 16),
      if (!TvController.instance.isTv)
        SizedBox(
          height: 40,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            cacheExtent: TvController.instance.isTv ? 360 : 700,
            padding: EdgeInsets.symmetric(
                horizontal: TvController.instance.isTv ? 24 : 18),
            itemCount: filters.length,
            separatorBuilder: (_, __) => const SizedBox(width: 8),
            itemBuilder: (_, i) => ChoiceChip(
              label: Text(filters[i]),
              selected: _filter == filters[i],
              onSelected: (_) => _setFilter(filters[i]),
              showCheckmark: false,
            ),
          ),
        ),
      if (_genreLoading)
        const Padding(
          padding: EdgeInsets.all(48),
          child: Center(child: CircularProgressIndicator(color: kAccent)),
        )
      else if (_genreGrid != null)
        _grid(_genreGrid!)
      else ...[
        // Kids: Islamic Kids is the first row, above Continue
        // Watching. Standard build order is unchanged.
        if (kKidsMode &&
            _visibleSections.isNotEmpty &&
            _visibleSections.first.title == 'Islamic Kids') ...[
          Builder(builder: (_) {
            _rowOrder = [
              'section:Islamic Kids',
              if (Store.instance.continueWatching.isNotEmpty) 'continue',
              for (final s in _visibleSections.skip(1)) 'section:${s.title}',
            ];
            return const SizedBox.shrink();
          }),
          _sectionRow(_visibleSections.first, autofocus: true),
          _continueRow(),
          for (final section in _visibleSections.skip(1)) _sectionRow(section),
        ] else ...[
          Builder(builder: (_) {
            _rowOrder = [
              if (Store.instance.continueWatching.isNotEmpty) 'continue',
              for (final s in _visibleSections) 'section:${s.title}',
            ];
            return const SizedBox.shrink();
          }),
          _continueRow(),
          for (var i = 0; i < _visibleSections.length; i++)
            _sectionRow(_visibleSections[i],
                autofocus: i == 0 && Store.instance.continueWatching.isEmpty),
        ],
      ],
    ]);
  }

  Widget _sectionRow(_Section section, {bool autofocus = false}) {
    final key = 'section:${section.title}';
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      SectionRow(
        title: section.title,
        items: section.items,
        onTap: _open,
        autofocusFirst: autofocus,
        onFocusItem: _heroFollow,
        onRegisterNodes: (nodes) => _rowNodes[key] = nodes,
        onRegisterScroll: (c, stride, w, pad) =>
            _rowScroll[key] = (c, stride, w, pad),
        onArrowUpIndex: (i) => _rowArrow(key, i, -1),
        onArrowDownIndex: (i) => _rowArrow(key, i, 1),
        onSeeAll: () => Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) =>
                SectionGridScreen(title: section.title, items: section.items),
          ),
        ),
      ),
      if (section.title == 'Popular Movies' &&
          _filter == 'All' &&
          !TvController.instance.isTv)
        Top10Row(items: _top10, onTap: _open),
    ]);
  }

  Widget _grid(List<MetaItem> items) {
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 0),
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: TvController.instance.isTv ? 8 : 3,
        mainAxisSpacing: 16,
        crossAxisSpacing: 12,
        childAspectRatio: 0.52,
      ),
      itemCount: items.length,
      itemBuilder: (_, i) => PosterCard(
          item: items[i],
          width: double.infinity,
          onTap: () => _open(items[i]),
          onFocus: () => _focusedItem.value = items[i]),
    );
  }

  Widget _continueRow() {
    return AnimatedBuilder(
      animation: Store.instance,
      builder: (context, _) {
        final entries = Store.instance.continueWatching;
        if (entries.isEmpty) return const SizedBox.shrink();
        if (TvController.instance.isTv &&
            _continueNodes.length != entries.length) {
          for (final n in _continueNodes) {
            n.dispose();
          }
          _continueNodes = List.generate(entries.length, (_) => FocusNode());
        }
        _rowNodes['continue'] = _continueNodes;
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(
            padding: EdgeInsets.fromLTRB(
                TvController.instance.isTv ? 36 : 18, 22, 18, 12),
            child: Text('Continue Watching',
                style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800)),
          ),
          SizedBox(
            height: TvController.instance.isTv ? 172 : 168,
            child: ListView.separated(
              clipBehavior: Clip.none,
              controller: TvController.instance.isTv ? _continueScroll : null,
              scrollDirection: Axis.horizontal,
              cacheExtent: TvController.instance.isTv ? 360 : 700,
              padding: EdgeInsets.symmetric(
                  horizontal: TvController.instance.isTv ? 36 : 18),
              itemCount: entries.length,
              separatorBuilder: (_, __) => const SizedBox(width: 12),
              itemBuilder: (_, i) {
                final e = entries[i];
                return SizedBox(
                  width: TvController.instance.isTv ? 232 : 240,
                  child: TvFocusable(
                    radius: 20,
                    ensureVisibleOnFocus: !TvController.instance.isTv,
                    focusNode:
                        TvController.instance.isTv ? _continueNodes[i] : null,
                    onFocus: () => _heroFollow(MetaItem(
                        id: e.id,
                        type: e.type,
                        name: e.name,
                        poster: e.poster,
                        background: e.background)),
                    onArrowUp: TvController.instance.isTv
                        ? () => _rowArrow('continue', i, -1)
                        : null,
                    onArrowDown: TvController.instance.isTv
                        ? () => _rowArrow('continue', i, 1)
                        : null,
                    onArrowRight: TvController.instance.isTv
                        ? () {
                            if (i + 1 < _continueNodes.length) {
                              _continueNodes[i + 1].requestFocus();
                              _revealRow('continue', i + 1);
                            }
                            return true;
                          }
                        : null,
                    onArrowLeft: TvController.instance.isTv && i > 0
                        ? () {
                            _continueNodes[i - 1].requestFocus();
                            _revealRow('continue', i - 1);
                            return true;
                          }
                        : null,
                    onTap: () {
                      if (e.streamUrl != null) {
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => PlayerScreen(
                              url: e.streamUrl!,
                              title: e.name,
                              meta: MetaItem(
                                  id: e.id,
                                  type: e.type,
                                  name: e.name,
                                  poster: e.poster,
                                  background: e.background,
                                  runtime: e.runtime),
                              episodeId: e.episodeId,
                              startPositionSec: e.positionSec,
                              providerName: e.providerName ??
                                  Uri.tryParse(e.streamUrl!)?.host,
                              streamQuality: e.streamQuality,
                              filenameHint: e.filenameHint ?? '',
                              streamHint:
                                  '${e.providerName ?? ''} ${e.streamQuality ?? ''}',
                            ),
                          ),
                        );
                      } else {
                        _open(MetaItem(
                            id: e.id,
                            type: e.type,
                            name: e.name,
                            poster: e.poster,
                            background: e.background));
                      }
                    },
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Stack(children: [
                            PosterImage(
                                url: e.background ?? e.poster,
                                width: TvController.instance.isTv ? 232 : 240,
                                height: TvController.instance.isTv ? 116 : 120,
                                radius: 20),
                            Positioned.fill(
                              child: Center(
                                child: Container(
                                  padding: const EdgeInsets.all(10),
                                  decoration: BoxDecoration(
                                    color: Colors.black.withValues(alpha: 0.55),
                                    shape: BoxShape.circle,
                                  ),
                                  child: const Icon(Icons.play_arrow, size: 26),
                                ),
                              ),
                            ),
                            Positioned(
                              left: 0,
                              right: 0,
                              bottom: 0,
                              child: LinearProgressIndicator(
                                value: e.progress,
                                minHeight: 4,
                                backgroundColor:
                                    Colors.white.withValues(alpha: 0.25),
                                color: kAccent,
                              ),
                            ),
                          ]),
                          const SizedBox(height: 7),
                          Text(e.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style:
                                  const TextStyle(fontWeight: FontWeight.w600)),
                          Text(
                              '${(e.durationSec - e.positionSec) ~/ 60} min left',
                              style: TextStyle(
                                  color: Colors.white.withValues(alpha: 0.55),
                                  fontSize: 12)),
                        ]),
                  ),
                );
              },
            ),
          ),
        ]);
      },
    );
  }

  /// TV hero (Stremio-TV style): backdrop on the right, title/meta/
  /// description on the left, follows the focused poster. No buttons:
  /// OK on a poster opens it, and nothing steals focus between the
  /// rail and the rows. Only this widget rebuilds on focus change.
  MetaItem _tvHeroItem(MetaItem? focused) =>
      (focused != null && (!kKidsMode || isIslamicKidsTitle(focused.name)))
          ? focused
          : _hero.first;

  /// Fixed full-screen backdrop behind the TV board. Crossfades as
  /// D-pad focus moves; never scrolls away.
  Widget _tvBackdrop() {
    return ValueListenableBuilder<MetaItem?>(
      valueListenable: _focusedItem,
      builder: (context, focused, _) {
        final item = _tvHeroItem(focused);
        return Stack(fit: StackFit.expand, children: [
          RepaintBoundary(
            child: SmoothBackdrop(
                url: item.backgroundLarge ?? item.posterLarge),
          ),
          // Overall dim so bright backdrops never wash out text.
          Container(color: Colors.black.withValues(alpha: 0.16)),
          Container(
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.centerLeft,
                end: Alignment.centerRight,
                colors: [
                  kBg,
                  Color(0xF207070F),
                  Color(0x8C07070F),
                  Colors.transparent
                ],
                stops: [0, 0.42, 0.68, 0.92],
              ),
            ),
          ),
          Container(
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Colors.transparent,
                  Color(0xB307070F),
                  Color(0xF207070F),
                  kBg
                ],
                stops: [0.2, 0.52, 0.78, 1],
              ),
            ),
          ),
        ]);
      },
    );
  }

  /// Title/meta/description over the fixed backdrop, above the
  /// clipped rows viewport. Display only, never a focus stop.
  Widget _tvMetaOverlay() {
    final size = MediaQuery.sizeOf(context);
    return Positioned(
      left: 36,
      bottom: size.height * 0.54 + 14,
      width: 560,
      child: IgnorePointer(
        child: ValueListenableBuilder<MetaItem?>(
          valueListenable: _focusedItem,
          builder: (context, focused, _) {
            final item = _tvHeroItem(focused);
            return AnimatedSwitcher(
              duration: const Duration(milliseconds: 300),
              child: Column(
                key: ValueKey('hero-text-${item.id}'),
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (item.logo != null && item.logo!.isNotEmpty)
                    Image.network(item.logo!,
                        height: 64,
                        width: 320,
                        fit: BoxFit.contain,
                        alignment: Alignment.bottomLeft,
                        errorBuilder: (_, __, ___) => _tvHeroTitle(item))
                  else
                    _tvHeroTitle(item),
                  const SizedBox(height: 10),
                  Text(
                    [
                      if (item.rating != null)
                        '★ ${item.rating!.toStringAsFixed(1)}',
                      if (item.yearLabel.isNotEmpty) item.yearLabel,
                      if (item.runtime != null && item.runtime!.isNotEmpty)
                        item.runtime!,
                      item.type == 'series' ? 'Series' : 'Movie',
                      ...item.genres.take(3),
                    ].join('   '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        shadows: const [
                          Shadow(color: Colors.black, blurRadius: 10)
                        ],
                        color: Colors.white.withValues(alpha: 0.95)),
                  ),
                  if ((item.description ?? '').isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Text(item.description!,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: 14,
                            height: 1.4,
                            shadows: const [
                              Shadow(color: Colors.black, blurRadius: 10)
                            ],
                            color: Colors.white.withValues(alpha: 0.88))),
                  ],
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _tvHeroTitle(MetaItem item) => Text(item.name,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(
          fontSize: 40,
          height: 1.02,
          fontWeight: FontWeight.w900,
          shadows: [Shadow(color: Colors.black, blurRadius: 16)]));

  Widget _heroCarousel() {
    final size = MediaQuery.sizeOf(context);
    final heroHeight = heroCarouselHeight(size);
    final compact = heroHeight < 300;
    final titleSize = compact ? 26.0 : (size.width < 380 ? 30.0 : 34.0);
    return SizedBox(
      height: heroHeight,
      child: Stack(children: [
        PageView.builder(
          controller: _heroController,
          itemCount: _hero.length,
          onPageChanged: (i) => setState(() => _heroIndex = i),
          itemBuilder: (_, i) {
            final item = _hero[i];
            return Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(28),
                child: Stack(fit: StackFit.expand, children: [
                  PosterImage(
                      url: item.backgroundLarge ?? item.posterLarge, radius: 0),
                  Container(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          Colors.transparent,
                          Colors.black.withValues(alpha: 0.35),
                          Colors.black.withValues(alpha: 0.92),
                        ],
                        stops: const [0.35, 0.65, 1],
                      ),
                    ),
                  ),
                  Positioned(
                    left: 20,
                    right: 20,
                    bottom: compact ? 14 : 20,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (item.logo != null && item.logo!.isNotEmpty)
                          ConstrainedBox(
                            constraints: BoxConstraints(
                                maxWidth: math.min(260, size.width * 0.65),
                                maxHeight:
                                    (heroHeight * 0.2).clamp(40.0, 84.0)),
                            child: Image.network(item.logo!,
                                fit: BoxFit.contain,
                                alignment: Alignment.centerLeft,
                                errorBuilder: (_, __, ___) => Text(item.name,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                        fontSize: titleSize,
                                        fontWeight: FontWeight.w900,
                                        height: 1.05))),
                          )
                        else
                          Text(item.name,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                  fontSize: titleSize,
                                  fontWeight: FontWeight.w900,
                                  height: 1.05)),
                        const SizedBox(height: 6),
                        Row(children: [
                          if (item.rating != null) ...[
                            const Icon(Icons.star,
                                size: 16, color: Color(0xFFFACC15)),
                            const SizedBox(width: 4),
                            Text(item.rating!.toStringAsFixed(1),
                                style: const TextStyle(
                                    fontWeight: FontWeight.w700)),
                            const SizedBox(width: 12),
                          ],
                          Flexible(
                            child: Text(
                              [
                                if (item.yearLabel.isNotEmpty) item.yearLabel,
                                item.type == 'series' ? 'Series' : 'Movie',
                                ...item.genres.take(2),
                              ].join(' · '),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                  color: Colors.white.withValues(alpha: 0.8)),
                            ),
                          ),
                        ]),
                        SizedBox(height: compact ? 10 : 14),
                        Row(children: [
                          FilledButton.icon(
                            onPressed: () => _open(item),
                            icon: const Icon(Icons.play_arrow),
                            label: const Text('Play'),
                          ),
                          const SizedBox(width: 10),
                          AnimatedBuilder(
                            animation: Store.instance,
                            builder: (context, _) {
                              final saved = Store.instance.inMyList(item.id);
                              return Glass(
                                radius: 999,
                                child: TextButton.icon(
                                  onPressed: () =>
                                      Store.instance.toggleMyList(item),
                                  icon: Icon(saved ? Icons.check : Icons.add,
                                      color: Colors.white),
                                  label: Text(saved ? 'In My List' : 'My List',
                                      style:
                                          const TextStyle(color: Colors.white)),
                                ),
                              );
                            },
                          ),
                        ]),
                      ],
                    ),
                  ),
                ]),
              ),
            );
          },
        ),
        Positioned(
          bottom: 12,
          right: 30,
          child: Row(
            children: [
              for (var i = 0; i < _hero.length; i++)
                Container(
                  width: i == _heroIndex ? 20 : 7,
                  height: 7,
                  margin: const EdgeInsets.only(left: 5),
                  decoration: BoxDecoration(
                    color: i == _heroIndex
                        ? kAccent
                        : Colors.white.withValues(alpha: 0.4),
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
            ],
          ),
        ),
      ]),
    );
  }
}

class SectionGridScreen extends StatelessWidget {
  final String title;
  final List<MetaItem> items;
  const SectionGridScreen(
      {super.key, required this.title, required this.items});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: glassAppBar(context, title),
      body: GridView.builder(
        cacheExtent: 900,
        padding: EdgeInsets.fromLTRB(
            TvController.instance.isTv ? 28 : 18,
            TvController.instance.isTv ? 84 : 110,
            TvController.instance.isTv ? 28 : 18,
            40),
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: TvController.instance.isTv ? 8 : 3,
          mainAxisSpacing: 16,
          crossAxisSpacing: 12,
          childAspectRatio: 0.52,
        ),
        itemCount: items.length,
        itemBuilder: (_, i) => PosterCard(
          item: items[i],
          width: double.infinity,
          onTap: () => Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => DetailScreen(item: items[i])),
          ),
        ),
      ),
    );
  }
}
