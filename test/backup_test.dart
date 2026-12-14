import 'package:cinefinder/backup.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('backup encode/decode round-trips payload', () {
    final payload = <String, dynamic>{
      'app': 'cinefinder',
      'v': 1,
      'providers': [
        {'name': 'P', 'manifestUrl': 'https://x/manifest.json'},
      ],
      'm3uUrl': 'https://x/list.m3u',
    };
    final decoded = decodeBackup(encodeBackup(payload));
    expect(decoded['app'], 'cinefinder');
    expect((decoded['providers'] as List).length, 1);
    expect(decoded['m3uUrl'], 'https://x/list.m3u');
    expect(decoded['exportedAt'], isA<String>());
  });

  test('decodeBackup rejects foreign files', () {
    expect(() => decodeBackup('{"app":"other"}'), throwsFormatException);
    expect(() => decodeBackup('[1,2]'), throwsFormatException);
    expect(() => decodeBackup('not json'), throwsFormatException);
  });

  test('backup filename is dated json', () {
    expect(backupFileName(),
        matches(RegExp(r'^cinefinder-backup-\d{8}-\d{4}\.json$')));
  });
}
