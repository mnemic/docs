# System collections

Read what a database holds and how it runs, with ordinary queries over the read-only collections of the `[Mnemic]` namespace.

```sql
FROM [Mnemic].[CollectionStats]
WHERE [Name] STARTSWITH '[Shop]'
ORDER BY [Name]
SELECT [Name], [DocumentCount], [IndexCount];
```

Returns:

| Name | DocumentCount | IndexCount |
|---|---|---|
| '[Shop].[Customers]' | 3 | 1 |
| '[Shop].[Lines]' | 6 | 1 |
| '[Shop].[Orders]' | 4 | 2 |
| '[Shop].[Payments]' | 3 | 1 |
| '[Shop].[Prices]' | 6 | 3 |
| '[Shop].[Products]' | 4 | 1 |
| '[Shop].[Reviews]' | 3 | 1 |

Each row of every user collection also carries [`Meta`](#meta-fields), the fields of its version.

## Virtual collections

Most system collections are virtual: the engine builds their rows when a statement reads them. A few are real collections the engine writes. You read both kinds with `FROM`, filter, sort and project them, and join them to other collections.

| Collection | What it holds |
|---|---|
| [`[Mnemic].[Collections]`](#mnemiccollections) | Each collection's schema and settings. |
| [`[Mnemic].[Enums]`](#mnemicenums) | Each enum and its values. |
| [`[Mnemic].[Types]`](#mnemictypes) | Each named composite type and its fields. |
| [`[Mnemic].[Indexes]`](#mnemicindexes) | Each index of each collection. |
| [`[Mnemic].[IndexesOutOfUse]`](#mnemicindexesoutofuse) | The indexes that queries do not read, with why and what to do. |
| [`[Mnemic].[IndexBuilds]`](#mnemicindexbuilds) | The online index builds running. |
| [`[Mnemic].[IndexBuildStates]`](#mnemicindexbuildstates) | The online index builds running, as plugins see them, and the builds of plugins' own indexes: their phase and their runs. |
| [`[Mnemic].[StagedIndexBuilds]`](#mnemicstagedindexbuilds) | The [staged index builds](indexes.md#staged-builds) between their first and last commit, a real collection. |
| [`[Mnemic].[Constraints]`](#mnemicconstraints) | Each primary key, `CHECK`, unique and foreign-key constraint. |
| [`[Mnemic].[ForeignKeys]`](#mnemicforeignkeys) | Each foreign key. |
| [`[Mnemic].[CollectionStats]`](#mnemiccollectionstats) | Each collection's counts and statistics summary. |
| [`[Mnemic].[Statistics]`](#mnemicstatistics) | The planner's statistics, a real collection. |
| [`[Mnemic].[StatisticsDefinitions]`](#mnemicstatisticsdefinitions) | The declared field groups. |
| [`[Mnemic].[Migrations]`](#mnemicmigrations) | The migration history, a real collection. |
| [`[Mnemic].[Triggers]`](#mnemictriggers), [`[Mnemic].[Views]`](#mnemicviews), [`[Mnemic].[MaterializedViews]`](#mnemicmaterializedviews), [`[Mnemic].[Diagrams]`](#mnemicdiagrams) | The definitions of triggers, views, materialized views and diagrams, real collections. |
| [`[Mnemic].[CreatedBy]`](#mnemiccreatedby) | The attribution policy. |
| [`[Mnemic].[Capabilities]`](#mnemiccapabilities) | The database's effective settings. |
| [`[Mnemic].[Version]`](#mnemicversion) | The server's release and the database's format. |
| [`[Mnemic].[FormatLevel]`](#mnemicformatlevel) | The write format ceiling, the format levels the release reads and writes, and the database's level. |
| [`[Mnemic].[Keywords]`](#mnemickeywords), [`[Mnemic].[Functions]`](#mnemicfunctions) | The words MQL reads as keywords, and the functions the server looks up by name. |
| [`[Mnemic].[ErrorCatalog]`](#mnemicerrorcatalog) | Every error code. |
| [`[Mnemic].[ActiveQueries]`](#mnemicactivequeries), [`[Mnemic].[Sessions]`](#mnemicsessions), [`[Mnemic].[Transactions]`](#mnemictransactions) | The statements running, the connections open, and the transactions open. |
| [`[Mnemic].[Servers]`](#mnemicservers) | The servers that hold the same data as this one, and which of them takes writes. |
| [`[Mnemic].[Locks]`](#mnemiclocks), [`[Mnemic].[LockTimeoutsBySite]`](#mnemiclocktimeoutsbysite), [`[Mnemic].[MigrationDrains]`](#mnemicmigrationdrains) | Waits for locks, and the migrations waiting for statements to leave. |
| [`[Mnemic].[Health]`](#mnemichealth), [`[Mnemic].[Metrics]`](#mnemicmetrics) | The database's faults and its counters. |
| [`[Mnemic].[SlowQueries]`](#mnemicslowqueries), [`[Mnemic].[StatementStats]`](#mnemicstatementstats) | Recent slow statements, and running totals per kind of statement. |
| [`[Mnemic].[WalArchive]`](#mnemicwalarchive) | The WAL archive's state. |

### Rules

- Every system collection is read-only. A write to one fails with [`RESERVED_NAMESPACE`](errors.md#reserved_namespace), and so does a schema change in the `[Mnemic]` namespace.
- A read of a system collection needs `Read` on the database. A holder of [`ServerMonitor`](auth-admin.md#roles-and-permissions) reads `[Mnemic].[Sessions]`, `[Mnemic].[ActiveQueries]`, `[Mnemic].[Transactions]`, `[Mnemic].[Locks]`, `[Mnemic].[LockTimeoutsBySite]`, `[Mnemic].[MigrationDrains]`, `[Mnemic].[Health]`, `[Mnemic].[Version]` and `[Mnemic].[Capabilities]` on any database without it, in a query that reads nothing else, calls no function, and has no join, derived source, `WITH`, set operation, `AS OF` or `IN BETWEEN`.
- Names compare without regard to case, as every collection name does, so `[mnemic].[health]` reads `[Mnemic].[Health]`.
- A virtual collection is the state of one moment and keeps no history: `AS OF`, `IN BETWEEN` and `LAST PER` on one fail with [`WRONG_OBJECT_TYPE`](errors.md#wrong_object_type).
- A virtual collection joined to another relation holds the same rows, under the same rules of who sees what, as when it is the `FROM` source. It is read once per statement, so it takes part in every kind of join, `APPLY` and correlated subquery. `EXPLAIN` shows it as a `System input:`.
- A read of the catalog sees a migration wholly or not at all, never an old list of collections beside new schema rows. `DESCRIBE COLLECTION` holds to the same rule.
- In a transaction, the catalog collections show the database as it is now, with what other sessions changed since `BEGIN TRANSACTION`. Only the rows of your own collections come from the transaction's snapshot.
- A result's total count, when your client asks for it, counts the rows before `SKIP` and `LIMIT` ([request options](connecting.md#request-options)).
- A name of an enum or named type in a catalog row is spelled as MQL writes it, `[Ns].[Name]` in a namespace and `[Name]` at the top level, so you can paste it back into a statement, filter on it and pass it to `ENUM_VALUE`.
- The catalog collections list only the collections a user sees: never one the engine keeps for itself, nor the generation of a materialized view that a refresh replaced ([materialized views](materialized-views.md#refresh-transaction-scope)).
- A plugin keeps its own collections in a namespace `[Mnemic.Plugin.<id>.*]`, which no statement reads. The users, roles, grants and audit trail are there, read through the [`LIST` statements](auth-admin.md), and a `FROM` of them fails with [`COLLECTION_NOT_FOUND`](errors.md#collection_not_found).
- The server's catalog of its databases is no system collection: list them with [`LIST DATABASE`](databases.md#list-database).
- A large result is held within the database's memory budget, and spills to disk past it. Its rows and their order are the same either way.
- Every count since the database opened stops at the largest `INT64` rather than wrapping to a negative value.

## Catalog

The catalog collections describe what the database holds. They read the catalog the caller sees: a migration sees what it has changed before it commits, and other sessions see what is committed.

### `[Mnemic].[Collections]`

One row for each collection.

```sql
FROM [Mnemic].[Collections] WHERE [Name] = '[Shop].[Payments]'
SELECT [Name], [Discriminator], [SubTypes];
```

Returns:

| Name | Discriminator | SubTypes |
|---|---|---|
| '[Shop].[Payments]' | '_type' | ['card', 'invoice'] |

| Column | Type | Meaning |
|---|---|---|
| `Name` | `STRING` | The collection's name. |
| `CollectionId` | `INT32` | The collection's identity, which a rename keeps. A reference to the collection stores it, so a result schema's foreign-key column names its target by it. |
| `PrimaryKey` | `STRING` | The primary key's field path. |
| `IsTemporal` | `BOOL` | Whether the collection keeps versions ([temporal queries](temporal.md)). |
| `CreatedByEnabled` | `BOOL` | Whether writes record [attribution](#mnemiccreatedby). |
| `SkipUnchangedUpdates`, `CacheCurrentVersion` | `BOOL` | The collection's settings ([CREATE COLLECTION](ddl.md#create-collection)). |
| `IsAutoIncrement` | `BOOL` | Whether the primary key is `AUTOINCREMENT`. |
| `NextAutoIncrementId` | `INT64` | The id the next `AUTOINCREMENT` insert gets, and `0` without one. |
| `SchemaVersion` | `INT32` | The collection's schema version. |
| `DocumentCount` | `INT64` | The committed rows. An open transaction's own changes are not counted. |
| `Discriminator` | `STRING` (nullable) | The field that names a row's subtype, `_type`, or `NULL` without subtypes. |
| `BaseTypes` | `ARRAY STRING` | The named types the collection extends, in their `EXTENDS` order. |
| `Fields` | `ARRAY OBJECT` | One entry per field, in the order a `SELECT *` result has them ([field entries](#field-entries)). |
| `SubTypes` | `ARRAY STRING` | The subtypes the collection declares. |

#### Field entries

`Fields` lists the discriminator `_type` first in a collection with subtypes, then the fields the collection inherits through `EXTENDS`, then its own. Nested object, array-element and subtype fields follow their parent, and each subtype's own fields come last, a block per subtype in declaration order. A subtype that declares no fields has no entry.

| Field | Meaning |
|---|---|
| `FieldPath` | The path, with `.` between levels and `[]` after an array: `Dimensions.Width`, `Lines[].Sku`. |
| `SubType` | The subtype that declares the field, and `NULL` for a base field. |
| `FieldName`, `FieldType` | The field's name, and the type it is stored as by the name MQL declares it with ([field types](ddl.md#field-types)): `INT32`, `DATETIME`, `OBJECT` for an object or a named type, `ARRAY` for an array, and the underlying type for an enum. |
| `IsNullable`, `IsPrimaryKey`, `IsAutoIncrement` | The field's modifiers. |
| `EnumName`, `TypeName` | The enum or named type of the field, or of the innermost elements of its array, and `NULL` otherwise. |
| `ArrayElementType`, `ArrayDimensions` | An array's innermost element type, such as `INT32` for `ARRAY ARRAY INT32`, and its count of `ARRAY` levels, `2` there. |
| `VectorDimensions` | A `VECTOR`'s dimensions, and `NULL` otherwise. |
| `IsPolymorphic`, `DiscriminatorFieldName`, `SubTypes` | Whether an object field, or an array's innermost objects, has subtypes, its discriminator, and the subtypes it declares. |
| `ReferencedCollection`, `OnRemoveAction` | A reference's target, by its current name, and its `ON REMOVE` action. |
| `IsPinned`, `IsMatchFull` | Whether the reference stores pins of id and revision, as `PINNED REFERENCES` does, and whether it is `MATCH FULL`. |
| `IsComputed`, `ComputedExpression`, `IsStoredComputed` | Whether the field is computed, its expression, and whether it is stored. |
| `DefaultValue` | The declared default as MQL text, such as `'SEK'`, `0` or `NOW`, and `NULL` without one. |
| `Checks` | The `CHECK` constraints of an object's values, or of an array's objects, each with its `Name`, `NULL` for one without a name, and its `Expression`. A field of a named type lists the type's checks. |

### `[Mnemic].[Enums]`

One row for each enum.

| Column | Type | Meaning |
|---|---|---|
| `Id` | `GUID` | The enum's identity, which each field of the enum carries in a result schema too. |
| `Name` | `STRING` | The enum's name, such as `[Shop].[OrderStatus]`. |
| `UnderlyingType` | `STRING` | The type of its values, such as `INT32`. |
| `Values` | `ARRAY OBJECT` | Its members, each a `Value` and its `Description`. `Value` is the member's value as text: an integer in decimal digits with a `-` when negative, and a `GUID` in lower case with hyphens, whatever the `CREATE ENUM` wrote. |

### `[Mnemic].[Types]`

One row for each named composite type ([composite types](composite-types.md)).

| Column | Type | Meaning |
|---|---|---|
| `Id` | `GUID` | The type's identity, which each field of the type carries in a result schema too. |
| `Name` | `STRING` | The type's name. |
| `FieldCount` | `INT32` | Its top-level fields. |
| `BaseTypes` | `ARRAY STRING` | The types it extends directly, in order. |
| `Fields` | `ARRAY OBJECT` | Every field a value of the type holds, as [`[Mnemic].[Collections]`](#field-entries) lists a collection's: those it inherits first, an ancestor two bases share once, then its own. |
| `Checks` | `ARRAY OBJECT` | Its `CHECK` constraints, those it inherits first, each with `Name`, `Expression`, and `DeclaredBy`: the base type that declares an inherited one, and `NULL` for the type's own. |

### `[Mnemic].[Indexes]`

One row for each index of each collection, as PostgreSQL's `pg_indexes` has.

| Column | Type | Meaning |
|---|---|---|
| `CollectionName` | `STRING` | The collection. |
| `IndexName` | `STRING` | The index's name. A collection's own indexes are `pk` and, on a temporal collection, `temporal` and `revision`. Each is listed from the `CREATE COLLECTION` on, and a rename of the collection keeps it. |
| `Kind` | `STRING` | `PrimaryKey`, `Temporal`, `Revision`, `Secondary` or `ArrayInverted`. |
| `KeyFields`, `IncludeFields` | `STRING` | The key's and the included fields' paths, with commas between them, so they filter and sort as text. `IncludeFields` is nullable. |
| `IsUnique`, `IsPrimaryKey`, `IsTemporal`, `IsRevision` | `BOOL` | What kind of index it is. |
| `FilterText` | `STRING` (nullable) | A partial index's `WHERE` predicate. |
| `ExpireAfterTicks` | `INT64` (nullable) | An expiry index's lifetime in 100-nanosecond ticks, `0` for an absolute deadline, and `NULL` without expiry ([expiry indexes](indexes.md#expiry-indexes)). |
| `RootPageId` | `INT64` (nullable) | The page the index starts at, and `NULL` while the index has no page. An index takes its first page with its first entry. |

An index that is out of use has a row too, with `NULL` for `RootPageId`. The next section lists those alone.

### `[Mnemic].[IndexesOutOfUse]`

One row for each index that writes do not keep and queries do not read. It is empty in a database whose indexes are all in use.

| Column | Type | Meaning |
|---|---|---|
| `CollectionName`, `IndexName`, `KeyFields` | `STRING` | The index, as `[Mnemic].[Indexes]` names it. |
| `State` | `STRING` | `BuiltAgain` when its pages were damaged as the database opened, and the engine builds it from the rows in the background. `DoesNotFit` when its definition does not fit the collection, which stays so until a statement changes it. |
| `Advice` | `STRING` | Why it is out of use and what to do, with the statement that drops it. |

- A `UNIQUE` index out of use keeps no value unique, so `[Mnemic].[Constraints]` does not list it.
- [Index details](indexes.md#indexes-out-of-use) says how an index gets out of use.

### `[Mnemic].[IndexBuilds]`

One row for each online `CREATE INDEX` or `ALTER INDEX` build that is running ([online index build](indexes.md#online-index-build--with-online--on)). A user without `UserAdmin` gets the columns with no rows.

| Column | Type | Meaning |
|---|---|---|
| `BuildId` | `GUID` | The build's id, which [`CANCEL INDEX BUILD`](cancellation.md#cancel-index-build) names. A staged build shows its own id, as `[Mnemic].[StagedIndexBuilds]` does. |
| `CollectionName`, `IndexName`, `KeyFields` | `STRING` | The index being built. |
| `State` | `STRING` | `Registered`, `Backfilling`, `Publishing` or `Failed`. |
| `RowsScanned` | `INT64` | The live rows the backfill has visited, before filtering. |
| `RowsIndexed` | `INT64` | The rows the backfill has inserted, not counting array postings or writes made beside it. |
| `TrackedPointers`, `TrackedPointerLimit` | `INT32` | The index entries the build tracks to reconcile with writes made beside it, and its limit. |
| `OwnershipWaits`, `OwnershipWaitMs` | `INT64` | The times the backfill waited for a transaction that still held an index page a row needed, and the milliseconds it waited, including a wait in progress. |

- A row leaves when its build ends, whatever the end. The view keeps no history of builds.
- The counts are no completion percentage: writes during the build change what it scans.
- A committed write gives its pages back before the backfill meets them, so a count of waits that grows means a transaction kept a page past its commit. Each wait lasts at most the lock wait, after which the build fails with [`LOCK_TIMEOUT`](errors.md#lock_timeout).
- A [staged build](indexes.md#staged-builds) whose index is ready shows as `Publishing` until its publish or abandon step ends it. It tracks no entries then, as writes maintain its hidden index.

### `[Mnemic].[IndexBuildStates]`

One row for each online index build that is running, staged or whole, and for each defective record of a staged build, as a plugin reads them through `IPluginContext.IndexBuilds`. A plugin that keeps indexes of a kind of its own can show the builds it runs here too. A user without `UserAdmin` gets the columns with no rows.

| Column | Type | Meaning |
|---|---|---|
| `BuildId` | `GUID` | The build's id, as in `[Mnemic].[IndexBuilds]`, which shows no build of a plugin's own index. |
| `CollectionName`, `IndexName` | `STRING` | The collection's name now, and the index being built. The collection's name is empty for a `Defective` record whose collection the database does not hold. |
| `Kind` | `STRING` | `Create` for a new index, `AlterInclude` for a new tree of an index whose included fields change, `Plugin` for an index of a plugin's own kind. |
| `PluginId`, `PluginIndexKind` | `GUID`, `STRING` (nullable) | For `Plugin`, the plugin that keeps the index and its own name for the kind. `NULL` otherwise. |
| `Rebuilds` | `BOOL` | True when the collection has the index already and the build makes it again, false for an index that takes effect once the build ends. |
| `Staged` | `BOOL` | True for a staged build, false for one built whole. |
| `Publisher` | `STRING` | `Local` when this database publishes or abandons the build. `Applied` when it applies the step that ends it from another database: one that began the build, or that takes writes while this one does not. |
| `Phase` | `STRING` | `Registered`, `Backfilling`, `Ready` (a staged build's index is built and waits to publish), `Publishing`, `Failed` or `Defective`. |
| `Attempts` | `INT32` | The runs the build began since the database opened. |
| `ConsecutiveFailures` | `INT32` | The runs that failed since the last one that did not. A staged build runs again after a pause. |
| `LastFailureCode` | `STRING` (nullable) | The [error code](errors.md) of the last failed run or refused step, and `NULL` while nothing failed. |
| `RefusedSince` | `DATETIME` (nullable) | Since when a staged build's next step is refused for a reason that passes by itself, such as a transaction or a cursor that stays open. The build keeps what it has built and tries again. `NULL` while nothing refuses it. |
| `WaitsFor` | `GUID` (nullable) | The open transaction whose end the staged build of a plugin's index waits for, such as the migration that renames a field of a vector index: a `TransactionId` of [`[Mnemic].[Transactions]`](#mnemictransactions). The session that opened it ends the wait with `COMMIT MIGRATION` or `ABORT MIGRATION`. `NULL` while the build waits for none, and for every other build. |
| `RowsScanned` | `INT64` | The rows the build's current or last scan read. |

A build that is `Ready` stays so while its collection is written, with two exceptions, after which it is `Failed` until its next run has built the index again:

- A build that changes an index's included fields tracks the rows written while it waits, and fails once there are more than an online build tracks.
- A unique index built by a database that applies another one's writes fails when such a write meets another row's key in it.

A `Defective` row is a record of a staged build that the database could not continue when it opened, which only a defect or a damaged file leaves. Nothing runs for it, and the log says what is wrong with it. A statement that changes the collection's definition fails with [`INDEX_BUILD_IN_PROGRESS`](errors.md#index_build_in_progress) while the row is there. [`CANCEL INDEX BUILD`](cancellation.md#cancel-index-build) with its `BuildId` clears it, and the index can be built again.

A `Defective` row of a plugin's index also stands for a build whose plugin is not loaded. It keeps the collection from being dropped or replaced and the index from being built, and other changes of the definition go on. Once the database opens with the plugin again, the build goes on.

A plugin can also show a build that it runs by itself, without a statement. `CANCEL INDEX BUILD` refuses its `BuildId` with [`OBJECT_NOT_IN_PREREQUISITE_STATE`](errors.md#object_not_in_prerequisite_state).

### `[Mnemic].[Constraints]`

One row for each constraint of a collection, as PostgreSQL's `pg_constraint` has. A `CHECK` on an object field is enforced but listed in that field's `Checks` instead ([field entries](#field-entries)).

| Column | Type | Meaning |
|---|---|---|
| `CollectionName` | `STRING` | The collection. |
| `ConstraintType` | `STRING` | `PrimaryKey`, `Check`, `Unique` or `ForeignKey`. |
| `ConstraintName` | `STRING` (nullable) | The constraint's name. A `CHECK` without a name has none. |
| `Columns` | `STRING` (nullable) | The field paths it covers, with commas between them. |
| `Expression` | `STRING` (nullable) | A `CHECK`'s predicate, or a foreign key's target, such as `CategoryId -> [Shop].[Categories] (Cascade)`. |
| `DeclaredBy` | `STRING` (nullable) | For a `CHECK` the collection inherits through `EXTENDS`, the type that declares it. |

### `[Mnemic].[ForeignKeys]`

One row for each foreign key.

```sql
FROM [Mnemic].[ForeignKeys] WHERE [SourceCollection] = '[Shop].[Lines]'
ORDER BY [SourceField]
SELECT [SourceField], [ReferencedCollection], [OnRemove];
```

Returns:

| SourceField | ReferencedCollection | OnRemove |
|---|---|---|
| 'OrderId' | '[Shop].[Orders]' | 'Restrict' |
| 'Sku' | '[Shop].[Products]' | 'Restrict' |

| Column | Type | Meaning |
|---|---|---|
| `SourceCollection`, `SourceField` | `STRING` | The collection and the path of the reference field. |
| `ReferencedCollection` | `STRING` | The target's current name. |
| `OnRemove` | `STRING` | `Restrict`, `Cascade` or `SetNull`. |
| `IsArray` | `BOOL` | Whether the field is an array of references. |
| `IsPinned` | `BOOL` | Whether it pins id and revision. |

### `[Mnemic].[CollectionStats]`

One row for each collection, with its counts and a summary of its statistics, as PostgreSQL's `pg_stat_user_tables` has.

| Column | Type | Meaning |
|---|---|---|
| `Name` | `STRING` | The collection. |
| `DocumentCount` | `INT64` | The committed rows. A temporal collection counts each version. |
| `IndexCount`, `FieldCount`, `SubTypeCount`, `CheckConstraintCount`, `ForeignKeyCount` | `INT32` | What the collection declares. |
| `IsTemporal`, `IsAutoIncrement` | `BOOL` | Its kind. |
| `AnalyzedColumnCount` | `INT32` | The populations [`ANALYZE`](analyze.md) estimated, `0` before it ran. |
| `LastAnalyzedAt` | `DATETIME` (nullable) | The last analysis. |
| `AvgRowWidthBytes` | `FLOAT64` (nullable) | The average document width the analysis measured. |

### `[Mnemic].[Statistics]`

The planner's statistics, a real collection that only [`ANALYZE`](analyze.md#mnemicstatistics) and its background refresh write. One row per population of values: a field, a compound key, an array path or a partial index. Its columns are on [planner statistics](analyze.md#mnemicstatistics).

### `[Mnemic].[StatisticsDefinitions]`

One row for each field group [`CREATE STATISTICS`](analyze.md#create-statistics) declared. A migration sees its own declarations before it commits.

| Column | Type | Meaning |
|---|---|---|
| `Name` | `STRING` | The group's name. |
| `CollectionName` | `STRING` | The collection. |
| `FieldPaths` | `ARRAY STRING` | The fields, in order. |

### `[Mnemic].[Migrations]`

The migration history, a real collection: one row for each migration that committed ([migrations](migrations.md)).

```sql
FROM [Mnemic].[Migrations] ORDER BY [Level] SELECT [Level];
```

Returns:

| Level |
|---|
| 1 |

| Column | Type | Meaning |
|---|---|---|
| `Level` | `INT32` | The schema level the migration raised the database to. |
| `Statements` | `STRING` | The migration's statements, as `SCRIPT MIGRATION` and `MERGE MIGRATION` read them back. A migration of no statements stores an empty group. |
| `Timestamp` | `DATETIME` | When it committed. |

A row whose `Statements` is `NULL`, blank or not in the form the engine writes fails `SCRIPT` and `MERGE` with [`DDL_CATALOG_STRING_INVALID`](errors.md#ddl_catalog_string_invalid), rather than read as an empty history.

### `[Mnemic].[Triggers]`

The trigger definitions [`CREATE TRIGGER`](triggers.md) registered, a real collection that only `CREATE TRIGGER` and `DROP TRIGGER` change.

| Column | Type | Meaning |
|---|---|---|
| `Id` | `GUID` | The trigger's id. |
| `Name` | `STRING` | Its name, unique without regard to case. |
| `CollectionName` | `STRING` | The collection or materialized view it fires on, by its current name. |
| `CollectionId` | `INT32` | The collection's identity, and `0` for a materialized view. |
| `MaterializedViewId` | `GUID` | The materialized view's id, and empty for a collection. |
| `Timing` | `INT8` | `0` for `BEFORE` and `1` for `AFTER`. |
| `Event` | `INT8` | The events it fires on, added up: `1` for `INSERT`, `2` for `UPDATE` and `4` for `DELETE`. |
| `BodyText`, `WhenText` | `STRING` | Its body, and its row condition, which is nullable, both with current names. |
| `CreatedAt` | `DATETIME` | When it was created. |

### `[Mnemic].[Views]`

The view definitions [`CREATE VIEW`](views.md) registered, a real collection that only `CREATE VIEW`, `ALTER VIEW` and `DROP VIEW` change.

| Column | Type | Meaning |
|---|---|---|
| `Id` | `GUID` | The view's id. |
| `Name` | `STRING` | Its name, `[Ns].[Name]`. |
| `NamespaceId` | `INT32` | Its namespace's identity. |
| `BodyText` | `STRING` | Its query, with current names. |
| `CreatedAt`, `LastAlteredAt` | `DATETIME` | When it was created and last changed. |

### `[Mnemic].[MaterializedViews]`

The materialized view definitions [`CREATE MATERIALIZED VIEW`](materialized-views.md) registered, a real collection. A view's rows live in a real collection of its name, which you read with `FROM` as any other.

| Column | Type | Meaning |
|---|---|---|
| `Id` | `GUID` | The view's id. |
| `Name` | `STRING` | Its name. |
| `NamespaceId` | `INT32` | Its namespace's identity. |
| `BodyText` | `STRING` | Its query, with current names. |
| `PrimaryKeyField` | `STRING` | The field its rows are keyed by. |
| `RefreshMode` | `INT8` | `0` for `MANUAL` and `1` for `INCREMENTAL`. |
| `CreatedAt`, `LastRefreshedAt` | `DATETIME` | When it was created and last refreshed. |

A definition whose collection is missing fails the database's open with [`IVM_BACKING_MISSING`](errors.md#ivm_backing_missing).

### `[Mnemic].[Diagrams]`

The [database diagrams](diagrams.md) `CREATE DIAGRAM` stores, a real collection the first diagram creates. Before it, a read returns no rows.

| Column | Type | Meaning |
|---|---|---|
| `Id` | `GUID` | The diagram's id. |
| `Name` | `STRING` | Its name, unique without regard to case. |
| `Revision` | `INT64` | `1` at creation, raised by one by each change, including a drop of a box's relation. |
| `Fields` | `STRING` | `All`, `Keys` or `None`. |
| `Boxes` | `ARRAY OBJECT` | Its boxes in stored order, each with its relation's current name as `Collection`, its `CollectionId` or, for a materialized view, its `MaterializedViewId`, and its position `X` and `Y`. A box whose relation was dropped is left out. |
| `CreatedAt`, `LastAlteredAt` | `DATETIME` | When it was created and last changed. |

The `DIAGRAM` statements and the drop of a diagrammed relation are the only writes. A row that is not exactly what they write is damage, reported with a `DDL_CATALOG_*` code ([engine faults](errors.md#engine-faults)), never a diagram drawn in part.

### `[Mnemic].[StagedIndexBuilds]`

One row per [staged index build](indexes.md#staged-builds) between its first commit and its last, a real collection the first staged build creates. Before it, a read returns no rows.

| Column | Type | Meaning |
|---|---|---|
| `BuildId` | `GUID` | The build's id, which [`CANCEL INDEX BUILD`](cancellation.md#cancel-index-build) names. |
| `CollectionId` | `INT32` | The collection it indexes. |
| `IndexId` | `GUID` | The identity the index takes. |
| `IndexName` | `STRING` | The index's name. |
| `Kind` | `INT32` | `0` for `CREATE INDEX`, `1` for `ALTER INDEX ... INCLUDE`, `2` for an index of a plugin's own kind. The fields from `IndexKind` to `ExpireAfter` say nothing about such an index. |
| `IndexKind` | `INT32` | The index's kind. |
| `KeyFields`, `IncludeFields` | `STRING` | The key and include fields, as JSON arrays. |
| `FilterText` | `STRING` | The partial index's filter, or empty. |
| `IsUnique` | `BOOL` | Whether the index is unique. |
| `ExpireAfter` | `INT64` | The expiry in ticks, or `0`. |
| `StatementText` | `STRING` | The statement that began the build. |
| `StatementInstant` | `INT64` | When that statement ran, in UTC ticks. |
| `Defective` | `BOOL` | True for a row that stayed while another build of its collection began or ended, or, for a plugin's index, another build of that index. No open continues its build, and `[Mnemic].[IndexBuildStates]` shows it as `Defective`. |
| `PluginId`, `PluginIndexKind` | `GUID`, `STRING` (nullable) | For `Kind` `2`, the plugin that keeps the index and its own name for the kind. `NULL` otherwise. |

The build's first commit inserts the row and its last commit deletes it.

### `[Mnemic].[CreatedBy]`

<a id="createdby-policy-and-collection-participation"></a>

One row: the database's attribution policy, which [`SET CREATEDBY`](maintenance.md#set-createdby) sets. A migration sees the policy it set before it commits.

```sql
FROM [Mnemic].[CreatedBy] SELECT [Mode], [MaxSize];
```

Returns:

| Mode | MaxSize |
|---|---|
| 'NONE' | NULL |

| Column | Type | Meaning |
|---|---|---|
| `Mode` | `STRING` | `NONE`, `EXTERNAL` or `COLLECTION`. |
| `MaxSize` | `INT32` (nullable) | An `EXTERNAL` actor's size limit in bytes. |
| `ReferencedCollection` | `STRING` (nullable) | A `COLLECTION` policy's actor collection, by its current name. |
| `PrimaryKeyField` | `STRING` (nullable) | The actor collection's primary-key path. |
| `PrimaryKeyType` | `STRING` (nullable) | The actor key's type, such as `INT64`, `GUID` or `BYTES`. |
| `Display` | `STRING` (nullable) | A `COLLECTION` policy's [display](maintenance.md#createdby-display) expression, with current names. |
| `DisplayType` | `STRING` (nullable) | An `EXTERNAL` policy's display type: `STRING`, `BYTES`, `INT8`, `INT16`, `INT32`, `INT64` or `GUID`. |

Each collection's own setting is `CreatedByEnabled` in [`[Mnemic].[Collections]`](#mnemiccollections), `FALSE` until a migration turns it on.

## Server metadata

### `[Mnemic].[Capabilities]`

One row for each setting the database runs with. Its columns `Name`, `Value` and `Category` are each a `STRING`, so `Value` holds a switch as `'true'` or `'false'` and a number in decimal digits, such as `'1'`.

```sql
FROM [Mnemic].[Capabilities] WHERE [Name] = 'IsolationLevel';
```

Returns:

| Name | Value | Category |
|---|---|---|
| 'IsolationLevel' | 'Snapshot' | 'Transactions' |

| Name | Category | What its value says |
|---|---|---|
| `IsolationLevel` | `Transactions` | The isolation a transaction gets by default ([transactions](transactions.md)). |
| `MaxQueryParallelism` | `Query` | The workers a stage of a query may use, without `OPTION(MAXDOP …)`. |
| `PageStore` | `Storage` | `BufferPool`: the database's pages are on disk, and cached in the buffer pool. |
| `DeadlockDetection` | `Transactions` | Whether the engine looks for deadlocks. |
| `SlowQueryLog`, `SlowQueryRingCapacity` | `Observability` | Whether the database's default records slow statements, and the size of their history, `0` until it is on ([slow queries](health.md#alter-engine-set-slowquery)). |
| `StatementStats` | `Observability` | Whether [`[Mnemic].[StatementStats]`](#mnemicstatementstats) collects. |
| `AutoAnalyze` | `Query` | Whether statistics refresh in the background ([auto-analyze](analyze.md#auto-analyze)). |
| `StatementTimeout` | `Query` | The default deadline in hours, minutes and seconds, such as `'00:00:30'`, or `'None'` ([where a deadline comes from](cancellation.md#where-a-deadline-comes-from)). |
| `AdmissionController` | `ResourcePressure` | `Bounded`: the database admits queries against the server's memory budget ([ALTER ENGINE SET ADMISSION](health.md#alter-engine-set-admission)). |
| `Encryption` | `Security` | Whether the database is encrypted at rest ([data at rest](../security.md#data-at-rest)). |
| `Plugins` | `Plugins` | How many plugins are loaded into the database, such as `'2'`. |
| `MaxInMemoryStreamingState` | `ResourcePressure` | The bytes a statement holds in memory before it spills to disk. |

### `[Mnemic].[Version]`

One row: the release and the database's format, as PostgreSQL's `version()` returns.

| Column | Type | Meaning |
|---|---|---|
| `Product` | `STRING` | `Mnemic`. |
| `Version` | `STRING` | The release and the source revision it was built from, such as `1.0.0+bdc3c49…`, as a server's [Connect-Ok](../Protocol/connection.md#connect-ok) names it. |
| `FormatVersion` | `INT32` | The database file's format version: `1`, or `2` once a plugin that takes part in the database's commits has registered ([compatibility](../compatibility.md#one-version-for-each-format-and-protocol)). |
| `PageSize` | `INT32` | The page size in bytes. |
| `Runtime`, `Os`, `ProcessArchitecture` | `STRING` | What the server runs on. |
| `AppliedCommitSequenceNumber` | `INT64` | The last commit applied to the database's pages. |

### `[Mnemic].[FormatLevel]`

One row: the [write format ceiling](../operations.md#the-write-format-ceiling), the highest format level the server writes, what holds it, the levels the release reads and writes, and the level the database's file needs ([format levels](../compatibility.md#format-levels)).

```sql
FROM [Mnemic].[FormatLevel] SELECT [Ceiling], [HeldByOperator], [NewestLevel], [DatabaseLevel];
```

| Column | Type | Meaning |
|---|---|---|
| `Ceiling` | `INT32` | The highest level the server writes. |
| `Held` | `BOOL` | `TRUE` while the operator or a loaded plugin holds the ceiling, which then stays where it is at a start. |
| `HeldByOperator` | `BOOL` | `TRUE` while the operator holds it, with [`ALTER SERVER HOLD FORMAT LEVEL`](maintenance.md#alter-server-hold-format-level) or `MNEMIC_INITIAL_FORMAT_LEVEL`. |
| `HeldBy` | `STRING` (nullable) | The names of the loaded plugins that hold it, separated by `, `, or `NULL` for none. |
| `OldestReadableLevel`, `OldestWritableLevel`, `NewestLevel` | `INT32` | The levels the release reads, from `OldestReadableLevel` to `NewestLevel`, and writes, from `OldestWritableLevel` to `NewestLevel`. |
| `DatabaseLevel` | `INT32` | The level the database's file needs: `1`, or `2` once its file is version `2`. |

An engine a .NET application opens without a server shows the ceiling its options set, with `Held` `FALSE`.

### `[Mnemic].[Keywords]`

One row for each word MQL reads as a keyword. An editor highlights MQL from it, so it follows the server it is connected to ([reserved keywords](keywords.md)).

| Column | Type | Meaning |
|---|---|---|
| `Word` | `STRING` | The word. |
| `IsReserved` | `BOOL` | `TRUE` for a word that is always a keyword, and `FALSE` for one that is a keyword only where the grammar expects it, such as `NOW` or `CASCADE`. A loaded plugin's words are listed as `FALSE`. |

Completion itself comes from [`COMPLETE`](editor-assistance.md).

### `[Mnemic].[Functions]`

One row for each function the server looks up by name, including those plugins add. `CAST`, `TRY_CAST`, `COLLECT_ARRAY` and `JOIN_STRING`, which the parser reads as keywords, have no row ([functions](functions.md)).

| Column | Type | Meaning |
|---|---|---|
| `Name` | `STRING` | The function's name. |
| `Kind` | `STRING` | `Scalar`, or `Window` for a window function such as `ROW_NUMBER` or `LAG`. The aggregates that also run over a window, such as `SUM`, are listed as window functions. |
| `MinArguments`, `MaxArguments` | `INT32` | How many arguments it takes. `COUNT` takes none, as `COUNT(*)`. |

### `[Mnemic].[ErrorCatalog]`

One row for each error code the engine can return, so a tool reads every class and code without reading the server's source ([errors](errors.md)).

```sql
FROM [Mnemic].[ErrorCatalog] WHERE [Code] = 'UNIQUE_VIOLATION' SELECT [Class], [Code];
```

Returns:

| Class | Code |
|---|---|
| 'User' | 'UNIQUE_VIOLATION' |

| Column | Type | Meaning |
|---|---|---|
| `Class` | `STRING` | `User`, `Transient`, `Conflict`, `Cancellation`, `Validation`, `ResourcePressure`, `StructuralCorruption`, `ContractViolation`, `PluginFault` or `Internal`. |
| `Code` | `STRING` | The code, as an error and [`[Mnemic].[Health]`](#mnemichealth) carry it. |
| `Description` | `STRING` | What the code means and what to do. |

- Decide what to do from the class and the code, never from a message.
- The catalog changes only with the server's release. It includes codes that only `[Mnemic].[Health]` reports, such as [`ADMISSION_PRESSURE`](errors.md#admission_pressure), and the codes of the protocol, such as [`PROTOCOL_VERSION_UNSUPPORTED`](errors.md#protocol_version_unsupported) and [`REQUEST_QUEUE_FULL`](errors.md#request_queue_full).
- `Internal / UNCLASSIFIED` is what the engine returns for a failure no rule classifies, and `Internal / INTERNAL_ERROR` the server's fallback. Neither promises that retrying is safe.

## Live operational state

### `[Mnemic].[ActiveQueries]`

One row for each statement running on the server: what `LIST QUERIES` returns, and what [`CANCEL QUERY`](cancellation.md#cancel-query) names. Its columns and who sees which rows are on [timeouts and cancellation](cancellation.md#list-queries).

### `[Mnemic].[Sessions]`

One row for each open client connection, as PostgreSQL's `pg_stat_activity` has.

| Column | Type | Meaning |
|---|---|---|
| `ConnectionId` | `GUID` | The connection's id. |
| `Username` | `STRING` (nullable) | The user it signed in as. |
| `DatabaseName` | `STRING` (nullable) | The database it is bound to, and `NULL` on a server-level connection. |
| `RemoteEndpoint` | `STRING` (nullable) | The client's address and port. |
| `ConnectedAtUtc` | `DATETIME` | When it connected. |
| `LastActivityUtc` | `DATETIME` (nullable) | Its last activity. |

A user without `UserAdmin` sees only the sessions of their own user name, and a session before its sign-in is hidden from them. A holder of [`ServerMonitor`](auth-admin.md#roles-and-permissions) sees every session.

### `[Mnemic].[Servers]`

One row for each server of this server's [server group](../Protocol/server-groups.md): the servers that hold the same data, where clients reach them and which one takes writes. It is empty on a server that belongs to none. The server alone never does, and a server plugin may provide a group.

| Column | Type | Meaning |
|---|---|---|
| `ServerId` | `STRING` | The server's name in the group. |
| `Host` | `STRING` | The host a client connects to, an IPv6 address without brackets. |
| `Port` | `INT32` | The port a client connects to. |
| `Fingerprint` | `STRING` (nullable) | The [fingerprint](../security.md#certificate-fingerprints) of its certificate, 64 hexadecimal digits, when the group gives it. |
| `IsThisServer` | `BOOL` | Whether it is the server that answers. |
| `TakesWrites` | `BOOL` | Whether the server that answers believes this one takes writes. |
| `ServesReads` | `BOOL` (nullable) | Whether it answers reads of current data. This and the next four columns are `NULL` on every row but this server's own. |
| `ServesStaleReads` | `BOOL` (nullable) | Whether it answers reads that allow data up to an age. |
| `AnswersOutcomes` | `BOOL` (nullable) | Whether it answers [`SHOW TRANSACTION OUTCOME`](transactions.md#ask-what-became-of-a-transaction). |
| `StalenessMs` | `INT64` (nullable) | How many milliseconds its data is behind at most, and `NULL` when it does not know. |
| `Reason` | `STRING` (nullable) | Why it takes no writes, a stable code such as `MAINTENANCE`, when it gives one. |
| `GroupId` | `GUID` | The group's identity. |
| `Epoch` | `INT64` | A number that rises each time another server takes the writes. |

Every user who may read the database sees every row, since a client needs the addresses to connect.

### `[Mnemic].[Transactions]`

One row for each transaction a session opened with `BEGIN TRANSACTION`, and each open migration. Only `UserAdmin` and a holder of [`ServerMonitor`](auth-admin.md#roles-and-permissions) see rows, and no column holds a key, a value or a statement's text.

| Column | Type | Meaning |
|---|---|---|
| `TransactionId` | `GUID` | The id `BEGIN TRANSACTION` returned, which `JOIN TRANSACTION`, [`TX_CONFLICT_SERIALIZABLE`](errors.md#tx_conflict_serializable), [`[Mnemic].[Locks]`](#mnemiclocks) and [`[Mnemic].[SlowQueries]`](#mnemicslowqueries) name too. A migration's id is no handle `JOIN TRANSACTION` takes. |
| `StartedAtUtc` | `DATETIME` | When it began. |
| `IsolationLevel` | `STRING` | `Snapshot` or `Serializable`. |
| `DirtyPageCount` | `INT32` | The pages it has changed, a measure of its work. |
| `TouchedCollectionCount` | `INT32` | The collections it has touched. |

A statement outside a transaction is not listed, except while it runs one of its own, as a multi-row `UPDATE` does. A multi-row `INSERT` outside a transaction is not listed.

### `[Mnemic].[Locks]`

One row for each lock a transaction holds or waits for, among those the deadlock detector tracks, as PostgreSQL's `pg_locks` has for its locks. Only `UserAdmin` and a holder of [`ServerMonitor`](auth-admin.md#roles-and-permissions) see rows, and the view is empty while deadlock detection is off.

| Column | Type | Meaning |
|---|---|---|
| `Resource` | `STRING` | The resource, such as `commitflush:42`. |
| `TransactionId` | `GUID` | The transaction. |
| `Granted` | `BOOL` | `TRUE` for a lock held, and `FALSE` for one waited for. Only a `FALSE` row shows contention. |
| `Cost` | `INT64` | A waiter's cost when the detector picks a victim, and `0` for a lock held. |

The tracked resources are a collection a commit publishes (`commitflush:<collection>`, and `commitflush:<collection>:apply:<transaction>` for a commit that applies after another), a unique key another transaction is deleting or moving (`indexowner:<transaction>`), and a data page another transaction writes (`pageowner:<transaction>`). So the view is empty while no write runs.

Each resource names a kind, a collection's number and a transaction's id, never a key or a value. A holder of `ServerMonitor` without `UserAdmin` reads each resource of these forms whole, and any other resource by its kind alone, such as `commitflush`.

### `[Mnemic].[LockTimeoutsBySite]`

One row for each lock that has timed out since the database opened, with how often. A healthy database has no rows.

| Column | Type | Meaning |
|---|---|---|
| `SiteName` | `STRING` | The resource the waits were for, such as `EngineCollection._commitFlushLock`, which every wait on it reports, whatever the operation. |
| `Count` | `INT64` | The timeouts there. |

- The rows add up to `LockTimeoutCount` in [`[Mnemic].[Metrics]`](#mnemicmetrics), and the server's `/metrics` counts the same as `mnemic_lock_timeouts_total` ([health and metrics](../operations.md#health-and-metrics)).
- A wait for several resources under one budget, such as a backup's start, reports the resource it held, or the budget's own site when the budget ran out first. A backup that waits for its commit point reports `TransactionManager._backupPrefixDrain`.

A wait for a lock lasts as long as the engine's lock wait allows. Where a schema change drains work already admitted, the drain waits as long as the engine's migration drain allows instead ([limits and background work](../configuration.md#limits-and-background-work)). The exceptions are exactly these sites:

- `MigrationDrainCoordinator.BeginMigrationDrain` — a migration's wait for the statements running when it began.
- `MigrationDrainCoordinator.CatalogPublication` — a schema publication's wait for an earlier publication and for the statements it admitted.
- `MnemicEngine.CatalogPublicationReadAdmission` — the same publication's wait for an earlier publication and for reads of storage in progress.

A schema publication of the engine's own upkeep, which waits rather than stop statements, drains both within a quarter of the shorter of their lock waits.

### `[Mnemic].[MigrationDrains]`

One row while a migration waits for statements that started before it, and none otherwise ([migrations](migrations.md)).

| Column | Type | Meaning |
|---|---|---|
| `ActiveMigrationCount` | `INT32` | The migrations that share the wait. |
| `BlockingActiveStatementCount` | `INT32` | The statements that started before them and are still running. |
| `IsDraining` | `BOOL` | Whether they are waiting. |

### `[Mnemic].[Health]`

One row for each faulted part of the database, and none while it is healthy. Its columns, and what a fault refuses, are on [engine health](health.md#mnemichealth).

### `[Mnemic].[Metrics]`

One row of the database's counters since it opened. A count stops at the largest `INT64` rather than wrapping.

| Columns | Count |
|---|---|
| `PageReads`, `PageWrites` | Page reads and full-page writes, however the page store serves them. |
| `CacheHits`, `CacheMisses` | Page reads the buffer pool served from memory, and those it read from disk. All buffer-pool counts are `0` for a database in memory. |
| `BufferPoolEvictions` | Pages the buffer pool put out to make room. A steady climb means the working set is larger than the pool ([memory](../configuration.md#memory-settings)). |
| `BufferPoolWriteBacks`, `BufferPoolUnderPinWriteBacks` | Changed pages written to disk, and those a checkpoint wrote while a reader held them. |
| `TransactionCount`, `TransactionCommits`, `TransactionRollbacks` | The transactions begun, the commits and the rollbacks. |
| `IndexSeeks`, `IndexScans`, `IndexOrderScans`, `CoveredIndexSeeks` | Index reads by kind. |
| `WalSizeBytes`, `DatabaseSizeBytes`, `FreePages`, `TotalPages` | The WAL's and the file's sizes, and the file's free and total pages. |
| `LockTimeoutCount`, `DeadlocksDetected` | Lock waits that timed out ([by site](#mnemiclocktimeoutsbysite)), and deadlocks the detector broke. |
| `RetriedConflicts`, `RetriedDeadlocks`, `RetriedLockTimeouts`, `RetriedOtherTransients` | The server's own retries of work, by the failure that ended each attempt ([retries](#retries)). |
| `BloomShortCircuitCount`, `BloomPositiveCount`, `BloomFalsePositiveCount` | Index lookups a leaf's filter answered without searching the leaf, those it passed on, and those it passed that then found nothing. |
| `EytzCacheHitCount`, `EytzCacheBuildCount`, `EytzCacheBypassCount`, `EytzCacheIneligibleCount` | Leaf searches a leaf's search cache served, the caches built, and searches that did not use one. |
| `OlcReaderRetryCount`, `OlcWriterRestartCount`, `PromoteRightCrabCount` | Index reads and writes that had to go around a concurrent change of a node. |
| `OnDiskProbeHitCount`, `OnDiskProbeFallthroughCount` | Lookups answered from a cold index page on disk without loading it, and those that loaded it after all. |
| `NodeCacheLoadCount`, `NodeCacheEvictionPassCount`, `NodeCacheFruitlessEvictionPassCount` | Index pages loaded into the index cache, its eviction passes, and passes that freed nothing, which a climb shows when open transactions hold more changed pages than the cache holds. |
| `WalRecordsPublished`, `WalBytesPublished`, `WalRecordWrites` | WAL records written to disk, their bytes, and the writes that carried them. All are `0` for a WAL in memory. |
| `WalDurablePasses`, `WalDurableBarriers` | Passes that made commits durable, which concurrent commits share, and the device flushes they needed. `TransactionCommits / WalDurablePasses` is about the commits each pass carried. |
| `WalPageImageBytes`, `WalCompressedPageImageBytes`, `WalPageDeltaBytes`, `WalPageOperationBytes` | The bytes commits logged as whole pages, compressed whole pages, changed ranges of pages, and index changes, which show how much of the WAL each takes. |
| `Checkpoints`, `WalPageImageCoverageDrops` | Checkpoints that finished, after which a page's next change is logged whole again, and pages a write outside the WAL made the next change log whole. |
| `AppliedChangeSets`, `AppliedChangeSetGroups` | Changes from another database that a plugin applied, and the commits that carried them: a change applied alone adds one to each, and a batch adds its count to the first and one to the second for each commit it was applied in, one unless its writes took long enough to split it. `AppliedChangeSets / AppliedChangeSetGroups` is about the changes each such commit carried. Both are `0` while no plugin applies changes. |

<a id="retries"></a>

The four `Retried` counts each count one discarded attempt of work that the server ran again for its caller. The server retries this work:

- a statement outside a transaction, up to eight times with a short random pause ([transactions](transactions.md));
- a standalone `UPSERT` that lost its insert race ([UPSERT](dml.md#insert--on-conflict-upsert));
- a `DIAGRAM` statement, and the server's own audit writes;
- a relational subscription after a serializable conflict ([subscriptions](subscriptions.md));
- a plugin's upsert;
- the first commit of an index build in steps, and the only commit of a vector index built in one, while the server itself changes the catalog ([staged builds](indexes.md#staged-builds));
- compaction, of a [`DEFRAGMENT`](maintenance.md#defragment), a [`SHRINK`](maintenance.md#shrink) or in the background, that gave way to a read, a write or an index build of the collection.

How they count:

- By the failure that ended the attempt. `RetriedConflicts` counts [`TX_CONFLICT_FWW`](errors.md#tx_conflict_fww), [`TX_CONFLICT_SERIALIZABLE`](errors.md#tx_conflict_serializable) and a lost insert race's [`UNIQUE_VIOLATION`](errors.md#unique_violation), `RetriedDeadlocks` a deadlock's victim and `RetriedLockTimeouts` an expired lock wait. `RetriedOtherTransients` counts every other transient code, such as [`WRITE_CONTENTION`](errors.md#write_contention) from a retry that gave up within one, [`CATALOG_PUBLICATION_RETRY`](errors.md#catalog_publication_retry) and [`WAL_ARCHIVE_UNAVAILABLE`](errors.md#wal_archive_unavailable).
- The attempt that uses up the budget is not counted: its work fails, with [`WRITE_CONTENTION`](errors.md#write_contention) or the failure it met.
- The engine never retries a transaction your client opened, so its conflicts and deadlocks reach your client and count in none of them.
- The server's log records each retry as an information line naming where it ran, the collection, the code and the attempt. The engine's meter counts the same as `mnemic.retries`, tagged by `cause` and `collection`, and the detector's deadlocks as `mnemic.deadlocks`. The `cause` is `stalled` for one retry of compaction, when reads or writes have kept it from every page of a collection for ten minutes, and the log then warns of it once.

### `[Mnemic].[SlowQueries]`

The recent slow statements, newest last, while the database keeps a slow-query history ([slow queries](health.md#alter-engine-set-slowquery)). Without one it has no rows.

This turns the history on with a threshold that records every statement, runs one read, and reads the history:

```sql
ALTER ENGINE SET SLOWQUERY (Threshold = '0ms');
FROM [Shop].[Customers] WHERE [Id] = 1 SELECT [Name];
FROM [Mnemic].[SlowQueries] ORDER BY [At] DESC SELECT [StatementType], [RowCount], [Mql];
```

Returns:

| StatementType | RowCount | Mql |
|---|---|---|
| 'FROM' | 1 | 'FROM [Shop].[Customers] WHERE [Id] = 1 SELECT [Name]' |

The history holds only the read: `ALTER ENGINE SET SLOWQUERY` started before its threshold applied, and the read of the history is recorded only once it ends.

| Column | Type | Meaning |
|---|---|---|
| `At` | `DATETIME` | When the statement ended. |
| `StatementType` | `STRING` | The kind of statement, by the MQL words that begin it, such as `FROM` for a read, `INSERT` or `CREATE INDEX`. |
| `ElapsedMs`, `ThresholdMs` | `INT64` | How long it ran, and the threshold it passed. |
| `ResultType` | `STRING` | The kind of result it returned: `Rows`, `AffectedCount` or `Ok`. |
| `RowCount` | `INT64` (nullable) | The rows it returned or changed. |
| `SpilledBytes` | `INT64` | The bytes it spilled to disk. |
| `Username`, `DatabaseName` | `STRING` (nullable) | Who ran it, and in which database. |
| `ConnectionId`, `TransactionId` | `GUID` (nullable) | The connection it ran on, and the id `BEGIN TRANSACTION` returned for its transaction. |
| `SlowestStage`, `SlowestStageMs` | `STRING`, `INT64` | The stage that took longest, or `NULL` and `0`. |
| `SpillingStage`, `SpillingStageBytes` | `STRING`, `INT64` | The stage that spilled most, or `NULL` and `0`. |
| `Mql` | `STRING` | The statement's text, at most 4,096 characters, with every credential as `'***'`. |

- The history keeps the newest statements up to its capacity, 1,024 unless `ALTER ENGINE SET SLOWQUERY` sets another, and it is empty after the database reopens.
- A user without `UserAdmin`, even one who holds `ServerMonitor`, sees only their own statements, since the text holds its literals, and a statement no user name is recorded for is hidden from them.

### `[Mnemic].[StatementStats]`

> [!IMPORTANT]
> `[Mnemic].[StatementStats]` collects only where the server turns it on with [`MNEMIC_STATEMENT_STATS_CAPACITY`](../configuration.md#memory-settings). Otherwise it returns no rows: use [`[Mnemic].[SlowQueries]`](#mnemicslowqueries) for slow statements.

Running totals for each kind of statement, as PostgreSQL's `pg_stat_statements` keeps. Each row counts every statement of one fingerprint: its text with each constant replaced by `?`, so `WHERE [Id] = 5` and `WHERE [Id] = 9` count as `WHERE [Id] = ?`. Parameters, `NULL` and `NOW` stay, since they change what the statement means, and a credential prints as `'***'`.

| Column | Type | Meaning |
|---|---|---|
| `Fingerprint` | `STRING` | The fingerprint, at most 4,096 characters. A longer one keeps its start and ends with `…sha256:<digest>` of the whole. |
| `StatementType` | `STRING` | The kind of statement. |
| `ExecutionCount` | `INT64` | The runs. |
| `TotalElapsedMicros`, `MeanElapsedMicros`, `MinElapsedMicros`, `MaxElapsedMicros`, `StdDevElapsedMicros`, `P95ElapsedMicros` | `INT64` | Their times in microseconds, from start to the last row read. The 95th percentile is exact below 10 µs and within about 12.2% above it. |
| `TotalRows` | `INT64` | The rows they returned or changed. |
| `FirstSeen`, `LastSeen` | `DATETIME` | The first and the latest run. |

It keeps at most the capacity's count of fingerprints, and counts a new one past it on the meter as `mnemic.statement_stats.dropped`. Only `UserAdmin` sees rows, since a row adds up every user's statements.

### `[Mnemic].[WalArchive]`

One row that describes the database's WAL archive, even when archiving is off, so a monitor tells an archive turned off from one it cannot read ([point-in-time recovery](../wal-archiving-pitr.md)).

```sql
FROM [Mnemic].[WalArchive] SELECT [Enabled], [State];
```

Returns:

| Enabled | State |
|---|---|
| TRUE | 'Healthy' |

While archiving is off, `Enabled` is `FALSE`, `State` is `Disabled`, and every nullable column is `NULL`.

| Column | Type | Meaning |
|---|---|---|
| `Enabled` | `BOOL` | Whether the database archives its WAL. |
| `State` | `STRING` | `Disabled`, `Healthy`, `Degraded` while archiving fails, or `Blocked` while the database refuses writes for it. |
| `DatabaseId` | `GUID` | The database the archive's history belongs to. |
| `TimelineId` | `GUID` (nullable) | The archive timeline the database writes on. |
| `ProviderScheme` | `STRING` (nullable) | The scheme of the archive's URI, such as `file`. |
| `Compression` | `STRING` (nullable) | How the archive compresses segments: `None` or `ZstdFast`. |
| `ArchiveIntervalSeconds` | `FLOAT64` (nullable) | How often the archive takes a cut, in seconds. |
| `FailureTimeoutSeconds` | `FLOAT64` (nullable) | How long archiving may fail, or its coverage stand still, before the database refuses writes. |
| `OperationTimeoutSeconds` | `FLOAT64` (nullable) | The bound on one request to the archive's store, in seconds. |
| `LastSuccessAtUtc` | `DATETIME` (nullable) | When the archive last published a cut. |
| `FirstFailureAtUtc` | `DATETIME` (nullable) | When the failures since that success began, and `NULL` while there are none. |
| `FailureAgeSeconds` | `FLOAT64` (nullable) | How long those failures have lasted, in seconds. |
| `LastFailureType` | `STRING` (nullable) | The code of the last failure, such as `IO_ERROR`, as the server's log names it ([errors](errors.md)). |
| `ConsecutiveFailures` | `INT32` | The failed attempts since the last success. |
| `PendingSegments`, `PendingBytes` | `INT64` | The WAL segments and bytes written that the archive does not hold yet. |
| `CoveredEndLsn` | `STRING` (nullable) | Where the WAL the archive holds ends, as 16 hexadecimal digits. |
| `LastPhysicalCommitCsn` | `INT64` | The commit sequence number of the last commit the archive holds. |
| `LastPhysicalCommitUtc` | `DATETIME` (nullable) | The time of that commit. |
| `CoveredThroughUtc` | `DATETIME` (nullable) | The moment up to which the archive holds every commit. |
| `AchievedRecoveryLagSeconds` | `FLOAT64` (nullable) | How far `CoveredThroughUtc` trails the host's clock, in seconds: the span of recent commits that a restore from the archive would not hold now. |
| `ImmutableCreateSupported`, `ConditionalReplaceSupported`, `DurableReadbackSupported`, `BoundedStreamingReadsSupported`, `FencedImmutableDeleteSupported` | `BOOL` | What its store can do. `FencedImmutableDeleteSupported` is `FALSE` for a write-once or object-locked store, which [`APPLY WAL ARCHIVE RETENTION`](maintenance.md#wal-archive-retention) never asks to delete. |
| `ProtectionMode` | `STRING` (nullable) | `IntegrityOnly` or `AuthenticatedEncryption`: how the archive protects what it holds. |
| `ProtectionAlgorithm`, `ProtectionKeyId` | `STRING` (nullable) | The protection's algorithm, and the id of the key it seals new segments under: after the archive key rotates, the key file's active key. |
| `CutFenceConfigured`, `ParticipantConfigured` | `BOOL` | Whether a plugin takes part in the archive's cuts, and in point-in-time restores. |
| `SupportedExtensionNamespaceCount` | `INT32` | The kinds of plugin record a point-in-time restore can apply, `0` without such a plugin. |
| `ProgressGeneration` | `INT64` | The generation of the archive's progress record, which each publication raises. |
| `RecoveryFloorGeneration` | `INT64` | The generation of the recovery floor that [retention](maintenance.md#wal-archive-retention) set. |
| `EarliestAcceptedBaseLsn` | `STRING` (nullable) | The earliest base backup WAL end that floor accepts, as 16 hexadecimal digits, and `NULL` without a floor. |
| `RetainedWalBytes` | `INT64` | The WAL the database keeps until the archive holds it. |
| `RetainedWalHighWatermarkBytes`, `RetainedWalLowWatermarkBytes` | `INT64` | The kept WAL at which the database refuses writes, and the level it must fall to, with no failure standing, before it takes them again. |
| `AdmissionHeadroomBytes` | `INT64` | How much more WAL the database can keep before it refuses writes: `RetainedWalHighWatermarkBytes − RetainedWalBytes`, and at least 0. |
| `WriteBlocked` | `BOOL` | Whether the database refuses writes, with [`WAL_ARCHIVE_UNAVAILABLE`](errors.md#wal_archive_unavailable), until the archive catches up. |
| `BlockReason` | `STRING` (nullable) | Why: `FailureTimeout` when archiving has failed for `FailureTimeoutSeconds`, `CoverageStall` when coverage has not moved for as long, or `Capacity` when the kept WAL reached its high watermark. |
| `DecisionClockLeadSeconds` | `FLOAT64` | How far the last commit's time runs ahead of the host's clock: zero unless the host's clock stepped back, and otherwise how long the database's time, which [never goes backwards](temporal.md#the-databases-time-never-goes-backwards), holds still before the clock passes it. |

Alert on `WriteBlocked = TRUE`, a falling `AdmissionHeadroomBytes`, a growing `PendingBytes`, or a lag that nears `FailureTimeoutSeconds`. Timeline and key ids stay in this row and the log, out of metric labels, so the metrics keep few series.

## Meta fields

Every row of a collection carries `Meta`, an object that describes the row's version: its revision, when it was written and by whom, and, in a temporal collection, when it is valid. You read its fields as `[Meta].[<field>]`, and never declare them.

```sql
FROM [Shop].[Prices] WHERE [Sku] = 'ELE-2001'
SELECT [Price], [Meta].[ValidFrom] AS [From], [Meta].[ValidTo] AS [To];
```

Returns:

| Price | From | To |
|---|---|---|
| 2490 | '2026-03-01T00:00:00Z' | NULL |

| Field | Type | Meaning |
|---|---|---|
| `[Meta].[ValidFrom]` | `DATETIME` (nullable) | When the version became valid, and `NULL` in a standard collection. |
| `[Meta].[ValidTo]` | `DATETIME` (nullable) | When the version stopped being valid, and `NULL` for the current one. |
| `[Meta].[Revision]` | `INT64` | The version's number, which rises with each write: the token [`EXPECTED REVISION`](dml.md) checks. |
| `[Meta].[CreatedBy]` | `BYTES` (nullable) | The actor a write named, as bytes ([attribution](maintenance.md#set-createdby)), and `NULL` when none was recorded. |
| `[Meta].[Sealed]` | `BOOL` | Whether the document is sealed against ordinary writes ([SEAL](dml.md)). |
| `[Meta].[CreatedAt]` | `DATETIME` | When the version was written, in UTC: the statement's `NOW`, or the `CREATEDAT` an `INSERT` or `UPSERT` gave ([creation timestamps](dml.md#createdat-creation-timestamps)). It is neither when the document was first created nor when its version became valid. |
| `[Meta].[SchemaVersion]` | `INT32` | The collection's schema version the version was written with. |

A query without `SELECT`, and `SELECT *`, add `Meta` after the declared fields, in this order ([Meta on the wire](../Protocol/rows.md#meta)). An explicit `SELECT` list carries it only when it names it. A bare `[Meta].[Revision]` in a `SELECT` returns the whole `Meta` object, as any nested path does, under the column name `Meta`: give it an alias, as above, to return the field as a column of its own.

```sql
FROM [Shop].[Prices] AS OF '2026-02-01T00:00:00Z'
WHERE [Meta].[ValidTo] IS NOT NULL
ORDER BY [Sku]
SELECT [Sku], [Price];
```

Returns:

| Sku | Price |
|---|---|
| 'CMP-1102' | 790 |
| 'ELE-2001' | 2690 |

### Rules

- Use `Meta` in `WHERE`, `ORDER BY`, `SELECT`, `EXPECTED REVISION`, grouping keys and aggregate arguments.
- `[Meta].[Revision]` compares as an `INT64` field does, and an ordered comparison with a whole number outside the `INT64` range fails with [`RANGE_LITERAL_OUT_OF_SIGNED_RANGE`](errors.md#range_literal_out_of_signed_range).
- `[Meta].[CreatedBy]` keeps the bytes as they are, valid UTF-8 or not. Equality and `IN` compare them byte for byte, `ORDER BY` and ranges compare them as unsigned bytes, and text operators do not take them. Compare it with a bound byte parameter, or with a Base64 literal such as `'BwAAAAAAAAA='`. A `COLLECTION` policy stores the actor's primary key in its binary form: an `INT64` key is its 8 little-endian bytes, so actor `7` reads back as `'BwAAAAAAAAA='`.
- `[Meta].[Sealed]` belongs to the document, not to one version: an `AS OF` read reports the seal as the snapshot of its transaction sees it ([what a server transaction gets](transactions.md#what-a-server-transaction-gets)).
- A join carries only the outer row's `Meta`. Project an inner row's `Meta` through a `WITH` query first.
- A row of an aggregation has no `Meta`, since it stands for no single version.
- `SELECT * EXCLUDE ([Meta])` fails with [`UNKNOWN_FIELD`](errors.md#unknown_field), since `Meta` is no declared field. `DESCRIBE COLLECTION` does not list it.
- `RETURNING [Meta].[Revision]` returns the version a write made ([RETURNING](dml.md#returning)).

## Common mistakes

<a id="pitfall-mnemic-namespace-is-reserved"></a>

**Changing a setting by writing to a `[Mnemic.Configuration]` collection.** The engine keeps `ALTER ENGINE SET ADMISSION`, `ALTER ENGINE SET SLOWQUERY` and `SET CREATEDBY` there, but those collections are storage, not something to query or write. Change them only with those statements, and read what is in force from `[Mnemic].[Capabilities]` and `[Mnemic].[CreatedBy]`.

<a id="pitfall-large-system-snapshots-can-use-rowsasync"></a>

**Leaving a large system result unread.** A large result of `[Mnemic].[Collections]`, `LIST QUERIES` or `[Mnemic].[Sessions]` streams, as a large query's rows do. Read it to the end or close it, as any result ([what a cancelled statement returns](cancellation.md#what-a-cancelled-statement-returns)).

**Expecting history from a virtual collection.** `AS OF` on `[Mnemic].[Health]` or any virtual collection fails with [`WRONG_OBJECT_TYPE`](errors.md#wrong_object_type). A virtual collection holds only the present.

## See also

- [Collections and fields](ddl.md) — `DESCRIBE COLLECTION` and the schema these rows describe
- [Engine health](health.md) — `[Mnemic].[Health]` and what a fault refuses
- [Planner statistics](analyze.md) — `[Mnemic].[Statistics]` and `ANALYZE`
- [Backup and maintenance](maintenance.md) — `SET CREATEDBY`, which `Meta.CreatedBy` follows
- [Recipes](examples.md#introspect-the-schema-via-system-virtual-collections) — reading the schema from these collections
