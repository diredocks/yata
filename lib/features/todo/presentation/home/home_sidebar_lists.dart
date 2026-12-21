import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:yata/features/todo/state/todo_provider.dart';
import 'package:yata/l10n/app_localizations.dart';
import 'package:yata/shared/models/todo_list.dart';
import 'package:yata/features/todo/data/task_grouping.dart';
import 'package:yata/shared/theme/todo_theme.dart';
import 'package:yata/features/todo/presentation/home/groups/home_group_entry_tile.dart';
import 'package:yata/features/todo/presentation/home/home_list_tile.dart';
import 'package:yata/features/todo/data/list_ordering.dart';
import 'package:yata/features/todo/presentation/list_icons.dart';

/// Scrollable smart lists and reorderable custom lists/groups in [HomeViewScreen].
class const HomeSidebarListsView({
  super.key,
  required final String selectedListId,
  required final List<TodoList> smartLists,
  required final List<TodoList> orderedCustomLists,
  required final List<HomeSidebarEntry> orderedEntries,
  required final Map<String, int> activeCounts,
  required final bool isSidebar,
  required final void Function(TodoList list) onSelectList,
}) extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);

    return CustomScrollView(
      slivers: [
        SliverList(
          delegate: SliverChildBuilderDelegate((context, index) {
            final list = smartLists[index];
            return HomeListTile(
              title: localizedListTitle(l10n, list),
              icon: iconForSmartList(list.smartType),
              iconColor: TodoColors.listAccentFor(
                list,
                brightness: theme.brightness,
              ),
              count: activeCounts[list.id] ?? 0,
              isSelected: isSidebar && selectedListId == list.id,
              onTap: () => onSelectList(list),
            );
          }, childCount: smartLists.length),
        ),
        const SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: Divider(height: 1),
          ),
        ),
        if (orderedEntries.isNotEmpty)
          SliverReorderableList(
            itemCount: orderedEntries.length,
            proxyDecorator: (child, index, animation) => Material(
              elevation: 4,
              color: theme.scaffoldBackgroundColor,
              borderRadius: BorderRadius.circular(6),
              child: child,
            ),
            onReorderItem: (oldIndex, newIndex) => ref
                .read(todoProvider.notifier)
                .reorderTopLevelEntries(orderedEntries, oldIndex, newIndex),
            itemBuilder: (context, index) {
              final entry = orderedEntries[index];
              return switch (entry) {
                HomeListEntry(:final list) =>
                  ReorderableDelayedDragStartListener(
                    key: ValueKey(entry.stableKey),
                    index: index,
                    child: HomeListTile(
                      title: list.title,
                      emoji: list.emoji,
                      icon: iconForSmartList(list.smartType),
                      iconColor: TodoColors.listAccentFor(
                        list,
                        brightness: theme.brightness,
                      ),
                      count: activeCounts[list.id] ?? 0,
                      isSelected: isSidebar && selectedListId == list.id,
                      onTap: () => onSelectList(list),
                    ),
                  ),
                HomeGroupEntry(:final group, lists: final memberLists) =>
                  HomeGroupEntryTile(
                    key: ValueKey(entry.stableKey),
                    index: index,
                    group: group,
                    memberLists: memberLists,
                    orderedCustomLists: orderedCustomLists,
                    selectedListId: selectedListId,
                    activeCounts: activeCounts,
                    isSidebar: isSidebar,
                    onToggleExpanded: () => ref
                        .read(todoProvider.notifier)
                        .toggleGroupExpanded(group.id),
                    onSetGroupLists: (ids) => ref
                        .read(todoProvider.notifier)
                        .setGroupLists(group.id, ids),
                    onRenameGroup: (title) => ref
                        .read(todoProvider.notifier)
                        .renameGroup(group.id, title),
                    onDeleteGroup: () =>
                        ref.read(todoProvider.notifier).deleteGroup(group.id),
                    onReorderGroupLists: (o, n) => ref
                        .read(todoProvider.notifier)
                        .reorderGroupLists(group.id, memberLists, o, n),
                    onSelectList: onSelectList,
                  ),
              };
            },
          ),
        const SliverToBoxAdapter(child: SizedBox(height: 8)),
      ],
    );
  }
}

/// Bottom "New list" and "New group" action bar in [HomeViewScreen].
class const HomeBottomActionBar({
  super.key,
  required final bool hidden,
  required final VoidCallback onCreateList,
  required final VoidCallback onCreateGroup,
}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final iconColor = TodoColors.homeViewIconColor(theme.brightness);

    return AnimatedSize(
      duration: const Duration(milliseconds: 200),
      curve: Curves.easeOutCubic,
      child: hidden
          ? const SizedBox(width: double.infinity)
          : ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Row(
                children: [
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 1,
                      ),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(6),
                        onTap: onCreateList,
                        child: Container(
                          constraints: const BoxConstraints(minHeight: 46),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 10,
                          ),
                          child: Row(
                            children: [
                              Icon(Icons.add, size: 22, color: iconColor),
                              const SizedBox(width: 16),
                              Expanded(
                                child: Text(
                                  l10n.newList,
                                  style: theme.textTheme.bodyLarge?.copyWith(
                                    fontSize: 15,
                                    color: iconColor,
                                  ),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: onCreateGroup,
                    icon: Icon(
                      Icons.create_new_folder_outlined,
                      color: iconColor,
                    ),
                    tooltip: l10n.newGroup,
                  ),
                ],
              ),
            ),
    );
  }
}
