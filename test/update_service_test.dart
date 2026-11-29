import 'package:flutter_test/flutter_test.dart';

import 'package:hanna_fitness/services/update_service.dart';

void main() {
  const body = '''
{
  "android": {"version": "1.0.31", "build": 31, "url": "https://github.com/x/y/releases/download/fitness-31/app-release.apk",
              "sha256": "ABC123", "notes": "Naya"},
  "windows": {"version": "1.0.31", "build": 31, "url": "https://github.com/x/y/releases/download/fitness-31/HannaFitness-Setup.exe"},
  "min_build": 20
}''';

  test('parses android entry', () {
    final i = parseUpdateInfo(body, 'android')!;
    expect(i.build, 31);
    expect(i.version, '1.0.31');
    expect(i.isApk, isTrue);
    expect(i.sha256, 'abc123');
    expect(i.minBuild, 20);
    expect(i.newerThan(30), isTrue);
    expect(i.newerThan(31), isFalse);
    expect(i.requiredFor(10), isTrue);
    expect(i.requiredFor(25), isFalse);
  });

  test('parses windows installer', () {
    final i = parseUpdateInfo(body, 'windows')!;
    expect(i.isWindowsInstaller, isTrue);
    expect(i.isApk, isFalse);
  });

  test('rejects bad files', () {
    expect(parseUpdateInfo(body, 'ios'), isNull);
    expect(parseUpdateInfo('not json', 'android'), isNull);
    expect(parseUpdateInfo('{"android": {"build": 5, "url": "http://insecure/app.apk"}}', 'android'), isNull);
    expect(parseUpdateInfo('{"android": {"build": "5", "url": "https://a/app.apk"}}', 'android'), isNull);
  });
}
