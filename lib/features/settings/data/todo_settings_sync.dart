import 'package:collection/collection.dart';

import 'package:yata/shared/models/todo_list.dart';
import 'package:yata/features/sync/data/microsoft/todo_wire_codecs.dart';
import 'package:yata/features/settings/data/todo_settings_specs.dart';
import 'package:yata/features/settings/data/todo_settings_store.dart';
import 'package:yata/shared/models/todo_settings_state.dart';
import 'package:yata/shared/models/todo_state.dart';

class SmartListSettingKeys {
  const SmartListSettingKeys({
    this.showCompletedKey,
    this.themeColorKey,
    this.sortTypeKey,
    this.sortAscKey,
  });

  final String? showCompletedKey;
  final String? themeColorKey;
  final String? sortTypeKey;
  final String? sortAscKey;
}

const Map<String, SmartListSettingKeys> smartListSettingKeyMap = {
  'my_day': SmartListSettingKeys(
    showCompletedKey: TodoSettingKeys.myDayShowCompletedTasks,
    themeColorKey: TodoSettingKeys.myDayThemeColor,
    sortTypeKey: TodoSettingKeys.myDaySortType,
    sortAscKey: TodoSettingKeys.myDaySortAscending,
  ),
  'important': SmartListSettingKeys(
    showCompletedKey: TodoSettingKeys.smartListStarredShowCompletedTasks,
    themeColorKey: TodoSettingKeys.smartListStarredThemeColor,
    sortTypeKey: TodoSettingKeys.smartListStarredSortType,
    sortAscKey: TodoSettingKeys.smartListStarredSortAscending,
  ),
  'planned': SmartListSettingKeys(
    showCompletedKey: TodoSettingKeys.plannedShowCompletedTasks,
    themeColorKey: TodoSettingKeys.plannedThemeColor,
  ),
  'all': SmartListSettingKeys(
    themeColorKey: TodoSettingKeys.smartListAllThemeColor,
    sortTypeKey: TodoSettingKeys.smartListAllSortType,
    sortAscKey: TodoSettingKeys.smartListAllSortAscending,
  ),
  'completed': SmartListSettingKeys(
    themeColorKey: TodoSettingKeys.smartListCompletedThemeColor,
    sortTypeKey: TodoSettingKeys.smartListCompletedSortType,
    sortAscKey: TodoSettingKeys.smartListCompletedSortAscending,
  ),
};

Set<String> smartListChangedSettingKeys(TodoList prev, TodoList next) {
  final mapping = smartListSettingKeyMap[next.id];
  if (mapping == null) return const {};
  return {
    if (mapping.showCompletedKey != null &&
        prev.showCompleted != next.showCompleted)
      mapping.showCompletedKey!,
    if (mapping.themeColorKey != null &&
        (prev.themeColor != next.themeColor ||
            prev.themePhoto != next.themePhoto))
      mapping.themeColorKey!,
    if (mapping.sortTypeKey != null && prev.sortOption != next.sortOption)
      mapping.sortTypeKey!,
    if (mapping.sortAscKey != null && prev.sortAscending != next.sortAscending)
      mapping.sortAscKey!,
  };
}

Set<String> detectGlobalSettingChanges(
  TodoSettingsState prev,
  TodoSettingsState next,
) => {
  for (final spec in syncedTodoSettingSpecs)
    if (spec.hasChanged(prev, next)) spec.wireKey!,
};

/// Decodes and applies raw Substrate `/settings` wire key/value entries
/// directly into [currentSettings] and [lists], skipping any locally dirty keys.
({
  TodoSettingsState settings,
  List<TodoList> lists,
  List<Future<void>> persistFutures,
  Set<String> updatedShowCompletedSmartListIds,
})
applyRemoteSettingsWire({
  required TodoSettingsStore settings,
  required TodoSettingsState currentSettings,
  required Map<String, String> remoteSettings,
  required List<TodoList> lists,
  required Set<String> dirtySettings,
}) {
  String? wireVal(String? key) =>
      (key == null || dirtySettings.contains(key)) ? null : remoteSettings[key];

  final persistFutures = <Future<void>>[];
  var next = currentSettings;
  for (final spec in syncedTodoSettingSpecs) {
    next = spec.applyWire(
      state: next,
      raw: wireVal(spec.wireKey),
      persist: settings.persistSetting,
      persistFutures: persistFutures,
    );
  }

  final updatedShowCompletedSmartListIds = <String>{};
  var anyListChanged = false;
  final updatedLists = <TodoList>[];
  for (final list in lists) {
    final mapping = smartListSettingKeyMap[list.id];
    if (mapping == null) {
      updatedLists.add(list);
      continue;
    }
    var updated = list;
    final showRaw = wireVal(mapping.showCompletedKey);
    if (showRaw != null) {
      final show = parseWireBoolOrNull(showRaw);
      if (show != null) {
        updatedShowCompletedSmartListIds.add(list.id);
        updated = updated.copyWith(showCompleted: show);
      }
    }
    final themeRaw = wireVal(mapping.themeColorKey);
    if (themeRaw != null && themeRaw.trim().isNotEmpty) {
      final decoded = decodeThemeColor(
        themeRaw,
        fallbackColor: updated.themeColor,
      );
      final themeChanged =
          decoded.themeColor != updated.themeColor ||
          decoded.themePhoto != updated.themePhoto;
      updated = updated.copyWith(
        themeColor: decoded.themeColor,
        themePhoto: decoded.themePhoto,
        customBackgroundPath: themeChanged
            ? null
            : updated.customBackgroundPath,
      );
    }
    final sortRaw = wireVal(mapping.sortTypeKey);
    if (sortRaw != null) {
      updated = updated.copyWith(sortOption: decodeSortType(sortRaw));
    }
    final ascRaw = wireVal(mapping.sortAscKey);
    if (ascRaw != null) {
      final asc = parseWireBoolOrNull(ascRaw);
      if (asc != null) {
        updated = updated.copyWith(sortAscending: asc);
      }
    }
    anyListChanged |= !identical(updated, list);
    updatedLists.add(updated);
  }

  return (
    settings: next,
    lists: anyListChanged ? updatedLists : lists,
    persistFutures: persistFutures,
    updatedShowCompletedSmartListIds: updatedShowCompletedSmartListIds,
  );
}

/// Encodes local [settings] / [state] field corresponding to Substrate setting [key].
String? extractSettingValueForKey(
  TodoState state,
  String key, {
  TodoSettingsState settings = const TodoSettingsState(),
}) {
  final globalSpec = todoSettingSpecByWireKey[key];
  if (globalSpec != null) {
    return globalSpec.encodeState(settings);
  }

  for (final entry in smartListSettingKeyMap.entries) {
    final list = state.lists.firstWhereOrNull((l) => l.id == entry.key);
    if (list == null) continue;
    final mapping = entry.value;
    if (key == mapping.showCompletedKey) {
      return encodeBoolSetting(list.showCompleted);
    }
    if (key == mapping.themeColorKey) {
      return encodeThemeColor(list.themeColor, list.themePhoto);
    }
    if (key == mapping.sortTypeKey) {
      return encodeIntSetting(encodeSortType(list.sortOption));
    }
    if (key == mapping.sortAscKey) {
      return encodeBoolSetting(list.sortAscending);
    }
  }
  return null;
}

bool isSyncableFolderList(TodoList list) =>
    !list.isSmartList || list.smartType == SmartListType.tasks;

/// Recomputes per-list completed-section expansion from synced folder and smart-list settings.
({Map<String, bool> expanded, bool changed}) recomputeCompletedExpandedByList({
  required Map<String, bool> currentExpanded,
  required List<TodoList> lists,
  Set<String> dirtyListIds = const {},
  Set<String> updatedShowCompletedSmartListIds = const {},
  bool includeSyncableFolders = true,
}) {
  final nextExpanded = Map<String, bool>.from(currentExpanded);
  var changed = false;
  for (final list in lists) {
    if (list.smartType == SmartListType.all ||
        list.smartType == SmartListType.completed ||
        list.smartType == SmartListType.important) {
      continue;
    }
    if (isSyncableFolderList(list)) {
      if (includeSyncableFolders &&
          list.remoteId != null &&
          !dirtyListIds.contains(list.id) &&
          nextExpanded[list.id] != list.showCompleted) {
        nextExpanded[list.id] = list.showCompleted;
        changed = true;
      }
    } else if (updatedShowCompletedSmartListIds.contains(list.id) &&
        nextExpanded[list.id] != list.showCompleted) {
      nextExpanded[list.id] = list.showCompleted;
      changed = true;
    }
  }
  return (expanded: nextExpanded, changed: changed);
}
