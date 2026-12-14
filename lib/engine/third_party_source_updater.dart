import 'dart:async';

import 'package:flutter/foundation.dart';

import '../core/async_tasks.dart';
import '../core/localization.dart';
import '../core/models.dart';
import 'source_manager.dart';

/// A third-party source update found by re-reading its installed script URL.
class ThirdPartyUpdateCandidate {
  ThirdPartyUpdateCandidate({required this.source, required this.preview})
    : version = source.version,
      origin = source.origin;

  final InstalledSource source;
  final InstallPreview preview;

  /// Captured at check time so a later mutation cannot make the prompt stale.
  final String version;
  final String origin;

  String get key => source.key;
  String get name => source.name;
  String get nextVersion => preview.manifest.version;
}

class ThirdPartyUpdateResult {
  const ThirdPartyUpdateResult({
    this.available = const [],
    this.updated = const [],
    this.failures = const {},
    this.checked = 0,
  });

  final List<ThirdPartyUpdateCandidate> available;
  final List<String> updated;
  final Map<String, String> failures;
  final int checked;

  bool get hasUpdates => available.isNotEmpty;
}

/// Checks only installed third-party (`origin == 'url'`) sources.
///
/// Official sources are intentionally excluded: their bundled repository has
/// its own updater and must keep working exactly as before.
class ThirdPartySourceUpdater extends ChangeNotifier {
  ThirdPartySourceUpdater({
    Future<void> Function()? ready,
    List<InstalledSource> Function()? sources,
    Future<InstallPreview> Function(InstalledSource source)? preview,
    Future<String> Function(InstallPreview preview)? install,
  }) : _ready = ready ?? (() => SourceManager.instance.ready),
       _sources = sources ?? (() => SourceManager.instance.all),
       _preview = preview ?? _previewInstalled,
       _install = install ?? _installThirdParty;

  static final ThirdPartySourceUpdater instance = ThirdPartySourceUpdater();

  final Future<void> Function() _ready;
  final List<InstalledSource> Function() _sources;
  final Future<InstallPreview> Function(InstalledSource source) _preview;
  final Future<String> Function(InstallPreview preview) _install;

  Future<ThirdPartyUpdateResult>? _flight;
  bool _disposed = false;
  ThirdPartyUpdateResult? lastResult;
  int completedSteps = 0;
  int totalSteps = 0;

  bool get running => _flight != null;

  /// Candidates from [lastResult] whose installed source still has the same
  /// version and origin. Hides stale counts after install/uninstall.
  List<ThirdPartyUpdateCandidate> get pending {
    final result = lastResult;
    if (result == null) return const [];
    return [
      for (final candidate in result.available)
        if (_matchesInstalled(candidate)) candidate,
    ];
  }

  static Future<InstallPreview> _previewInstalled(InstalledSource source) {
    if (source.url.trim().isEmpty) {
      throw SourceError('CONFIG', '站点没有保存更新地址');
    }
    return SourceManager.instance.previewFromUrl(source.url);
  }

  static Future<String> _installThirdParty(InstallPreview preview) =>
      SourceManager.instance.install(preview);

  Future<ThirdPartyUpdateResult> checkNow() {
    if (_flight != null) return _flight!;
    return _start(_check);
  }

  Future<ThirdPartyUpdateResult> applyUpdates(
    List<ThirdPartyUpdateCandidate> candidates,
  ) {
    final selected = List<ThirdPartyUpdateCandidate>.unmodifiable(
      {for (final candidate in candidates) candidate.key: candidate}.values,
    );
    if (selected.isEmpty) {
      return Future.value(lastResult ?? const ThirdPartyUpdateResult());
    }
    final active = _flight;
    if (active != null) {
      return active.then((_) => applyUpdates(selected));
    }
    return _start(() => _apply(selected));
  }

  Future<ThirdPartyUpdateResult> _start(
    Future<ThirdPartyUpdateResult> Function() action,
  ) {
    if (_disposed) {
      return Future.value(const ThirdPartyUpdateResult());
    }
    final completion = Completer<ThirdPartyUpdateResult>();
    _flight = completion.future;
    if (!_disposed) notifyListeners();
    unawaited(_run(action, completion));
    return completion.future;
  }

  Future<void> _run(
    Future<ThirdPartyUpdateResult> Function() action,
    Completer<ThirdPartyUpdateResult> completion,
  ) async {
    final result = await action();
    lastResult = result;
    _flight = null;
    completion.complete(result);
    if (!_disposed) notifyListeners();
  }

  Future<ThirdPartyUpdateResult> _check() async {
    final available = <ThirdPartyUpdateCandidate>[];
    final failures = <String, String>{};
    var checked = 0;
    await _ready();
    final thirdParty = _sources()
        .where((source) => source.origin == 'url')
        .toList();
    await forEachConcurrent(thirdParty, 4, (source) async {
      checked++;
      try {
        final preview = await _preview(source);
        if (preview.key != source.key) {
          throw SourceError('CONFIG', '下载的站点标识与已安装站点不一致');
        }
        if (SourceManager.isNewer(preview.manifest.version, source.version)) {
          available.add(
            ThirdPartyUpdateCandidate(source: source, preview: preview),
          );
        }
      } catch (error) {
        failures[source.name] = _describe(error);
      }
    });
    available.sort((a, b) => a.name.compareTo(b.name));
    return ThirdPartyUpdateResult(
      available: List.unmodifiable(available),
      failures: Map.unmodifiable(failures),
      checked: checked,
    );
  }

  Future<ThirdPartyUpdateResult> _apply(
    List<ThirdPartyUpdateCandidate> candidates,
  ) async {
    completedSteps = 0;
    totalSteps = candidates.length;
    if (!_disposed) notifyListeners();
    final updated = <String>[];
    final updatedKeys = <String>{};
    final failures = <String, String>{};
    for (final candidate in candidates) {
      try {
        _validateCandidate(candidate);
        await _install(candidate.preview);
        updated.add(candidate.name);
        updatedKeys.add(candidate.key);
      } catch (error) {
        failures[candidate.name] = _describe(error);
      } finally {
        completedSteps++;
        if (!_disposed) notifyListeners();
      }
    }
    final remaining = [
      for (final candidate in candidates)
        if (!updatedKeys.contains(candidate.key)) candidate,
    ];
    return ThirdPartyUpdateResult(
      available: List.unmodifiable(remaining),
      updated: List.unmodifiable(updated),
      failures: Map.unmodifiable(failures),
      checked: candidates.length,
    );
  }

  bool _matchesInstalled(ThirdPartyUpdateCandidate candidate) {
    final current = _find(candidate.key);
    return current != null &&
        current.origin == candidate.origin &&
        current.version == candidate.version &&
        current.origin == 'url';
  }

  void _validateCandidate(ThirdPartyUpdateCandidate candidate) {
    final current = _find(candidate.key);
    if (!_matchesInstalled(candidate) ||
        !SourceManager.isNewer(
          candidate.preview.manifest.version,
          current!.version,
        )) {
      throw SourceError('CONFIG', '站点状态已改变，本次更新已跳过');
    }
  }

  InstalledSource? _find(String key) {
    for (final source in _sources()) {
      if (source.key == key) return source;
    }
    return null;
  }

  static String _describe(Object error) =>
      error is SourceError ? error.friendly : tr('第三方站点更新失败');

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
