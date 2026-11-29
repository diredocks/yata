import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:yata/data/db/todo_database.dart';

void main() {
  group('TodoDatabase.resolveDatabaseDirectory', () {
    test('uses application support directory on desktop', () async {
      final supportDir = Directory('/tmp/yata_test_support');
      final docsDir = Directory('/tmp/yata_test_docs');

      final resolved = await TodoDatabase.resolveDatabaseDirectory(
        isDesktop: true,
        supportDirProvider: () async => supportDir,
        documentsDirProvider: () async => docsDir,
      );

      expect(resolved.path, supportDir.path);
    });

    test('uses application documents directory on non-desktop', () async {
      final supportDir = Directory('/tmp/yata_test_support');
      final docsDir = Directory('/tmp/yata_test_docs');

      final resolved = await TodoDatabase.resolveDatabaseDirectory(
        isDesktop: false,
        supportDirProvider: () async => supportDir,
        documentsDirProvider: () async => docsDir,
      );

      expect(resolved.path, docsDir.path);
    });
  });
}
