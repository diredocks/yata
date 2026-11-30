# Development

## Codegen

Run manually after editing `.arb` or `@freezed` / `@JsonSerializable` / `@DriftDatabase` files, and build the rich-text editor from `editor_web/` before running or packaging:

```bash
flutter gen-l10n
flutter pub run build_runner build
npm --prefix editor_web ci
npm --prefix editor_web run build
```

## Build

```bash
flutter analyze
flutter test
dart format lib test
npm --prefix editor_web run build
```

## Release

See [release.md](release.md).

## Storage

- **Drift (SQLite)**: Lists, groups, tasks/steps, and sync dirty/deletion queues.
- **SharedPreferences**: Accounts, app/UI settings, active/last list ID, and sync delta links.
- **FlutterSecureStorage**: Microsoft OAuth tokens.
