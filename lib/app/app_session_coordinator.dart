import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../features/accounts/data/account_provider.dart';
import '../features/tasks/state/todo_provider.dart';
import '../features/sync/state/sync_provider.dart';

part 'app_session_coordinator.g.dart';

/// Coordinates session-level side effects on account switches (clearing the
/// previous account's restored list route and kicking off sync).
@Riverpod(keepAlive: true)
class AppSessionCoordinatorNotifier extends _$AppSessionCoordinatorNotifier {
  @override
  void build() {
    ref.listen<String?>(accountProvider.select((s) => s.activeAccountId), (
      previous,
      next,
    ) {
      if (previous != null && next != null && previous != next) {
        ref.read(todoProvider.notifier).setLastEnteredListId(null);
      }
      if (previous != next) {
        ref
            .read(syncProvider.notifier)
            .syncOnSessionStart(accountChanged: true);
      }
    });
  }
}
