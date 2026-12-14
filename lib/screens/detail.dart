import 'package:flutter/material.dart';

import '../api.dart';
import '../downloads.dart';
import '../models.dart';
import '../store.dart';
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

class _DetailScreenState extends State<DetailScreen> {
  MetaItem? _meta;
  List<Episode> _episodes = [];
  int? _season;
  String? _selectedEpisodeId;
  Map<String, List<StreamItem>> _streamsByProvider = {};
  List<SubtitleOption> _subtitleOptions = [];
  bool _loadingMeta = true;
  bool _loadingStreams = false;
  String? _streamError;
  List<MetaItem> _moreLikeThis = [];
  int _streamGen = 0;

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
    final results = await Future.wait([
      for (final p in providers)
        Api.streams(p, item.type, streamId).then(
          (s) => MapEntry(p.name, s),
          onError: (_) => MapEntry(p.name, <StreamItem>[]),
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
        _streamError = 'No streams returned by your providers for this title.';
      }
    });
  }

  void _playStream(StreamItem stream, {String? episodeLabel}) {
    if (!stream.isDirect) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text(
            'Torrent stream (infoHash) — not supported in this build. Direct URL streams play here.'),
      ));
      return;
    }
    final cont = Store.instance.continueFor(item.id);
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => PlayerScreen(
          url: stream.url!,
          title:
              episodeLabel == null ? item.name : '${item.name} · $episodeLabel',
          meta: item,
          episodeId: _selectedEpisodeId,
          startPositionSec:
              cont?.streamUrl == stream.url ? cont!.positionSec : 0,
          subtitleOptions: _subtitleOptions,
          episodes: _episodes,
          providerName: stream.providerName,
          streamQuality: stream.quality,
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
    return Scaffold(
      body: CustomScrollView(
        slivers: [
          SliverAppBar(
            expandedHeight: 300,
            pinned: true,
            backgroundColor: kBg.withValues(alpha: 0.85),
            surfaceTintColor: Colors.transparent,
            flexibleSpace: FlexibleSpaceBar(
              background: Stack(fit: StackFit.expand, children: [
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
              ]),
            ),
          ),
          SliverToBoxAdapter(child: _body()),
          const SliverToBoxAdapter(child: SizedBox(height: 60)),
        ],
      ),
    );
  }

  Widget _body() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 18),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          PosterImage(url: item.posterLarge, width: 104, height: 156),
          const SizedBox(width: 16),
          Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(item.name,
                  style: const TextStyle(
                      fontSize: 26, fontWeight: FontWeight.w900)),
              const SizedBox(height: 8),
              Wrap(spacing: 12, runSpacing: 4, children: [
                if (item.rating != null)
                  Row(mainAxisSize: MainAxisSize.min, children: [
                    const Icon(Icons.star, size: 16, color: Color(0xFFFACC15)),
                    const SizedBox(width: 4),
                    Text('${item.rating!.toStringAsFixed(1)} IMDb',
                        style: const TextStyle(fontWeight: FontWeight.w700)),
                  ]),
                if (item.yearLabel.isNotEmpty) Text(item.yearLabel),
                if (item.runtime != null) Text(item.runtime!),
                Text(item.type == 'series' ? 'Series' : 'Movie'),
              ]),
              if (item.genres.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(item.genres.join(' · '),
                    style:
                        TextStyle(color: Colors.white.withValues(alpha: 0.7))),
              ],
            ]),
          ),
        ]),
        const SizedBox(height: 18),
        Row(children: [
          AnimatedBuilder(
            animation: Store.instance,
            builder: (context, _) {
              final saved = Store.instance.inMyList(item.id);
              return FilledButton.icon(
                onPressed: () => Store.instance.toggleMyList(item),
                icon: Icon(saved ? Icons.check : Icons.add),
                label: Text(saved ? 'In My List' : 'My List'),
              );
            },
          ),
          const SizedBox(width: 10),
          Glass(
            radius: 999,
            child: TextButton.icon(
              onPressed: () {
                final id = item.imdbId ?? item.id;
                ScaffoldMessenger.of(context)
                    .showSnackBar(SnackBar(content: Text('IMDb ID: $id')));
              },
              icon: const Icon(Icons.info_outline, color: Colors.white),
              label: const Text('IMDb', style: TextStyle(color: Colors.white)),
            ),
          ),
        ]),
        if (item.description != null && item.description!.isNotEmpty) ...[
          const SizedBox(height: 18),
          Text(item.description!,
              style: TextStyle(
                  height: 1.45, color: Colors.white.withValues(alpha: 0.88))),
        ],
        if (item.director.isNotEmpty) ...[
          const SizedBox(height: 14),
          Text('Director: ${item.director.join(', ')}',
              style: TextStyle(color: Colors.white.withValues(alpha: 0.7))),
        ],
        if (item.cast.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text('Cast: ${item.cast.take(8).join(', ')}',
              style: TextStyle(color: Colors.white.withValues(alpha: 0.7))),
        ],
        if (_loadingMeta)
          const Padding(
            padding: EdgeInsets.all(32),
            child: Center(child: CircularProgressIndicator(color: kAccent)),
          ),
        if (item.type == 'series' && _episodes.isNotEmpty) _episodesSection(),
        const SizedBox(height: 26),
        _streamsSection(),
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
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const SizedBox(height: 26),
      const Text('Episodes',
          style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800)),
      const SizedBox(height: 12),
      SizedBox(
        height: 40,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          itemCount: seasons.length,
          separatorBuilder: (_, __) => const SizedBox(width: 8),
          itemBuilder: (_, i) => ChoiceChip(
            label: Text(seasons[i] == 0 ? 'Specials' : 'Season ${seasons[i]}'),
            selected: _season == seasons[i],
            showCheckmark: false,
            onSelected: (_) => setState(() => _season = seasons[i]),
          ),
        ),
      ),
      const SizedBox(height: 8),
      for (final ep in episodes)
        Card(
          margin: const EdgeInsets.symmetric(vertical: 5),
          child: ListTile(
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            leading: PosterImage(
                url: ep.thumbnail, width: 96, height: 56, radius: 12),
            title: Text('${ep.number}. ${ep.title}',
                maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: ep.overview == null
                ? null
                : Text(ep.overview!,
                    maxLines: 2, overflow: TextOverflow.ellipsis),
            trailing: Icon(
              _selectedEpisodeId == ep.id
                  ? Icons.expand_less
                  : Icons.play_circle_outline,
              color: kAccent,
            ),
            selected: _selectedEpisodeId == ep.id,
            onTap: () {
              setState(() => _selectedEpisodeId = ep.id);
              _loadStreams(ep.id);
            },
          ),
        ),
    ]);
  }

  Widget _streamsSection() {
    final providers = Store.instance.providers.where((p) => p.hasStreams);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Text('Streams',
          style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800)),
      const SizedBox(height: 12),
      if (providers.isEmpty)
        Glass(
          padding: const EdgeInsets.all(18),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('No stream providers yet',
                style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
            const SizedBox(height: 6),
            Text(
              'Add your own Stremio add-on providers to get streams. '
              'One-tap official add-ons are in Providers.',
              style: TextStyle(color: Colors.white.withValues(alpha: 0.7)),
            ),
            const SizedBox(height: 14),
            FilledButton(
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const ProvidersScreen()),
              ).then((_) {
                if (item.type == 'movie') _loadStreams(item.id);
              }),
              child: const Text('Add providers'),
            ),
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
        Text(_streamError!,
            style: TextStyle(color: Colors.white.withValues(alpha: 0.65)))
      else
        for (final entry in _streamsByProvider.entries) ...[
          Padding(
            padding: const EdgeInsets.only(top: 10, bottom: 8),
            child: Text(entry.key,
                style: const TextStyle(
                    fontWeight: FontWeight.w800, color: kAccent)),
          ),
          for (final stream in entry.value) _streamCard(stream),
        ],
    ]);
  }

  Widget _streamCard(StreamItem stream) {
    final direct = stream.isDirect;
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 5),
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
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
        onTap: () {
          final ep = _episodes
              .where((e) => e.id == _selectedEpisodeId)
              .firstOrNull;
          _playStream(stream,
              episodeLabel:
                  ep == null ? null : 'S${ep.season} E${ep.number}');
        },
      ),
    );
  }
}
