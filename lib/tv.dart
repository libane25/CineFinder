import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Android TV mode: auto-detect (leanback / UiMode television) with a
/// manual Auto / On / Off override in Settings. Phone UI is unchanged
/// when TV mode is off.
enum TvMode { auto, on, off }

class TvController extends ChangeNotifier {
  static final TvController instance = TvController._();
  TvController._();

  static const _channel = MethodChannel('cinefinder/system');

  TvMode mode = TvMode.auto;
  bool detectedTv = false;

  bool get isTv => switch (mode) {
        TvMode.on => true,
        TvMode.off => false,
        TvMode.auto => detectedTv,
      };

  Future<void> init(String storedMode) async {
    mode = TvMode.values.firstWhere(
      (m) => m.name == storedMode,
      orElse: () => TvMode.auto,
    );
    try {
      detectedTv = await _channel.invokeMethod<bool>('isTelevision') ?? false;
    } catch (_) {
      detectedTv = false;
    }
    notifyListeners();
  }

  void setMode(TvMode value) {
    mode = value;
    notifyListeners();
  }
}
