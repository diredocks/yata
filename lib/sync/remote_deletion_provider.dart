import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:freezed_annotation/freezed_annotation.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../data/account/account_provider.dart';

part 'remote_deletion_provider.freezed.dart';
part 'remote_deletion_provider.g.dart';

/// Entities that the sync layer dropped from local state because another
/// device (or a server-side prune / delete-wins conflict) removed them.
/// Local user deletions never reach this provider.
@freezed
abstract class RemoteDeletionState with _$RemoteDeletionState {
  const RemoteDeletionState._();

  const factory RemoteDeletionState({
    @Default(0) int sequence,
    @Default(<String>{}) Set<String> latestTaskIds,
    @Default(<String>{}) Set<String> latestListIds,
    @Default(<String>{}) Set<String> removedTaskIds,
    @Default(<String>{}) Set<String> removedListIds,
  }) = _RemoteDeletionState;

  bool wasTaskRemoved(String taskId) => removedTaskIds.contains(taskId);

  bool wasListRemoved(String listId) => removedListIds.contains(listId);
}

@Riverpod(keepAlive: true)
class RemoteDeletionNotifier extends _$RemoteDeletionNotifier {
  @override
  RemoteDeletionState build() {
    ref.watch(accountProvider.select((s) => s.activeAccountId));
    return const RemoteDeletionState();
  }

  void publish({
    Set<String> taskIds = const <String>{},
    Set<String> listIds = const <String>{},
  }) {
    if (taskIds.isEmpty && listIds.isEmpty) return;
    state = state.copyWith(
      sequence: state.sequence + 1,
      latestTaskIds: Set<String>.unmodifiable(taskIds),
      latestListIds: Set<String>.unmodifiable(listIds),
      removedTaskIds: Set<String>.unmodifiable({
        ...state.removedTaskIds,
        ...taskIds,
      }),
      removedListIds: Set<String>.unmodifiable({
        ...state.removedListIds,
        ...listIds,
      }),
    );
  }

  void forgetTask(String taskId) {
    if (!state.removedTaskIds.contains(taskId)) return;
    state = state.copyWith(
      removedTaskIds: Set<String>.unmodifiable(
        state.removedTaskIds.where((id) => id != taskId),
      ),
    );
  }
}
