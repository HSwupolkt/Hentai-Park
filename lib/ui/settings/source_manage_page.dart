import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/localization.dart';
import '../../core/models.dart';
import '../../core/settings.dart';
import '../../engine/source_display_order.dart';
import '../../engine/source_manager.dart';
import '../../engine/source_updater.dart';
import '../../engine/third_party_source_updater.dart';
import '../nav.dart';
import '../theme.dart';
import '../updates/update_prompt.dart';
import '../widgets/common.dart';
import '../widgets/confirm_reset.dart';
import 'domain_order_page.dart';
import 'source_display_order_controls.dart';
import 'source_install.dart';

/// Third-party sites are exactly those installed from a URL or repository index.
@visibleForTesting
bool isThirdPartySource(InstalledSource source) => source.origin == 'url';

/// Repository entries that are new or newer than the installed copy.
@visibleForTesting
List<RepoEntry> batchInstallCandidates(
  List<RepoEntry> entries,
  InstalledSource? Function(String key) lookup,
) => entries.where((entry) {
  final installed = lookup(entry.key);
  return installed == null ||
      SourceManager.isNewer(entry.version, installed.version);
}).toList();

/// Case-insensitive match against the display name and the source key.
@visibleForTesting
List<InstalledSource> filterSourcesByQuery(
  Iterable<InstalledSource> sources,
  String query,
) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return sources.toList();
  return sources
      .where(
        (source) =>
            source.name.toLowerCase().contains(q) ||
            source.key.toLowerCase().contains(q),
      )
      .toList();
}

/// Enable/disable and edit the persistent baseline order of sources,
/// and install new source plugins from a URL or a repository index.
class SourceManagePage extends StatefulWidget {
  const SourceManagePage({super.key, this.updater});

  final SourceUpdater? updater;

  @override
  State<SourceManagePage> createState() => _SourceManagePageState();
}

class _SourceManagePageState extends State<SourceManagePage>
    with SingleTickerProviderStateMixin {
  SourceCategory? _category;
  late final TabController _tabs;
  int _tab = 0;
  bool _batchUninstalling = false;
  final _searchController = TextEditingController();
  String _search = '';
  late final SourceDisplayOrder _thirdPartySorter;

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 3, vsync: this);
    _tabs.addListener(_onTabChanged);
    final sm = SourceManager.instance;
    _thirdPartySorter = SourceDisplayOrder(
      ready: () => sm.ready,
      sources: () => [
        for (final source in sm.all)
          if (isThirdPartySource(source) &&
              source.enabled &&
              _isDisplayableSource(source))
            source.key,
      ],
      probe: sm.probeDisplayOrder,
    );
  }

  bool _isDisplayableSource(InstalledSource source) {
    final manifest = source.manifest;
    return manifest != null &&
        !manifest.metadataOnly &&
        !manifest.rankingOnly &&
        !manifest.reverseSearchOnly;
  }

  void _onTabChanged() {
    if (!mounted || _tabs.index == _tab) return;
    setState(() {
      _tab = _tabs.index;
      if (_tab != 2 && _search.isNotEmpty) {
        _searchController.clear();
        _search = '';
      }
    });
  }

  @override
  void dispose() {
    _tabs.removeListener(_onTabChanged);
    _tabs.dispose();
    _thirdPartySorter.dispose();
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final sm = SourceManager.instance;
    final settings = AppSettings.instance;
    final updates = widget.updater ?? SourceUpdater.instance;
    final thirdPartyUpdates = ThirdPartySourceUpdater.instance;
    final thirdPartyTab = _tab == 2;
    return Scaffold(
      appBar: AppBar(
        title: Text(tr('站点管理')),
        bottom: TabBar(
          controller: _tabs,
          tabAlignment: TabAlignment.fill,
          tabs: [
            Tab(text: tr('全部站点')),
            Tab(text: tr('内置站点')),
            Tab(text: tr('第三方站点')),
          ],
        ),
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _install(context),
        icon: const Icon(Icons.add_rounded),
        label: SelectionContainer.disabled(child: Text(tr('添加站点'))),
      ),
      body: SettingsBody(
        child: ListenableBuilder(
          listenable: Listenable.merge([
            sm,
            settings,
            updates,
            thirdPartyUpdates,
            _thirdPartySorter,
          ]),
          builder: (context, _) {
            final all = sm.all;
            final scoped = switch (_tab) {
              1 => all.where((s) => s.origin != 'url').toList(),
              2 => all.where((s) => s.origin == 'url').toList(),
              _ => all.toList(),
            };
            final categoryOrder = thirdPartyTab
                ? settings.thirdPartyDomainOrder
                : settings.domainOrder;
            final categories = thirdPartyTab
                ? categoryOrder
                      .where(
                        (category) => scoped.any(
                          (s) =>
                              (s.manifest?.category ?? SourceCategory.other) ==
                              category,
                        ),
                      )
                      .toList()
                : categoryOrder;
            final activeCategory = categories.contains(_category)
                ? _category
                : null;
            var filtered = thirdPartyTab
                ? filterSourcesByQuery(scoped, _search)
                : scoped;
            if (activeCategory != null) {
              filtered = filtered
                  .where(
                    (s) =>
                        (s.manifest?.category ?? SourceCategory.other) ==
                        activeCategory,
                  )
                  .toList();
            }
            final list = thirdPartyTab
                ? _thirdPartySorter.apply(
                    filtered,
                    key: (s) => s.key,
                    group: (s) =>
                        s.enabled && s.ready && _isDisplayableSource(s)
                        ? (s.manifest?.category ?? SourceCategory.other).name
                        : null,
                  )
                : filtered;
            return ReorderableListView.builder(
              padding: const EdgeInsets.fromLTRB(0, 8, 0, 96),
              header: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SourceDisplayOrderControls(
                    sorter: thirdPartyTab ? _thirdPartySorter : sm.displayOrder,
                    loaded: sm.loaded,
                    thirdPartyOnly: thirdPartyTab,
                  ),
                  if (_tab == 2 && all.any((s) => s.origin == 'url'))
                    RowGroup(
                      title: tr('第三方站点管理'),
                      children: [
                        ListTile(
                          leading: const Icon(Icons.delete_sweep_rounded),
                          title: SelectionContainer.disabled(
                            child: Text(tr('批量卸载')),
                          ),
                          subtitle: SelectionContainer.disabled(
                            child: Text(tr('选择要卸载的第三方站点')),
                          ),
                          trailing: _batchUninstalling
                              ? const SizedBox(
                                  width: 20,
                                  height: 20,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.chevron_right_rounded),
                          onTap: _batchUninstalling
                              ? null
                              : () => _batchUninstall(context, sm),
                        ),
                      ],
                    ),
                  RowGroup(
                    title: tr('站点设置'),
                    children: [
                      ListTile(
                        leading: const Icon(Icons.swap_vert_rounded),
                        title: SelectionContainer.disabled(
                          child: Text(tr('分类顺序')),
                        ),
                        trailing: const Icon(Icons.chevron_right_rounded),
                        onTap: () => Nav.push(
                          context,
                          DomainOrderPage(
                            onlyCategories: thirdPartyTab
                                ? categories.toSet()
                                : null,
                          ),
                        ),
                      ),
                      ListTile(
                        leading: const Icon(Icons.restore_rounded),
                        trailing: const Icon(Icons.chevron_right_rounded),
                        title: SelectionContainer.disabled(
                          child: Text(
                            tr(thirdPartyTab ? '恢复第三方站点默认顺序' : '恢复站点默认顺序'),
                          ),
                        ),
                        subtitle: SelectionContainer.disabled(
                          child: Text(
                            tr(
                              thirdPartyTab
                                  ? '按分类顺序和站点名称排列第三方站点，不影响内置站点。'
                                  : '按内容质量、站点口碑和接入完整度推荐排列。',
                            ),
                          ),
                        ),
                        onTap: () => confirmReset(
                          context,
                          title: thirdPartyTab ? '恢复第三方站点默认顺序' : '恢复站点默认顺序',
                          message: thirdPartyTab
                              ? '将按分类顺序和站点名称重新排列第三方站点，不影响内置站点，是否继续？'
                              : '将替换当前手动排列的站点顺序，是否继续？',
                          reset: () async {
                            if (thirdPartyTab) {
                              _thirdPartySorter.invalidate();
                              sm.resetThirdPartyOrder();
                            } else {
                              sm.resetOrderToDefault();
                            }
                            await sm.flush();
                          },
                        ),
                      ),
                    ],
                  ),
                  RowGroup(
                    title: tr('检查更新'),
                    children: thirdPartyTab
                        ? [
                            SwitchListTile.adaptive(
                              title: SelectionContainer.disabled(
                                child: Text(tr('启动时检查第三方站点更新')),
                              ),
                              subtitle: SelectionContainer.disabled(
                                child: Text(
                                  tr('每次启动检查已添加的第三方站点，有更新时在本页提示，确认后才安装。'),
                                ),
                              ),
                              value: settings.autoThirdPartySourceUpdates,
                              onChanged: (value) =>
                                  settings.autoThirdPartySourceUpdates = value,
                            ),
                            Padding(
                              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                              child: OutlinedButton.icon(
                                onPressed: thirdPartyUpdates.running
                                    ? null
                                    : () => _updateThirdParty(
                                        context,
                                        thirdPartyUpdates,
                                      ),
                                icon: thirdPartyUpdates.running
                                    ? const SizedBox(
                                        width: 18,
                                        height: 18,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                        ),
                                      )
                                    : const Icon(
                                        Icons.system_update_alt_rounded,
                                      ),
                                label: SelectionContainer.disabled(
                                  child: Text(
                                    tr(
                                      thirdPartyUpdates.running
                                          ? '正在检查第三方站点更新…'
                                          : '立即检查更新',
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            if (thirdPartyUpdates.pending.isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  16,
                                  0,
                                  16,
                                  12,
                                ),
                                child: OutlinedButton.icon(
                                  onPressed: thirdPartyUpdates.running
                                      ? null
                                      : () => _showThirdPartyUpdates(
                                          context,
                                          thirdPartyUpdates,
                                        ),
                                  icon: const Icon(Icons.new_releases_outlined),
                                  label: SelectionContainer.disabled(
                                    child: Text(
                                      tr('发现 {count} 个第三方站点更新', {
                                        'count':
                                            thirdPartyUpdates.pending.length,
                                      }),
                                    ),
                                  ),
                                ),
                              ),
                          ]
                        : [
                            SwitchListTile.adaptive(
                              title: SelectionContainer.disabled(
                                child: Text(tr('启动时检查插件更新')),
                              ),
                              subtitle: SelectionContainer.disabled(
                                child: Text(tr('每次启动检查官方插件，有更新时提示，确认后才安装。')),
                              ),
                              value: settings.autoSourceUpdates,
                              onChanged: (value) =>
                                  settings.autoSourceUpdates = value,
                            ),
                            Padding(
                              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                              child: OutlinedButton.icon(
                                onPressed: updates.running
                                    ? null
                                    : () => _update(context, updates),
                                icon: updates.running
                                    ? const SizedBox(
                                        width: 18,
                                        height: 18,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                        ),
                                      )
                                    : const Icon(
                                        Icons.system_update_alt_rounded,
                                      ),
                                label: SelectionContainer.disabled(
                                  child: Text(
                                    tr(
                                      updates.running
                                          ? '正在检查官方站点更新…'
                                          : '立即检查更新',
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            if (updates.lastResult?.available.isNotEmpty ??
                                false)
                              Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  16,
                                  0,
                                  16,
                                  12,
                                ),
                                child: OutlinedButton.icon(
                                  onPressed: updates.running
                                      ? null
                                      : () => _update(context, updates),
                                  icon: const Icon(Icons.new_releases_outlined),
                                  label: SelectionContainer.disabled(
                                    child: Text(
                                      tr('发现 {count} 个插件更新', {
                                        'count': updates
                                            .lastResult!
                                            .available
                                            .length,
                                      }),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                  ),
                  if (_tab == 2)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(
                        Gap.page,
                        Gap.m,
                        Gap.page,
                        Gap.m,
                      ),
                      child: TextField(
                        controller: _searchController,
                        onChanged: (value) => setState(() => _search = value),
                        textInputAction: TextInputAction.search,
                        decoration: InputDecoration(
                          hintText: tr('搜索第三方站点'),
                          prefixIcon: const Icon(Icons.search_rounded),
                          suffixIcon: _search.isEmpty
                              ? null
                              : IconButton(
                                  tooltip: tr('清除搜索'),
                                  icon: const Icon(Icons.clear_rounded),
                                  onPressed: () {
                                    _searchController.clear();
                                    setState(() => _search = '');
                                  },
                                ),
                          isDense: true,
                        ),
                      ),
                    ),
                  if (_tab == 2 && _search.trim().isNotEmpty && list.isEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(
                        Gap.page,
                        0,
                        Gap.page,
                        Gap.m,
                      ),
                      child: Text(
                        tr('没有匹配的第三方站点'),
                        style: context.text.bodySmall?.copyWith(
                          color: context.colors.onSurfaceVariant,
                        ),
                      ),
                    ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                      Gap.page,
                      0,
                      Gap.page,
                      Gap.m,
                    ),
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        SelectionChip(
                          label: tr('全部'),
                          selected: activeCategory == null,
                          onSelected: (_) => setState(() => _category = null),
                        ),
                        for (final category in categories)
                          SelectionChip(
                            label: category.label,
                            selected: activeCategory == category,
                            onSelected: (_) =>
                                setState(() => _category = category),
                          ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                      Gap.page,
                      0,
                      Gap.page,
                      Gap.s,
                    ),
                    child: Text(
                      tr('拖动修改保存的站点顺序。测速只临时调整显示，恢复原显示顺序后按此排列。'),
                      style: context.text.bodySmall?.copyWith(
                        color: context.colors.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
              itemCount: list.length,
              onReorderItem: (oldIndex, newIndex) {
                if (thirdPartyTab) {
                  _thirdPartySorter.invalidate();
                  final scope = all.where(isThirdPartySource).toList();
                  final from = scope.indexWhere(
                    (source) => source.key == list[oldIndex].key,
                  );
                  final to = scope.indexWhere(
                    (source) => source.key == list[newIndex].key,
                  );
                  if (from >= 0 && to >= 0) {
                    sm.reorderWithinOrigin('url', from, to);
                  }
                  return;
                }
                sm.reorder(
                  all.indexOf(list[oldIndex]),
                  all.indexOf(list[newIndex]),
                );
              },
              itemBuilder: (context, i) {
                final s = list[i];
                final m = s.manifest;
                final probe = thirdPartyTab
                    ? _thirdPartySorter.results[s.key]
                    : sm.displayOrder.results[s.key];
                return HairlineItem(
                  key: ValueKey(s.key),
                  child: ListTile(
                    leading: SourceAvatar(s.key, size: 40),
                    title: SelectionContainer.disabled(
                      child: Text(
                        s.name,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                    subtitle: SelectionContainer.disabled(
                      child: Text(
                        s.loadError != null
                            ? tr('加载失败：{value0}', {'value0': s.loadError})
                            : 'v${s.version} · ${(m?.category ?? SourceCategory.other).label}${s.origin == 'official'
                                  ? ' · ${tr('官方')}'
                                  : s.origin == 'builtin'
                                  ? ' · ${tr('内置')}'
                                  : ''}${s.sha256.isNotEmpty ? ' · ${s.sha256.substring(0, 8)}' : ''}${probe == null ? '' : ' · ${sourceProbeLabel(probe)}'}',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: s.loadError != null
                            ? TextStyle(color: context.colors.error)
                            : null,
                      ),
                    ),
                    onTap: m == null
                        ? null
                        : () => Nav.openSourceSettings(context, s.key),
                    trailing: SelectionContainer.disabled(
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (_tab == 2)
                            IconButton(
                              tooltip: tr('进入'),
                              visualDensity: VisualDensity.compact,
                              icon: const Icon(Icons.login_rounded, size: 20),
                              onPressed: () => _openSite(context, s),
                            ),
                          Switch.adaptive(
                            value: s.enabled,
                            onChanged: (v) {
                              if (thirdPartyTab) {
                                _thirdPartySorter.invalidate(s.key);
                              }
                              sm.setEnabled(s.key, v);
                            },
                          ),
                          if (m != null)
                            const Icon(Icons.chevron_right_rounded),
                          ReorderableDragStartListener(
                            index: i,
                            child: const Padding(
                              padding: EdgeInsets.all(8),
                              child: Icon(Icons.drag_handle_rounded),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            );
          },
        ),
      ),
    );
  }

  void _openSite(BuildContext context, InstalledSource source) {
    if (source.manifest == null) {
      context.toast(tr('站点加载失败，请重试'));
      return;
    }
    Nav.openSource(context, source.key);
  }

  Future<void> _batchUninstall(BuildContext context, SourceManager sm) async {
    final candidates = sm.all.where(isThirdPartySource).toList();
    if (candidates.isEmpty) return;
    final selected = await showDialog<Set<String>>(
      context: context,
      builder: (_) => _BatchUninstallDialog(candidates: candidates),
    );
    if (selected == null || selected.isEmpty || !context.mounted) return;
    final ok = await confirmAction(
      context,
      title: tr('批量卸载'),
      message: tr('将卸载 {count} 个第三方站点，是否继续？', {'count': selected.length}),
      confirmLabel: tr('卸载'),
      destructive: true,
    );
    if (!ok || !context.mounted) return;
    setState(() => _batchUninstalling = true);
    var failed = 0;
    for (final key in selected) {
      try {
        await sm.uninstall(key);
      } catch (_) {
        failed++;
      }
    }
    if (!mounted || !context.mounted) return;
    setState(() => _batchUninstalling = false);
    if (failed == 0) {
      context.toast(tr('已卸载 {count} 个站点', {'count': selected.length}));
    } else {
      context.toast(tr('卸载失败：{count} 个', {'count': failed}));
    }
  }

  Future<void> _update(BuildContext context, SourceUpdater updates) async {
    try {
      final result = await updates.checkNow();
      if (!context.mounted) return;
      if (result.hasChanges) {
        await showSourceUpdatePrompt(context, result, updates);
      } else {
        await showSourceUpdateResult(context, result);
      }
    } catch (_) {
      if (context.mounted) {
        context.toast(tr('无法检查官方插件更新，请检查网络后重试'));
      }
    }
  }

  Future<void> _updateThirdParty(
    BuildContext context,
    ThirdPartySourceUpdater updates,
  ) async {
    try {
      final result = await updates.checkNow();
      if (!context.mounted) return;
      if (result.available.isEmpty) {
        if (result.failures.isEmpty) {
          context.toast(tr('第三方站点已是最新版本'));
        } else {
          context.toast(
            tr('检查完成，{count} 个站点检查失败', {'count': result.failures.length}),
          );
        }
        return;
      }
      await _showThirdPartyUpdates(context, updates);
    } catch (_) {
      if (context.mounted) {
        context.toast(tr('无法检查第三方站点更新，请检查网络后重试'));
      }
    }
  }

  Future<void> _showThirdPartyUpdates(
    BuildContext context,
    ThirdPartySourceUpdater updates,
  ) async {
    final available = updates.pending;
    if (available.isEmpty) return;
    final selected = await showDialog<Set<String>>(
      context: context,
      builder: (_) => _ThirdPartyUpdateDialog(candidates: available),
    );
    if (selected == null || selected.isEmpty || !context.mounted) return;
    final candidates = available
        .where((candidate) => selected.contains(candidate.key))
        .toList();
    final ThirdPartyUpdateResult applied;
    try {
      applied = await updates.applyUpdates(candidates);
    } catch (_) {
      if (context.mounted) {
        context.toast(tr('更新失败：{count} 个', {'count': candidates.length}));
      }
      return;
    }
    if (!context.mounted) return;
    if (applied.updated.isNotEmpty) {
      context.toast(
        tr('安装完成：成功 {ok} 个，失败 {failed} 个', {
          'ok': applied.updated.length,
          'failed': applied.failures.length,
        }),
      );
    } else if (applied.failures.isNotEmpty) {
      context.toast(tr('更新失败：{count} 个', {'count': applied.failures.length}));
    }
  }

  Future<void> _install(BuildContext context) async {
    final url = await showDialog<String>(
      context: context,
      builder: (_) => const _InstallDialog(),
    );
    if (url == null || url.isEmpty || !context.mounted) return;
    try {
      if (Uri.tryParse(url)?.path.toLowerCase().endsWith('.json') == true) {
        final entries = await SourceManager.instance.fetchRepository(url);
        if (context.mounted) {
          await Nav.push(context, _RepoPage(url: url, entries: entries));
        }
      } else {
        await installSourceFromUrl(context, url);
      }
    } catch (e) {
      if (context.mounted) {
        context.toast(tr('安装失败：{value0}', {'value0': e.asSourceError.message}));
      }
    }
  }
}

class _ThirdPartyUpdateDialog extends StatefulWidget {
  const _ThirdPartyUpdateDialog({required this.candidates});

  final List<ThirdPartyUpdateCandidate> candidates;

  @override
  State<_ThirdPartyUpdateDialog> createState() =>
      _ThirdPartyUpdateDialogState();
}

class _ThirdPartyUpdateDialogState extends State<_ThirdPartyUpdateDialog> {
  late final Set<String> _selected = {
    for (final candidate in widget.candidates) candidate.key,
  };

  bool get _allSelected => _selected.length == widget.candidates.length;

  void _toggleAll(bool? value) {
    setState(() {
      _selected.clear();
      if (value == true) {
        _selected.addAll(widget.candidates.map((candidate) => candidate.key));
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(tr('第三方站点更新')),
      content: SizedBox(
        width: 420,
        height: MediaQuery.sizeOf(context).height * 0.55,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              tr('发现 {count} 个第三方站点可更新', {'count': widget.candidates.length}),
              style: context.text.bodySmall?.copyWith(
                color: context.colors.onSurfaceVariant,
              ),
            ),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              controlAffinity: ListTileControlAffinity.leading,
              value: _allSelected,
              onChanged: _toggleAll,
              title: SelectionContainer.disabled(child: Text(tr('全选'))),
            ),
            const Divider(height: 1),
            Expanded(
              child: ListView.builder(
                itemCount: widget.candidates.length,
                itemBuilder: (context, i) {
                  final candidate = widget.candidates[i];
                  return CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    controlAffinity: ListTileControlAffinity.leading,
                    value: _selected.contains(candidate.key),
                    onChanged: (value) {
                      setState(() {
                        if (value == true) {
                          _selected.add(candidate.key);
                        } else {
                          _selected.remove(candidate.key);
                        }
                      });
                    },
                    title: SelectionContainer.disabled(
                      child: Text(
                        candidate.name,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                    subtitle: SelectionContainer.disabled(
                      child: Text(
                        'v${candidate.version} → v${candidate.nextVersion}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  );
                },
              ),
            ),
            const SizedBox(height: 8),
            Text(
              tr('站点脚本会以你的身份访问上述站点。只更新你信任的来源。'),
              style: context.text.bodySmall?.copyWith(
                color: context.colors.error,
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: SelectionContainer.disabled(child: Text(tr('取消'))),
        ),
        FilledButton(
          onPressed: _selected.isEmpty
              ? null
              : () => Navigator.pop(context, Set<String>.of(_selected)),
          child: SelectionContainer.disabled(child: Text(tr('更新所选'))),
        ),
      ],
    );
  }
}

class _BatchUninstallDialog extends StatefulWidget {
  const _BatchUninstallDialog({required this.candidates});

  final List<InstalledSource> candidates;

  @override
  State<_BatchUninstallDialog> createState() => _BatchUninstallDialogState();
}

class _BatchUninstallDialogState extends State<_BatchUninstallDialog> {
  final Set<String> _selected = {};

  bool get _allSelected =>
      widget.candidates.isNotEmpty &&
      _selected.length == widget.candidates.length;

  void _toggleAll(bool? value) {
    setState(() {
      _selected.clear();
      if (value == true) {
        _selected.addAll(widget.candidates.map((s) => s.key));
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(tr('批量卸载')),
      content: SizedBox(
        width: 420,
        height: MediaQuery.sizeOf(context).height * 0.55,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              tr('选择要卸载的第三方站点'),
              style: context.text.bodySmall?.copyWith(
                color: context.colors.onSurfaceVariant,
              ),
            ),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              controlAffinity: ListTileControlAffinity.leading,
              value: _allSelected,
              onChanged: _toggleAll,
              title: SelectionContainer.disabled(child: Text(tr('全选'))),
            ),
            const Divider(height: 1),
            Expanded(
              child: ListView.builder(
                itemCount: widget.candidates.length,
                itemBuilder: (context, i) {
                  final source = widget.candidates[i];
                  return CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    controlAffinity: ListTileControlAffinity.leading,
                    value: _selected.contains(source.key),
                    onChanged: (value) {
                      setState(() {
                        if (value == true) {
                          _selected.add(source.key);
                        } else {
                          _selected.remove(source.key);
                        }
                      });
                    },
                    title: SelectionContainer.disabled(
                      child: Text(
                        source.name,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                    subtitle: SelectionContainer.disabled(
                      child: Text(
                        'v${source.version} · ${source.key}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: SelectionContainer.disabled(child: Text(tr('取消'))),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: context.colors.error,
            foregroundColor: context.colors.onError,
          ),
          onPressed: _selected.isEmpty
              ? null
              : () => Navigator.pop(context, Set<String>.of(_selected)),
          child: SelectionContainer.disabled(child: Text(tr('卸载所选'))),
        ),
      ],
    );
  }
}

class _RepoPage extends StatefulWidget {
  const _RepoPage({required this.url, required this.entries});
  final String url;
  final List<RepoEntry> entries;

  @override
  State<_RepoPage> createState() => _RepoPageState();
}

class _RepoPageState extends State<_RepoPage> {
  final Set<String> _busy = {};
  bool _batchRunning = false;
  int _batchDone = 0;
  int _batchTotal = 0;
  String? _batchCurrentKey;

  @override
  Widget build(BuildContext context) {
    final sm = SourceManager.instance;
    final candidates = batchInstallCandidates(widget.entries, (key) => sm[key]);
    return Scaffold(
      appBar: AppBar(title: Text(Uri.parse(widget.url).host)),
      body: SettingsBody(
        child: ListenableBuilder(
          listenable: sm,
          builder: (context, _) => ListView.builder(
            padding: const EdgeInsets.symmetric(vertical: Gap.m),
            itemCount: widget.entries.length + 1,
            itemBuilder: (context, i) {
              if (i == 0) return _batchHeader(context, candidates);
              final e = widget.entries[i - 1];
              final installed = sm[e.key];
              final canUpdate =
                  installed != null &&
                  SourceManager.isNewer(e.version, installed.version);
              return RowGroup(
                children: [
                  ListTile(
                    title: SelectionContainer.disabled(
                      child: Text(
                        e.name,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                    subtitle: SelectionContainer.disabled(
                      child: Text(
                        'v${e.version}${e.description.isNotEmpty ? ' · ${e.description}' : ''}',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    trailing: SelectionContainer.disabled(
                      child: _busy.contains(e.key) || _batchCurrentKey == e.key
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : installed != null && !canUpdate
                          ? Tag(tr('已安装'))
                          : FilledButton.tonal(
                              onPressed: _batchRunning
                                  ? null
                                  : () async {
                                      setState(() => _busy.add(e.key));
                                      try {
                                        await installSourceFromUrl(
                                          context,
                                          e.url,
                                          expectedSha256: e.sha256,
                                          expectedKey: e.key,
                                        );
                                      } finally {
                                        if (mounted) {
                                          setState(() => _busy.remove(e.key));
                                        }
                                      }
                                    },
                              child: Text(canUpdate ? tr('更新') : tr('安装')),
                            ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _batchHeader(BuildContext context, List<RepoEntry> candidates) {
    return RowGroup(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              FilledButton.icon(
                onPressed: _batchRunning || candidates.isEmpty
                    ? null
                    : () => _installAll(context, candidates),
                icon: _batchRunning
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.download_done_rounded),
                label: SelectionContainer.disabled(
                  child: Text(tr(_batchRunning ? '正在安装…' : '一键全部安装')),
                ),
              ),
              if (_batchRunning) ...[
                const SizedBox(height: 10),
                LinearProgressIndicator(
                  value: _batchTotal == 0 ? null : _batchDone / _batchTotal,
                ),
                const SizedBox(height: 6),
                Text(
                  '$_batchDone/$_batchTotal · ${tr('正在安装…')}',
                  style: context.text.bodySmall?.copyWith(
                    color: context.colors.onSurfaceVariant,
                  ),
                ),
              ] else if (candidates.isEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  tr('没有需要安装的站点'),
                  style: context.text.bodySmall?.copyWith(
                    color: context.colors.onSurfaceVariant,
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _installAll(
    BuildContext context,
    List<RepoEntry> candidates,
  ) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(tr('一键全部安装')),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                tr('将安装或更新 {count} 个站点，是否继续？', {'count': candidates.length}),
              ),
              const SizedBox(height: 12),
              Text(
                tr('以下站点将被安装或更新：'),
                style: Theme.of(dialogContext).textTheme.labelLarge,
              ),
              const SizedBox(height: 6),
              for (final e in candidates.take(12))
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Text('• ${e.name} · v${e.version}'),
                ),
              if (candidates.length > 12) Text('… +${candidates.length - 12}'),
              const SizedBox(height: 12),
              Text(
                tr('站点脚本会以你的身份访问上述站点。只安装你信任的来源。'),
                style: TextStyle(
                  color: Theme.of(dialogContext).colorScheme.error,
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: SelectionContainer.disabled(child: Text(tr('取消'))),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: SelectionContainer.disabled(child: Text(tr('全部信任并安装'))),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final sm = SourceManager.instance;
    setState(() {
      _batchRunning = true;
      _batchDone = 0;
      _batchTotal = candidates.length;
    });
    var successful = 0;
    var failed = 0;
    for (final e in candidates) {
      if (!mounted) return;
      setState(() => _batchCurrentKey = e.key);
      try {
        final preview = await sm.previewFromUrl(
          e.url,
          expectedSha256: e.sha256,
        );
        if (preview.key != e.key) {
          throw StateError('source key mismatch');
        }
        await sm.install(preview);
        successful++;
      } catch (_) {
        failed++;
      }
      if (mounted) setState(() => _batchDone++);
    }
    if (!mounted || !context.mounted) return;
    setState(() {
      _batchRunning = false;
      _batchCurrentKey = null;
    });
    context.toast(
      tr('安装完成：成功 {ok} 个，失败 {failed} 个', {'ok': successful, 'failed': failed}),
    );
  }
}

class _InstallDialog extends StatefulWidget {
  const _InstallDialog();
  @override
  State<_InstallDialog> createState() => _InstallDialogState();
}

class _InstallDialogState extends State<_InstallDialog> {
  final c = TextEditingController();

  @override
  void dispose() {
    c.dispose();
    super.dispose();
  }

  Future<void> _paste() async {
    try {
      final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
      if (mounted && text != null) c.text = text.trim();
    } catch (_) {
      if (mounted) context.toast(tr('无法读取剪贴板，请重试'));
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(tr('添加站点')),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(tr('输入站点脚本（.js）或站点仓库（index.json）的地址。')),
          const SizedBox(height: 12),
          TextField(
            controller: c,
            autofocus: true,
            keyboardType: TextInputType.url,
            decoration: InputDecoration(
              hintText: tr('https://…/source.js 或 …/index.json'),
              suffixIcon: IconButton(
                tooltip: tr('粘贴'),
                icon: const Icon(Icons.content_paste_rounded),
                onPressed: _paste,
              ),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            tr('只安装你信任的站点：站点脚本可以访问网络，并读取它所属站点的登录信息。'),
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: Theme.of(context).colorScheme.error),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: SelectionContainer.disabled(child: Text(tr('取消'))),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, c.text.trim()),
        child: SelectionContainer.disabled(child: Text(tr('下一步'))),
      ),
    ],
  );
}
