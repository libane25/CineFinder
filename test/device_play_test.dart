import 'package:cinefinder/models.dart';
import 'package:cinefinder/playback_settings.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('device target from shortest side', () {
    expect(deviceTargetHeightFor(800), 720);
    expect(deviceTargetHeightFor(1280), 1080);
    expect(deviceTargetHeightFor(1440), 1440);
    expect(deviceTargetHeightFor(2560), 2160);
    expect(deviceTargetHeightFor(400), 720);
  });
  test('episode play picks matching resolution', () {
    StreamItem s(String q) =>
        StreamItem(providerName: 'A', name: q, url: 'https://x/$q.mkv');
    expect(
        pickPlayStream([s('720p'), s('1080p'), s('2160p')],
                preferredHeight: deviceTargetHeightFor(1280))!
            .quality,
        '1080P');
    expect(
        pickPlayStream([s('720p'), s('2160p')], preferredHeight: 1080)!.quality,
        '720P');
    expect(
        pickPlayStream([s('2160p')], preferredHeight: 720)!.quality, '2160P');
  });
}
