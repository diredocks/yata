import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

final RegExp _directivePattern = RegExp(
  r'''^\s*(?:import|export)\s+['"]([^'"]+)['"]''',
  multiLine: true,
);

List<File> _collectNonGeneratedLibFiles() {
  final libDir = Directory('lib');
  if (!libDir.existsSync()) {
    fail('Expected lib/ directory at ${libDir.absolute.path}');
  }

  final files = <File>[];
  for (final entity in libDir.listSync(recursive: true)) {
    if (entity is! File) continue;
    final path = entity.path.replaceAll('\\', '/');
    if (!path.endsWith('.dart')) continue;
    if (path.startsWith('lib/l10n/')) continue;
    if (path.endsWith('.g.dart') || path.endsWith('.freezed.dart')) continue;
    files.add(entity);
  }
  files.sort((a, b) => a.path.compareTo(b.path));
  return files;
}

List<String> _extractDirectives(File file) {
  final content = file.readAsStringSync();
  return [
    for (final match in _directivePattern.allMatches(content)) match.group(1)!,
  ];
}

({String feature, String layer})? _featureAndLayer(String libRelativePath) {
  final parts = libRelativePath.split('/');
  if (parts.length >= 3 && parts[0] == 'features') {
    return (feature: parts[1], layer: parts[2]);
  }
  return null;
}

void main() {
  group('Module & layer boundaries', () {
    final files = _collectNonGeneratedLibFiles();

    test('lib/ uses package:yata/... imports and exports exclusively', () {
      final violations = <String>[];
      for (final file in files) {
        final rel = file.path.replaceAll('\\', '/');
        for (final uri in _extractDirectives(file)) {
          if (uri.startsWith('dart:') || uri.startsWith('package:')) continue;
          violations.add('$rel -> $uri');
        }
      }
      expect(violations, isEmpty, reason: violations.join('\n'));
    });

    test('core/ does not depend on shared/, features/, app/, or l10n/', () {
      final violations = <String>[];
      for (final file in files) {
        final rel = file.path
            .replaceAll('\\', '/')
            .substring('lib/'.length);
        if (!rel.startsWith('core/')) continue;
        for (final uri in _extractDirectives(file)) {
          if (!uri.startsWith('package:yata/')) continue;
          final target = uri.substring('package:yata/'.length);
          if (!target.startsWith('core/')) {
            violations.add('lib/$rel -> $uri');
          }
        }
      }
      expect(violations, isEmpty, reason: violations.join('\n'));
    });

    test('shared/ does not depend on features/ or app/', () {
      final violations = <String>[];
      for (final file in files) {
        final rel = file.path
            .replaceAll('\\', '/')
            .substring('lib/'.length);
        if (!rel.startsWith('shared/')) continue;
        for (final uri in _extractDirectives(file)) {
          if (!uri.startsWith('package:yata/')) continue;
          final target = uri.substring('package:yata/'.length);
          if (target.startsWith('features/') || target.startsWith('app/')) {
            violations.add('lib/$rel -> $uri');
          }
        }
      }
      expect(violations, isEmpty, reason: violations.join('\n'));
    });

    test('shared/models/ stays pure without shared/data, theme, ui, features, or app', () {
      final violations = <String>[];
      for (final file in files) {
        final rel = file.path
            .replaceAll('\\', '/')
            .substring('lib/'.length);
        if (!rel.startsWith('shared/models/')) continue;
        for (final uri in _extractDirectives(file)) {
          if (!uri.startsWith('package:yata/')) continue;
          final target = uri.substring('package:yata/'.length);
          if (target.startsWith('shared/data/') ||
              target.startsWith('shared/theme/') ||
              target.startsWith('shared/ui/') ||
              target.startsWith('features/') ||
              target.startsWith('app/')) {
            violations.add('lib/$rel -> $uri');
          }
        }
      }
      expect(violations, isEmpty, reason: violations.join('\n'));
    });

    test('feature top-level layers are strictly data, state, or presentation', () {
      const allowedLayers = {'data', 'state', 'presentation'};
      final featuresDir = Directory('lib/features');
      final violations = <String>[];
      for (final featureEntity in featuresDir.listSync()) {
        if (featureEntity is! Directory) {
          violations.add('Unexpected file in lib/features/: ${featureEntity.path}');
          continue;
        }
        for (final child in featureEntity.listSync()) {
          final name = child.path.replaceAll('\\', '/').split('/').last;
          if (child is! Directory || !allowedLayers.contains(name)) {
            violations.add('Invalid layer entry: ${child.path}');
          }
        }
      }
      expect(violations, isEmpty, reason: violations.join('\n'));
    });

    test('layers flow unidirectionally (presentation -> state -> data)', () {
      final violations = <String>[];
      for (final file in files) {
        final rel = file.path
            .replaceAll('\\', '/')
            .substring('lib/'.length);
        final src = _featureAndLayer(rel);
        if (src == null) continue;

        for (final uri in _extractDirectives(file)) {
          if (!uri.startsWith('package:yata/')) continue;
          final target = uri.substring('package:yata/'.length);
          final dst = _featureAndLayer(target);
          if (dst == null) continue;

          if (src.layer == 'data' &&
              (dst.layer == 'state' || dst.layer == 'presentation')) {
            violations.add('lib/$rel -> $uri');
          } else if (src.layer == 'state' && dst.layer == 'presentation') {
            violations.add('lib/$rel -> $uri');
          }
        }
      }
      expect(violations, isEmpty, reason: violations.join('\n'));
    });

    test('accounts feature does not depend on any other feature', () {
      final violations = <String>[];
      for (final file in files) {
        final rel = file.path
            .replaceAll('\\', '/')
            .substring('lib/'.length);
        if (!rel.startsWith('features/accounts/')) continue;
        for (final uri in _extractDirectives(file)) {
          if (!uri.startsWith('package:yata/')) continue;
          final target = uri.substring('package:yata/'.length);
          if (target.startsWith('features/') &&
              !target.startsWith('features/accounts/')) {
            violations.add('lib/$rel -> $uri');
          }
        }
      }
      expect(violations, isEmpty, reason: violations.join('\n'));
    });
  });
}
