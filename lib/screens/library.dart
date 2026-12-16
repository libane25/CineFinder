import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../api.dart';
import '../kids.dart';
import '../models.dart';
import '../backup.dart';
import '../phone_import.dart';
import '../playback_settings.dart';
import '../tv.dart';
import '../store.dart';
import '../widgets.dart';
import 'detail.dart';
import 'player.dart';

class LibraryScreen extends StatefulWidget {
  const LibraryScreen({super.key});
  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen> {
  MetaItem? _focused;

  Future<void> _playLocalFile(BuildContext context) async {
    try {
      final file = await FilePicker.pickFile();
      final path = file?.path;
      if (path == null || !context.mounted) return;
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => PlayerScreen(url: path, title: path.split('/').last),
        ),
      );
    } catch (_) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not open that file')));
    }
  }

  void _open(MetaItem m) => Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => DetailScreen(item: m)),
      );

  @override
  Widget build(BuildContext context) {
    final tv = TvController.instance.isTv;
    return Scaffold(
      extendBodyBehindAppBar: !tv,
      appBar: tv
          ? null
          : glassAppBar(context, 'Library', actions: [
              IconButton(
                icon: const Icon(Icons.settings_outlined),
                tooltip: 'Settings',
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const SettingsScreen()),
                ),
              ),
            ]),
      body: AnimatedBuilder(
        animation: Store.instance,
        builder: (context, _) {
          final store = Store.instance;
          final continueItems = [
            for (final e in store.continueWatching)
              MetaItem(
                  id: e.id,
                  type: e.type,
                  name: e.name,
                  poster: e.poster,
                  background: e.background),
          ];
          final first = store.history.firstOrNull ??
              continueItems.firstOrNull ??
              store.myList.firstOrNull;
          final backdropItem = _focused ?? first;
          final list = ListView(
            cacheExtent: 800,
            clipBehavior: Clip.none,
            padding: EdgeInsets.fromLTRB(
                0,
                tv ? 18 : MediaQuery.of(context).padding.top + 84,
                0,
                tv ? 40 : 120),
            children: [
              if (tv)
                Padding(
                  padding: const EdgeInsets.fromLTRB(36, 0, 28, 4),
                  child: Row(children: [
                    const Text('Library',
                        style: TextStyle(
                            fontSize: 26, fontWeight: FontWeight.w900)),
                    const SizedBox(width: 18),
                    // Compact glass, not a huge blue bar.
                    Glass(
                      radius: 999,
                      child: TextButton.icon(
                        onPressed: () => _playLocalFile(context),
                        icon: const Icon(Icons.folder_open_outlined,
                            color: Colors.white, size: 18),
                        label: const Text('Play local file',
                            style: TextStyle(color: Colors.white)),
                      ),
                    ),
                    const Spacer(),
                    IconButton(
                      icon: const Icon(Icons.settings_outlined),
                      tooltip: 'Settings',
                      onPressed: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                            builder: (_) => const SettingsScreen()),
                      ),
                    ),
                  ]),
                )
              else
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 18),
                  child: Row(children: [
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: () => _playLocalFile(context),
                        icon: const Icon(Icons.folder_open_outlined),
                        label: const Text('Play local file'),
                      ),
                    ),
                  ]),
                ),
              if (store.myList.isEmpty &&
                  store.history.isEmpty &&
                  store.continueWatching.isEmpty)
                const Padding(
                  padding: EdgeInsets.only(top: 80),
                  child: EmptyState(
                    icon: Icons.bookmark_border,
                    title: 'Your library is empty',
                    message:
                        'Recently viewed, continue watching and My List will show up here.',
                  ),
                ),
              SectionRow(
                title: 'Recently Viewed',
                items: store.history,
                onTap: _open,
                onFocusItem: tv
                    ? (m) => setState(() => _focused = m)
                    : null,
              ),
              SectionRow(
                title: 'Continue Watching',
                items: continueItems,
                onTap: _open,
                onFocusItem: tv
                    ? (m) => setState(() => _focused = m)
                    : null,
              ),
              SectionRow(
                title: 'My List',
                items: store.myList,
                onTap: _open,
                onFocusItem: tv
                    ? (m) => setState(() => _focused = m)
                    : null,
              ),
            ],
          );
          if (!tv || backdropItem == null) return list;
          // TV: backdrop like Home, follows the focused film.
          return Stack(fit: StackFit.expand, children: [
            SmoothBackdrop(
                url: backdropItem.backgroundLarge ??
                    backdropItem.posterLarge),
            Container(color: Colors.black.withValues(alpha: 0.22)),
            Container(
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.centerLeft,
                  end: Alignment.centerRight,
                  colors: [
                    Color(0xF207070F),
                    Color(0x8C07070F),
                    Colors.transparent
                  ],
                  stops: [0, 0.55, 0.95],
                ),
              ),
            ),
            Container(
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Color(0x6607070F),
                    Color(0xB307070F),
                    Color(0xF207070F)
                  ],
                  stops: [0, 0.55, 1],
                ),
              ),
            ),
            list,
          ]);
        },
      ),
    );
  }
}

/// Settings, separate from Library: playback, languages, TV mode,
/// phone/TV transfer, backup and history clearing.
class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  Widget _languageTile(
    BuildContext context, {
    required IconData icon,
    required String title,
    required String value,
    required bool allowNone,
    required Future<void> Function(String) onPick,
  }) {
    return ListTile(
      leading: SettingsIcon(icon),
      title: Text(title, maxLines: 2, overflow: TextOverflow.ellipsis),
      subtitle: Text(languageLabel(value)),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => showModalBottomSheet<void>(
        context: context,
        backgroundColor: kSurface,
        shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
        builder: (ctx) => SafeArea(
          child: ListView(
            shrinkWrap: true,
            children: [
              ListTile(
                  title: Text(title,
                      style: const TextStyle(
                          fontWeight: FontWeight.w800, fontSize: 18))),
              if (allowNone)
                ListTile(
                  title: const Text('None'),
                  trailing:
                      value == kNoLanguage ? const Icon(Icons.check) : null,
                  onTap: () {
                    onPick(kNoLanguage);
                    Navigator.pop(ctx);
                  },
                ),
              for (final lang in kLanguages)
                ListTile(
                  title: Text(lang.label),
                  trailing: value == lang.code ? const Icon(Icons.check) : null,
                  onTap: () {
                    onPick(lang.code);
                    Navigator.pop(ctx);
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: glassAppBar(context, 'Settings'),
      body: AnimatedBuilder(
        animation: Store.instance,
        builder: (context, _) {
          final store = Store.instance;
          return ListView(
            padding: EdgeInsets.fromLTRB(
                0,
                MediaQuery.of(context).padding.top + 84,
                0,
                TvController.instance.isTv ? 40 : 120),
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 18),
                child: Card(
                  child: Column(children: [
                    ListTile(
                      leading: const SettingsIcon(Icons.extension_rounded),
                      title: const Text('Stream providers'),
                      subtitle:
                          Text('${store.providers.length} add-on(s) installed'),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                            builder: (_) => const ProvidersScreen()),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(children: [
                            const SettingsIcon(Icons.tv_rounded),
                            const SizedBox(width: 16),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text('Android TV mode',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(fontSize: 16)),
                                  const SizedBox(height: 2),
                                  Text(
                                      TvController.instance.detectedTv
                                          ? 'TV detected on this device'
                                          : 'Auto-detect, or force on/off',
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                          fontSize: 13,
                                          color: Colors.white
                                              .withValues(alpha: 0.6))),
                                ],
                              ),
                            ),
                          ]),
                          const SizedBox(height: 12),
                          SegmentedButton<String>(
                            segments: const [
                              ButtonSegment(value: 'auto', label: Text('Auto')),
                              ButtonSegment(value: 'on', label: Text('On')),
                              ButtonSegment(value: 'off', label: Text('Off')),
                            ],
                            selected: {store.tvMode},
                            onSelectionChanged: (sel) async {
                              await store.setTvMode(sel.first);
                              TvController.instance.setMode(TvMode.values
                                  .firstWhere((m) => m.name == sel.first));
                            },
                          ),
                        ],
                      ),
                    ),
                    _languageTile(
                      context,
                      icon: Icons.audiotrack_rounded,
                      title: 'Preferred audio language',
                      value: store.audioLanguage,
                      allowNone: false,
                      onPick: store.setAudioLanguage,
                    ),
                    _languageTile(
                      context,
                      icon: Icons.subtitles_rounded,
                      title: 'Preferred subtitle language',
                      value: store.subtitleLanguage,
                      allowNone: true,
                      onPick: store.setSubtitleLanguage,
                    ),
                    SwitchListTile(
                      secondary: const SettingsIcon(Icons.skip_next_rounded),
                      title: const Text('Auto-play next episode'),
                      subtitle: const Text(
                          'Countdown at episode end; cancel any time'),
                      value: store.autoplayNext,
                      onChanged: store.setAutoplayNext,
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(children: [
                            const SettingsIcon(Icons.fast_forward_rounded),
                            const SizedBox(width: 16),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text('Seek duration',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(fontSize: 16)),
                                  const SizedBox(height: 2),
                                  Text('Double-tap and TV remote seek',
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                          fontSize: 13,
                                          color: Colors.white
                                              .withValues(alpha: 0.6))),
                                ],
                              ),
                            ),
                          ]),
                          const SizedBox(height: 12),
                          SegmentedButton<int>(
                            // No checkmark: it squeezed "10s" into two
                            // lines ("10\ns") on phone width.
                            showSelectedIcon: false,
                            style: const ButtonStyle(
                              padding: WidgetStatePropertyAll(
                                  EdgeInsets.symmetric(horizontal: 8)),
                              textStyle: WidgetStatePropertyAll(
                                  TextStyle(fontSize: 14)),
                            ),
                            segments: [
                              for (final sec in kSeekOptions)
                                ButtonSegment(
                                    value: sec,
                                    label: Text('${sec}s',
                                        maxLines: 1, softWrap: false)),
                            ],
                            selected: {store.seekSeconds},
                            onSelectionChanged: (sel) =>
                                store.setSeekSeconds(sel.first),
                          ),
                        ],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(children: [
                            const SettingsIcon(Icons.high_quality_rounded),
                            const SizedBox(width: 16),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text('Preferred quality',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(fontSize: 16)),
                                  const SizedBox(height: 2),
                                  Text('Play button picks this quality first',
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                          fontSize: 13,
                                          color: Colors.white
                                              .withValues(alpha: 0.6))),
                                ],
                              ),
                            ),
                          ]),
                          const SizedBox(height: 12),
                          SegmentedButton<int>(
                            showSelectedIcon: false,
                            style: const ButtonStyle(
                              padding: WidgetStatePropertyAll(
                                  EdgeInsets.symmetric(horizontal: 8)),
                              textStyle: WidgetStatePropertyAll(
                                  TextStyle(fontSize: 14)),
                            ),
                            segments: [
                              for (final h in kQualityOptions)
                                ButtonSegment(
                                    value: h,
                                    label: Text(qualityHeightLabel(h),
                                        maxLines: 1, softWrap: false)),
                            ],
                            selected: {store.preferredQuality},
                            onSelectionChanged: (sel) =>
                                store.setPreferredQuality(sel.first),
                          ),
                        ],
                      ),
                    ),
                    ListTile(
                      leading: const SettingsIcon(Icons.qr_code_2_rounded),
                      title: const Text('Receive from phone'),
                      subtitle: const Text(
                          'Show a QR code; phone sends providers, Live TV, '
                          'My List and Continue Watching'),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                            builder: (_) => const ReceiveFromPhoneScreen()),
                      ),
                    ),
                    ListTile(
                      leading: const SettingsIcon(Icons.send_to_mobile_rounded),
                      title: const Text('Send to TV'),
                      subtitle: const Text('Scan the QR code shown on your TV'),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                            builder: (_) => const SendToTvScreen()),
                      ),
                    ),
                    ListTile(
                      leading: const SettingsIcon(Icons.cloud_upload_rounded),
                      title: const Text('Export backup'),
                      subtitle: const Text(
                          'Save providers, My List, Continue Watching and '
                          'Live TV to a file — restore after reinstalling'),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () async {
                        try {
                          final saved = await exportBackupToFile();
                          if (!context.mounted || !saved) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text('Backup saved')));
                        } catch (_) {
                          if (!context.mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                  content: Text('Could not save backup')));
                        }
                      },
                    ),
                    ListTile(
                      leading: const SettingsIcon(Icons.cloud_download_rounded),
                      title: const Text('Import backup'),
                      subtitle:
                          const Text('Restore from a CineFinder backup file'),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () async {
                        try {
                          final counts = await importBackupFromFile();
                          if (!context.mounted || counts == null) return;
                          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                              content: Text(
                                  'Backup imported: ${describeCounts(counts)}')));
                        } catch (_) {
                          if (!context.mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                  content: Text(
                                      'That file is not a CineFinder backup')));
                        }
                      },
                    ),
                    ListTile(
                      leading: const SettingsIcon(Icons.history_rounded),
                      title: const Text('Clear viewing history'),
                      onTap: () async {
                        await store.clearHistory();
                        if (!context.mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('History cleared')));
                      },
                    ),
                    FutureBuilder<PackageInfo>(
                      future: PackageInfo.fromPlatform(),
                      builder: (context, snapshot) {
                        final version = snapshot.data?.version;
                        return ListTile(
                          leading: const SettingsIcon(Icons.info_rounded),
                          title: const Text('CineFinder'),
                          subtitle: Text(
                              'Version ${version ?? '…'} · Catalogue by Cinemeta · TV design inspired by Stremio (GPL) · '
                              'Streams come from providers you add.'),
                        );
                      },
                    ),
                  ]),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Providers: add/remove Stremio add-on manifest URLs, one-tap official.
class ProvidersScreen extends StatefulWidget {
  const ProvidersScreen({super.key});

  @override
  State<ProvidersScreen> createState() => _ProvidersScreenState();
}

class _ProvidersScreenState extends State<ProvidersScreen> {
  final _controller = TextEditingController();
  bool _busy = false;

  static const _official = [
    (
      'WatchHub',
      'https://watchhub.strem.io/manifest.json',
      'Official Stremio add-on: where to watch legally'
    ),
    (
      'OpenSubtitles v3',
      'https://opensubtitles-v3.strem.io/manifest.json',
      'Official subtitles add-on'
    ),
  ];

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _add(String url) async {
    if (url.trim().isEmpty || _busy) return;
    setState(() => _busy = true);
    try {
      final provider = await Api.fetchProvider(url);
      await Store.instance.addProvider(provider);
      _controller.clear();
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('${provider.name} added')));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not load that add-on manifest: $e')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: glassAppBar(context, 'Providers'),
      body: AnimatedBuilder(
        animation: Store.instance,
        builder: (context, _) {
          final providers = Store.instance.providers;
          return ListView(
            cacheExtent: 800,
            clipBehavior: Clip.none,
            padding: EdgeInsets.fromLTRB(
                TvController.instance.isTv ? 36 : 18,
                TvController.instance.isTv
                    ? 92
                    : MediaQuery.of(context).padding.top + 84,
                TvController.instance.isTv ? 36 : 18,
                60),
            children: [
              Text(
                'CineFinder ships with no stream sources. Add your own '
                'Stremio add-on providers by manifest URL — direct URL '
                'streams play and download in-app.',
                style: TextStyle(color: Colors.white.withValues(alpha: 0.7)),
              ),
              // Kids is a separate install: without this, a fresh Kids
              // app has no providers and nothing plays on any title.
              if (kKidsMode && providers.isEmpty) ...[
                const SizedBox(height: 16),
                Card(
                  margin: EdgeInsets.zero,
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('Import from CineFinder',
                              style: TextStyle(
                                  fontWeight: FontWeight.w800, fontSize: 16)),
                          const SizedBox(height: 6),
                          Text(
                            'Kids does not share the normal app\'s '
                            'providers. Receive them once from CineFinder '
                            '(Send to TV there, same Wi-Fi) or import a '
                            'backup file exported from CineFinder.',
                            style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.7)),
                          ),
                          const SizedBox(height: 12),
                          Wrap(spacing: 10, runSpacing: 10, children: [
                            FilledButton.icon(
                              onPressed: () => Navigator.push(
                                context,
                                MaterialPageRoute(
                                    builder: (_) =>
                                        const ReceiveFromPhoneScreen()),
                              ),
                              icon: const Icon(Icons.qr_code_2_rounded),
                              label: const Text('Receive from CineFinder'),
                            ),
                            OutlinedButton.icon(
                              onPressed: () async {
                                try {
                                  final counts =
                                      await importBackupFromFile();
                                  if (!context.mounted || counts == null) {
                                    return;
                                  }
                                  ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(
                                          content: Text(
                                              'Imported: ${describeCounts(counts)}')));
                                } catch (_) {
                                  if (!context.mounted) return;
                                  ScaffoldMessenger.of(context).showSnackBar(
                                      const SnackBar(
                                          content: Text(
                                              'That file is not a CineFinder backup')));
                                }
                              },
                              icon: const Icon(Icons.cloud_download_rounded),
                              label: const Text('Import backup file'),
                            ),
                          ]),
                        ]),
                  ),
                ),
              ],
              const SizedBox(height: 16),
              Row(children: [
                Expanded(
                  child: TvTextField(
                    controller: _controller,
                    keyboardType: TextInputType.url,
                    hintText: 'https://…/manifest.json',
                    prefixIcon: Icons.link,
                    onSubmitted: _add,
                  ),
                ),
                // Wide gap: focused field scales up (glass selection)
                // and must not overlap the Add button.
                const SizedBox(width: 22),
                FilledButton(
                  style: FilledButton.styleFrom(
                      minimumSize: const Size(96, 56)),
                  onPressed: _busy ? null : () => _add(_controller.text),
                  child: _busy
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2))
                      : const Text('Add'),
                ),
              ]),
              const Padding(
                padding: EdgeInsets.fromLTRB(2, 26, 2, 10),
                child: Text('One-tap official',
                    style:
                        TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
              ),
              for (final (name, url, desc) in _official)
                Card(
                  margin: const EdgeInsets.symmetric(vertical: 4),
                  child: ListTile(
                    leading:
                        const Icon(Icons.verified_outlined, color: kAccent),
                    title: Text(name),
                    subtitle: Text(desc),
                    trailing: providers.any((p) => p.manifestUrl == url)
                        ? const Icon(Icons.check_circle,
                            color: Color(0xFF16A34A))
                        : FilledButton(
                            onPressed: _busy ? null : () => _add(url),
                            child: const Text('Add'),
                          ),
                  ),
                ),
              const Padding(
                padding: EdgeInsets.fromLTRB(2, 26, 2, 10),
                child: Text('Installed',
                    style:
                        TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
              ),
              if (providers.isEmpty)
                Text('No providers installed yet.',
                    style:
                        TextStyle(color: Colors.white.withValues(alpha: 0.6)))
              else
                for (final p in providers)
                  Card(
                    margin: const EdgeInsets.symmetric(vertical: 4),
                    child: ListTile(
                      leading: const SettingsIcon(Icons.extension_rounded),
                      title: Text(p.name),
                      subtitle: Text(
                        '${p.resources.join(', ')}\n${p.manifestUrl}',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      isThreeLine: true,
                      trailing: IconButton(
                        icon: const Icon(Icons.delete_outline),
                        onPressed: () => Store.instance.removeProvider(p),
                      ),
                    ),
                  ),
            ],
          );
        },
      ),
    );
  }
}
