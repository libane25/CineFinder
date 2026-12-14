import 'package:flutter/material.dart';

import '../api.dart';
import '../models.dart';
import '../store.dart';
import '../tv.dart';
import '../widgets.dart';
import 'player.dart';

class LiveScreen extends StatefulWidget {
  const LiveScreen({super.key});

  @override
  State<LiveScreen> createState() => _LiveScreenState();
}

class _LiveScreenState extends State<LiveScreen> {
  final _urlController = TextEditingController();
  final _searchController = TextEditingController();
  List<Channel> _channels = [];
  bool _loading = false;
  String? _error;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _urlController.text = Store.instance.m3uUrl;
    if (Store.instance.m3uUrl.isNotEmpty) _load();
  }

  @override
  void dispose() {
    _urlController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final url = _urlController.text.trim();
    if (url.isEmpty) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final channels = await Api.fetchM3u(url);
      await Store.instance.setM3uUrl(url);
      if (!mounted) return;
      setState(() {
        _channels = channels;
        _loading = false;
        if (channels.isEmpty) _error = 'No channels found in that playlist.';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Could not load playlist: $e';
      });
    }
  }

  List<Channel> get _visible {
    if (_query.isEmpty) return _channels;
    final q = _query.toLowerCase();
    return _channels
        .where((c) =>
            c.name.toLowerCase().contains(q) ||
            (c.group ?? '').toLowerCase().contains(q))
        .toList();
  }

  @override
  Widget build(BuildContext context) {
    final visible = _visible;
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: glassAppBar(context, 'Live TV'),
      body: Column(children: [
        SizedBox(height: MediaQuery.of(context).padding.top + 72),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18),
          child: Row(children: [
            Expanded(
              child: TvTextField(
                controller: _urlController,
                keyboardType: TextInputType.url,
                hintText: 'M3U playlist URL…',
                prefixIcon: Icons.playlist_play,
                onSubmitted: (_) => _load(),
              ),
            ),
            const SizedBox(width: 10),
            FilledButton(
                onPressed: _loading ? null : _load, child: const Text('Load')),
          ]),
        ),
        const SizedBox(height: 12),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18),
          child: TvTextField(
            controller: _searchController,
            onChanged: (v) => setState(() => _query = v.trim()),
            onSubmitted: (v) => setState(() => _query = v.trim()),
            hintText: 'Search channels…',
            prefixIcon: Icons.search,
          ),
        ),
        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator(color: kAccent))
              : _error != null
                  ? EmptyState(
                      icon: Icons.live_tv_outlined,
                      title: 'Live TV',
                      message: _error,
                    )
                  : _channels.isEmpty
                      ? const EmptyState(
                          icon: Icons.live_tv_outlined,
                          title: 'No playlist yet',
                          message:
                              'Paste your own M3U playlist URL above to watch live channels.',
                        )
                      : ListView.builder(
                          cacheExtent: 800,
                          padding: EdgeInsets.fromLTRB(
                              TvController.instance.isTv ? 28 : 18,
                              14,
                              TvController.instance.isTv ? 28 : 18,
                              TvController.instance.isTv ? 40 : 120),
                          itemCount: visible.length,
                          itemBuilder: (_, i) {
                            final c = visible[i];
                            return Card(
                              margin: const EdgeInsets.symmetric(vertical: 4),
                              child: ListTile(
                                leading: PosterImage(
                                    url: c.logo,
                                    width: 52,
                                    height: 52,
                                    radius: 14),
                                title: Text(c.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis),
                                subtitle:
                                    c.group == null ? null : Text(c.group!),
                                trailing: const Icon(Icons.play_circle_outline,
                                    color: kAccent),
                                onTap: () => Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                    builder: (_) =>
                                        PlayerScreen(url: c.url, title: c.name),
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
        ),
      ]),
    );
  }
}
