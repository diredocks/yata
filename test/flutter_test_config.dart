import 'dart:async';

import 'package:drift/drift.dart';
import 'package:logging/logging.dart';

Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  // Keep the test runner output clean; logger-specific tests restore/re-enable
  // the level while asserting log record behavior.
  Logger.root.level = Level.OFF;
  await testMain();
}
