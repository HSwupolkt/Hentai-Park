import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:pub_semver/pub_semver.dart';

import '../core/settings.dart';
import 'http_service.dart';

const _forkRepo = 'HSwupolkt/Hentai-Park';
const _forkReleaseBase = 'https://github.com/$_forkRepo/releases';

typedef _VersionBuild = ({Version version, int build});
typedef _ParsedAsset = ({AppReleaseAsset asset, Version version, int build});

_VersionBuild? _parseCoreVersion(String text) {
  if (!RegExp(r'^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$')
      .hasMatch(text)) {
    return null;
  }
  return (version: Version.parse(text), build: 0);
}

_VersionBuild? _parseTag(String tag) {
  final text = tag.startsWith('v') ? tag.substring(1) : tag;
  final match = RegExp(
    r'^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)'
    r'(?:-([0-9]+))?$',
  ).firstMatch(text);
  if (match == null) return null;
  final build = match.group(4) == null ? 0 : int.tryParse(match.group(4)!);
  if (build == null) return null;
  return (
    version: Version.parse(
      '${match.group(1)}.${match.group(2)}.${match.group(3)}',
    ),
    build: build,
  );
}

_VersionBuild? _parseCurrent(String text) {
  final match = RegExp(
    r'^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)'
    r'(?:\+([0-9]+))?$',
  ).firstMatch(text);
  if (match == null) return null;
  final build = match.group(4) == null ? 0 : int.tryParse(match.group(4)!);
  if (build == null) return null;
  return (
    version: Version.parse(
      '${match.group(1)}.${match.group(2)}.${match.group(3)}',
    ),
    build: build,
  );
}

int _compareVersionBuild(_VersionBuild a, _VersionBuild b) {
  final versionCompare = a.version.compareTo(b.version);
  if (versionCompare != 0) return versionCompare;
  return a.build.compareTo(b.build);
}

_VersionBuild? _parseApkName(String name) {
  if (!name.endsWith('.apk')) return null;
  final stem = name.substring(0, name.length - 4);
  String? base;
  for (final abi in ['arm64-v8a', 'armeabi-v7a', 'x86_64', 'universal']) {
    final suffix = '-$abi';
    if (stem.endsWith(suffix)) {
      base = stem.substring(0, stem.length - suffix.length);
      break;
    }
  }
  if (base == null) return null;
  final buildSeparator = base.lastIndexOf('-');
  if (buildSeparator < 0) return null;
  final prefix = base.substring(0, buildSeparator);
  final buildText = base.substring(buildSeparator + 1);
  if (!RegExp(r'^[0-9]+$').hasMatch(buildText) ||
      !prefix.startsWith('Hentai-Park-D-')) {
    return null;
  }
  final build = int.tryParse(buildText);
  if (build == null) return null;
  final versionSeparator = prefix.lastIndexOf('-');
  if (versionSeparator < 0) return null;
  final version = _parseCoreVersion(prefix.substring(versionSeparator + 1));
  if (version == null) return null;
  return (version: version.version, build: build);
}

_ParsedAsset? _parseForkAsset(Object? data, String tag) {
  if (data is! Map) return null;
  final name = data['name'];
  final rawUrl = data['browser_download_url'];
  final size = data['size'];
  final digest = data['digest'];
  if (name is! String ||
      rawUrl is! String ||
      size is! int ||
      size <= 0 ||
      size > 2 * 1024 * 1024 * 1024 ||
      digest is! String ||
      !RegExp(r'^sha256:[a-fA-F0-9]{64}$').hasMatch(digest)) {
    return null;
  }
  final parsed = _parseApkName(name);
  if (parsed == null) return null;
  final expectedUrl = '$_forkReleaseBase/download/$tag/$name';
  if (rawUrl != expectedUrl) return null;
  return (
    asset: AppReleaseAsset(
      name: name,
      url: Uri.parse(expectedUrl),
      size: size,
      sha256: digest.substring(7).toLowerCase(),
    ),
    version: parsed.version,
    build: parsed.build,
  );
}

/// Release 文件名中的版本号去掉构建后缀，得到 APK 的 versionName。
String packageVersionOf(String releaseVersion) =>
    releaseVersion.split('-').first.split('+').first;

class AppRelease {
  const AppRelease({
    required this.version,
    required this.url,
    required this.notes,
    this.assets = const [],
  });

  final String version;
  final Uri url;
  final String notes;
  final List<AppReleaseAsset> assets;

  /// The notes in the interface language: Chinese interfaces read the `## 中文`
  /// section, all others `## English` (format in docs/DEVELOPMENT.md). A body
  /// with only one of them shows that one; a body with neither shows whole.
  List<ReleaseNoteLine> notesFor({required bool chinese}) {
    final all = notes.replaceAll('\r\n', '\n').split('\n');
    List<String>? section(String name) {
      final start = all.indexWhere(
        (line) => RegExp('^##\\s+$name\\s*\$').hasMatch(line),
      );
      if (start < 0) return null;
      final end = all.indexWhere((line) => line.startsWith('## '), start + 1);
      return all.sublist(start + 1, end < 0 ? all.length : end);
    }

    final lines =
        section(chinese ? '中文' : 'English') ??
        section(chinese ? 'English' : '中文') ??
        all;
    return [
      for (final line in lines.map((line) => line.trim()))
        if (line.isNotEmpty)
          switch (RegExp(r'^(#{1,6}|[-*])\s+(.+)$').firstMatch(line)) {
            final m? when m.group(1)!.startsWith('#') => (
              kind: ReleaseNoteKind.heading,
              text: m.group(2)!,
            ),
            final m? => (kind: ReleaseNoteKind.item, text: m.group(2)!),
            null => (kind: ReleaseNoteKind.text, text: line),
          },
    ];
  }
}

enum ReleaseNoteKind { heading, item, text }

typedef ReleaseNoteLine = ({ReleaseNoteKind kind, String text});

class AppReleaseAsset {
  const AppReleaseAsset({
    required this.name,
    required this.url,
    required this.size,
    required this.sha256,
  });
  final String name;
  final Uri url;
  final int size;
  final String sha256;

  static AppReleaseAsset? parse(Object? data, String tag) =>
      _parseForkAsset(data, tag)?.asset;
}

class AppUpdateResult {
  const AppUpdateResult({
    this.currentVersion,
    this.release,
    this.failure,
    this.isDowngrade = false,
  });

  final String? currentVersion;
  final AppRelease? release;
  final String? failure;

  /// 仅 Fork latest 可提供版本号回退更新，确认框必须明确提示。
  final bool isDowngrade;
}

/// 检查 Fork 仓库的覆盖式 latest Release；下载和安装须由界面获得用户确认后处理。
class AppUpdater extends ChangeNotifier {
  AppUpdater({
    Future<String> Function(String url)? read,
    Future<String> Function()? currentVersion,
    bool Function()? autoEnabled,
  }) : _read = read ?? _readForkRelease,
       _currentVersion = currentVersion ?? _installedVersion,
       _autoEnabled =
           autoEnabled ?? (() => AppSettings.instance.autoAppUpdates);

  static final instance = AppUpdater();
  static const _latestReleaseUrl =
      'https://api.github.com/repos/$_forkRepo/releases/latest';
  static const _invalidInformation = '软件版本信息无效';
  static const _networkFailure = '无法检查软件更新，请检查网络后重试';

  final Future<String> Function(String url) _read;
  final Future<String> Function() _currentVersion;
  final bool Function() _autoEnabled;
  Future<AppUpdateResult>? _inFlight;
  AppUpdateResult? _lastResult;
  bool _launchChecked = false;
  bool _disposed = false;

  bool get running => _inFlight != null;
  AppUpdateResult? get lastResult => _lastResult;

  /// 手动检查始终执行；并发调用复用同一个结果和请求。
  Future<AppUpdateResult> checkNow() {
    final pending = _inFlight;
    if (pending != null) return pending;
    final completer = Completer<AppUpdateResult>();
    _inFlight = completer.future;
    _notify();
    _check().then((result) {
      _lastResult = result;
      _inFlight = null;
      _notify();
      completer.complete(result);
    });
    return completer.future;
  }

  /// 每次应用启动仅尝试一次；关闭设置不会读取网络或安装版本。
  Future<AppUpdateResult?> checkOnLaunch() {
    if (_launchChecked) return Future.value();
    _launchChecked = true;
    try {
      if (!_autoEnabled()) return Future.value();
      return checkNow();
    } catch (_) {
      return Future.value(const AppUpdateResult(failure: _networkFailure));
    }
  }

  Future<AppUpdateResult> _check() async {
    String? installed;
    String payload;
    try {
      installed = await _currentVersion();
      payload = await _read(_latestReleaseUrl);
    } catch (_) {
      return AppUpdateResult(
        currentVersion: installed,
        failure: _networkFailure,
      );
    }
    try {
      final current = _parseCurrent(installed);
      if (current == null) throw const FormatException();
      final data = jsonDecode(payload);
      if (data == null || (data is Map && data.isEmpty)) {
        return AppUpdateResult(currentVersion: installed);
      }
      if (data is! Map ||
          data['draft'] is! bool ||
          data['prerelease'] is! bool) {
        throw const FormatException();
      }
      if (data['draft'] == true || data['prerelease'] == true) {
        return AppUpdateResult(currentVersion: installed);
      }
      final tag = data['tag_name'];
      if (tag is! String) throw const FormatException();
      final tagVersion = _parseTag(tag);
      if (tagVersion == null) throw const FormatException();
      final rawUrl = data['html_url'];
      if (rawUrl is! String) throw const FormatException();
      final url = Uri.parse(rawUrl);
      if (rawUrl != '$_forkReleaseBase/tag/$tag' ||
          !_isForkReleasePage(rawUrl, url) ||
          url.pathSegments.last != tag) {
        throw const FormatException();
      }
      final notes = data['body'];
      if (notes != null && notes is! String) throw const FormatException();
      final parsedAssets = <_ParsedAsset>[];
      if (data['assets'] is List) {
        for (final row in data['assets'] as List) {
          final parsed = _parseForkAsset(row, tag);
          if (parsed != null) parsedAssets.add(parsed);
        }
      }
      // Fork 约定：固定覆盖同一个 Release（如 v0.17.0-91），实际版本与构建号写在 APK 文件名中。
      var version = tagVersion.version;
      var build = tagVersion.build;
      if (parsedAssets.isNotEmpty) {
        var best = parsedAssets.first;
        for (final parsed in parsedAssets.skip(1)) {
          if (_compareVersionBuild(
                (version: parsed.version, build: parsed.build),
                (version: best.version, build: best.build),
              ) >
              0) {
            best = parsed;
          }
        }
        version = best.version;
        build = best.build;
      }
      final bestValue = (version: version, build: build);
      final same = version == current.version && build == current.build;
      final downgrade = _compareVersionBuild(bestValue, current) < 0;
      final versionText = build == 0 ? version.toString() : '$version-$build';
      return AppUpdateResult(
        currentVersion: installed,
        isDowngrade: downgrade,
        release: same
            ? null
            : AppRelease(
                version: versionText,
                url: url,
                notes: notes ?? '',
                assets: List.unmodifiable(
                  parsedAssets
                      .where(
                        (parsed) =>
                            parsed.version == version && parsed.build == build,
                      )
                      .map((parsed) => parsed.asset),
                ),
              ),
      );
    } on FormatException {
      return AppUpdateResult(
        currentVersion: installed,
        failure: _invalidInformation,
      );
    } catch (_) {
      return AppUpdateResult(
        currentVersion: installed,
        failure: _networkFailure,
      );
    }
  }

  static bool _isForkReleasePage(String rawUrl, Uri url) {
    final segments = url.pathSegments;
    // Uri 会规范化空 userinfo 和默认端口，先校验原文中的 authority。
    return rawUrl.startsWith('$_forkReleaseBase/tag/') &&
        url.scheme == 'https' &&
        url.host == 'github.com' &&
        url.userInfo.isEmpty &&
        !url.hasPort &&
        !url.hasQuery &&
        !url.hasFragment &&
        segments.length == 5 &&
        segments[0] == 'HSwupolkt' &&
        segments[1] == 'Hentai-Park' &&
        segments[2] == 'releases' &&
        segments[3] == 'tag' &&
        segments[4].isNotEmpty &&
        segments[4] != '.' &&
        segments[4] != '..' &&
        !segments[4].contains('/') &&
        !segments[4].contains('\\');
  }

  static Future<String> _installedVersion() async {
    final info = await PackageInfo.fromPlatform();
    final code = int.tryParse(info.buildNumber);
    if (code == null) {
      return info.version;
    }
    // Flutter 的 per-ABI APK 会把 ABI 编号乘 1000 加到 versionCode 上，只保留构建号。
    return '${info.version}+${code % 1000}';
  }

  /// 注入的 read 与此保持一致：HTTP 404 返回 'null'，其他失败抛异常。
  static Future<String> _readForkRelease(String url) async {
    final response = await HttpService.instance.send(
      method: 'GET',
      url: url,
      headers: const {'Accept': 'application/vnd.github+json'},
      timeout: const Duration(seconds: 15),
    );
    if (response.status == 404) return 'null';
    if (response.status != 200) throw StateError(_networkFailure);
    return response.text;
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
