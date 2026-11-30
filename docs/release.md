# Release

```bash
dart run tool/release.dart 1.1.0
```

Updates `pubspec.yaml` (`1.0.0+1` -> `1.1.0+2`) and creates the changelog stubs
for all ABIs under `metadata/<locale>/changelogs/`, each named after the APK's
versionCode (`ABI x 1000 + build`: 1002, 2002, 4002).

## Changelogs

Replace the `TODO` line in each new file.

## Build

```bash
flutter analyze
flutter test
flutter build apk --split-per-abi
```

See [signing.md](signing.md) for signing.

## Tag

```bash
dart run tool/release.dart --tag   # commit + tag v1.1.0+2
git push --follow-tags origin HEAD # push commit and tag
```

`--tag` stages only `pubspec.yaml` and the changelogs; it refuses unrelated
staged changes or an existing tag. `--dry-run` previews.
