import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import 'package:yata/features/accounts/state/account_provider.dart';

part 'outbox_mutation_version_provider.g.dart';

@Riverpod(keepAlive: true)
class OutboxMutationVersionNotifier() extends _$OutboxMutationVersionNotifier {
  @override
  int build() {
    ref.watch(accountProvider.select((s) => s.activeAccountId));
    return 0;
  }

  void bump() => state = state + 1;
}
