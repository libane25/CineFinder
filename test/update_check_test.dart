import 'package:cinefinder/update_check.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('version compare', () {
    expect(isNewerVersion('1.4.23', '1.4.22'), isTrue);
    expect(isNewerVersion('1.4.22', '1.4.22'), isFalse);
    expect(isNewerVersion('1.4.9', '1.4.22'), isFalse);
    expect(isNewerVersion('1.5.0', '1.4.99'), isTrue);
    expect(isNewerVersion('2.0.0', '1.9.9+28'), isTrue);
  });

  test('feed picks highest matching prefix only', () {
    const feed = 'android-v1.4.21 kids-v1.4.30 ios-v1.9.9 '
        'android-v1.4.23 android-v1.4.9';
    expect(latestVersionInFeed(feed, 'android-v'), '1.4.23');
    expect(latestVersionInFeed(feed, 'kids-v'), '1.4.30');
    expect(latestVersionInFeed(feed, 'ios-v'), '1.9.9');
    expect(latestVersionInFeed('nothing', 'android-v'), isNull);
  });

  test('download urls follow release naming', () {
    expect(buildUpdateInfo('1.4.23', 'android-v').downloadUrl,
        'https://github.com/libane25/CineFinder/releases/download/android-v1.4.23/CineFinder-v1423.apk');
    expect(buildUpdateInfo('1.2.6', 'ios-v').downloadUrl,
        endsWith('CineFinder-v126.ipa'));
    expect(buildUpdateInfo('1.4.23', 'kids-v').downloadUrl,
        endsWith('/releases/tag/kids-v1.4.23'));
  });
}
