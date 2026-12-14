import 'package:flutter_test/flutter_test.dart';
import 'package:hentai_park/core/models.dart';
import 'package:hentai_park/engine/source_manager.dart';
import 'package:hentai_park/engine/third_party_source_updater.dart';

InstalledSource source(
  String key,
  String version, {
  String origin = 'url',
  String url = 'https://example.test/source.js',
}) => InstalledSource(key: key, origin: origin, version: version, url: url);

InstallPreview preview(String key, String version) => InstallPreview(
  code: '',
  url: 'https://example.test/$key.js',
  key: key,
  manifest: SourceManifest({
    'key': key,
    'name': key,
    'version': version,
    'category': 'other',
  }),
  sha256: '',
  domains: const [],
  warnings: const [],
);

void main() {
  test('checks only third-party URL sources', () async {
    final checked = <String>[];
    final updater = ThirdPartySourceUpdater(
      ready: () async {},
      sources: () => [
        source('third', '1.0.0'),
        source('builtin', '1.0.0', origin: 'builtin'),
        source('official', '1.0.0', origin: 'official'),
      ],
      preview: (installed) async {
        checked.add(installed.key);
        return preview(installed.key, '2.0.0');
      },
      install: (_) async => '',
    );

    final result = await updater.checkNow();

    expect(checked, ['third']);
    expect(result.checked, 1);
    expect(result.available.map((candidate) => candidate.key), ['third']);
  });

  test('offers only newer versions and records failures', () async {
    final updater = ThirdPartySourceUpdater(
      ready: () async {},
      sources: () => [
        source('newer', '1.0.0'),
        source('same', '2.0.0'),
        source('broken', '1.0.0', url: ''),
      ],
      preview: (installed) async {
        if (installed.url.isEmpty) throw StateError('no url');
        return preview(
          installed.key,
          installed.key == 'same' ? '2.0.0' : '3.0.0',
        );
      },
      install: (_) async => '',
    );

    final result = await updater.checkNow();

    expect(result.available.map((candidate) => candidate.key), ['newer']);
    expect(result.failures.keys, ['broken']);
    expect(result.checked, 3);
  });

  test('applies selected updates and reports remaining candidates', () async {
    final installed = source('third', '1.0.0');
    final installedCalls = <String>[];
    late ThirdPartyUpdateCandidate candidate;
    final updater = ThirdPartySourceUpdater(
      ready: () async {},
      sources: () => [installed],
      preview: (_) async => preview('third', '2.0.0'),
      install: (value) async {
        installedCalls.add(value.manifest.version);
        installed.version = value.manifest.version;
        return value.key;
      },
    );

    final checked = await updater.checkNow();
    candidate = checked.available.single;
    final result = await updater.applyUpdates([candidate]);

    expect(installedCalls, ['2.0.0']);
    expect(result.updated, ['third']);
    expect(result.available, isEmpty);
  });
}
