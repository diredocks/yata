import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'package:yata/l10n/app_localizations.dart';
import 'package:yata/shared/models/todo_list.dart';
import 'package:yata/shared/theme/todo_theme.dart';
import 'package:yata/features/todo/presentation/list/tasks_view_bars.dart';
import 'package:yata/features/todo/presentation/list/tasks_view_widgets.dart';

/// Scrollable body of [TasksViewScreen] combining the collapsing header,
/// task slivers, ruled lines, scroll shadow, and optional pull-to-refresh.
class const TasksViewScrollBody({
  super.key,
  required final AppLocalizations l10n,
  required final PlannedDueDateFilter plannedDueDateFilter,
  required final TodoList currentList,
  required final String listTitle,
  required final String? subtitle,
  required final Color headerFg,
  required final Color backgroundColor,
  required final Color accentColor,
  required final int activeTasksCount,
  required final bool showShortcut,
  required final bool isShortcutPinned,
  required final bool showPrint,
  required final bool isDark,
  required final bool isMicrosoft,
  required final TasksViewMode mode,
  required final double scrollOffset,
  required final ScrollController scrollController,
  required final GlobalKey<NestedScrollViewState> nestedScrollKey,
  required final SystemUiOverlayStyle overlayStyle,
  required final bool hasBackButton,
  required final List<Widget> taskSlivers,
  final bool showEmptyState = false,
  required final VoidCallback? onBackPressed,
  required final VoidCallback onScrollToTop,
  required final void Function(ListMenuAction action) onSelectMenuAction,
  required final VoidCallback onToggleSortDirection,
  required final VoidCallback onClearSort,
  required final VoidCallback onOpenPlannedFilter,
  required final ValueChanged<double> onScrollOffsetChanged,
  required final ValueChanged<double> onScrollEnd,
  required final ValueChanged<double> onPointerDown,
  required final void Function(double pointerY, double visibleTop)
  onPointerMove,
  required final VoidCallback onPointerEnd,
  required final Future<void> Function() onRefresh,
}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final scrollBehavior = ScrollConfiguration.of(context);
    final topPadding = MediaQuery.paddingOf(context).top;
    final physics = isMicrosoft ? const AlwaysScrollableScrollPhysics() : null;

    final nestedScroll = NotificationListener<ScrollNotification>(
      onNotification: (notification) => _handleScrollNotification(notification),
      child: ScrollConfiguration(
        behavior: scrollBehavior.copyWith(overscroll: false),
        child: NestedScrollView(
          key: nestedScrollKey,
          controller: scrollController,
          physics: physics,
          headerSliverBuilder: (headerContext, _) => [
            _buildHeaderSliver(headerContext),
          ],
          body: Builder(
            builder: (bodyContext) =>
                _buildInnerScrollView(bodyContext, scrollBehavior, physics),
          ),
        ),
      ),
    );

    final scrollWithShadow = Stack(
      children: [
        nestedScroll,
        TasksScrollShadow(
          subtitle: subtitle,
          scrollOffset: scrollOffset,
          visible: mode == TasksViewMode.browsing,
        ),
      ],
    );

    if (!isMicrosoft || mode == TasksViewMode.reordering) {
      return scrollWithShadow;
    }

    return _EdgeSafeRefreshIndicator(
      edgeOffset: topPadding,
      notificationPredicate: _refreshNotificationPredicate,
      onRefresh: onRefresh,
      color: accentColor,
      backgroundColor: TodoColors.primaryBackground(
        Theme.of(context).brightness,
      ),
      child: scrollWithShadow,
    );
  }

  bool _handleScrollNotification(ScrollNotification notification) {
    if (notification.depth != 0) return false;
    final offset = notification.metrics.pixels;
    if ((offset - scrollOffset).abs() > 0.5) {
      onScrollOffsetChanged(offset);
    }
    if (notification is ScrollEndNotification) {
      final collapseDelta = (subtitle != null ? 144.0 : 116.0) - kToolbarHeight;
      onScrollEnd(collapseDelta);
    }
    return false;
  }

  bool _refreshNotificationPredicate(ScrollNotification notification) {
    if (notification.depth > 1) return false;
    // Ignore outer header expand/collapse scroll updates so pulling down while
    // the header is collapsed expands the header first before triggering refresh.
    if (notification is ScrollUpdateNotification &&
        notification.depth == 0 &&
        notification.metrics.pixels >= 0) {
      return false;
    }
    return true;
  }

  Widget _buildHeaderSliver(BuildContext headerContext) {
    return SliverOverlapAbsorber(
      handle: NestedScrollView.sliverOverlapAbsorberHandleFor(headerContext),
      sliver: mode == TasksViewMode.browsing
          ? TasksSliverAppBar(
              l10n: l10n,
              currentList: currentList,
              listTitle: listTitle,
              subtitle: subtitle,
              headerFg: headerFg,
              backgroundColor: backgroundColor,
              activeTasksCount: activeTasksCount,
              showShortcut: showShortcut,
              isShortcutPinned: isShortcutPinned,
              showPrint: showPrint,
              isDark: isDark,
              overlayStyle: overlayStyle,
              onBackPressed: onBackPressed,
              onScrollToTop: onScrollToTop,
              onSelectMenuAction: onSelectMenuAction,
            )
          : TasksCollapsedHeaderSliver(
              listTitle: listTitle,
              subtitle: subtitle,
              headerFg: headerFg,
              hasBackButton: hasBackButton,
            ),
    );
  }

  Widget _buildInnerScrollView(
    BuildContext bodyContext,
    ScrollBehavior scrollBehavior,
    ScrollPhysics? physics,
  ) {
    final topPadding = MediaQuery.paddingOf(bodyContext).top;
    final collapsedHeight = kToolbarHeight + topPadding;
    final expandedHeight = (subtitle != null ? 144.0 : 116.0) + topPadding;
    final visibleTop = mode == TasksViewMode.browsing
        ? (expandedHeight - scrollOffset).clamp(collapsedHeight, expandedHeight)
        : collapsedHeight;

    final showSortBanner =
        currentList.sortOption != TaskSortOption.defaultOrder &&
        mode != TasksViewMode.reordering;
    final showPlannedFilterBanner =
        currentList.smartType == SmartListType.planned &&
        mode == TasksViewMode.browsing;

    return ScrollConfiguration(
      behavior: scrollBehavior,
      child: Listener(
        onPointerDown: (event) => onPointerDown(event.position.dy),
        onPointerMove: (event) => onPointerMove(event.position.dy, visibleTop),
        onPointerUp: (_) => onPointerEnd(),
        onPointerCancel: (_) => onPointerEnd(),
        child: CustomScrollView(
          physics: physics,
          slivers: [
            SliverOverlapInjector(
              handle: NestedScrollView.sliverOverlapAbsorberHandleFor(
                bodyContext,
              ),
            ),
            if (showSortBanner)
              TasksSortBanner(
                l10n: l10n,
                currentList: currentList,
                headerFg: headerFg,
                onToggleSortDirection: onToggleSortDirection,
                onClearSort: onClearSort,
              ),
            if (showPlannedFilterBanner)
              TasksPlannedFilterBanner(
                l10n: l10n,
                currentList: currentList,
                currentFilter: plannedDueDateFilter,
                headerFg: headerFg,
                onTap: onOpenPlannedFilter,
              ),
            ...taskSlivers,
            if (!showEmptyState) TasksRuledLinesSliver(isDark: isDark),
          ],
        ),
      ),
    );
  }
}

/// Wraps [RefreshIndicator] so drags starting in the left/right screen edge
/// zones (e.g. mobile side-swipe back gestures with slight downward motion)
/// do not pull out the refresh indicator.
class const _EdgeSafeRefreshIndicator({
  required final double edgeOffset,
  required final ScrollNotificationPredicate notificationPredicate,
  required final RefreshCallback onRefresh,
  required final Color color,
  required final Color backgroundColor,
  required final Widget child,
}) extends StatefulWidget {
  @override
  State<_EdgeSafeRefreshIndicator> createState() =>
      _EdgeSafeRefreshIndicatorState();
}

class _EdgeSafeRefreshIndicatorState()
    extends State<_EdgeSafeRefreshIndicator> {
  final Set<int> _edgePointers = <int>{};

  @override
  Widget build(BuildContext context) {
    return RefreshIndicator(
      edgeOffset: widget.edgeOffset,
      notificationPredicate: (notification) =>
          _edgePointers.isEmpty && widget.notificationPredicate(notification),
      onRefresh: widget.onRefresh,
      color: widget.color,
      backgroundColor: widget.backgroundColor,
      child: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: (event) {
          if (isInScreenEdgeZone(context, event.position.dx)) {
            _edgePointers.add(event.pointer);
          }
        },
        onPointerUp: (event) => _edgePointers.remove(event.pointer),
        onPointerCancel: (event) => _edgePointers.remove(event.pointer),
        child: widget.child,
      ),
    );
  }
}
