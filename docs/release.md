# Release

```bash
dart run tool/release.dart 1.1.0
```

Updates `pubspec.yaml` (`1.0.0+0` -> `1.1.0+1`) and creates the `arm64-v8a`
changelog stub under `metadata/<locale>/changelogs/` for F-Droid, named after
its versionCode (`2000 + build`: 2001).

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
dart run tool/release.dart --tag   # commit + tag v1.1.0
git push --follow-tags origin HEAD # push commit and tag
```

`--tag` stages only `pubspec.yaml` and the changelogs; it refuses unrelated
staged changes or an existing tag. `--dry-run` previews.
