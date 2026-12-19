import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hentai_park/engine/app_updater.dart';

const _repo = 'HSwupolkt/Hentai-Park';
final _digest = 'sha256:${List.filled(64, 'a').join()}';

Map<String, Object?> _asset(
  String name, {
  String tag = 'v0.17.0-91',
  String? url,
}) => {
  'name': name,
  'size': 12345,
  'digest': _digest,
  'browser_download_url':
      url ?? 'https://github.com/$_repo/releases/download/$tag/$name',
};

Map<String, Object?> _payload(String tag, List<Map<String, Object?>> assets) =>
    {
      'tag_name': tag,
      'draft': false,
      'prerelease': false,
      'html_url': 'https://github.com/$_repo/releases/tag/$tag',
      'body': '## 中文\n\n- 测试更新',
      'assets': assets,
    };

Future<({AppUpdateResult result, String? requested})> _check({
  required Map<String, Object?> payload,
  String current = '0.17.0+98',
}) async {
  String? requested;
  final updater = AppUpdater(
    read: (url) async {
      requested = url;
      return jsonEncode(payload);
    },
    currentVersion: () async => current,
    autoEnabled: () => false,
  );
  final result = await updater.checkNow();
  updater.dispose();
  return (result: result, requested: requested);
}

void main() {
  test(
    'reads the overwritten latest release from the fork repository',
    () async {
      final tag = 'v0.17.0-91';
      final checked = await _check(
        payload: _payload(tag, [
          _asset('Hentai-Park-D-0.17.0-99-arm64-v8a.apk', tag: tag),
          _asset('Hentai-Park-D-0.17.0-99-armeabi-v7a.apk', tag: tag),
          _asset('Hentai-Park-D-0.17.0-source.zip', tag: tag),
        ]),
      );
      expect(
        checked.requested,
        'https://api.github.com/repos/$_repo/releases/latest',
      );
      final release = checked.result.release!;
      expect(release.version, '0.17.0-99');
      expect(checked.result.isDowngrade, isFalse);
      expect(
        release.url.toString(),
        'https://github.com/$_repo/releases/tag/$tag',
      );
      expect(release.assets.map((asset) => asset.name), [
        'Hentai-Park-D-0.17.0-99-arm64-v8a.apk',
        'Hentai-Park-D-0.17.0-99-armeabi-v7a.apk',
      ]);
    },
  );

  test('same fork build is not an update', () async {
    final tag = 'v0.17.0-91';
    final checked = await _check(
      payload: _payload(tag, [
        _asset('Hentai-Park-D-0.17.0-99-arm64-v8a.apk', tag: tag),
      ]),
      current: '0.17.0+99',
    );
    expect(checked.result.release, isNull);
    expect(checked.result.failure, isNull);
  });

  test('older asset build is marked downgrade', () async {
    final tag = 'v0.17.0-91';
    final checked = await _check(
      payload: _payload(tag, [
        _asset('Hentai-Park-D-0.17.0-97-arm64-v8a.apk', tag: tag),
      ]),
      current: '0.17.0+99',
    );
    expect(checked.result.release!.version, '0.17.0-97');
    expect(checked.result.isDowngrade, isTrue);
  });

  test('stale assets without build number are ignored', () async {
    final tag = 'v0.17.0-91';
    final checked = await _check(
      payload: _payload(tag, [
        _asset('Hentai-Park-D-0.17.0-site-scope-arm64-v8a.apk', tag: tag),
        _asset('Hentai-Park-D-0.17.0-99-arm64-v8a.apk', tag: tag),
      ]),
    );
    expect(checked.result.release!.version, '0.17.0-99');
    expect(checked.result.release!.assets.map((asset) => asset.name), [
      'Hentai-Park-D-0.17.0-99-arm64-v8a.apk',
    ]);
  });

  test('upstream release url is rejected', () async {
    final tag = 'v0.17.0-91';
    final payload = _payload(tag, []);
    payload['html_url'] =
        'https://github.com/twobirdsfly/Hentai-Park/releases/tag/$tag';
    final checked = await _check(payload: payload);
    expect(checked.result.release, isNull);
    expect(checked.result.failure, '软件版本信息无效');
  });

  test('v0.15.6+87 detects the fork v0.17.0-101 build', () async {
    final tag = 'v0.17.0-91';
    final checked = await _check(
      payload: _payload(tag, [
        _asset('Hentai-Park-D-0.17.0-101-arm64-v8a.apk', tag: tag),
        _asset('Hentai-Park-D-0.17.0-101-armeabi-v7a.apk', tag: tag),
        _asset('Hentai-Park-D-0.17.0-source.zip', tag: tag),
      ]),
      current: '0.15.6+87',
    );
    final release = checked.result.release!;
    expect(release.version, '0.17.0-101');
    expect(checked.result.isDowngrade, isFalse);
    expect(packageVersionOf(release.version), '0.17.0');
    expect(release.assets.first.name, 'Hentai-Park-D-0.17.0-101-arm64-v8a.apk');
  });

  test('package name matches v0.17.0', () {
    final gradle = File('android/app/build.gradle.kts').readAsStringSync();
    expect(
      gradle,
      contains('applicationId = "com.hentaipark.D_park.thirdparty"'),
    );
  });
}
