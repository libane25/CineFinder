import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../api.dart';
import '../models.dart';
import '../playback_settings.dart';
import '../store.dart';
import '../tv.dart';
import '../widgets.dart';

class _Cue {
  final Duration start;
  final Duration end;
  final String text;
  const _Cue(this.start, this.end, this.text);
}

/// Fullscreen player (libmpv via media_kit, so MKV works): tap controls,
/// seek, ±10s, speed, consistent aspect modes, brightness/volume swipes,
/// external .srt/.vtt subtitles with size + delay, resume saving, PiP.
class PlayerScreen extends StatefulWidget {
  final String url;
  final String title;
  final MetaItem? meta;
  final String? episodeId;
  final int startPositionSec;
  final List<SubtitleOption> subtitleOptions;
  final List<Episode> episodes;
  final String? providerName;
  final String? streamQuality;
  final List<StreamItem> alternatives;

  const PlayerScreen({
    super.key,
    required this.url,
    required this.title,
    this.meta,
    this.episodeId,
    this.startPositionSec = 0,
    this.subtitleOptions = const [],
    this.episodes = const [],
    this.providerName,
    this.streamQuality,
    this.alternatives = const [],
  });

  @override
  State<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends State<PlayerScreen> {
  static const _channel = MethodChannel('cinefinder/system');
  static const _aspectModes = ['Fit', 'Fill', 'Stretch', '16:9', '4:3'];
  static const _rates = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0];

  late final Player _player;
  late final VideoController _controller;
  final List<StreamSubscription<dynamic>> _subs = [];

  bool _showControls = true;
  bool _tvMenuMode = false; // TV: Up focuses top-bar buttons (quality/subs)
  final _tvTopBarNode = FocusNode();
  bool _playing = false;
  bool _buffering = true;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  double _rate = 1.0;
  String _aspect = 'Fit';
  double _brightness = 0.6;
  double _volume = 100;
  String? _indicator;
  Timer? _hideTimer;
  Timer? _indicatorTimer;
  Timer? _saveTimer;
  bool _seekedToStart = false;

  late String _url;
  late String _title;
  String? _episodeId;
  late List<SubtitleOption> _subtitleOptions;
  String? _providerName;
  String? _streamQuality;
  Duration? _pendingSeek;
  String? _switchFromUrl;
  Duration _switchFromPosition = Duration.zero;
  Tracks _tracks = const Tracks();
  bool _appliedTrackPrefs = false;
  bool _externalAssActive = false;

  // Autoplay-next state.
  Episode? _nextEpisode;
  StreamItem? _nextStream;
  List<SubtitleOption> _nextSubs = const [];
  bool _resolvingNext = false;
  String? _nextError;
  int _countdown = 0;
  Timer? _countdownTimer;
  bool _autoplayCancelled = false;

  List<_Cue> _cues = const [];
  String? _subtitleLabel;
  double _subtitleSize = 20;
  double _subtitleDelay = 0; // seconds, + = subtitles later

  @override
  void initState() {
    super.initState();
    _aspect = _aspectModes.contains(Store.instance.aspectMode)
        ? Store.instance.aspectMode
        : 'Fit';
    _url = widget.url;
    _title = widget.title;
    _episodeId = widget.episodeId;
    _subtitleOptions = widget.subtitleOptions;
    _providerName = widget.providerName;
    _streamQuality = widget.streamQuality;
    _player = Player();
    _controller = VideoController(_player);
    SystemChrome.setPreferredOrientations(
        [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    WakelockPlus.enable();

    _subs.add(_player.stream.playing.listen((v) {
      if (mounted) setState(() => _playing = v);
    }));
    _subs.add(_player.stream.buffering.listen((v) {
      if (mounted) setState(() => _buffering = v);
    }));
    _subs.add(_player.stream.position.listen((v) {
      if (mounted) setState(() => _position = v);
    }));
    _subs.add(_player.stream.duration.listen((v) async {
      if (mounted) setState(() => _duration = v);
      if (_pendingSeek != null && v > Duration.zero) {
        final target = _pendingSeek!;
        _pendingSeek = null;
        _switchFromUrl = null;
        await _player.seek(target);
      } else if (!_seekedToStart &&
          v > Duration.zero &&
          widget.startPositionSec > 5) {
        _seekedToStart = true;
        await _player.seek(Duration(seconds: widget.startPositionSec));
      }
    }));
    _subs.add(_player.stream.error.listen((e) {
      if (!mounted) return;
      if (_switchFromUrl != null) {
        final back = _switchFromUrl!;
        _switchFromUrl = null;
        _pendingSeek = _switchFromPosition;
        setState(() => _url = back);
        _player.open(Media(back));
        _showIndicator('Quality switch failed — back to previous source');
      } else {
        _showIndicator('Playback error — use Sources to pick another');
      }
    }));
    _subs.add(_player.stream.tracks.listen(_onTracks));
    _subs.add(_player.stream.completed.listen((done) {
      if (done) _onCompleted();
    }));

    if (TvController.instance.isTv) {
      HardwareKeyboard.instance.addHandler(_onTvHardwareKey);
    }
    _player.open(Media(_url));
    _autoLoadPreferredSubtitle();
    _scheduleHide();
    _saveTimer = Timer.periodic(const Duration(seconds: 5), (_) => _save());
  }

  int get _seekStep => Store.instance.seekSeconds;

  /// Apply preferred audio/subtitle language once real tracks arrive.
  /// Embedded ASS/SSA tracks are rendered by libmpv/libass directly.
  void _onTracks(Tracks tracks) {
    _tracks = tracks;
    if (_appliedTrackPrefs) return;
    final audio =
        tracks.audio.where((t) => t.id != 'auto' && t.id != 'no').toList();
    final subs =
        tracks.subtitle.where((t) => t.id != 'auto' && t.id != 'no').toList();
    if (audio.isEmpty && subs.isEmpty) return;
    _appliedTrackPrefs = true;
    final store = Store.instance;
    final ai = pickPreferredTrackIndex(
      [for (final t in audio) (id: t.id, language: t.language, title: t.title)],
      store.audioLanguage,
    );
    if (ai != null) _player.setAudioTrack(audio[ai]);
    if (store.subtitleLanguage == kNoLanguage) {
      if (!_externalAssActive && _cues.isEmpty) {
        _player.setSubtitleTrack(SubtitleTrack.no());
      }
    } else if (_cues.isEmpty && !_externalAssActive) {
      final si = pickPreferredTrackIndex(
        [
          for (final t in subs) (id: t.id, language: t.language, title: t.title)
        ],
        store.subtitleLanguage,
      );
      if (si != null) {
        _player.setSubtitleTrack(subs[si]);
        if (mounted) {
          setState(() => _subtitleLabel =
              subs[si].title ?? languageLabel(store.subtitleLanguage));
        }
      }
      // No match: keep player default.
    }
  }

  Future<void> _loadSubtitleOption(SubtitleOption opt) async {
    try {
      if (isAssSubtitle(opt.url)) {
        await _player
            .setSubtitleTrack(SubtitleTrack.uri(opt.url, title: opt.label));
        if (!mounted) return;
        setState(() {
          _cues = const [];
          _subtitleLabel = opt.label;
          _externalAssActive = true;
        });
        _showIndicator('Subtitles: ${opt.label}');
        return;
      }
      final res = await http.get(Uri.parse(opt.url));
      await _loadSubtitleText(
          utf8.decode(res.bodyBytes, allowMalformed: true), opt.label);
    } catch (_) {
      _showIndicator('Could not load subtitles');
    }
  }

  /// Auto-load a provider subtitle matching the preferred language.
  void _autoLoadPreferredSubtitle() {
    final pref = Store.instance.subtitleLanguage;
    if (pref == kNoLanguage) return;
    for (final opt in _subtitleOptions) {
      if (trackMatchesLanguage(opt.lang, opt.label, pref)) {
        _loadSubtitleOption(opt);
        return;
      }
    }
  }

  void _onCompleted() {
    _save();
    final store = Store.instance;
    if (!store.autoplayNext || _autoplayCancelled) return;
    final next = nextEpisodeAfter(widget.episodes, _episodeId);
    if (next == null) return;
    setState(() {
      _nextEpisode = next;
      _nextStream = null;
      _nextError = null;
      _countdown = 8;
      _showControls = true;
    });
    _resolveNext(next);
    _countdownTimer?.cancel();
    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      setState(() => _countdown--);
      if (_countdown <= 0) {
        t.cancel();
        if (_nextStream != null) {
          _playNext();
        }
        // If still resolving/failed, overlay stays with Play/Choose
        // actions instead of failing silently.
      }
    });
  }

  Future<void> _resolveNext(Episode next) async {
    setState(() => _resolvingNext = true);
    try {
      final providers =
          Store.instance.providers.where((p) => p.hasStreams).toList();
      final results = await Future.wait([
        for (final p in providers)
          Api.streams(p, widget.meta?.type ?? 'series', next.id)
              .catchError((_) => <StreamItem>[]),
      ]);
      final best = pickBestStream(
        results.expand((s) => s).toList(),
        providerName: _providerName,
        quality: _streamQuality,
        preferredHeight: Store.instance.preferredQuality,
      );
      final subProviders =
          Store.instance.providers.where((p) => p.hasSubtitles).toList();
      final subs = await Future.wait([
        for (final p in subProviders)
          Api.subtitles(p, widget.meta?.type ?? 'series', next.id),
      ]);
      if (!mounted || _nextEpisode?.id != next.id) return;
      setState(() {
        _resolvingNext = false;
        _nextStream = best;
        _nextSubs = subs.expand((s) => s).toList();
        if (best == null) {
          _nextError = 'No direct stream found for the next episode.';
        }
      });
      if (best != null && _countdown <= 0 && !_autoplayCancelled) {
        _playNext();
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _resolvingNext = false;
        _nextError = 'Could not load streams for the next episode.';
      });
    }
  }

  void _cancelAutoplay() {
    _countdownTimer?.cancel();
    setState(() {
      _autoplayCancelled = true;
      _nextEpisode = null;
      _nextStream = null;
      _nextError = null;
    });
  }

  void _playNext() {
    final next = _nextEpisode;
    final stream = _nextStream;
    if (next == null || stream?.url == null) return;
    _countdownTimer?.cancel();
    _save();
    setState(() {
      _url = stream!.url!;
      _episodeId = next.id;
      _title =
          '${widget.meta?.name ?? _title} · S${next.season} E${next.number}';
      _subtitleOptions = _nextSubs;
      _providerName = stream.providerName;
      _streamQuality = stream.quality;
      _nextEpisode = null;
      _nextStream = null;
      _nextError = null;
      _appliedTrackPrefs = false;
      _externalAssActive = false;
      _cues = const [];
      _subtitleLabel = null;
      _seekedToStart = true;
      _position = Duration.zero;
      _showControls = true;
    });
    if (TvController.instance.isTv) {
      HardwareKeyboard.instance.addHandler(_onTvHardwareKey);
    }
    _player.open(Media(_url));
    _autoLoadPreferredSubtitle();
    _scheduleHide();
  }

  void _save() {
    final meta = widget.meta;
    if (meta == null || _duration.inSeconds <= 0) return;
    Store.instance.saveProgress(ContinueEntry(
      id: meta.id,
      type: meta.type,
      name: meta.name,
      poster: meta.poster,
      background: meta.background,
      positionSec: _position.inSeconds,
      durationSec: _duration.inSeconds,
      streamUrl: _url.startsWith('http') ? _url : null,
      episodeId: _episodeId,
      updatedAt: DateTime.now().millisecondsSinceEpoch,
    ));
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onTvHardwareKey);
    _tvTopBarNode.dispose();
    _save();
    _hideTimer?.cancel();
    _indicatorTimer?.cancel();
    _saveTimer?.cancel();
    _countdownTimer?.cancel();
    for (final s in _subs) {
      s.cancel();
    }
    _player.dispose();
    WakelockPlus.disable();
    SystemChrome.setPreferredOrientations(DeviceOrientation.values);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  void _scheduleHide() {
    _hideTimer?.cancel();
    _hideTimer = Timer(const Duration(seconds: 3), () {
      if (mounted && _playing) setState(() => _showControls = false);
    });
  }

  void _showIndicator(String text) {
    if (!mounted) return;
    setState(() => _indicator = text);
    _indicatorTimer?.cancel();
    _indicatorTimer = Timer(const Duration(milliseconds: 1400), () {
      if (mounted) setState(() => _indicator = null);
    });
  }

  void _toggleControls() {
    setState(() => _showControls = !_showControls);
    if (_showControls) _scheduleHide();
  }

  Future<void> _seekBy(int seconds) async {
    final target = _position + Duration(seconds: seconds);
    await _player.seek(target < Duration.zero ? Duration.zero : target);
    _showIndicator(seconds > 0 ? '+${seconds}s' : '${seconds}s');
  }

  BoxFit get _fit => switch (_aspect) {
        'Fill' => BoxFit.cover,
        'Stretch' => BoxFit.fill,
        _ => BoxFit.contain,
      };

  double? get _aspectRatio => switch (_aspect) {
        '16:9' => 16 / 9,
        '4:3' => 4 / 3,
        _ => null,
      };

  String? get _currentCue {
    if (_cues.isEmpty) return null;
    final t =
        _position - Duration(milliseconds: (_subtitleDelay * 1000).round());
    for (final cue in _cues) {
      if (t >= cue.start && t <= cue.end) return cue.text;
      if (cue.start > t) break;
    }
    return null;
  }

  Future<void> _loadSubtitleText(String text, String label) async {
    if (!mounted) return;
    final cues = _parseSubtitles(text);
    setState(() {
      _cues = cues;
      _subtitleLabel = label;
    });
    _showIndicator(
        cues.isEmpty ? 'No cues in subtitle file' : 'Subtitles: $label');
  }

  List<_Cue> _parseSubtitles(String text) {
    final cues = <_Cue>[];
    final normalized = text.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    final blocks = normalized.split(RegExp(r'\n\s*\n'));
    final timeRe = RegExp(
        r'(\d{1,2}):(\d{2}):(\d{2})[,.](\d{1,3})\s*-->\s*(\d{1,2}):(\d{2}):(\d{2})[,.](\d{1,3})');
    Duration parse(Match m, int o) => Duration(
          hours: int.parse(m.group(o)!),
          minutes: int.parse(m.group(o + 1)!),
          seconds: int.parse(m.group(o + 2)!),
          milliseconds: int.parse(m.group(o + 3)!.padRight(3, '0')),
        );
    for (final block in blocks) {
      final m = timeRe.firstMatch(block);
      if (m == null) continue;
      final lines = block
          .split('\n')
          .where((l) => !timeRe.hasMatch(l) && int.tryParse(l.trim()) == null)
          .map((l) => l.replaceAll(RegExp(r'<[^>]+>'), '').trim())
          .where((l) => l.isNotEmpty)
          .toList();
      if (lines.isEmpty) continue;
      cues.add(_Cue(parse(m, 1), parse(m, 5), lines.join('\n')));
    }
    cues.sort((a, b) => a.start.compareTo(b.start));
    return cues;
  }

  Future<void> _pickSubtitleFile() async {
    try {
      final file = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: ['srt', 'vtt', 'ass', 'ssa'],
      );
      final path = file?.path;
      if (path == null) return;
      final label = path.split('/').last;
      if (isAssSubtitle(label)) {
        // libmpv/libass renders styled ASS/SSA natively.
        await _player.setSubtitleTrack(SubtitleTrack.uri(path, title: label));
        if (!mounted) return;
        setState(() {
          _cues = const [];
          _subtitleLabel = label;
          _externalAssActive = true;
        });
        _showIndicator('Subtitles: $label');
        return;
      }
      final text = await File(path).readAsString();
      await _loadSubtitleText(text, label);
    } catch (e) {
      _showIndicator('Could not read subtitle file');
    }
  }

  void _subtitleMenu() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: kSurface,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, sheetSetState) => SafeArea(
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              const ListTile(
                  title: Text('Subtitles',
                      style: TextStyle(
                          fontWeight: FontWeight.w800, fontSize: 18))),
              ListTile(
                leading: const SettingsIcon(Icons.subtitles_off_rounded),
                title: const Text('Off'),
                trailing: _cues.isEmpty ? const Icon(Icons.check) : null,
                onTap: () {
                  setState(() {
                    _cues = const [];
                    _subtitleLabel = null;
                    _externalAssActive = false;
                  });
                  _player.setSubtitleTrack(SubtitleTrack.no());
                  Navigator.pop(ctx);
                },
              ),
              for (final track in _tracks.subtitle
                  .where((t) => t.id != 'auto' && t.id != 'no'))
                ListTile(
                  leading: const SettingsIcon(Icons.closed_caption_rounded),
                  title: Text(track.title ??
                      (track.language == null
                          ? 'Embedded subtitle'
                          : languageLabel(normalizeLanguage(track.language) ??
                              track.language!))),
                  subtitle: track.codec == null
                      ? null
                      : Text(track.codec!.toUpperCase()),
                  onTap: () {
                    setState(() {
                      _cues = const [];
                      _subtitleLabel = track.title ?? 'Embedded';
                      _externalAssActive = false;
                    });
                    _player.setSubtitleTrack(track);
                    Navigator.pop(ctx);
                  },
                ),
              for (final opt in _subtitleOptions)
                ListTile(
                  leading: const SettingsIcon(Icons.subtitles_rounded),
                  title: Text(opt.label),
                  trailing: _subtitleLabel == opt.label
                      ? const Icon(Icons.check)
                      : null,
                  onTap: () async {
                    Navigator.pop(ctx);
                    await _loadSubtitleOption(opt);
                  },
                ),
              ListTile(
                leading: const SettingsIcon(Icons.folder_open_rounded),
                title: const Text('Load subtitle file (.srt/.vtt/.ass)…'),
                onTap: () {
                  Navigator.pop(ctx);
                  _pickSubtitleFile();
                },
              ),
              const Divider(),
              ListTile(
                title: Text('Text size: ${_subtitleSize.round()}'),
                trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                  IconButton(
                      icon: const Icon(Icons.remove),
                      onPressed: () {
                        setState(() =>
                            _subtitleSize = (_subtitleSize - 2).clamp(12, 34));
                        sheetSetState(() {});
                      }),
                  IconButton(
                      icon: const Icon(Icons.add),
                      onPressed: () {
                        setState(() =>
                            _subtitleSize = (_subtitleSize + 2).clamp(12, 34));
                        sheetSetState(() {});
                      }),
                ]),
              ),
              ListTile(
                title: Text(
                    'Delay: ${_subtitleDelay >= 0 ? '+' : ''}${_subtitleDelay.toStringAsFixed(1)}s'),
                trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                  IconButton(
                      icon: const Icon(Icons.remove),
                      onPressed: () {
                        setState(() => _subtitleDelay -= 0.5);
                        sheetSetState(() {});
                      }),
                  IconButton(
                      icon: const Icon(Icons.add),
                      onPressed: () {
                        setState(() => _subtitleDelay += 0.5);
                        sheetSetState(() {});
                      }),
                ]),
              ),
            ]),
          ),
        ),
      ),
    );
  }

  List<StreamItem> get _qualityOptions =>
      qualityOptionsFor(widget.alternatives, providerName: _providerName);

  void _switchQuality(StreamItem stream) {
    if (stream.url == null || stream.url == _url) return;
    _switchFromUrl = _url;
    _switchFromPosition = _position;
    _pendingSeek = _position;
    _save();
    setState(() {
      _url = stream.url!;
      _providerName = stream.providerName;
      _streamQuality = stream.quality;
      _appliedTrackPrefs = false;
      _externalAssActive = false;
      _cues = const [];
      _subtitleLabel = null;
      _buffering = true;
    });
    if (TvController.instance.isTv) {
      HardwareKeyboard.instance.addHandler(_onTvHardwareKey);
    }
    _player.open(Media(_url));
    _autoLoadPreferredSubtitle();
    _showIndicator('Quality: ${stream.qualityLabel}');
    _scheduleHide();
  }

  void _qualityMenu() {
    final options = _qualityOptions;
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: kSurface,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const ListTile(
              title: Text('Quality',
                  style: TextStyle(fontWeight: FontWeight.w800, fontSize: 18))),
          for (final s in options)
            ListTile(
              leading: const SettingsIcon(Icons.high_quality_rounded),
              title: Text(s.qualityLabel),
              subtitle: Text(s.headline),
              trailing: s.url == _url
                  ? const Icon(Icons.check, color: kAccent)
                  : null,
              onTap: () {
                Navigator.pop(ctx);
                _switchQuality(s);
              },
            ),
          ListTile(
            leading: const SettingsIcon(Icons.list_rounded),
            title: const Text('All sources'),
            subtitle: const Text('Back to the source list'),
            onTap: () {
              Navigator.pop(ctx);
              Navigator.pop(context);
            },
          ),
        ]),
      ),
    );
  }

  void _aspectMenu() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: kSurface,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const ListTile(
              title: Text('Aspect ratio',
                  style: TextStyle(fontWeight: FontWeight.w800, fontSize: 18))),
          for (final mode in _aspectModes)
            ListTile(
              title: Text(mode),
              trailing: mode == _aspect ? const Icon(Icons.check) : null,
              onTap: () {
                setState(() => _aspect = mode);
                Store.instance.setAspectMode(mode);
                Navigator.pop(ctx);
                _showIndicator('Aspect: $mode');
              },
            ),
        ]),
      ),
    );
  }

  String _fmt(Duration d) {
    final h = d.inHours;
    final m = d.inMinutes % 60;
    final s = d.inSeconds % 60;
    final mm = m.toString().padLeft(2, '0');
    final ss = s.toString().padLeft(2, '0');
    return h > 0 ? '$h:$mm:$ss' : '$mm:$ss';
  }

  @override
  Widget build(BuildContext context) {
    final cue = _currentCue;
    final maxMs = _duration.inMilliseconds.toDouble();
    final posMs =
        _position.inMilliseconds.toDouble().clamp(0.0, maxMs > 0 ? maxMs : 1.0);
    return Scaffold(
      backgroundColor: Colors.black,
      body: Focus(
        autofocus: true,
        onKeyEvent: _onRemoteKey,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _toggleControls,
          onDoubleTapDown: (details) {
            final w = MediaQuery.of(context).size.width;
            _seekBy(details.globalPosition.dx < w / 2 ? -_seekStep : _seekStep);
          },
          onVerticalDragUpdate: (details) {
            final w = MediaQuery.of(context).size.width;
            final delta = -details.delta.dy / 220;
            if (details.globalPosition.dx < w / 2) {
              _brightness = (_brightness + delta).clamp(0.02, 1.0);
              if (Platform.isAndroid) {
                _channel.invokeMethod('setBrightness', _brightness);
              }
              _showIndicator('Brightness ${(_brightness * 100).round()}%');
            } else {
              _volume = (_volume + delta * 100).clamp(0, 100);
              _player.setVolume(_volume);
              _showIndicator('Volume ${_volume.round()}%');
            }
          },
          child: Stack(fit: StackFit.expand, children: [
            Video(
              controller: _controller,
              fit: _fit,
              aspectRatio: _aspectRatio,
              controls: NoVideoControls,
            ),
            if (_buffering)
              const Center(child: CircularProgressIndicator(color: kAccent)),
            if (cue != null)
              Positioned(
                left: 24,
                right: 24,
                bottom: _showControls ? 96 : 36,
                child: Text(
                  cue,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: _subtitleSize,
                    fontWeight: FontWeight.w600,
                    color: Colors.white,
                    shadows: const [
                      Shadow(
                          color: Colors.black,
                          blurRadius: 6,
                          offset: Offset(0, 1)),
                      Shadow(color: Colors.black, blurRadius: 2),
                    ],
                  ),
                ),
              ),
            if (_indicator != null)
              Center(
                child: Glass(
                  radius: 999,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                  child: Text(_indicator!,
                      style: const TextStyle(fontWeight: FontWeight.w700)),
                ),
              ),
            if (_nextEpisode != null)
              Positioned(
                right: 24,
                bottom: 110,
                child: Glass(
                  radius: 20,
                  padding: const EdgeInsets.all(16),
                  child: SizedBox(
                    width: 300,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text('Up next',
                            style: TextStyle(
                                fontWeight: FontWeight.w800, fontSize: 13)),
                        const SizedBox(height: 4),
                        Text(
                          'S${_nextEpisode!.season} E${_nextEpisode!.number} · ${_nextEpisode!.title}',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          _nextError ??
                              (_resolvingNext
                                  ? 'Finding stream…'
                                  : _countdown > 0
                                      ? 'Playing in $_countdown s'
                                      : 'Ready'),
                          style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.75)),
                        ),
                        const SizedBox(height: 12),
                        Row(children: [
                          FilledButton(
                            onPressed: _nextStream == null ? null : _playNext,
                            child: const Text('Play now'),
                          ),
                          const SizedBox(width: 10),
                          TextButton(
                            onPressed: _cancelAutoplay,
                            child: const Text('Cancel',
                                style: TextStyle(color: Colors.white)),
                          ),
                          if (_nextError != null)
                            TextButton(
                              onPressed: () => Navigator.pop(context),
                              child: const Text('Choose stream',
                                  style: TextStyle(color: Colors.white)),
                            ),
                        ]),
                      ],
                    ),
                  ),
                ),
              ),
            AnimatedOpacity(
              opacity: _showControls ? 1 : 0,
              duration: const Duration(milliseconds: 220),
              child: IgnorePointer(
                ignoring: !_showControls,
                child: Container(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Colors.black.withValues(alpha: 0.65),
                        Colors.transparent,
                        Colors.transparent,
                        Colors.black.withValues(alpha: 0.75),
                      ],
                      stops: const [0, 0.25, 0.7, 1],
                    ),
                  ),
                  child: SafeArea(
                    child: Column(children: [
                      Row(children: [
                        IconButton(
                          focusNode: _tvTopBarNode,
                          icon: const Icon(Icons.arrow_back),
                          onPressed: () => Navigator.pop(context),
                        ),
                        Expanded(
                          child: Text(_title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  fontWeight: FontWeight.w700, fontSize: 16)),
                        ),
                        if (_qualityOptions.length > 1)
                          TextButton(
                            onPressed: _qualityMenu,
                            child: Text(
                                _streamQuality ??
                                    _qualityOptions.first.qualityLabel,
                                style: const TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w800)),
                          ),
                        TextButton(
                          onPressed: _aspectMenu,
                          child: Text(_aspect,
                              style: const TextStyle(color: Colors.white)),
                        ),
                        TextButton(
                          onPressed: () {
                            final i =
                                (_rates.indexOf(_rate) + 1) % _rates.length;
                            setState(() => _rate = _rates[i]);
                            _player.setRate(_rate);
                            _showIndicator('Speed $_rate×');
                          },
                          child: Text('$_rate×',
                              style: const TextStyle(color: Colors.white)),
                        ),
                        IconButton(
                          icon: const Icon(Icons.subtitles_outlined),
                          onPressed: _subtitleMenu,
                        ),
                        IconButton(
                          icon:
                              const Icon(Icons.picture_in_picture_alt_outlined),
                          onPressed: () async {
                            try {
                              await _channel.invokeMethod('enterPip');
                            } catch (_) {
                              _showIndicator('Picture-in-picture unavailable');
                            }
                          },
                        ),
                      ]),
                      const Spacer(),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          IconButton(
                            iconSize: 40,
                            icon: const Icon(Icons.replay_10),
                            onPressed: () => _seekBy(-_seekStep),
                          ),
                          const SizedBox(width: 28),
                          Container(
                            decoration: BoxDecoration(
                              color: kAccent.withValues(alpha: 0.9),
                              shape: BoxShape.circle,
                            ),
                            child: IconButton(
                              iconSize: 44,
                              icon: Icon(
                                  _playing ? Icons.pause : Icons.play_arrow),
                              onPressed: _togglePlay,
                            ),
                          ),
                          const SizedBox(width: 28),
                          IconButton(
                            iconSize: 40,
                            icon: const Icon(Icons.forward_10),
                            onPressed: () => _seekBy(_seekStep),
                          ),
                        ],
                      ),
                      const Spacer(),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                        child: Row(children: [
                          Text(_fmt(_position),
                              style: const TextStyle(fontSize: 12.5)),
                          Expanded(
                            child: SliderTheme(
                              data: SliderTheme.of(context).copyWith(
                                activeTrackColor: kAccent,
                                thumbColor: Colors.white,
                                trackHeight: 3.5,
                              ),
                              child: Slider(
                                value: maxMs > 0 ? posMs : 0,
                                max: maxMs > 0 ? maxMs : 1,
                                onChanged: (v) => _player
                                    .seek(Duration(milliseconds: v.round())),
                              ),
                            ),
                          ),
                          Text(_fmt(_duration),
                              style: const TextStyle(fontSize: 12.5)),
                        ]),
                      ),
                    ]),
                  ),
                ),
              ),
            ),
          ]),
        ),
      ),
    );
  }

  void _togglePlay() {
    // Explicit play()/pause() from known state: playOrPause() could
    // no-op against a stale mpv state after buffering/seek on TV.
    if (_playing) {
      _player.pause();
    } else {
      _player.play();
    }
    if (!_showControls) setState(() => _showControls = true);
    _scheduleHide();
  }

  /// TV remote at hardware level, BEFORE focus traversal/buttons.
  ///
  /// Old bug: with controls visible, OK activated whichever button had
  /// focus (back/seek/slider), so after pausing you could not resume
  /// with OK. Now OK/media always toggles play-pause, arrows always
  /// seek, up/down volume, Back hides controls first then exits.
  /// Menus (bottom sheets) are routes above this screen; while one is
  /// open its focus scope is current and we let keys through.
  bool _onTvHardwareKey(KeyEvent event) {
    if (!mounted || event is KeyUpEvent) return false;
    final route = ModalRoute.of(context);
    if (route != null && !route.isCurrent) return false;
    if (_tvMenuMode) {
      final k = event.logicalKey;
      if (k == LogicalKeyboardKey.goBack ||
          k == LogicalKeyboardKey.browserBack ||
          k == LogicalKeyboardKey.escape) {
        setState(() => _tvMenuMode = false);
        return true;
      }
      return false; // D-pad drives top-bar buttons normally
    }
    final key = event.logicalKey;
    final repeat = event is KeyRepeatEvent;
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.select ||
        key == LogicalKeyboardKey.space ||
        key == LogicalKeyboardKey.gameButtonA ||
        key == LogicalKeyboardKey.mediaPlayPause) {
      if (!repeat) _togglePlay();
      return true;
    }
    if (key == LogicalKeyboardKey.mediaPlay) {
      _player.play();
      return true;
    }
    if (key == LogicalKeyboardKey.mediaPause) {
      _player.pause();
      return true;
    }
    if (key == LogicalKeyboardKey.arrowRight ||
        key == LogicalKeyboardKey.mediaFastForward) {
      _seekBy(key == LogicalKeyboardKey.mediaFastForward ? 30 : _seekStep);
      if (!_showControls) setState(() => _showControls = true);
      _scheduleHide();
      return true;
    }
    if (key == LogicalKeyboardKey.arrowLeft ||
        key == LogicalKeyboardKey.mediaRewind) {
      _seekBy(key == LogicalKeyboardKey.mediaRewind ? -30 : -_seekStep);
      if (!_showControls) setState(() => _showControls = true);
      _scheduleHide();
      return true;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      // Focus the top bar (quality / aspect / speed / subtitles).
      setState(() {
        _showControls = true;
        _tvMenuMode = true;
      });
      _hideTimer?.cancel();
      WidgetsBinding.instance
          .addPostFrameCallback((_) => _tvTopBarNode.requestFocus());
      return true;
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      _hideTimer?.cancel();
      setState(() => _showControls = false);
      return true;
    }
    if (key == LogicalKeyboardKey.goBack ||
        key == LogicalKeyboardKey.browserBack ||
        key == LogicalKeyboardKey.escape) {
      if (_showControls && _playing) {
        _hideTimer?.cancel();
        setState(() => _showControls = false);
        return true;
      }
      return false; // let system Back pop the player
    }
    return false;
  }

  KeyEventResult _onRemoteKey(FocusNode node, KeyEvent event) {
    // TV keys are handled by _onTvHardwareKey; this only covers
    // non-TV hardware keyboards.
    if (TvController.instance.isTv) return KeyEventResult.ignored;
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.mediaPlayPause ||
        key == LogicalKeyboardKey.space) {
      _togglePlay();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }
}
