import 'dart:async';

import 'package:flutter/material.dart';

import '../api.dart';
import '../kids.dart';
import '../tv.dart';
import '../models.dart';
import '../widgets.dart';
import 'detail.dart';

class SearchScreen extends StatefulWidget {
  const SearchScreen({super.key});

  /// Interleave movie/series results, deduped by id.
  static List<MetaItem> mergeResults(
      List<MetaItem> movies, List<MetaItem> series) {
    final seen = <String>{};
    final merged = <MetaItem>[];
    for (var i = 0; i < movies.length || i < series.length; i++) {
      if (i < movies.length && seen.add(movies[i].id)) merged.add(movies[i]);
      if (i < series.length && seen.add(series[i].id)) merged.add(series[i]);
    }
    return merged;
  }

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  static final _genres = kKidsMode
      ? const ['All', 'Animation', 'Family', 'Comedy', 'Adventure', 'Fantasy']
      : const [
          'All',
          'Action',
          'Comedy',
          'Drama',
          'Sci-Fi',
          'Horror',
          'Animation',
          'Crime',
          'Romance',
          'Thriller',
        ];
  final _controller = TextEditingController();
  Timer? _debounce;
  bool _loading = false;
  List<MetaItem> _results = [];
  String _genre = 'All';
  String _query = '';
  int _gen = 0;
  bool _searched = false;
  String? _error;
  MetaItem? _focused;

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _onChanged(String value) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 450), () {
      _query = value.trim();
      _run();
    });
  }

  Future<void> _run() async {
    final gen = ++_gen;
    if (_query.isEmpty && _genre == 'All') {
      setState(() {
        _results = [];
        _searched = false;
        _error = null;
        _loading = false;
      });
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    // Each catalogue fails independently: one bad request must not
    // discard the other's results (that made search look empty).
    var failures = 0;
    Future<List<MetaItem>> fetch(String type) async {
      try {
        return await Api.catalog(type, 'top',
            search: _query.isEmpty ? null : _query,
            genre: _genre == 'All' ? null : _genre);
      } catch (_) {
        failures++;
        return const [];
      }
    }

    final both = await Future.wait([fetch('movie'), fetch('series')]);
    if (!mounted || gen != _gen) return;
    setState(() {
      _results = SearchScreen.mergeResults(both[0], both[1]);
      _loading = false;
      _searched = true;
      _error = failures == 2
          ? 'Search failed — check your connection and try again.'
          : null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final tv = TvController.instance.isTv;
    final backdropItem = _focused ?? _results.firstOrNull;
    final content = Column(children: [
        SizedBox(
            height: tv ? 18 : MediaQuery.of(context).padding.top + 72),
        if (tv)
          const Padding(
            padding: EdgeInsets.fromLTRB(36, 0, 36, 12),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text('Search',
                  style:
                      TextStyle(fontSize: 26, fontWeight: FontWeight.w900)),
            ),
          ),
        Padding(
          padding: EdgeInsets.symmetric(horizontal: tv ? 36 : 18),
          child: TvTextField(
            controller: _controller,
            onChanged: _onChanged,
            onSubmitted: (value) {
              _debounce?.cancel();
              _query = value.trim();
              _run();
              setState(() {});
            },
            hintText: 'Search movies and series…',
            prefixIcon: Icons.search,
          ),
        ),
        const SizedBox(height: 12),
        SizedBox(
          height: 40,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            cacheExtent: 700,
            padding: EdgeInsets.symmetric(
                horizontal: tv ? 36 : 18),
            itemCount: _genres.length,
            separatorBuilder: (_, __) => const SizedBox(width: 8),
            itemBuilder: (_, i) => ChoiceChip(
              label: Text(_genres[i]),
              selected: _genre == _genres[i],
              showCheckmark: false,
              // Glass chips on TV, no white border.
              side: tv ? BorderSide.none : null,
              backgroundColor:
                  tv ? Colors.white.withValues(alpha: 0.10) : null,
              selectedColor:
                  tv ? kAccent.withValues(alpha: 0.55) : null,
              onSelected: (_) {
                setState(() => _genre = _genres[i]);
                _run();
              },
            ),
          ),
        ),
        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator(color: kAccent))
              : _results.isEmpty
                  ? _error != null
                      ? EmptyState(
                          icon: Icons.cloud_off_outlined,
                          title: 'Search failed',
                          message: _error!,
                          action: FilledButton(
                              onPressed: _run, child: const Text('Retry')),
                        )
                      : _searched
                          ? EmptyState(
                              icon: Icons.search_off_outlined,
                              title: 'No results',
                              message: _query.isEmpty
                                  ? 'Nothing found in $_genre.'
                                  : 'No movies or series match "$_query".',
                            )
                          : const EmptyState(
                              icon: Icons.search,
                              title: 'Find something to watch',
                              message: 'Search by title, or pick a genre.',
                            )
                  : GridView.builder(
                      cacheExtent: 900,
                      clipBehavior: Clip.none,
                      padding: EdgeInsets.fromLTRB(
                          tv ? 36 : 18, 18, tv ? 36 : 18, tv ? 40 : 120),
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: TvController.instance.isTv ? 7 : 3,
                        mainAxisSpacing: 16,
                        crossAxisSpacing: 12,
                        childAspectRatio: 0.52,
                      ),
                      itemCount: _results.length,
                      itemBuilder: (_, i) => PosterCard(
                        item: _results[i],
                        width: double.infinity,
                        onFocus: tv
                            ? () => setState(() => _focused = _results[i])
                            : null,
                        onTap: () => Navigator.push(
                          context,
                          MaterialPageRoute(
                              builder: (_) => DetailScreen(item: _results[i])),
                        ),
                      ),
                    ),
        ),
      ]);
    return Scaffold(
      extendBodyBehindAppBar: !tv,
      appBar: tv ? null : glassAppBar(context, 'Search'),
      body: tv && backdropItem != null
          ? Stack(fit: StackFit.expand, children: [
              SmoothBackdrop(
                  url: backdropItem.backgroundLarge ??
                      backdropItem.posterLarge),
              Container(color: Colors.black.withValues(alpha: 0.30)),
              Container(
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Color(0x9907070F),
                      Color(0xCC07070F),
                      Color(0xF207070F)
                    ],
                    stops: [0, 0.5, 1],
                  ),
                ),
              ),
              content,
            ])
          : content,
    );
  }
}
