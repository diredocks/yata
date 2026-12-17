import 'package:collection/collection.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import 'package:yata/features/todo/state/todo_provider.dart';
import 'package:yata/shared/models/task_item.dart';

part 'search_providers.g.dart';

@riverpod
List<TaskItem> searchTasks(
  Ref ref, {
  required String query,
  bool showCompleted = true,
}) {
  final trimmed = query.trim().toLowerCase();
  if (trimmed.isEmpty) return const [];
  final tokens = trimmed.split(RegExp(r'\s+'));

  bool matchesAll(String text) {
    final lower = text.toLowerCase();
    return tokens.every(lower.contains);
  }

  final tasks = ref.watch(todoProvider.select((s) => s.tasks));
  final matched = <(TaskItem, DateTime)>[];
  for (final task in tasks) {
    if (!showCompleted && task.isCompleted) continue;
    final titleMatch = matchesAll(task.title);
    final stepMatch = task.steps.any(
      (s) => (showCompleted || !s.isCompleted) && matchesAll(s.title),
    );
    final noteMatch = matchesAll(task.note);
    if (titleMatch || stepMatch || noteMatch) {
      final sortTime = (titleMatch || stepMatch)
          ? task.createdAt
          : (task.noteUpdatedAt ?? task.createdAt);
      matched.add((task, sortTime));
    }
  }
  return matched
      .sortedByCompare((item) => item.$2, (a, b) => b.compareTo(a))
      .map((item) => item.$1)
      .toList();
}
