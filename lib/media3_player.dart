import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

/// One embedded audio/subtitle track, engine-agnostic.
class EmbeddedTrack {
  final String id;
  final String? language;
  final String? label;
  final String? codec;
  final bool selected;
  final int? channels;
  final int? bitrate;
  const EmbeddedTrack({
    required this.id,
    this.language,
    this.label,
    this.codec,
    this.selected = false,
    this.channels,
    this.bitrate,
  });
}

class Media3State {
  final bool playing;
  final bool buffering;
  final Duration position;
  final Duration duration;
  final Duration buffered;
  const Media3State({
    this.playing = false,
    this.buffering = true,
    this.position = Duration.zero,
    this.duration = Duration.zero,
    this.buffered = Duration.zero,
  });
}

/// Dart handle for the native Media3 (ExoPlayer) platform view.
/// Smooth primary engine on Android/TV; see player.dart for the
/// media_kit fallback routing (MKV/ASS/errors, always on iOS).
class Media3Controller {
  MethodChannel? _channel;
  StreamSubscription<dynamic>? _events;

  final state = ValueNotifier<Media3State>(const Media3State());
  void Function(List<EmbeddedTrack> audio, List<EmbeddedTrack> subtitle)?
      onTracks;
  void Function(String message, Duration position)? onError;
  VoidCallback? onCompleted;
  void Function(int width, int height)? onVideoSize;

  // Commands issued before the platform view exists are replayed.
  final List<Future<void> Function()> _pending = [];

  bool get isReady => _channel != null;

  void _attach(int viewId) {
    _channel = MethodChannel('cinefinder/media3/$viewId');
    _events = EventChannel('cinefinder/media3/$viewId/events')
        .receiveBroadcastStream()
        .listen(_onEvent, onError: (_) {});
    for (final op in _pending) {
      op();
    }
    _pending.clear();
  }

  void _onEvent(dynamic raw) {
    if (raw is! Map) return;
    switch (raw['type']) {
      case 'state':
        state.value = Media3State(
          playing: raw['playing'] == true,
          buffering: raw['buffering'] == true,
          position:
              Duration(milliseconds: (raw['positionMs'] as num?)?.toInt() ?? 0),
          duration:
              Duration(milliseconds: (raw['durationMs'] as num?)?.toInt() ?? 0),
          buffered:
              Duration(milliseconds: (raw['bufferedMs'] as num?)?.toInt() ?? 0),
        );
      case 'tracks':
        List<EmbeddedTrack> parse(dynamic list) => [
              for (final t in (list as List? ?? const []))
                if (t is Map)
                  EmbeddedTrack(
                    id: '${t['id']}',
                    language: t['language']?.toString(),
                    label: t['label']?.toString(),
                    codec: t['codec']?.toString(),
                    selected: t['selected'] == true,
                    channels: (t['channels'] as num?)?.toInt(),
                    bitrate: (t['bitrate'] as num?)?.toInt(),
                  ),
            ];
        onTracks?.call(parse(raw['audio']), parse(raw['subtitle']));
      case 'error':
        onError?.call(
          raw['message']?.toString() ?? 'Playback error',
          Duration(milliseconds: (raw['positionMs'] as num?)?.toInt() ?? 0),
        );
      case 'videoSize':
        onVideoSize?.call((raw['width'] as num?)?.toInt() ?? 0,
            (raw['height'] as num?)?.toInt() ?? 0);
      case 'completed':
        onCompleted?.call();
    }
  }

  Future<void> _call(String method, [dynamic args]) async {
    if (_channel == null) {
      _pending.add(() => _call(method, args));
      return;
    }
    try {
      await _channel!.invokeMethod(method, args);
    } catch (_) {
      // View may be disposing; playback state events drive the UI.
    }
  }

  Future<void> open(
    String url, {
    Duration startAt = Duration.zero,
    String? audioLanguage,
    String? subtitleLanguage,
    int? maxVideoHeight,
    Map<String, String> headers = const {},
    String? filenameHint,
  }) =>
      _call('open', {
        'url': url,
        'headers': headers,
        'filenameHint': filenameHint,
        'startMs': startAt.inMilliseconds,
        'maxVideoHeight': maxVideoHeight,
        'audioLanguage': audioLanguage,
        'subtitleLanguage': subtitleLanguage,
      });

  Future<void> play() => _call('play');
  Future<void> pause() => _call('pause');
  Future<void> seek(Duration position) =>
      _call('seek', position.inMilliseconds);
  Future<void> setRate(double rate) => _call('setRate', rate);
  Future<void> setVolume(double volume01) => _call('setVolume', volume01);
  Future<void> setAspect(String mode) => _call('setAspect', mode);
  Future<void> setAudioTrack(String id) =>
      _call('setAudioTrack', int.tryParse(id) ?? -1);

  /// id null = embedded subtitles off (external cue overlay unaffected).
  Future<void> setSubtitleTrack(String? id) =>
      _call('setSubtitleTrack', id == null ? -1 : int.tryParse(id) ?? -1);
  Future<void> stop() => _call('stop');

  void dispose() {
    _events?.cancel();
    _channel = null;
    state.dispose();
  }
}

/// Hybrid-composition platform view: the native PlayerView sits in the
/// real view hierarchy, so rendering stays smooth and PiP/rotation
/// behave like a native player. Dart controls overlay on top.
class Media3View extends StatelessWidget {
  final Media3Controller controller;
  const Media3View({super.key, required this.controller});

  @override
  Widget build(BuildContext context) {
    return PlatformViewLink(
      viewType: 'cinefinder/media3',
      surfaceFactory: (context, controller) => AndroidViewSurface(
        controller: controller as AndroidViewController,
        gestureRecognizers: const <Factory<OneSequenceGestureRecognizer>>{},
        hitTestBehavior: PlatformViewHitTestBehavior.transparent,
      ),
      onCreatePlatformView: (params) {
        final viewController = PlatformViewsService.initExpensiveAndroidView(
          id: params.id,
          viewType: 'cinefinder/media3',
          layoutDirection: TextDirection.ltr,
          creationParams: null,
          creationParamsCodec: const StandardMessageCodec(),
          onFocus: () => params.onFocusChanged(true),
        );
        viewController.addOnPlatformViewCreatedListener((id) {
          params.onPlatformViewCreated(id);
          controller._attach(id);
        });
        viewController.create();
        return viewController;
      },
    );
  }
}
