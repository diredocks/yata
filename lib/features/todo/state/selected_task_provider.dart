import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import 'package:yata/shared/models/task_item.dart';
import 'package:yata/features/accounts/state/account_provider.dart';

part 'selected_task_provider.g.dart';

@Riverpod(keepAlive: true)
class SelectedTaskIdNotifier() extends _$SelectedTaskIdNotifier {
  @override
  String? build() {
    ref.watch(accountProvider.select((s) => s.activeAccountId));
    return null;
  }

  void select(String? taskId) {
    if (state == taskId) return;
    state = taskId;
  }

  void clear() {
    if (state != null) {
      state = null;
    }
  }

  void clearIfContained(Set<String> taskIds) {
    if (state != null && taskIds.contains(state)) {
      state = null;
    }
  }

  void clearIfMissingFrom(List<TaskItem> tasks) {
    final current = state;
    if (current != null && !tasks.any((t) => t.id == current)) {
      state = null;
    }
  }
}
