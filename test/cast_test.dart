import 'package:cinefinder/cast.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('cast content types and friendly formats', () {
    expect(CastSupport.contentTypeFor('https://x/a.m3u8?tok=1'),
        'application/x-mpegURL');
    expect(CastSupport.contentTypeFor('https://x/a.mp4'), 'video/mp4');
    expect(CastSupport.contentTypeFor('https://x/a.mkv'), 'video/x-matroska');
    expect(CastSupport.castFriendly('https://x/a.mp4'), isTrue);
    expect(CastSupport.castFriendly('https://x/a.mkv'), isFalse);
    expect(CastSupport.airPlayFriendly('https://x/a.m3u8'), isTrue);
    expect(CastSupport.airPlayFriendly('https://x/a.mkv'), isFalse);
  });
}
