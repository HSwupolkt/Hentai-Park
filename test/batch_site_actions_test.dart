import 'package:flutter_test/flutter_test.dart';
import 'package:hentai_park/engine/source_manager.dart';
import 'package:hentai_park/ui/settings/source_manage_page.dart';

RepoEntry entry(String key, String version) => RepoEntry({
      'key': key,
      'name': key,
      'version': version,
      'url': 'https://example.test/$key.js',
    }, 'https://example.test/');

InstalledSource installed(String key, String version, {String origin = 'url'}) =>
    InstalledSource(key: key, origin: origin, version: version);

void main() {
  test('batch uninstall only targets third-party URL sources', () {
    expect(isThirdPartySource(installed('a', '1.0.0')), isTrue);
    expect(
      isThirdPartySource(installed('b', '1.0.0', origin: 'builtin')),
      isFalse,
    );
    expect(
      isThirdPartySource(installed('c', '1.0.0', origin: 'official')),
      isFalse,
    );
  });

  test('batch install includes new and newer entries only', () {
    final installedByKey = {
      'same': installed('same', '1.0.0'),
      'newer': installed('newer', '1.0.0'),
      'older': installed('older', '2.0.0'),
    };
    final candidates = batchInstallCandidates(
      [
        entry('same', '1.0.0'),
        entry('newer', '2.0.0'),
        entry('missing', '1.0.0'),
        entry('older', '1.0.0'),
      ],
      (key) => installedByKey[key],
    );

    expect(candidates.map((e) => e.key), ['newer', 'missing']);
  });
}
