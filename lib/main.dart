import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';

import 'downloads.dart';
import 'kids.dart';
import 'screens/downloads_screen.dart';
import 'screens/home.dart';
import 'screens/library.dart';
import 'screens/live.dart';
import 'screens/search.dart';
import 'store.dart';
import 'tv.dart';
import 'update_check.dart';
import 'widgets.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Never let a native/plugin failure blank the app (TV boxes especially):
  // each init is guarded and the UI always starts.
  try {
    MediaKit.ensureInitialized();
  } catch (_) {}
  try {
    await Store.instance.init();
  } catch (_) {}
  try {
    await TvController.instance.init(Store.instance.tvMode);
  } catch (_) {}
  try {
    await DownloadManager.instance.init();
  } catch (_) {}
  runApp(const CineFinderApp());
}

class CineFinderApp extends StatelessWidget {
  const CineFinderApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: kKidsMode ? 'CineFinder Kids' : 'CineFinder',
      debugShowCheckedModeBanner: false,
      theme: cineTheme(),
      home: const Shell(),
    );
  }
}

/// App shell with a floating frosted-glass pill bottom bar
/// (Material 3 + iOS-27-style glass menu bars).
class Shell extends StatefulWidget {
  const Shell({super.key});

  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  int _index = 0;

  // TV deterministic focus: one scope per page + one node per rail item.
  // Right on the rail enters the page scope; Back in content returns to
  // the rail; hidden pages are ExcludeFocus'd so their controls can
  // never steal D-pad traversal (the old IndexedStack trap).
  final _railNodes = List.generate(6, (_) => FocusNode());
  final _pageScopes = List.generate(6, (_) => FocusScopeNode());

  // Lazy pages: IndexedStack built all six screens at startup (home,
  // search, live, downloads, library, providers each loading data and
  // posters) — heavy on a 32-bit TV box. Only visited pages build.
  final _visited = <int>{0};
  Timer? _updateTimer;

  @override
  void initState() {
    super.initState();
    // Update notifier (mobile + TV): one throttled GitHub check,
    // dialog only when a newer release exists. TV focus returns
    // to the rail afterwards.
    _updateTimer = Timer(const Duration(seconds: 3), () {
      if (!mounted) return;
      maybeShowUpdateDialog(context, onClosed: () {
        if (mounted && TvController.instance.isTv) {
          _railNodes[_index].requestFocus();
        }
      });
    });
  }

  @override
  void dispose() {
    _updateTimer?.cancel();
    for (final n in _railNodes) {
      n.dispose();
    }
    for (final n in _pageScopes) {
      n.dispose();
    }
    super.dispose();
  }

  bool _enterContent() {
    _pageScopes[_index].requestFocus();
    return true;
  }

  KeyEventResult _onShellKey(FocusNode node, KeyEvent event) {
    if (!TvController.instance.isTv || event is! KeyDownEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowLeft) {
      // Deterministic return: geometric traversal alone often refuses
      // to jump from a full-width content row back to the slim rail.
      // If focus is in the first content column, Left goes to the rail;
      // deeper in a row, Left moves within the row normally.
      final primary = FocusManager.instance.primaryFocus;
      if (primary != null && !_railNodes.contains(primary)) {
        final box = primary.context?.findRenderObject();
        if (box is RenderBox && box.hasSize) {
          final left = box.localToGlobal(Offset.zero).dx;
          if (left < 200) {
            _railNodes[_index].requestFocus();
            return KeyEventResult.handled;
          }
        }
      }
      return KeyEventResult.ignored;
    }
    if (key == LogicalKeyboardKey.goBack ||
        key == LogicalKeyboardKey.browserBack ||
        key == LogicalKeyboardKey.escape) {
      final primary = FocusManager.instance.primaryFocus;
      final inRail = _railNodes.contains(primary);
      if (!inRail) {
        _railNodes[_index].requestFocus();
        return KeyEventResult.handled;
      }
    }
    return KeyEventResult.ignored;
  }

  // Phone: Nuvio-style floating pill, four tabs. Live TV, Downloads
  // and Providers live under Profile (and Library) on phone.
  static const _phoneTabs = [
    (Icons.home_outlined, Icons.home, 'Home'),
    (Icons.search_outlined, Icons.search, 'Search'),
    (Icons.bookmark_border, Icons.bookmark, 'Library'),
    (Icons.person_outline, Icons.person, 'Profile'),
  ];

  // TV rail keeps all six destinations.
  static const _tabs = [
    (Icons.home_outlined, Icons.home, 'Home'),
    (Icons.search_outlined, Icons.search, 'Search'),
    (Icons.live_tv_outlined, Icons.live_tv, 'Live TV'),
    (Icons.download_outlined, Icons.download, 'Downloads'),
    (Icons.bookmark_border, Icons.bookmark, 'Library'),
    (Icons.extension_outlined, Icons.extension, 'Providers'),
  ];

  @override
  Widget build(BuildContext context) {
    final isTv = TvController.instance.isTv;
    final pages = isTv
        ? const [
            HomeScreen(),
            SearchScreen(),
            LiveScreen(),
            DownloadsScreen(),
            LibraryScreen(),
            ProvidersScreen(),
          ]
        : const [
            HomeScreen(),
            SearchScreen(),
            LibraryScreen(),
            ProfileScreen(),
          ];
    if (_index >= pages.length) _index = 0;
    _visited.add(_index);
    final stack = IndexedStack(
      index: _index,
      children: [
        for (var i = 0; i < pages.length; i++)
          FocusScope(
            node: _pageScopes[i],
            child: ExcludeFocus(
              excluding: i != _index,
              child: TickerMode(
                  enabled: i == _index,
                  child: _visited.contains(i)
                      ? pages[i]
                      : const SizedBox.shrink()),
            ),
          ),
      ],
    );
    return AnimatedBuilder(
      animation: TvController.instance,
      builder: (context, _) {
        if (TvController.instance.isTv) {
          return Focus(
            canRequestFocus: false,
            onKeyEvent: _onShellKey,
            child: Scaffold(
              body: Row(children: [
                _tvRail(),
                Expanded(child: stack),
              ]),
            ),
          );
        }
        return Scaffold(
          extendBody: true,
          body: stack,
          bottomNavigationBar: SafeArea(
            minimum: const EdgeInsets.fromLTRB(16, 0, 16, 14),
            child: Center(
              heightFactor: 1,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 380),
                child: Glass(
                  dense: true,
                  radius: 999,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                  child: Row(
                    children: [
                      for (var i = 0; i < _phoneTabs.length; i++)
                        Expanded(
                            child: _NavItem(
                          icon:
                              _index == i ? _phoneTabs[i].$2 : _phoneTabs[i].$1,
                          label: _phoneTabs[i].$3,
                          selected: _index == i,
                          badge: 0,
                          onTap: () => setState(() => _index = i),
                        )),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  /// Slim icon rail (Stremio-TV style). Focusing an item selects the
  /// page; Right or OK moves focus into the page content.
  Widget _tvRail() {
    return Container(
      width: 84,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
      // No white rail border: glass tint only.
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.04),
      ),
      child: Column(children: [
        Container(
          width: 38,
          height: 38,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(13),
            gradient:
                const LinearGradient(colors: [Color(0xFF1E1B4B), kAccent]),
          ),
          child: const Icon(Icons.play_arrow, size: 26),
        ),
        const SizedBox(height: 14),
        for (var i = 0; i < _tabs.length; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: TvFocusable(
              focusNode: _railNodes[i],
              autofocus: i == 0,
              radius: 18,
              onTap: _enterContent,
              onArrowRight: _enterContent,
              // Deterministic rail: Up/Down move exactly one item.
              onArrowDown: () {
                if (i + 1 < _tabs.length) _railNodes[i + 1].requestFocus();
                return true;
              },
              onArrowUp: () {
                if (i > 0) _railNodes[i - 1].requestFocus();
                return true;
              },
              onFocus: () {
                if (_index != i) setState(() => _index = i);
              },
              child: Container(
                width: 62,
                padding: const EdgeInsets.symmetric(vertical: 6),
                decoration: BoxDecoration(
                  color: _index == i
                      ? kAccent.withValues(alpha: 0.85)
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(18),
                ),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Icon(_index == i ? _tabs[i].$2 : _tabs[i].$1,
                      size: 24,
                      color: _index == i
                          ? Colors.white
                          : Colors.white.withValues(alpha: 0.85)),
                  const SizedBox(height: 3),
                  Text(_tabs[i].$3,
                      maxLines: 1,
                      style: TextStyle(
                          fontSize: 10,
                          fontWeight:
                              _index == i ? FontWeight.w800 : FontWeight.w600,
                          color: _index == i
                              ? Colors.white
                              : Colors.white.withValues(alpha: 0.6))),
                ]),
              ),
            ),
          ),
        const Spacer(),
        Text('▶ open',
            style: TextStyle(
                color: Colors.white.withValues(alpha: 0.4), fontSize: 10.5)),
      ]),
    );
  }
}

class _NavItem extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool selected;
  final int badge;
  final VoidCallback onTap;
  const _NavItem({
    required this.icon,
    required this.label,
    required this.selected,
    required this.badge,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: DownloadManager.instance,
      builder: (context, _) {
        final liveBadge = label == 'Downloads'
            ? DownloadManager.instance.active
                .where((t) => t.status.name == 'downloading')
                .length
            : badge;
        return InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(999),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 240),
            curve: Curves.easeOut,
            padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 8),
            decoration: BoxDecoration(
              color: selected
                  ? kAccent.withValues(alpha: 0.85)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(999),
            ),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Badge(
                isLabelVisible: liveBadge > 0,
                label: Text('$liveBadge'),
                backgroundColor: const Color(0xFF16A34A),
                child: Icon(icon,
                    size: 23,
                    color: selected
                        ? Colors.white
                        : Colors.white.withValues(alpha: 0.85)),
              ),
              const SizedBox(height: 2),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  label,
                  maxLines: 1,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: selected ? FontWeight.w800 : FontWeight.w500,
                    color: selected
                        ? Colors.white
                        : Colors.white.withValues(alpha: 0.85),
                  ),
                ),
              ),
            ]),
          ),
        );
      },
    );
  }
}

/// Phone Profile tab: account-style header plus the destinations
/// that moved out of the four-tab pill (Live TV, Downloads,
/// Providers, Settings). Library is recent/history/My List only.
class ProfileScreen extends StatelessWidget {
  const ProfileScreen({super.key});

  @override
  Widget build(BuildContext context) {
    Widget tile(IconData icon, String title, String subtitle, Widget page) {
      return Card(
        child: ListTile(
          leading: SettingsIcon(icon),
          title: Text(title),
          subtitle: Text(subtitle),
          trailing: const Icon(Icons.chevron_right),
          onTap: () =>
              Navigator.push(context, MaterialPageRoute(builder: (_) => page)),
        ),
      );
    }

    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: glassAppBar(context, 'Profile'),
      body: ListView(
        padding: EdgeInsets.fromLTRB(
            18, MediaQuery.of(context).padding.top + 96, 18, 130),
        children: [
          Row(children: [
            Container(
              width: 64,
              height: 64,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient:
                    const LinearGradient(colors: [Color(0xFF1E1B4B), kAccent]),
              ),
              child: const Icon(Icons.person, size: 34),
            ),
            const SizedBox(width: 16),
            const Expanded(
                child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('CineFinder',
                    style:
                        TextStyle(fontSize: 22, fontWeight: FontWeight.w900)),
                SizedBox(height: 2),
                Text('Your movies, series and downloads',
                    style: TextStyle(color: Colors.white60)),
              ],
            )),
          ]),
          const SizedBox(height: 28),
          tile(Icons.download_outlined, 'Downloads',
              'Saved movies and episodes', const DownloadsScreen()),
          const SizedBox(height: 10),
          tile(Icons.live_tv_outlined, 'Live TV', 'Your M3U channels',
              const LiveScreen()),
          const SizedBox(height: 10),
          tile(Icons.extension_outlined, 'Providers',
              'Stream and subtitle add-ons', const ProvidersScreen()),
          const SizedBox(height: 10),
          tile(Icons.settings_outlined, 'Settings',
              'Playback, languages and backup', const SettingsScreen()),
        ],
      ),
    );
  }
}
