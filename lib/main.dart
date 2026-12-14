import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';

import 'downloads.dart';
import 'screens/downloads_screen.dart';
import 'screens/home.dart';
import 'screens/library.dart';
import 'screens/live.dart';
import 'screens/search.dart';
import 'store.dart';
import 'tv.dart';
import 'widgets.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Never let a native/plugin failure blank the app (TV boxes especially):
  // each init is guarded and the UI always starts.
  try { MediaKit.ensureInitialized(); } catch (_) {}
  try { await Store.instance.init(); } catch (_) {}
  try { await TvController.instance.init(Store.instance.tvMode); } catch (_) {}
  try { await DownloadManager.instance.init(); } catch (_) {}
  runApp(const CineFinderApp());
}

class CineFinderApp extends StatelessWidget {
  const CineFinderApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'CineFinder',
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
    final pages = [
      const HomeScreen(),
      const SearchScreen(),
      const LiveScreen(),
      const DownloadsScreen(),
      const LibraryScreen(),
      const ProvidersScreen(),
    ];
    return AnimatedBuilder(
      animation: TvController.instance,
      builder: (context, _) {
        if (TvController.instance.isTv) {
          return Scaffold(
            body: Row(children: [
              _tvRail(),
              Expanded(child: IndexedStack(index: _index, children: pages)),
            ]),
          );
        }
        return Scaffold(
          extendBody: true,
          body: IndexedStack(index: _index, children: pages),
          bottomNavigationBar: SafeArea(
            minimum: const EdgeInsets.fromLTRB(10, 0, 10, 12),
            child: Glass(
              radius: 999,
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 5),
              child: Row(
                children: [
                  for (var i = 0; i < _tabs.length; i++)
                    Expanded(
                        child: _NavItem(
                      icon: _index == i ? _tabs[i].$2 : _tabs[i].$1,
                      label: _tabs[i].$3,
                      selected: _index == i,
                      badge: i == 3
                          ? DownloadManager.instance.active
                              .where((t) => t.status.name == 'downloading')
                              .length
                          : 0,
                      onTap: () => setState(() => _index = i),
                        )),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  /// 10-foot glass side rail for Android TV (D-pad focusable).
  Widget _tvRail() {
    return Container(
      width: 232,
      margin: const EdgeInsets.fromLTRB(18, 18, 6, 18),
      child: Glass(
        radius: 32,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 22),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 2, 12, 24),
            child: Row(children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                  gradient: const LinearGradient(
                      colors: [Color(0xFF1E1B4B), kAccent]),
                ),
                child: const Icon(Icons.play_arrow, size: 24),
              ),
              const SizedBox(width: 12),
              const Text('CineFinder',
                  style: TextStyle(fontWeight: FontWeight.w900, fontSize: 21)),
            ]),
          ),
          for (var i = 0; i < _tabs.length; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: TvFocusable(
                autofocus: i == 0,
                radius: 20,
                onTap: () => setState(() => _index = i),
                onFocus: () => setState(() => _index = i),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 220),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                  decoration: BoxDecoration(
                    color: _index == i
                        ? kAccent.withValues(alpha: 0.85)
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Row(children: [
                    Icon(_index == i ? _tabs[i].$2 : _tabs[i].$1,
                        size: 26,
                        color: _index == i
                            ? Colors.white
                            : Colors.white.withValues(alpha: 0.7)),
                    const SizedBox(width: 14),
                    Text(_tabs[i].$3,
                        style: TextStyle(
                            fontSize: 17,
                            fontWeight:
                                _index == i ? FontWeight.w800 : FontWeight.w600,
                            color: _index == i
                                ? Colors.white
                                : Colors.white.withValues(alpha: 0.75))),
                  ]),
                ),
              ),
            ),
          const Spacer(),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Text('OK select · Back exits',
                style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.45),
                    fontSize: 12.5)),
          ),
        ]),
      ),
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
            padding: EdgeInsets.symmetric(
                horizontal: 2, vertical: 7),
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
                    size: 21,
                    color: selected
                        ? Colors.white
                        : Colors.white.withValues(alpha: 0.65)),
              ),
              const SizedBox(height: 2),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                label,
                maxLines: 1,
                style: TextStyle(
                  fontSize: 9.5,
                  fontWeight: selected ? FontWeight.w800 : FontWeight.w500,
                  color: selected
                      ? Colors.white
                      : Colors.white.withValues(alpha: 0.65),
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
