#!/usr/bin/env dart

// Release helper: bumps `pubspec.yaml`, creates `arm64-v8a` changelog stubs
// (`versionCode = 2000 + build`) for F-Droid, and commits/tags with `--tag`.
import 'dart:io';

const int _arm64Offset = 2000;
const String _changelogStub = 'TODO: Describe the changes in this release.\n';

final RegExp _pubspecVersion = RegExp(
  r'^[ \t]*version:[ \t]*([0-9]+\.[0-9]+\.[0-9]+(?:-[0-9A-Za-z.\-]+)?)'
  r'(?:\+([0-9]+))?[ \t]*(?:#.*)?$',
  multiLine: true,
);

final RegExp _argumentVersion = RegExp(
  r'^([0-9]+\.[0-9]+\.[0-9]+(?:-[0-9A-Za-z.\-]+)?)(?:\+([0-9]+))?$',
);

void main(List<String> args) {
  exitCode = _run(args);
}

int _run(List<String> args) {
  var dryRun = false;
  var tagMode = false;
  String? versionArg;

  for (final arg in args) {
    switch (arg) {
      case '-h' || '--help':
        _usage();
        return 0;
      case '--dry-run':
        dryRun = true;
      case '--tag':
        tagMode = true;
      default:
        if (arg.startsWith('-')) return _fail('Unknown option: $arg');
        if (versionArg != null) return _fail('Unexpected argument: $arg');
        versionArg = arg;
    }
  }

  final pubspecFile = File('pubspec.yaml');
  if (!pubspecFile.existsSync()) {
    return _fail('pubspec.yaml not found; run this from the repository root');
  }
  final pubspec = pubspecFile.readAsStringSync();
  final current = _pubspecVersion.allMatches(pubspec).firstOrNull;
  if (current == null) {
    return _fail(
      'Could not find a "version: <name>+<build>" line in pubspec.yaml',
    );
  }
  final name = current[1]!;
  final build = int.parse(current[2] ?? '0');
  final locales = _locales();

  if (tagMode) {
    if (versionArg != null) {
      return _fail(
        '--tag uses the version already in pubspec.yaml; drop \'$versionArg\'',
      );
    }
    return _tag(name: name, build: build, locales: locales, dryRun: dryRun);
  }

  if (versionArg == null) {
    _usage();
    return 1;
  }
  final target = _argumentVersion.firstMatch(versionArg);
  if (target == null) {
    return _fail(
      "Expected '<name>[+<build>]' such as 1.1.0 or 1.1.0+2, got '$versionArg'",
    );
  }
  final newName = target[1]!;
  final newBuild = target[2] == null ? build + 1 : int.parse(target[2]!);
  if (newBuild <= build) {
    return _fail(
      'versionCode must increase: pubspec has +$build, requested +$newBuild. '
      'Pass a higher build number, e.g. $newName+${build + 1}.',
    );
  }

  final tagError = _checkTagAvailable('v$newName');
  if (tagError != null) {
    return _fail('$tagError; bump the version name instead (e.g. next patch)');
  }

  if (locales.isEmpty) {
    stdout.writeln(
      'warning: metadata/ has no locale directories; skipping changelogs',
    );
  }

  final versionCode = _arm64Offset + newBuild;
  _write(
    'pubspec.yaml',
    pubspec.replaceFirst(current[0]!, 'version: $newName+$newBuild'),
    dryRun: dryRun,
  );

  for (final locale in locales) {
    final path = 'metadata/$locale/changelogs/$versionCode.txt';
    if (File(path).existsSync()) {
      stdout.writeln('skipped  $path (exists)');
      continue;
    }
    _write(path, _changelogStub, dryRun: dryRun);
  }

  stdout.writeln('');
  stdout.writeln(
    '${dryRun ? 'would set' : 'version'}: $name+$build -> $newName+$newBuild '
    '(arm64-v8a versionCode $versionCode)',
  );
  if (locales.isNotEmpty) {
    stdout.writeln('');
    stdout.writeln('Edit the changelog stubs, then:');
    stdout.writeln('  flutter build apk --split-per-abi');
    stdout.writeln('  dart run tool/release.dart --tag');
  }
  return 0;
}

int _tag({
  required String name,
  required int build,
  required List<String> locales,
  required bool dryRun,
}) {
  final tag = 'v$name';

  if (locales.isEmpty) {
    return _fail('metadata/ has no locale directories; nothing to tag');
  }

  final versionCode = _arm64Offset + build;
  final files = <String>['pubspec.yaml'];
  final missing = <String>[];
  for (final locale in locales) {
    final path = 'metadata/$locale/changelogs/$versionCode.txt';
    if (File(path).existsSync()) {
      files.add(path);
    } else {
      missing.add(path);
    }
  }
  if (missing.isNotEmpty) {
    return _fail(
      'Missing changelog file(s):\n  ${missing.join('\n  ')}\n'
      'Run `dart run tool/release.dart $name` first.',
    );
  }

  for (final path in files.skip(1)) {
    if (File(path).readAsStringSync().contains('TODO')) {
      stdout.writeln('warning: $path still contains a TODO stub');
    }
  }

  if (!dryRun) {
    if (_git(['rev-parse', '--is-inside-work-tree']).exitCode != 0) {
      return _fail('not a git repository');
    }
    final tagError = _checkTagAvailable(tag);
    if (tagError != null) return _fail(tagError);
    final staged = _git(['diff', '--cached', '--name-only']);
    final foreign = [
      for (final path in staged.output.split('\n'))
        if (path.isNotEmpty && !files.contains(path)) path,
    ];
    if (foreign.isNotEmpty) {
      return _fail(
        'index already has staged changes:\n  ${foreign.join('\n  ')}\n'
        'Commit or unstage them first.',
      );
    }
  }

  if (!_gitStep(['add', '--', ...files], dryRun: dryRun)) return 1;

  final commitNeeded =
      dryRun || _git(['diff', '--cached', '--quiet']).exitCode != 0;
  if (!commitNeeded) {
    stdout.writeln('nothing to commit for $name+$build; tagging HEAD');
  } else if (!_gitStep([
    'commit',
    '-m',
    'chore(release): $name+$build',
  ], dryRun: dryRun)) {
    return 1;
  }

  if (!_gitStep([
    'tag',
    '-a',
    tag,
    '-m',
    'Release $name ($name+$build)',
  ], dryRun: dryRun)) {
    return 1;
  }

  stdout.writeln('push with: git push --follow-tags origin HEAD');
  return 0;
}

List<String> _locales() {
  final metadata = Directory('metadata');
  if (!metadata.existsSync()) return const [];
  return [
    for (final entity in metadata.listSync())
      if (entity is Directory)
        entity.uri.pathSegments.where((segment) => segment.isNotEmpty).last,
  ];
}

void _write(String path, String content, {required bool dryRun}) {
  stdout.writeln('${dryRun ? 'would write' : 'wrote'}  $path');
  if (dryRun) return;
  final file = File(path);
  file.parent.createSync(recursive: true);
  file.writeAsStringSync(content);
}

String? _checkTagAvailable(String tag) {
  if (_git(['rev-parse', '--is-inside-work-tree']).exitCode != 0) {
    return null;
  }
  if (_git(['rev-parse', '-q', '--verify', 'refs/tags/$tag']).exitCode == 0) {
    return 'tag $tag already exists locally';
  }
  final hasOrigin = _git(['remote', 'get-url', 'origin']).exitCode == 0;
  if (!hasOrigin) return null;

  final remote = _git([
    'ls-remote',
    '--tags',
    '--exit-code',
    'origin',
    'refs/tags/$tag',
  ]);
  if (remote.exitCode == 0) return 'tag $tag already exists on origin';
  if (remote.exitCode != 2) {
    stderr.writeln('warning: could not check remote tags on origin');
  }
  return null;
}

({int exitCode, String output}) _git(List<String> args) {
  try {
    final result = Process.runSync('git', args);
    return (
      exitCode: result.exitCode,
      output: '${result.stdout}${result.stderr}'.trim(),
    );
  } on ProcessException catch (error) {
    return (exitCode: 127, output: error.message);
  }
}

bool _gitStep(List<String> args, {required bool dryRun}) {
  final command = 'git ${args.map(_quote).join(' ')}';
  if (dryRun) {
    stdout.writeln(command);
    return true;
  }
  final result = _git(args);
  if (result.exitCode != 0) {
    stderr.writeln('error: `$command` failed (exit ${result.exitCode})');
    if (result.output.isNotEmpty) stderr.writeln(result.output);
    return false;
  }
  stdout.writeln(command);
  return true;
}

String _quote(String arg) => RegExp(r'^[A-Za-z0-9_./+=@%,:-]+$').hasMatch(arg)
    ? arg
    : "'${arg.replaceAll("'", r"'\''")}'";

int _fail(String message) {
  stderr.writeln('error: $message');
  return 1;
}

void _usage() {
  stdout.writeln('''
Usage: dart run tool/release.dart <version> [--dry-run]
       dart run tool/release.dart --tag [--dry-run]

  <version>   Version name, optionally with a build number:
              `1.1.0` bumps the build number, `1.1.0+7` sets it.

Options:
  --tag       Commit pubspec.yaml + arm64-v8a changelogs and tag v<name>.
  --dry-run   Print what would change without writing files or running git.
  -h, --help  Show this help.
''');
}
