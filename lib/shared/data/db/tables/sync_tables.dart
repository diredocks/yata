import 'package:drift/drift.dart';

import 'package:yata/shared/models/sync_outbox.dart'
    show SyncEntityType, SyncOpKind;
import 'package:yata/shared/data/db/drift_converters.dart';
import 'package:yata/shared/data/db/tables/entity_tables.dart';

/// Drift table storing ordered sync outbox operations per account.
class SyncOutboxRecords() extends Table with AccountScopedTable {
  IntColumn get seq => integer()();
  TextColumn get entityType => textEnum<SyncEntityType>()();
  TextColumn get kind => textEnum<SyncOpKind>()();
  TextColumn get localId => text()();
  TextColumn get remoteId => text().nullable()();
  TextColumn get parentLocalId => text().nullable()();
  TextColumn get parentRemoteId => text().nullable()();
  TextColumn get fields => text().map(const StringSetConverter())();
  TextColumn get stepIds => text().map(const StringSetConverter())();
  TextColumn get baseNote => text().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {accountKey, seq};
}

/// Drift table storing per-account sync cursors and discovered endpoint.
class AccountSyncStateRecords() extends Table with AccountScopedTable {
  TextColumn get groupsDeltaLink => text().nullable()();
  TextColumn get foldersDeltaLink => text().nullable()();
  TextColumn get cachedEndpointUrl => text().nullable()();
  TextColumn get cachedEndpointFetchedAt =>
      text().map(const UtcDateTimeConverter()).nullable()();

  @override
  Set<Column<Object>> get primaryKey => {accountKey};
}

/// Drift table storing per-folder task delta links for an account.
class TaskDeltaLinkRecords() extends Table with AccountScopedTable {
  TextColumn get folderId => text()();
  TextColumn get deltaLink => text()();

  @override
  Set<Column<Object>> get primaryKey => {accountKey, folderId};
}
