import 'package:flutter/material.dart';

import '../../core/localization.dart';
import '../../core/models.dart';
import '../../core/settings.dart';
import '../kit/kit.dart';
import '../widgets/confirm_reset.dart';

class DomainOrderPage extends StatelessWidget {
  const DomainOrderPage({super.key, this.onlyCategories});

  /// When set, only these categories are shown and reordered. Their slots in
  /// the global order are swapped, so built-in categories never move.
  final Set<SourceCategory>? onlyCategories;

  @override
  Widget build(BuildContext context) {
    final settings = AppSettings.instance;
    final scoped = onlyCategories;
    return Scaffold(
      appBar: AppBar(title: Text(tr('分类顺序'))),
      body: SettingsBody(
        child: ListenableBuilder(
          listenable: settings.domain(SettingsDomain.appearance),
          builder: (context, _) {
            final all = settings.domainOrder;
            final domains = scoped == null
                ? all
                : all.where(scoped.contains).toList();
            void applyOrder(List<SourceCategory> next) {
              if (scoped == null) {
                settings.domainOrder = next;
                return;
              }
              final positions = [
                for (var i = 0; i < all.length; i++)
                  if (scoped.contains(all[i])) i,
              ];
              final merged = all.toList();
              for (var i = 0; i < positions.length; i++) {
                merged[positions[i]] = next[i];
              }
              settings.domainOrder = merged;
            }

            return ReorderableListView.builder(
              padding: const EdgeInsets.fromLTRB(0, 8, 0, 24),
              buildDefaultDragHandles: false,
              header: Padding(
                padding: const EdgeInsets.fromLTRB(
                  Gap.page,
                  0,
                  Gap.page,
                  Gap.m,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      tr(
                        scoped == null
                            ? '拖动调整分类的顺序；发现页、搜索和分类栏都会按这个顺序排列。'
                            : '拖动调整第三方站点分类的顺序；内置站点分类的位置保持不变。',
                      ),
                    ),
                    const SizedBox(height: 8),
                    Align(
                      alignment: AlignmentDirectional.centerEnd,
                      child: OutlinedButton(
                        onPressed: () => confirmReset(
                          context,
                          title: '恢复默认顺序',
                          message: scoped == null
                              ? '将替换当前手动排列的分类顺序，是否继续？'
                              : '将恢复第三方站点分类的默认相对顺序，不影响内置站点，是否继续？',
                          reset: () async {
                            if (scoped == null) {
                              settings.domainOrder =
                                  AppSettings.defaultDomainOrder;
                            } else {
                              final defaults = AppSettings.defaultDomainOrder
                                  .where(scoped.contains)
                                  .toList();
                              applyOrder(defaults);
                            }
                            await settings.flush();
                          },
                        ),
                        child: SelectionContainer.disabled(
                          child: Text(tr('恢复默认顺序')),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              itemCount: domains.length,
              onReorderItem: (from, to) {
                final next = domains.toList();
                next.insert(to, next.removeAt(from));
                applyOrder(next);
              },
              itemBuilder: (context, index) => HairlineItem(
                key: ValueKey(domains[index]),
                child: ListTile(
                  title: SelectionContainer.disabled(
                    child: Text(domains[index].label),
                  ),
                  trailing: SelectionContainer.disabled(
                    child: ReorderableDragStartListener(
                      index: index,
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Icon(
                          Icons.drag_handle_rounded,
                          semanticLabel: tr('拖动排序'),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
