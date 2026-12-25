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
# Run local plugin tests when modifying packages/<plugin>
(cd packages/<plugin> && flutter test)
```

## Release

See [release.md](release.md).

## Storage

- **Drift (SQLite)**: Lists, groups, tasks/steps/attachments, sync outbox, delta links, and cached endpoint.
- **SharedPreferences**: Accounts, app/UI settings, selected/last list ID, and reminder permission flags.
- **FlutterSecureStorage**: Microsoft OAuth tokens.
