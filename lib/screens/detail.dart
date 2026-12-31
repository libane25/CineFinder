import 'package:flutter/material.dart';

import '../api.dart';
import '../backup.dart';
import '../kids.dart';
import '../phone_import.dart';
import '../downloads.dart';
import '../models.dart';
import '../playback_settings.dart';
import '../store.dart';
import '../tv.dart';
import '../widgets.dart';
import 'library.dart';
import 'player.dart';

/// Detail page: backdrop, meta, seasons/episodes, streams grouped by
/// provider (direct URLs play/download; hash-only streams are shown marked
/// unsupported/external), More Like This deduped and excluding self.
class DetailScreen extends StatefulWidget {
  final MetaItem item;
  const DetailScreen({super.key, required this.item});

  @override
  State<DetailScreen> createState() => _DetailScreenState();
}

/// Mobile episode row, identical on Android and iOS: filled Play
/// button in front (left, before the thumbnail), then thumbnail,
/// title/overview, expand chevron. Tapping the row (not Play)
/// expands Sources directly under this episode.
class MobileEpisodeRow extends StatelessWidget {
  final Episode episode;
  final bool selected;
  final bool expanded;
  final bool playLoading;
  final VoidCallback onTap;
  final VoidCallback onPlay;
  const MobileEpisodeRow({
    super.key,
    required this.episode,
    required this.selected,
    required this.expanded,
    required this.playLoading,
    required this.onTap,
    required this.onPlay,
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 5),
      color: selected ? kAccent.withValues(alpha: 0.28) : null,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(children: [
            IconButton.filled(
              key: ValueKey('episode-play-${episode.id}'),
              tooltip: 'Play · device resolution',
              onPressed: playLoading ? null : onPlay,
              icon: playLoading
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                          strokeWidth: 2.5, color: Colors.white))
                  : const Icon(Icons.play_arrow_rounded),
              style: IconButton.styleFrom(
                  backgroundColor: kAccent, foregroundColor: Colors.white),
            ),
            const SizedBox(width: 10),
            PosterImage(
                key: ValueKey('episode-thumb-${episode.id}'),
                url: episode.thumbnail,
                width: 80,
                height: 56,
                radius: 12),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('${episode.number}. ${episode.title}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w700)),
                  if (episode.overview != null) ...[
                    const SizedBox(height: 4),
                    Text(episode.overview!,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.72))),
                  ],
                ],
              ),
            ),
            Icon(expanded ? Icons.expand_less : Icons.expand_more,
                color: kAccent),
          ]),
        ),
      ),
    );
  }
}

class _DetailScreenState extends State<DetailScreen> {
  MetaItem? _meta;
  List<Episode> _episodes = [];
  int? _season;
  String? _selectedEpisodeId;
  bool _episodeExpanded = false;
  final Map<String, GlobalKey> _episodeKeys = {};
  Map<String, List<StreamItem>> _streamsByProvider = {};
  List<SubtitleOption> _subtitleOptions = [];
  bool _loadingMeta = true;
  bool _loadingStreams = false;
  String? _streamError;
  String? _lastStreamId;
  List<MetaItem> _moreLikeThis = [];
  int _streamGen = 0;
  String? _providerFilter;
  int? _qualityFilter;
  bool _pendingPlay = false;
  bool _pendingDevicePlay = false;
  final _sourcesKey = GlobalKey();

  // Deterministic TV focus: one node per stop, arrows move exactly
  // one stop. Geometric traversal on this page jumped everywhere
  // (backdrop back button, chips, download icons stealing landings).
  final _playNode = FocusNode();
  final _sourcesNode = FocusNode();
  final _myListNode = FocusNode();
  final _imdbNode = FocusNode();
  List<FocusNode> _seasonNodes = [];
  List<FocusNode> _episodeNodes = [];
  List<FocusNode> _providerChipNodes = [];
  List<FocusNode> _qualityChipNodes = [];
  List<FocusNode> _streamNodes = [];

  bool get _tv => TvController.instance.isTv;

  List<FocusNode> _sync(List<FocusNode> nodes, int count) {
    if (nodes.length == count) return nodes;
    for (final n in nodes) {
      n.dispose();
    }
    return List.generate(count, (_) => FocusNode());
  }

  @override
  void dispose() {
    for (final n in [
      _playNode,
      _sourcesNode,
      _myListNode,
      _imdbNode,
      ..._seasonNodes,
      ..._episodeNodes,
      ..._providerChipNodes,
      ..._qualityChipNodes,
      ..._streamNodes,
    ]) {
      n.dispose();
    }
    super.dispose();
  }

  bool _go(FocusNode? node) {
    node?.requestFocus();
    return true; // handled even when staying: never jump elsewhere
  }

  FocusNode? get _belowActions =>
      _seasonNodes.firstOrNull ??
      _providerChipNodes.firstOrNull ??
      _qualityChipNodes.firstOrNull ??
      _streamNodes.firstOrNull;
  FocusNode? get _aboveStreams =>
      _qualityChipNodes.firstOrNull ??
      _providerChipNodes.firstOrNull ??
      _episodeNodes.firstOrNull ??
      _playNode;

  /// TV: [child] is display-only inside a TvFocusable stop (inner
  /// button/chip/tile excluded from focus). Phone: child as-is.
  Widget _tvStop({
    required FocusNode node,
    required VoidCallback onTap,
    required Widget child,
    bool autofocus = false,
    double radius = 999,
    bool Function()? right,
    bool Function()? left,
    bool Function()? up,
    bool Function()? down,
  }) {
    if (!_tv) return child;
    return TvFocusable(
      focusNode: node,
      autofocus: autofocus,
      radius: radius,
      onTap: onTap,
      onArrowRight: right ?? () => true,
      onArrowLeft: left ?? () => true,
      onArrowUp: up ?? () => true,
      onArrowDown: down ?? () => true,
      child: Padding(
        padding: const EdgeInsets.all(3),
        child: ExcludeFocus(child: IgnorePointer(child: child)),
      ),
    );
  }

  List<StreamItem> get _allStreams =>
      _streamsByProvider.values.expand((s) => s).toList();

  MetaItem get item => _meta ?? widget.item;

  @override
  void initState() {
    super.initState();
    _loadMeta();
  }

  Future<void> _loadMeta() async {
    try {
      final result = await Api.meta(widget.item.type, widget.item.id);
      if (!mounted) return;
      if (kKidsMode && kidsDetailBlocked(widget.item, result.meta)) {
        setState(() {
          _meta = result.meta;
          _loadingMeta = false;
          _streamError = 'Not available in CineFinder Kids.';
        });
        return;
      }
      setState(() {
        _meta = result.meta;
        _episodes = result.episodes;
        _loadingMeta = false;
        final seasons = _seasons;
        if (seasons.isNotEmpty) _season = seasons.first;
      });
      Store.instance.addHistory(result.meta);
      _loadMoreLikeThis(result.meta);
      if (widget.item.type == 'movie') {
        _loadStreams(widget.item.id);
      }
    } catch (_) {
      if (!mounted) return;
      setState(() => _loadingMeta = false);
      if (widget.item.type == 'movie') _loadStreams(widget.item.id);
    }
  }

  List<int> get _seasons {
    final s = _episodes.map((e) => e.season).toSet().toList()..sort();
    return s;
  }

  Future<void> _loadMoreLikeThis(MetaItem meta) async {
    if (meta.genres.isEmpty) return;
    try {
      final items =
          await Api.catalog(meta.type, 'top', genre: meta.genres.first);
      if (!mounted) return;
      final seen = <String>{meta.id};
      setState(() {
        _moreLikeThis = items.where((m) => seen.add(m.id)).take(18).toList();
      });
    } catch (_) {}
  }

  Future<void> _loadStreams(String streamId) async {
    if (kKidsMode && kidsDetailBlocked(widget.item, item)) {
      // Never fail silently: Play looked dead when this just returned.
      if (mounted) {
        setState(() {
          _loadingStreams = false;
          _streamError = 'Not available in CineFinder Kids.';
        });
      }
      return;
    }
    if (!mounted) return;
    _lastStreamId = streamId;
    final gen = ++_streamGen;
    final providers =
        Store.instance.providers.where((p) => p.hasStreams).toList();
    final subProviders =
        Store.instance.providers.where((p) => p.hasSubtitles).toList();
    setState(() {
      _loadingStreams = true;
      _streamError = null;
      _streamsByProvider = {};
    });
    // Keep the real failure per provider: a timeout/DNS/HTTP error on
    // one device must not look identical to "provider returned []".
    final providerErrors = <String, String>{};
    final results = await Future.wait([
      for (final p in providers)
        Api.streams(p, item.type, streamId).then(
          (s) => MapEntry(p.name, s),
          onError: (Object e) {
            providerErrors[p.name] = _shortProviderError(e);
            return MapEntry(p.name, <StreamItem>[]);
          },
        ),
    ]);
    final subs = await Future.wait([
      for (final p in subProviders) Api.subtitles(p, item.type, streamId),
    ]);
    if (!mounted || gen != _streamGen) return;
    setState(() {
      _streamsByProvider = {
        for (final e in results)
          if (e.value.isNotEmpty) e.key: e.value,
      };
      _subtitleOptions = subs.expand((s) => s).toList();
      _loadingStreams = false;
      if (_streamsByProvider.isEmpty && providers.isNotEmpty) {
        _streamError = providerErrors.isEmpty
            ? 'No streams returned by your providers for this title.'
            : providerErrors.entries
                .map((e) => '${e.key}: ${e.value}')
                .join('\n');
      }
    });
    if (_pendingDevicePlay) {
      _pendingDevicePlay = false;
      _playDeviceBest();
    } else if (_pendingPlay) {
      _pendingPlay = false;
      _playBest();
    }
  }

  static String _shortProviderError(Object e) {
    final t = e.toString();
    if (t.contains('TimeoutException')) {
      return 'timed out — provider slow or unreachable on this network. Tap Retry.';
    }
    if (t.contains('SocketException') || t.contains('ClientException')) {
      return 'network error — check Wi-Fi/DNS/ad-block on this device. Tap Retry.';
    }
    final http = RegExp(r'HTTP (\d+)').firstMatch(t);
    if (http != null) return 'HTTP ${http.group(1)} from provider. Tap Retry.';
    return 'failed to load. Tap Retry.';
  }

  /// Stremio-like Play: auto-pick best stream at preferred quality.
  void _playBest() {
    if (item.type == 'series' && _selectedEpisodeId == null) {
      if (_episodes.isEmpty) return;
      final first = _episodes.first;
      setState(() {
        _season = first.season;
        _selectedEpisodeId = first.id;
        _pendingPlay = true;
      });
      _loadStreams(first.id);
      return;
    }
    if (_loadingStreams) {
      setState(() => _pendingPlay = true);
      return;
    }
    // Kids Play grabs the best stream *for this device*: height
    // capped to the screen, cached/native-codec/reasonable-size
    // first — not just the highest quality number. The ranked list
    // also becomes the player's automatic fallback order.
    final mq = MediaQuery.of(context);
    final kidsRanked = kKidsMode
        ? rankKidsStreams(_allStreams,
            targetHeight: kidsTargetHeight(
              preferredHeight: Store.instance.preferredQuality,
              isTv: _tv,
              displayHeightPx: mq.size.height * mq.devicePixelRatio,
            ),
            isTv: _tv,
            audioLanguage: Store.instance.audioLanguage)
        : const <StreamItem>[];
    final best = kKidsMode
        ? (kidsRanked.isEmpty ? null : kidsRanked.first)
        : pickPlayStream(_allStreams,
            preferredHeight: effectivePreferredQuality(
                Store.instance.preferredQuality,
                isTv: _tv));
    if (best == null) {
      // Kids is a separate install with its own data: a fresh Kids
      // app has none of the normal app's providers, so every title
      // failed here with a generic message. Say exactly that and
      // land on the import options in Sources.
      final hasStreamProviders =
          Store.instance.providers.any((p) => p.hasStreams);
      final message = !hasStreamProviders
          ? (kKidsMode
              ? 'No providers in Kids yet — import them from CineFinder below'
              : 'No providers yet — add one below')
          : (_allStreams.isNotEmpty
              ? (kKidsMode
                  ? 'No direct source — import your configured providers from CineFinder below'
                  : 'No playable source found — check Sources below')
              : 'No playable source found — check Sources below');
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
      _scrollToSources();
      return;
    }
    final ep = _episodes.where((e) => e.id == _selectedEpisodeId).firstOrNull;
    _playStream(best,
        episodeLabel: ep == null ? null : 'S${ep.season} E${ep.number}',
        alternatives: kKidsMode ? kidsRanked : null);
  }

  /// Device resolution target: shortest physical screen side maps to
  /// closest quality at/below it (1280px-wide phone -> 1080p).
  int _deviceTargetHeight() {
    final mq = MediaQuery.of(context);
    return deviceTargetHeightFor(mq.size.shortestSide * mq.devicePixelRatio);
  }

  void _playEpisode(Episode ep) {
    if (_selectedEpisodeId == ep.id &&
        !_loadingStreams &&
        _allStreams.isNotEmpty) {
      _playDeviceBest();
      return;
    }
    setState(() {
      _selectedEpisodeId = ep.id;
      _pendingDevicePlay = true;
    });
    _loadStreams(ep.id);
  }

  void _playDeviceBest() {
    if (kKidsMode) {
      _playBest();
      return;
    }
    final best =
        pickPlayStream(_allStreams, preferredHeight: _deviceTargetHeight());
    if (best == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('No playable source found — tap episode for Sources')));
      return;
    }
    final ep = _episodes.where((e) => e.id == _selectedEpisodeId).firstOrNull;
    _playStream(best,
        episodeLabel: ep == null ? null : 'S${ep.season} E${ep.number}');
  }

  void _toggleEpisode(Episode ep) {
    if (_selectedEpisodeId == ep.id && _episodeExpanded) {
      setState(() => _episodeExpanded = false);
      return;
    }
    final alreadyLoaded = _selectedEpisodeId == ep.id && _allStreams.isNotEmpty;
    setState(() {
      _selectedEpisodeId = ep.id;
      _episodeExpanded = true;
    });
    if (!alreadyLoaded) _loadStreams(ep.id);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = _episodeKeys[ep.id]?.currentContext;
      if (ctx != null && mounted) {
        Scrollable.ensureVisible(ctx,
            duration: const Duration(milliseconds: 350), alignment: 0.08);
      }
    });
  }

  void _scrollToSources() {
    if (!_tv && item.type == 'series' && !_episodeExpanded) {
      final ep =
          _episodes.where((e) => e.id == _selectedEpisodeId).firstOrNull ??
              _episodes.firstOrNull;
      if (ep != null) {
        _toggleEpisode(ep);
        return;
      }
    }
    final ctx = _sourcesKey.currentContext;
    if (ctx != null) {
      Scrollable.ensureVisible(ctx,
          duration: const Duration(milliseconds: 450), alignment: 0.05);
    }
  }

  void _playStream(StreamItem stream,
      {String? episodeLabel, List<StreamItem>? alternatives}) {
    if (!stream.isDirect) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text(
            'Torrent stream (infoHash) — not supported in this build. Direct URL streams play here.'),
      ));
      return;
    }
    final cont = Store.instance.continueFor(item.id);
    final resume = cont != null &&
            (cont.streamUrl == stream.url ||
                (item.type == 'series' && cont.episodeId == _selectedEpisodeId))
        ? cont.positionSec
        : 0;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => PlayerScreen(
          url: stream.url!,
          title:
              episodeLabel == null ? item.name : '${item.name} · $episodeLabel',
          meta: item,
          episodeId: _selectedEpisodeId,
          startPositionSec: resume,
          subtitleOptions: _subtitleOptions,
          episodes: _episodes,
          providerName: stream.providerName,
          streamQuality: stream.quality ?? stream.qualityLabel,
          headers: stream.requestHeaders,
          filenameHint: stream.routingFileNameHint,
          streamHint: '${stream.name ?? ''} ${stream.title ?? ''}',
          alternatives: alternatives ?? _allStreams,
        ),
      ),
    );
  }

  Future<void> _downloadStream(StreamItem stream) async {
    if (!stream.isDirect) return;
    await DownloadManager.instance.start(
      url: stream.url!,
      fileName: stream.fileNameHint,
      poster: item.poster,
      metaId: item.id,
      metaType: item.type,
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Download started — see Downloads tab')),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_tv) return _tvScaffold();
    return Scaffold(
      body: CustomScrollView(
        cacheExtent: 900,
        slivers: [
          SliverAppBar(
            // No focusable back button on TV (remote Back exits);
            // it was one of the places D-pad focus jumped to.
            automaticallyImplyLeading: !_tv,
            expandedHeight: TvController.instance.isTv
                ? (MediaQuery.sizeOf(context).height * 0.60).clamp(380.0, 560.0)
                : 340,
            pinned: true,
            backgroundColor: kBg.withValues(alpha: 0.85),
            surfaceTintColor: Colors.transparent,
            flexibleSpace: FlexibleSpaceBar(
              background: Stack(fit: StackFit.expand, children: [
                if (_tv)
                  TweenAnimationBuilder<double>(
                    tween: Tween(begin: 1.06, end: 1.0),
                    duration: const Duration(milliseconds: 700),
                    curve: Curves.easeOut,
                    builder: (_, scale, child) =>
                        Transform.scale(scale: scale, child: child),
                    child: PosterImage(
                        url: item.backgroundLarge ?? item.posterLarge,
                        radius: 0,
                        maxCacheWidth: 1280),
                  )
                else
                  PosterImage(
                      url: item.backgroundLarge ?? item.posterLarge, radius: 0),
                Container(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Colors.black.withValues(alpha: 0.35),
                        Colors.transparent,
                        kBg,
                      ],
                      stops: const [0, 0.45, 1],
                    ),
                  ),
                ),
                if (_tv)
                  Container(
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.centerLeft,
                        end: Alignment.centerRight,
                        colors: [Color(0xB307070F), Colors.transparent],
                        stops: [0, 0.6],
                      ),
                    ),
                  ),
                Positioned(
                  left: _tv ? 36 : 18,
                  right: 18,
                  bottom: _tv ? 26 : 14,
                  child: item.logo != null && item.logo!.isNotEmpty
                      ? Align(
                          alignment: Alignment.bottomLeft,
                          child: Image.network(item.logo!,
                              height: _tv ? 96 : 72,
                              width: _tv ? 360 : 260,
                              fit: BoxFit.contain,
                              alignment: Alignment.bottomLeft,
                              errorBuilder: (_, __, ___) => _backdropTitle()),
                        )
                      : _backdropTitle(),
                ),
              ]),
            ),
          ),
          SliverToBoxAdapter(child: _body()),
          const SliverToBoxAdapter(child: SizedBox(height: 60)),
        ],
      ),
    );
  }

  Widget _backdropTitle() => Text(item.name,
      maxLines: 2,
      style: TextStyle(
          fontSize: _tv ? 46 : 32,
          fontWeight: FontWeight.w900,
          shadows: [Shadow(color: Colors.black, blurRadius: 12)]));

  Widget _chip(String label, {IconData? icon}) => Chip(
        avatar: icon == null ? null : Icon(icon, size: 15, color: kAccent),
        label: Text(label, style: const TextStyle(fontSize: 12.5)),
        visualDensity: VisualDensity.compact,
        backgroundColor: Colors.white.withValues(alpha: 0.08),
        side: BorderSide(
            color: _tv
                ? Colors.transparent
                : Colors.white.withValues(alpha: 0.14)),
      );

  Widget _peopleRow(String label, List<String> people) {
    if (people.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label,
            style: TextStyle(
                fontWeight: FontWeight.w800,
                color: Colors.white.withValues(alpha: 0.65))),
        const SizedBox(height: 8),
        Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [for (final p in people.take(10)) _chip(p)]),
      ]),
    );
  }

  /// TV detail (Stremio-TV style): backdrop is the whole background,
  /// title/meta/description top-left at readable-not-huge size,
  /// provider chips + source cards in a horizontal row at the bottom.
  /// Everything fits one screen; no giant blue mobile layout.
  Widget _tvScaffold() {
    final size = MediaQuery.sizeOf(context);
    return Scaffold(
      body: Stack(fit: StackFit.expand, children: [
        SmoothBackdrop(url: item.backgroundLarge ?? item.posterLarge),
        // Overall dim + stronger scrims: bright backdrops (Red One)
        // washed out title/meta/description.
        Container(color: Colors.black.withValues(alpha: 0.18)),
        Container(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.centerLeft,
              end: Alignment.centerRight,
              colors: [
                Color(0xF707070F),
                Color(0xD907070F),
                Color(0x7307070F),
                Colors.transparent
              ],
              stops: [0, 0.45, 0.72, 0.95],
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
                Color(0x9907070F),
                Color(0xF207070F)
              ],
              stops: [0.25, 0.6, 1],
            ),
          ),
        ),
        SingleChildScrollView(
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: size.height),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(48, 22, 48, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const SizedBox(height: 6),
                        if (item.logo != null && item.logo!.isNotEmpty)
                          Image.network(item.logo!,
                              height: 46,
                              width: 238,
                              fit: BoxFit.contain,
                              alignment: Alignment.centerLeft,
                              errorBuilder: (_, __, ___) => _tvTitle())
                        else
                          _tvTitle(),
                        const SizedBox(height: 7),
                        Text(
                          [
                            if (item.rating != null)
                              '★ ${item.rating!.toStringAsFixed(1)}',
                            if (item.yearLabel.isNotEmpty) item.yearLabel,
                            if (item.runtime != null &&
                                item.runtime!.isNotEmpty)
                              item.runtime!,
                            item.type == 'series' ? 'Series' : 'Movie',
                            ...item.genres.take(3),
                            if (item.cast.isNotEmpty)
                              item.cast.take(2).join(', '),
                          ].join('   '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              fontSize: 14,
                              color: Colors.white.withValues(alpha: 0.85)),
                        ),
                        if ((item.description ?? '').isNotEmpty) ...[
                          const SizedBox(height: 8),
                          SizedBox(
                            width: 600,
                            child: Text(item.description!,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                    fontSize: 13.5,
                                    height: 1.35,
                                    color:
                                        Colors.white.withValues(alpha: 0.8))),
                          ),
                        ],
                        const SizedBox(height: 10),
                        Row(children: [
                          _tvStop(
                            node: _playNode,
                            autofocus: true,
                            onTap: _playBest,
                            right: () => _go(_myListNode),
                            down: () => _go(_belowActions),
                            child: FilledButton.icon(
                              style: FilledButton.styleFrom(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 20, vertical: 10),
                                  textStyle: const TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w800)),
                              onPressed: _playBest,
                              icon: const Icon(Icons.play_arrow_rounded,
                                  size: 22),
                              label: Text(_loadingStreams
                                  ? 'Finding source…'
                                  : kKidsMode
                                      ? 'Play · Best for device'
                                      : 'Play · ${qualityHeightLabel(effectivePreferredQuality(Store.instance.preferredQuality, isTv: true))}'),
                            ),
                          ),
                          const SizedBox(width: 10),
                          AnimatedBuilder(
                            animation: Store.instance,
                            builder: (context, _) {
                              final saved = Store.instance.inMyList(item.id);
                              return _tvStop(
                                node: _myListNode,
                                onTap: () => Store.instance.toggleMyList(item),
                                left: () => _go(_playNode),
                                right: () => _go(_imdbNode),
                                up: () => _go(_playNode),
                                down: () => _go(_belowActions),
                                child: Glass(
                                  radius: 999,
                                  child: TextButton.icon(
                                    onPressed: () =>
                                        Store.instance.toggleMyList(item),
                                    icon: Icon(saved ? Icons.check : Icons.add,
                                        color: Colors.white, size: 18),
                                    label: Text(
                                        saved ? 'In My List' : 'My List',
                                        style: const TextStyle(
                                            color: Colors.white)),
                                  ),
                                ),
                              );
                            },
                          ),
                          const SizedBox(width: 10),
                          _tvStop(
                            node: _imdbNode,
                            onTap: () {},
                            left: () => _go(_myListNode),
                            up: () => _go(_playNode),
                            down: () => _go(_belowActions),
                            child: Glass(
                              radius: 999,
                              child: TextButton.icon(
                                onPressed: () {},
                                icon: const Icon(Icons.star_rounded,
                                    color: Color(0xFFFACC15), size: 18),
                                label: Text(
                                    item.rating != null
                                        ? item.rating!.toStringAsFixed(1)
                                        : 'IMDb',
                                    style:
                                        const TextStyle(color: Colors.white)),
                              ),
                            ),
                          ),
                        ]),
                      ]),
                  Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (_loadingMeta)
                          const Padding(
                            padding: EdgeInsets.only(top: 16),
                            child: CircularProgressIndicator(color: kAccent),
                          ),
                        if (item.type == 'series' && _episodes.isNotEmpty)
                          _episodesSection(),
                        const SizedBox(height: 10),
                        _streamsSection(),
                      ]),
                ],
              ),
            ),
          ),
        ),
      ]),
    );
  }

  Widget _tvTitle() => Text(item.name,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(
          fontSize: 30,
          height: 1.05,
          fontWeight: FontWeight.w900,
          shadows: [Shadow(color: Colors.black, blurRadius: 14)]));

  Widget _tvStreamCard(StreamItem stream, int index, VoidCallback play) {
    final direct = stream.isDirect;
    return SizedBox(
      width: 308,
      child: _tvStop(
        node: _streamNodes[index],
        radius: 16,
        onTap: play,
        left: () => _go(index > 0 ? _streamNodes[index - 1] : null),
        right: () => _go(
            index + 1 < _streamNodes.length ? _streamNodes[index + 1] : null),
        up: () => _go(_aboveStreams),
        down: () => true,
        child: Container(
          height: 110,
          padding: const EdgeInsets.fromLTRB(14, 11, 10, 11),
          decoration: BoxDecoration(
            color: const Color(0xD9121220),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
                color: _tv
                    ? Colors.transparent
                    : Colors.white.withValues(alpha: 0.14)),
          ),
          child: Row(children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(stream.headline,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 15, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 5),
                  Expanded(
                    child: Text(stream.detailText,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: 12,
                            height: 1.3,
                            color: Colors.white.withValues(alpha: 0.78))),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: direct
                    ? const Color(0xFF16A34A)
                    : Colors.white.withValues(alpha: 0.14),
                shape: BoxShape.circle,
              ),
              child: Icon(direct ? Icons.play_arrow : Icons.link_off,
                  color: Colors.white),
            ),
          ]),
        ),
      ),
    );
  }

  Widget _body() {
    return Padding(
      padding: EdgeInsets.symmetric(
          horizontal: TvController.instance.isTv ? 36 : 18),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Wrap(spacing: 8, runSpacing: 8, children: [
          if (item.rating != null)
            _chip('${item.rating!.toStringAsFixed(1)} IMDb',
                icon: Icons.star_rounded),
          if (item.yearLabel.isNotEmpty) _chip(item.yearLabel),
          if (item.runtime != null && item.runtime!.isNotEmpty)
            _chip(item.runtime!, icon: Icons.schedule_rounded),
          _chip(item.type == 'series' ? 'Series' : 'Movie'),
          for (final g in item.genres) _chip(g),
        ]),
        const SizedBox(height: 18),
        Row(children: [
          Expanded(
            child: _tvStop(
              node: _playNode,
              autofocus: true,
              onTap: _playBest,
              right: () => _go(_sourcesNode),
              down: () => _go(_myListNode),
              child: FilledButton.icon(
                style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 15),
                    textStyle: const TextStyle(
                        fontSize: 17, fontWeight: FontWeight.w800)),
                onPressed: _loadingStreams && !_pendingPlay ? null : _playBest,
                icon: _loadingStreams
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                            strokeWidth: 2.5, color: Colors.white))
                    : const Icon(Icons.play_arrow_rounded, size: 28),
                label: Text(_loadingStreams
                    ? 'Finding source…'
                    : kKidsMode
                        ? 'Play · Best for device'
                        : 'Play · ${qualityHeightLabel(effectivePreferredQuality(Store.instance.preferredQuality, isTv: _tv))}'),
              ),
            ),
          ),
          const SizedBox(width: 10),
          _tvStop(
            node: _sourcesNode,
            onTap: _scrollToSources,
            left: () => _go(_playNode),
            down: () => _go(_imdbNode),
            child: Glass(
              radius: 999,
              child: TextButton.icon(
                onPressed: _scrollToSources,
                icon: const Icon(Icons.list_rounded, color: Colors.white),
                label: const Text('Sources',
                    style: TextStyle(color: Colors.white)),
              ),
            ),
          ),
        ]),
        const SizedBox(height: 12),
        Row(children: [
          AnimatedBuilder(
            animation: Store.instance,
            builder: (context, _) {
              final saved = Store.instance.inMyList(item.id);
              return _tvStop(
                node: _myListNode,
                onTap: () => Store.instance.toggleMyList(item),
                right: () => _go(_imdbNode),
                up: () => _go(_playNode),
                down: () => _go(_belowActions),
                child: FilledButton.icon(
                  onPressed: () => Store.instance.toggleMyList(item),
                  icon: Icon(saved ? Icons.check : Icons.add),
                  label: Text(saved ? 'In My List' : 'My List'),
                ),
              );
            },
          ),
          const SizedBox(width: 10),
          _tvStop(
            node: _imdbNode,
            onTap: () {
              final id = item.imdbId ?? item.id;
              ScaffoldMessenger.of(context)
                  .showSnackBar(SnackBar(content: Text('IMDb ID: $id')));
            },
            left: () => _go(_myListNode),
            up: () => _go(_sourcesNode),
            down: () => _go(_belowActions),
            child: Glass(
              radius: 999,
              child: TextButton.icon(
                onPressed: () {
                  final id = item.imdbId ?? item.id;
                  ScaffoldMessenger.of(context)
                      .showSnackBar(SnackBar(content: Text('IMDb ID: $id')));
                },
                icon: const Icon(Icons.info_outline, color: Colors.white),
                label:
                    const Text('IMDb', style: TextStyle(color: Colors.white)),
              ),
            ),
          ),
        ]),
        if (item.description != null && item.description!.isNotEmpty) ...[
          const SizedBox(height: 18),
          Text(item.description!,
              style: TextStyle(
                  height: 1.45, color: Colors.white.withValues(alpha: 0.88))),
        ],
        _peopleRow('Director', item.director),
        _peopleRow('Cast', item.cast),
        _peopleRow('Writer', item.writer),
        if (_loadingMeta)
          const Padding(
            padding: EdgeInsets.all(32),
            child: Center(child: CircularProgressIndicator(color: kAccent)),
          ),
        if (item.type == 'series' && _episodes.isNotEmpty) _episodesSection(),
        if (item.type != 'series') ...[
          const SizedBox(height: 26),
          _streamsSection(),
        ],
        if (_moreLikeThis.isNotEmpty)
          SectionRow(
            title: 'More Like This',
            items: _moreLikeThis,
            onTap: (m) => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => DetailScreen(item: m)),
            ),
          ),
      ]),
    );
  }

  Widget _episodesSection() {
    final seasons = _seasons;
    final episodes = _episodes.where((e) => e.season == _season).toList();
    if (_tv) {
      _seasonNodes = _sync(_seasonNodes, seasons.length);
      _episodeNodes = _sync(_episodeNodes, episodes.length);
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      SizedBox(height: _tv ? 12 : 26),
      Text('Episodes',
          style:
              TextStyle(fontSize: _tv ? 16 : 19, fontWeight: FontWeight.w800)),
      SizedBox(height: _tv ? 7 : 12),
      SizedBox(
        height: _tv ? 38 : 40,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          padding: _tv
              ? const EdgeInsets.symmetric(horizontal: 12, vertical: 4)
              : null,
          itemCount: seasons.length,
          separatorBuilder: (_, __) => const SizedBox(width: 8),
          itemBuilder: (_, i) => _tvStop(
            node: _tv ? _seasonNodes[i] : _playNode,
            onTap: () => setState(() => _season = seasons[i]),
            left: () => _go(i > 0 ? _seasonNodes[i - 1] : null),
            right: () =>
                _go(i + 1 < _seasonNodes.length ? _seasonNodes[i + 1] : null),
            up: () => _go(_playNode),
            down: () => _go(_episodeNodes.firstOrNull),
            child: ChoiceChip(
              label:
                  Text(seasons[i] == 0 ? 'Specials' : 'Season ${seasons[i]}'),
              selected: _season == seasons[i],
              showCheckmark: false,
              onSelected: (_) => setState(() {
                _season = seasons[i];
                _episodeExpanded = false;
              }),
            ),
          ),
        ),
      ),
      SizedBox(height: _tv ? 5 : 8),
      if (_tv)
        SizedBox(
          height: 70,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            cacheExtent: 700,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            itemCount: episodes.length,
            separatorBuilder: (_, __) => const SizedBox(width: 10),
            itemBuilder: (_, ei) => SizedBox(
              width: 238,
              child: _tvStop(
                node: _episodeNodes[ei],
                radius: 14,
                onTap: () {
                  setState(() => _selectedEpisodeId = episodes[ei].id);
                  _loadStreams(episodes[ei].id);
                },
                left: () => _go(ei > 0 ? _episodeNodes[ei - 1] : null),
                right: () => _go(ei + 1 < _episodeNodes.length
                    ? _episodeNodes[ei + 1]
                    : null),
                up: () => _go(_seasonNodes.firstOrNull ?? _playNode),
                down: () => _go(_providerChipNodes.firstOrNull ??
                    _qualityChipNodes.firstOrNull ??
                    _streamNodes.firstOrNull),
                child: Container(
                  height: 54,
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: _selectedEpisodeId == episodes[ei].id
                        ? kAccent.withValues(alpha: 0.35)
                        : const Color(0xD9121220),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                        color: _tv
                            ? Colors.transparent
                            : Colors.white.withValues(alpha: 0.14)),
                  ),
                  child: Row(children: [
                    PosterImage(
                        url: episodes[ei].thumbnail,
                        width: 64,
                        height: 38,
                        radius: 8),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                          '${episodes[ei].number}. ${episodes[ei].title}',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontSize: 13, fontWeight: FontWeight.w700)),
                    ),
                  ]),
                ),
              ),
            ),
          ),
        )
      else
        for (var ei = 0; ei < episodes.length; ei++)
          _tvStop(
            node: _tv ? _episodeNodes[ei] : _playNode,
            radius: 16,
            onTap: () {
              setState(() => _selectedEpisodeId = episodes[ei].id);
              _loadStreams(episodes[ei].id);
            },
            up: () => _go(ei > 0
                ? _episodeNodes[ei - 1]
                : _seasonNodes.firstOrNull ?? _myListNode),
            down: () => _go(ei + 1 < _episodeNodes.length
                ? _episodeNodes[ei + 1]
                : _providerChipNodes.firstOrNull ??
                    _qualityChipNodes.firstOrNull ??
                    _streamNodes.firstOrNull),
            child: Column(
              key: _episodeKeys.putIfAbsent(episodes[ei].id, () => GlobalKey()),
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                MobileEpisodeRow(
                  episode: episodes[ei],
                  selected: _selectedEpisodeId == episodes[ei].id,
                  expanded:
                      _selectedEpisodeId == episodes[ei].id && _episodeExpanded,
                  playLoading: _loadingStreams &&
                      _selectedEpisodeId == episodes[ei].id &&
                      _pendingDevicePlay,
                  onTap: () => _toggleEpisode(episodes[ei]),
                  onPlay: () => _playEpisode(episodes[ei]),
                ),
                if (_selectedEpisodeId == episodes[ei].id && _episodeExpanded)
                  Padding(
                    key: ValueKey('episode-sources-${episodes[ei].id}'),
                    padding: const EdgeInsets.fromLTRB(4, 6, 4, 14),
                    child: _streamsSection(),
                  ),
              ],
            ),
          ),
    ]);
  }

  Widget _streamsSection() {
    final providers = Store.instance.providers.where((p) => p.hasStreams);
    final qualities = _allStreams
        .map((s) => s.qualityHeight)
        .whereType<int>()
        .toSet()
        .toList()
      ..sort((a, b) => b.compareTo(a));
    bool visible(StreamItem s) =>
        (_providerFilter == null || s.providerName == _providerFilter) &&
        (_qualityFilter == null || s.qualityHeight == _qualityFilter);
    final providerNames = (_streamsByProvider.length > 1 ||
            (_tv && _streamsByProvider.isNotEmpty))
        ? _streamsByProvider.keys.toList()
        : <String>[];
    final visibleStreams = [
      for (final entry in _streamsByProvider.entries)
        ...entry.value.where(visible)
    ];
    if (_tv) {
      _providerChipNodes = _sync(_providerChipNodes,
          providerNames.isEmpty ? 0 : providerNames.length + 1);
      _qualityChipNodes = _sync(
          _qualityChipNodes, qualities.length > 1 ? qualities.length + 1 : 0);
      _streamNodes = _sync(_streamNodes, visibleStreams.length);
    }
    var streamIndex = 0;
    return Column(
        key: _sourcesKey,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Sources',
              style: TextStyle(
                  fontSize: _tv ? 16 : 19, fontWeight: FontWeight.w800)),
          SizedBox(height: _tv ? 7 : 12),
          // Kids with providers installed but no direct (playable)
          // source: the configured providers live in the normal app,
          // so offer the one-time import right where Play lands.
          if (kKidsMode &&
              providers.isNotEmpty &&
              !_loadingStreams &&
              _allStreams.isNotEmpty &&
              !_allStreams.any((s) => s.isDirect)) ...[
            Glass(
              padding: const EdgeInsets.all(16),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('No direct source in Kids',
                        style: TextStyle(
                            fontWeight: FontWeight.w700, fontSize: 15)),
                    const SizedBox(height: 6),
                    Text(
                      'Import your configured providers from CineFinder '
                      'once, then Play works here too.',
                      style:
                          TextStyle(color: Colors.white.withValues(alpha: 0.7)),
                    ),
                    const SizedBox(height: 12),
                    FilledButton.icon(
                      onPressed: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                            builder: (_) => const ReceiveFromPhoneScreen()),
                      ).then((_) {
                        final id =
                            item.type == 'movie' ? item.id : _selectedEpisodeId;
                        if (id != null) _loadStreams(id);
                      }),
                      icon: const Icon(Icons.qr_code_2_rounded),
                      label: const Text('Receive from CineFinder'),
                    ),
                  ]),
            ),
            const SizedBox(height: 12),
          ],
          if (providerNames.isNotEmpty) ...[
            SizedBox(
              height: _tv ? 40 : 40,
              child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: _tv
                      ? const EdgeInsets.symmetric(horizontal: 12, vertical: 4)
                      : null,
                  children: [
                    _tvStop(
                      node: _tv ? _providerChipNodes[0] : _playNode,
                      onTap: () => setState(() => _providerFilter = null),
                      right: () => _go(_providerChipNodes.elementAtOrNull(1)),
                      up: () => _go(_episodeNodes.firstOrNull ?? _playNode),
                      down: () => _go(_qualityChipNodes.firstOrNull ??
                          _streamNodes.firstOrNull),
                      child: ChoiceChip(
                          label: const Text('All providers'),
                          selected: _providerFilter == null,
                          showCheckmark: false,
                          onSelected: (_) =>
                              setState(() => _providerFilter = null)),
                    ),
                    for (var i = 0; i < providerNames.length; i++) ...[
                      const SizedBox(width: 8),
                      _tvStop(
                        node: _tv ? _providerChipNodes[i + 1] : _playNode,
                        onTap: () =>
                            setState(() => _providerFilter = providerNames[i]),
                        left: () => _go(_providerChipNodes[i]),
                        right: () =>
                            _go(_providerChipNodes.elementAtOrNull(i + 2)),
                        up: () => _go(_episodeNodes.firstOrNull ?? _playNode),
                        down: () => _go(_qualityChipNodes.firstOrNull ??
                            _streamNodes.firstOrNull),
                        child: ChoiceChip(
                            label: Text(providerNames[i]),
                            selected: _providerFilter == providerNames[i],
                            showCheckmark: false,
                            onSelected: (_) => setState(
                                () => _providerFilter = providerNames[i])),
                      ),
                    ],
                  ]),
            ),
            const SizedBox(height: 8),
          ],
          if (qualities.length > 1) ...[
            SizedBox(
              height: _tv ? 40 : 40,
              child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: _tv
                      ? const EdgeInsets.symmetric(horizontal: 12, vertical: 4)
                      : null,
                  children: [
                    _tvStop(
                      node: _tv ? _qualityChipNodes[0] : _playNode,
                      onTap: () => setState(() => _qualityFilter = null),
                      right: () => _go(_qualityChipNodes.elementAtOrNull(1)),
                      up: () => _go(_providerChipNodes.firstOrNull ??
                          _episodeNodes.firstOrNull ??
                          _playNode),
                      down: () => _go(_streamNodes.firstOrNull),
                      child: ChoiceChip(
                          label: const Text('All qualities'),
                          selected: _qualityFilter == null,
                          showCheckmark: false,
                          onSelected: (_) =>
                              setState(() => _qualityFilter = null)),
                    ),
                    for (var i = 0; i < qualities.length; i++) ...[
                      const SizedBox(width: 8),
                      _tvStop(
                        node: _tv ? _qualityChipNodes[i + 1] : _playNode,
                        onTap: () =>
                            setState(() => _qualityFilter = qualities[i]),
                        left: () => _go(_qualityChipNodes[i]),
                        right: () =>
                            _go(_qualityChipNodes.elementAtOrNull(i + 2)),
                        up: () => _go(_providerChipNodes.firstOrNull ??
                            _episodeNodes.lastOrNull ??
                            _myListNode),
                        down: () => _go(_streamNodes.firstOrNull),
                        child: ChoiceChip(
                            label: Text(qualityHeightLabel(qualities[i])),
                            selected: _qualityFilter == qualities[i],
                            showCheckmark: false,
                            onSelected: (_) =>
                                setState(() => _qualityFilter = qualities[i])),
                      ),
                    ],
                  ]),
            ),
            const SizedBox(height: 8),
          ],
          if (providers.isEmpty)
            Glass(
              padding: const EdgeInsets.all(18),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('No stream providers yet',
                        style: TextStyle(
                            fontWeight: FontWeight.w700, fontSize: 16)),
                    const SizedBox(height: 6),
                    Text(
                      kKidsMode
                          ? 'Kids is a separate app, so it does not have '
                              'the providers from CineFinder yet. Import '
                              'them once and every title can play.'
                          : 'Add your own Stremio add-on providers to get streams. '
                              'One-tap official add-ons are in Providers.',
                      style:
                          TextStyle(color: Colors.white.withValues(alpha: 0.7)),
                    ),
                    const SizedBox(height: 14),
                    Wrap(spacing: 10, runSpacing: 10, children: [
                      if (kKidsMode) ...[
                        FilledButton.icon(
                          onPressed: () => Navigator.push(
                            context,
                            MaterialPageRoute(
                                builder: (_) => const ReceiveFromPhoneScreen()),
                          ).then((_) {
                            if (item.type == 'movie') {
                              _loadStreams(item.id);
                            }
                          }),
                          icon: const Icon(Icons.qr_code_2_rounded),
                          label: const Text('Receive from CineFinder'),
                        ),
                        OutlinedButton.icon(
                          onPressed: () async {
                            try {
                              final counts = await importBackupFromFile();
                              if (!mounted || counts == null) return;
                              ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                                  content: Text(
                                      'Imported: ${describeCounts(counts)}')));
                              if (item.type == 'movie') {
                                _loadStreams(item.id);
                              }
                            } catch (_) {
                              if (!mounted) return;
                              ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                      content: Text(
                                          'That file is not a CineFinder backup')));
                            }
                          },
                          icon: const Icon(Icons.cloud_download_rounded),
                          label: const Text('Import backup file'),
                        ),
                      ],
                      FilledButton(
                        onPressed: () => Navigator.push(
                          context,
                          MaterialPageRoute(
                              builder: (_) => const ProvidersScreen()),
                        ).then((_) {
                          if (item.type == 'movie') _loadStreams(item.id);
                        }),
                        child: const Text('Add providers'),
                      ),
                    ]),
                  ]),
            )
          else if (item.type == 'series' && _selectedEpisodeId == null)
            Text('Pick an episode to load its streams.',
                style: TextStyle(color: Colors.white.withValues(alpha: 0.65)))
          else if (_loadingStreams)
            const Padding(
              padding: EdgeInsets.all(28),
              child: Center(child: CircularProgressIndicator(color: kAccent)),
            )
          else if (_streamError != null)
            Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(_streamError!,
                  style:
                      TextStyle(color: Colors.white.withValues(alpha: 0.65))),
              const SizedBox(height: 10),
              FilledButton.icon(
                onPressed: _lastStreamId == null
                    ? null
                    : () => _loadStreams(_lastStreamId!),
                icon: const Icon(Icons.refresh),
                label: const Text('Retry sources'),
              ),
            ])
          else if (_tv)
            SizedBox(
              height: 134,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                clipBehavior: Clip.none,
                cacheExtent: 700,
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                itemCount: visibleStreams.length,
                separatorBuilder: (_, __) => const SizedBox(width: 12),
                itemBuilder: (_, i) => _streamCard(visibleStreams[i], i),
              ),
            )
          else
            for (final entry in _streamsByProvider.entries)
              if (entry.value.any(visible)) ...[
                Padding(
                  padding: const EdgeInsets.only(top: 10, bottom: 8),
                  child: Text(entry.key,
                      style: const TextStyle(
                          fontWeight: FontWeight.w800, color: kAccent)),
                ),
                for (final stream in entry.value.where(visible))
                  _streamCard(stream, streamIndex++),
              ],
        ]);
  }

  Widget _streamCard(StreamItem stream, int index) {
    final direct = stream.isDirect;
    void play() {
      final ep = _episodes.where((e) => e.id == _selectedEpisodeId).firstOrNull;
      _playStream(stream,
          episodeLabel: ep == null ? null : 'S${ep.season} E${ep.number}');
    }

    if (_tv) return _tvStreamCard(stream, index, play);
    return _tvStop(
      node: _playNode,
      radius: 16,
      onTap: play,
      up: () => _go(_aboveStreams),
      down: () => false,
      child: Card(
        margin: const EdgeInsets.symmetric(vertical: 5),
        child: ListTile(
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          leading: Container(
            width: 46,
            height: 46,
            decoration: BoxDecoration(
              color: direct
                  ? const Color(0xFF16A34A)
                  : Colors.white.withValues(alpha: 0.12),
              shape: BoxShape.circle,
            ),
            child: Icon(direct ? Icons.play_arrow : Icons.link_off,
                color: Colors.white),
          ),
          title: Text(stream.headline,
              style: const TextStyle(fontWeight: FontWeight.w700)),
          subtitle: stream.detailText.isEmpty
              ? null
              : Text(stream.detailText, maxLines: 4),
          trailing: direct
              ? IconButton(
                  icon: const Icon(Icons.download_outlined),
                  tooltip: 'Download',
                  onPressed: () => _downloadStream(stream),
                )
              : const Chip(
                  label: Text('External', style: TextStyle(fontSize: 11)),
                  visualDensity: VisualDensity.compact,
                ),
          onTap: play,
        ),
      ),
    );
  }
}
