import 'package:collection/collection.dart';
import 'package:freezed_annotation/freezed_annotation.dart';

import 'package:yata/shared/models/task_item.dart';
import 'package:yata/shared/models/todo_list.dart';

part 'todo_state.freezed.dart';

@freezed
abstract class TodoState with _$TodoState {
  const TodoState._();

  const factory TodoState({
    required List<TodoList> lists,
    required List<ListGroup> groups,
    required List<TaskItem> tasks,
    required String selectedListId,
    @Default(<String, bool>{}) Map<String, bool> completedExpandedByList,
  }) = _TodoState;

  bool isCompletedExpanded(String listId) {
    final explicit = completedExpandedByList[listId];
    if (explicit != null) return explicit;
    final list = lists.firstWhereOrNull((l) => l.id == listId);
    return list?.showCompleted ?? true;
  }

  TodoList get selectedList {
    return lists.firstWhere(
      (list) => list.id == selectedListId,
      orElse: () => lists.first,
    );
  }
}
