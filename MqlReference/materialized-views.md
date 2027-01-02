# Materialized views

Store a query's result as rows you read like a collection, refreshed when you ask or kept current on every write.

## What it is

A materialized view stores the rows of a read query in a collection of the view's name. A read of the view reads those rows, through indexes of its own, and does not run the query again. A `MANUAL` view keeps its rows until you refresh it. An `INCREMENTAL` view keeps them current, in the transaction of every write to the collections its query reads.

This view keeps each product's sales current as order lines are written:

```sql
BEGIN MIGRATION 1;
CREATE MATERIALIZED VIEW [Shop].[ProductSales]
WITH (REFRESH = INCREMENTAL, PRIMARY KEY = [Sku]) AS
FROM [Shop].[Lines] GROUP BY [Sku]
SELECT [Sku], COUNT(*) AS [Lines], SUM([Quantity]) AS [Units];
COMMIT MIGRATION;

FROM [Shop].[ProductSales] ORDER BY [Sku] SELECT [Sku], [Lines], [Units];
```

Returns:

| Sku | Lines | Units |
|---|---|---|
| 'CMP-1101' | 2 | 2 |
| 'CMP-1102' | 2 | 3 |
| 'ELE-2001' | 2 | 2 |

A new line changes its product's row in the same transaction:

```sql
INSERT INTO [Shop].[Lines] (
  [OrderId]: '10000000-0000-4000-8000-000000000004',
  [Sku]: 'CMP-1102', [Quantity]: 4, [UnitPrice]: 690
);

FROM [Shop].[ProductSales] WHERE [Sku] = 'CMP-1102' SELECT [Sku], [Lines], [Units];
```

Returns:

| Sku | Lines | Units |
|---|---|---|
| 'CMP-1102' | 3 | 7 |

A materialized view differs from a plain [view](views.md), which stores nothing and runs its query on every read:

| | View | Materialized view |
|---|---|---|
| Stores | The query | The query's rows |
| A read costs | Running the query | Reading a collection |
| Freshness | Always current | `MANUAL`: as of the last refresh. `INCREMENTAL`: current. |
| Indexes | None of its own | `CREATE INDEX`, as on a collection |
| Catalog | `[Mnemic].[Views]` | `[Mnemic].[MaterializedViews]` |

<a id="syntax-create--alter--refresh--drop-materialized-view"></a>

## CREATE MATERIALIZED VIEW

`CREATE MATERIALIZED VIEW` runs a read query once and stores its rows under the view's name.

```
CREATE MATERIALIZED VIEW <view>
  WITH (REFRESH = { MANUAL | INCREMENTAL }, PRIMARY KEY = <field>)
  AS <query>
```

A `MANUAL` view keeps the rows it stored, so a later write does not show in it:

```sql
BEGIN MIGRATION 2;
CREATE MATERIALIZED VIEW [Shop].[CustomerOrders]
WITH (REFRESH = MANUAL, PRIMARY KEY = [CustomerId]) AS
FROM [Shop].[Orders] GROUP BY [CustomerId]
SELECT [CustomerId], COUNT(*) AS [Orders];
COMMIT MIGRATION;

INSERT INTO [Shop].[Orders] ([CustomerId]: 2);

FROM [Shop].[CustomerOrders] ORDER BY [CustomerId] SELECT [CustomerId], [Orders];
```

Returns:

| CustomerId | Orders |
|---|---|
| 1 | 2 |
| 2 | 1 |
| 3 | 1 |

### Clauses

| Clause | Meaning |
|---|---|
| `REFRESH = MANUAL` | The view keeps its rows until [`REFRESH MATERIALIZED VIEW`](#refresh-materialized-view). |
| `REFRESH = INCREMENTAL` | The view's rows change in the transaction of every write to the collections its query reads ([how](#maintenance-execution-classes)). |
| `PRIMARY KEY = <field>` | The output field that identifies a row of the view. It is required, and is never derived. |
| `AS <query>` | A read query: it starts with `FROM`, `WITH` or a set operation. |

### Rules

- The `PRIMARY KEY` names one field the query projects, of a type that can key a collection: `INT8`, `INT16`, `INT32`, `INT64`, `GUID`, `STRING` or `BYTES`, and not a `PINNED` reference ([field modifiers](ddl.md#field-modifiers)). A `DATETIME`, `DECIMAL`, `ARRAY` or `VECTOR` key, also as a `GROUP BY` key, and a key the query does not project fail with [`INVALID_DEFINITION`](errors.md#invalid_definition).
- The key's values are unique across the query's result, and never `NULL`, or the statement fails with [`UNIQUE_VIOLATION`](errors.md#unique_violation) or [`NOT_NULL_VIOLATION`](errors.md#not_null_violation). For a view that groups, use the `GROUP BY` key. A `CREATE UNIQUE INDEX` on the view holds for every result too.
- The query binds when the view is created, in either mode: every field it names, anywhere in the query, must be one its sources declare ([`UNKNOWN_FIELD`](errors.md#unknown_field)). A migration that later changes a source checks the view again.
- No output column is named `Meta` or `Envelope` ([`RESERVED_NAME`](errors.md#reserved_name)): every read of the view shows its own row metadata under `Meta`. Name a metadata column with `AS`, as in `[Meta].[CreatedBy] AS [Author]`.
- An array element path cannot stand where one value per row is read ([`FEATURE_NOT_SUPPORTED`](errors.md#feature_not_supported), [element paths read no single value](queries.md#array-element-paths-read-no-single-value)).
- The name is no collection's or view's ([`DUPLICATE_NAME`](errors.md#duplicate_name)), holds none of the segments `__refresh_`, `__alter_` and `__retired_` ([`RESERVED_NAME`](errors.md#reserved_name)), and is outside `[Mnemic]` and `[Mnemic.*]` ([`RESERVED_NAMESPACE`](errors.md#reserved_namespace)).
- The view stores values, not their sources' rules. Defaults and `CHECK` constraints stay on the source, and a computed column becomes an ordinary stored field. A projected reference keeps its target but enforces no foreign key and copies no `ON REMOVE` action.
- A projected [CreatedBy attribution column](queries.md#createdby-attribution-columns), such as `[Meta].[CreatedBy] AS [Author]`, stays marked as one in the view.
- `CREATE MATERIALIZED VIEW` runs in a migration ([`INVALID_TRANSACTION_STATE`](errors.md#invalid_transaction_state) outside one). Later statements of the migration read the view at once, and other sessions once the migration commits.

<a id="seed-an-incremental-chain-after-source-writes"></a>

### Create a view after writes in the same migration

An `INCREMENTAL` view created in a migration includes the migration's own earlier writes, and a view can read another view created before it. Writes after `CREATE` maintain both at once:

```sql
BEGIN MIGRATION 3;
INSERT INTO [Shop].[Reviews] ([Sku]: 'HOM-3002', [Stars]: 4);
CREATE MATERIALIZED VIEW [Shop].[ReviewScores]
WITH (REFRESH = INCREMENTAL, PRIMARY KEY = [Id]) AS
FROM [Shop].[Reviews] SELECT [Id], [Sku], [Stars];
CREATE MATERIALIZED VIEW [Shop].[GoodReviews]
WITH (REFRESH = INCREMENTAL, PRIMARY KEY = [Id]) AS
FROM [Shop].[ReviewScores] WHERE [Stars] >= 4 SELECT [Id], [Sku];
UPDATE [Shop].[Reviews] SET ([Stars]: 5) WHERE [Sku] = 'CMP-1101';
COMMIT MIGRATION;

FROM [Shop].[GoodReviews] ORDER BY [Sku] SELECT [Sku];
```

Returns:

| Sku |
|---|
| 'CMP-1101' |
| 'CMP-1102' |
| 'ELE-2001' |
| 'HOM-3002' |

`ABORT MIGRATION` instead removes both views and undoes the insert.

This migration wrote to the sources before `CREATE`, so other sessions' writes to them are held until it commits or aborts. In a migration that writes no source before `CREATE`, those writes go on while the view fills ([writes while a view is created](#writes-while-a-view-is-created)). A held write fails once the migration ends, with the transient [`CATALOG_PUBLICATION_RETRY`](errors.md#catalog_publication_retry) or [`STRUCTURAL_WRITE_UNAVAILABLE`](errors.md#structural_write_unavailable), or with [`STRUCTURAL_WRITE_UNAVAILABLE`](errors.md#structural_write_unavailable) once it has waited 30 seconds, the engine's lock timeout. Run it again after the migration ends. Reads of the sources wait too, and fail with [`LOCK_TIMEOUT`](errors.md#lock_timeout) after 30 seconds.

<a id="incremental-primary-key-aliases"></a>

### Key a view by an alias

The key can carry another name than the source's key, through `AS` or a wildcard `RENAME`. `PRIMARY KEY` names the output field:

```sql
BEGIN MIGRATION 4;
CREATE MATERIALIZED VIEW [Shop].[ByCode]
WITH (REFRESH = INCREMENTAL, PRIMARY KEY = [Code]) AS
FROM [Shop].[Products] SELECT [Sku] AS [Code], [Name];
CREATE MATERIALIZED VIEW [Shop].[AllByCode]
WITH (REFRESH = INCREMENTAL, PRIMARY KEY = [Code]) AS
FROM [Shop].[Products] SELECT * RENAME ([Sku] AS [Code]);
COMMIT MIGRATION;

FROM [Shop].[ByCode] ORDER BY [Code] SELECT [Code], [Name];
```

Returns:

| Code | Name |
|---|---|
| 'CMP-1101' | 'Mechanical keyboard' |
| 'CMP-1102' | 'Ergonomic mouse' |
| 'ELE-2001' | 'Aurora headphones' |
| 'HOM-3002' | 'Ceramic mug set' |

Both views keep the source's key values and change one row per source write.

## Read a materialized view

Read a materialized view as a collection, and give it indexes with [`CREATE INDEX`](indexes.md):

```sql
BEGIN MIGRATION 5;
CREATE INDEX ON [Shop].[ProductSales] ([Units]);
COMMIT MIGRATION;

EXPLAIN FROM [Shop].[ProductSales] WHERE [Units] > 2 SELECT [Sku], [Units];
```

Returns:

| Operation | Strategy | Index | Direction | EarlyExit | FilterCount | Notes | EstimatedRows | Collection |
|---|---|---|---|---|---|---|---|---|
| 'Select' | 'SecondaryRange' | 'Units' | 'None' | FALSE | 1 | NULL | NULL | '[Shop].[ProductSales]' |

A read without `SELECT` returns the view's fields and its own `Meta`, as a read of a collection does. Only the engine writes a view's rows. A write that targets one fails with [`MATERIALIZED_VIEW_READ_ONLY`](errors.md#materialized_view_read_only):

```sql
-- fails with MATERIALIZED_VIEW_READ_ONLY
DELETE FROM [Shop].[ProductSales] WHERE [Sku] = 'CMP-1102';
```

<a id="refresh-transaction-scope"></a>

## REFRESH MATERIALIZED VIEW

`REFRESH MATERIALIZED VIEW` runs a view's query again and replaces its rows. `EXPLAIN REFRESH` shows the plan of that query without running it.

```
REFRESH MATERIALIZED VIEW <view>
EXPLAIN [ANALYZE] REFRESH MATERIALIZED VIEW <view>
```

```sql
BEGIN MIGRATION 6;
REFRESH MATERIALIZED VIEW [Shop].[CustomerOrders];
COMMIT MIGRATION;

FROM [Shop].[CustomerOrders] ORDER BY [CustomerId] SELECT [CustomerId], [Orders];
```

Returns:

| CustomerId | Orders |
|---|---|
| 1 | 2 |
| 2 | 2 |
| 3 | 1 |

```sql
EXPLAIN REFRESH MATERIALIZED VIEW [Shop].[CustomerOrders];
```

Returns:

| Operation | Strategy | Index | Direction | EarlyExit | FilterCount | Notes | EstimatedRows | Collection |
|---|---|---|---|---|---|---|---|---|
| 'Select' | 'HashAggregation' | NULL | 'None' | FALSE | 0 | 'Inner strategy: FullScan. GROUP BY: CustomerId. Aggregates: COUNT(*) AS Orders.' | 5 | '[Shop].[Orders]' |

### Rules

- `REFRESH` runs inside a migration. On its own and inside `BEGIN TRANSACTION` it fails with [`INVALID_TRANSACTION_STATE`](errors.md#invalid_transaction_state).
- The new rows, the view's indexes and its `LastRefreshedAt` commit together with the migration. Later statements of the migration read the new rows at once, and other sessions read the old ones until the migration commits. `ABORT MIGRATION` keeps the old rows and time.
- Another session reads all of the old rows or all of the new ones, never an empty or partial view. A statement that reads the view before `COMMIT MIGRATION` answered may wait until the commit is visible, and then reads the new rows. Statements of other collections do not wait. The wait ends when the statement is cancelled, reaches its timeout or a migration drains it, as for any statement, and `EXPLAIN ANALYZE` counts it in the statement's `ElapsedMicros`.
- A transaction that began before the migration committed fails its next read of the view with [`SNAPSHOT_SCHEMA_CHANGED`](errors.md#snapshot_schema_changed), since its snapshot holds none of the new rows, and so can one that began before `COMMIT MIGRATION` answered. Run the whole transaction again.
- Every index of the view, including its expiry policies, is built on the new rows before they replace the old ones. An index that cannot be built, such as a unique index two rows break with [`UNIQUE_VIOLATION`](errors.md#unique_violation), refuses the refresh and keeps the old rows. A [vector index](vectors.md) the new rows cannot satisfy refuses it with [`DEPENDENT_OBJECTS_EXIST`](errors.md#dependent_objects_exist).
- A refresh rebuilds the `INCREMENTAL` views that read the view, in the same migration. It stops at a `MANUAL` view, which keeps its rows until it is refreshed itself.
- Triggers on the view stay registered, and fire for no row of a refresh.
- An `INCREMENTAL` view can be refreshed too, which rebuilds its rows.
- A second `REFRESH` of a view in one migration replaces the first one's rows, so only the last publishes.
- `EXPLAIN REFRESH` changes neither the rows nor `LastRefreshedAt`. `EXPLAIN ANALYZE REFRESH` runs the query to measure it, and stores nothing.

<a id="refresh-an-upstream-snapshot-and-its-maintained-descendants"></a>

### Refresh a view and the views that read it

Here a `MANUAL` view of stock feeds an `INCREMENTAL` view of the well-stocked products. A change to the stock shows in neither until the `MANUAL` view is refreshed:

```sql
BEGIN MIGRATION 7;
CREATE MATERIALIZED VIEW [Shop].[StockSnapshot]
WITH (REFRESH = MANUAL, PRIMARY KEY = [Sku]) AS
FROM [Shop].[Products] SELECT [Sku], [Stock];
CREATE MATERIALIZED VIEW [Shop].[WellStocked]
WITH (REFRESH = INCREMENTAL, PRIMARY KEY = [Sku]) AS
FROM [Shop].[StockSnapshot] WHERE [Stock] > 20 SELECT [Sku], [Stock];
COMMIT MIGRATION;

UPDATE [Shop].[Products] SET ([Stock]: 25) WHERE [Sku] = 'ELE-2001';
```

The refresh rebuilds both views, and a read inside the migration sees both:

```sql
BEGIN MIGRATION 8;
REFRESH MATERIALIZED VIEW [Shop].[StockSnapshot];

FROM [Shop].[WellStocked] ORDER BY [Sku] SELECT [Sku], [Stock];
```

Returns:

| Sku | Stock |
|---|---|
| 'CMP-1101' | 30 |
| 'CMP-1102' | 45 |
| 'ELE-2001' | 25 |

Until the migration commits, other sessions read both views as they were. Commit it to publish both:

```sql
COMMIT MIGRATION;
```

## ALTER MATERIALIZED VIEW

`ALTER MATERIALIZED VIEW` replaces a view's mode, key and query, and keeps its identity.

```
ALTER MATERIALIZED VIEW <view>
  WITH (REFRESH = { MANUAL | INCREMENTAL }, PRIMARY KEY = <field>)
  AS <query>
```

This makes the `MANUAL` order counts `INCREMENTAL`, so a new order shows at once:

```sql
BEGIN MIGRATION 9;
ALTER MATERIALIZED VIEW [Shop].[CustomerOrders]
WITH (REFRESH = INCREMENTAL, PRIMARY KEY = [CustomerId]) AS
FROM [Shop].[Orders] GROUP BY [CustomerId]
SELECT [CustomerId], COUNT(*) AS [Orders];
COMMIT MIGRATION;

INSERT INTO [Shop].[Orders] ([CustomerId]: 3);

FROM [Shop].[CustomerOrders] WHERE [CustomerId] = 3 SELECT [CustomerId], [Orders];
```

Returns:

| CustomerId | Orders |
|---|---|
| 3 | 2 |

### Rules

- `ALTER` replaces the whole definition: give the mode, the key and the query, even those that stay the same.
- The view keeps its `Id` and `CreatedAt`, and every index whose fields the new rows still have.
- The new rows, definition, indexes and mode commit with the migration, as a [refresh](#refresh-materialized-view)'s do. Later statements of the migration read them at once, and a failed build or `ABORT MIGRATION` keeps the old view.
- `ALTER` rebuilds the `INCREMENTAL` views that read the view, and stops at a `MANUAL` one. A view or trigger that reads the view must still bind to the new rows. A field the new rows lack fails with [`UNKNOWN_FIELD`](errors.md#unknown_field), and the migration ends.
- To change a view's fields, use `ALTER MATERIALIZED VIEW`. `ALTER COLLECTION` refuses a view with [`WRONG_OBJECT_TYPE`](errors.md#wrong_object_type).

<a id="retarget-a-snapshot-and-remove-its-former-source"></a>

### Read another source, and drop the old one

`ALTER` can move a view to another source, and the old source can then be dropped in the same migration, since the view then reads the new source only:

```sql
BEGIN MIGRATION 10;
CREATE VIEW [Shop].[Stocked] AS
FROM [Shop].[Products] WHERE [Stock] > 0 SELECT [Sku], [Stock];
CREATE MATERIALIZED VIEW [Shop].[Snapshot]
WITH (REFRESH = MANUAL, PRIMARY KEY = [Sku]) AS
FROM [Shop].[Stocked] SELECT [Sku], [Stock];
COMMIT MIGRATION;

BEGIN MIGRATION 11;
CREATE COLLECTION [Shop].[Warehouse] WITH SCHEMA ([Sku] STRING PRIMARY KEY, [Stock] INT32 NOT NULL);
INSERT INTO [Shop].[Warehouse] ([Sku]: 'ELE-2001', [Stock]: 40);
ALTER MATERIALIZED VIEW [Shop].[Snapshot]
WITH (REFRESH = MANUAL, PRIMARY KEY = [Sku]) AS
FROM [Shop].[Warehouse] SELECT [Sku], [Stock];
DROP VIEW [Shop].[Stocked];
COMMIT MIGRATION;

FROM [Shop].[Snapshot] SELECT [Sku], [Stock];
```

Returns:

| Sku | Stock |
|---|---|
| 'ELE-2001' | 40 |

`ABORT MIGRATION` would restore the old rows, the view `[Shop].[Stocked]` and the collection's absence together.

## DROP MATERIALIZED VIEW

`DROP MATERIALIZED VIEW` deletes a view, its rows and its indexes.

```
DROP MATERIALIZED VIEW <view>
```

A view that an `INCREMENTAL` view reads cannot be dropped alone, and fails with [`DEPENDENT_OBJECTS_EXIST`](errors.md#dependent_objects_exist):

```sql
-- fails with DEPENDENT_OBJECTS_EXIST
BEGIN MIGRATION 12;
DROP MATERIALIZED VIEW [Shop].[StockSnapshot];
```

Drop the views that read it first, in the same migration:

```sql
BEGIN MIGRATION 12;
DROP MATERIALIZED VIEW [Shop].[WellStocked];
DROP MATERIALIZED VIEW [Shop].[StockSnapshot];
COMMIT MIGRATION;
```

`DROP MATERIALIZED VIEW` also fails with [`DEPENDENT_OBJECTS_EXIST`](errors.md#dependent_objects_exist) while a plain view, a `MANUAL` view's query or another collection's trigger reads the view. Use it, not `DROP COLLECTION`, which refuses a materialized view with [`WRONG_OBJECT_TYPE`](errors.md#wrong_object_type).

<a id="replace-a-materialized-view-under-the-same-name"></a>

### Replace a view under the same name

A `DROP` followed by a `CREATE` of the same name, in either mode, replaces the view in one migration. The new view gets a new `Id`, which `ALTER` would keep:

```sql
BEGIN MIGRATION 13;
DROP MATERIALIZED VIEW [Shop].[GoodReviews];
DROP MATERIALIZED VIEW [Shop].[ReviewScores];
CREATE MATERIALIZED VIEW [Shop].[ReviewScores]
WITH (REFRESH = INCREMENTAL, PRIMARY KEY = [Id]) AS
FROM [Shop].[Reviews] SELECT [Id], [Sku], [Stars] * 20 AS [Percent];
UPDATE [Shop].[Reviews] SET ([Stars]: 2) WHERE [Sku] = 'HOM-3002';
COMMIT MIGRATION;

FROM [Shop].[ReviewScores] ORDER BY [Sku] SELECT [Sku], [Percent];
```

Returns:

| Sku | Percent |
|---|---|
| 'CMP-1101' | 100 |
| 'CMP-1102' | 80 |
| 'ELE-2001' | 100 |
| 'HOM-3002' | 40 |

The new view is maintained from the update at once: the review of `HOM-3002` had 4 stars and now has 2, so its `Percent` is 40. `ABORT MIGRATION` would restore both old views.

## Read the catalog

`[Mnemic].[MaterializedViews]` holds one row per view:

```sql
FROM [Mnemic].[MaterializedViews] ORDER BY [Name] SELECT [Name], [PrimaryKeyField], [RefreshMode];
```

Returns:

| Name | PrimaryKeyField | RefreshMode |
|---|---|---|
| '[Shop].[AllByCode]' | 'Code' | 1 |
| '[Shop].[ByCode]' | 'Code' | 1 |
| '[Shop].[CustomerOrders]' | 'CustomerId' | 1 |
| '[Shop].[ProductSales]' | 'Sku' | 1 |
| '[Shop].[ReviewScores]' | 'Id' | 1 |
| '[Shop].[Snapshot]' | 'Sku' | 0 |

| Field | Type | Notes |
|---|---|---|
| `Id` | `GUID` | The view's identity. `ALTER` keeps it, and `DROP` with a new `CREATE` makes another. |
| `Name` | `STRING` | The view's current name. |
| `NamespaceId` | `GUID` | The identity of the view's namespace, which stays the same when the namespace is renamed. |
| `BodyText` | `STRING` | The query, in canonical text with the current names of the objects it reads. |
| `PrimaryKeyField` | `STRING` | The field `WITH (PRIMARY KEY = …)` names. |
| `RefreshMode` | `INT8` | `0` for `MANUAL`, `1` for `INCREMENTAL`. |
| `CreatedAt` | `DATETIME` | When the view was created. `ALTER` keeps it. |
| `LastRefreshedAt` | `DATETIME` | When the view's current rows were built, by `CREATE`, `ALTER` or the last `REFRESH`. |

A view survives a restart with nothing more to do. A stored query that is no read query fails with [`DDL_CATALOG_BODY_INVALID`](errors.md#engine-faults) when the database opens.

## References to a materialized view

A field declared `REFERENCES <view>` refers to the view, whatever rows it holds. Each `REFRESH`, `ALTER MATERIALIZED VIEW` or source change that rebuilds the view moves the reference to the new rows in the same migration. Writes are then checked against the view's current rows.

A key that the old rows held and the new ones do not is removed from the view. Its references get their `ON REMOVE` action inside the migration, as for a deleted row:

| Action | When a key leaves the view |
|---|---|
| `Restrict` | The `REFRESH` or `ALTER` fails with [`FK_VIOLATION`](errors.md#fk_violation), and the migration rolls back. |
| `Cascade` | The referencing document is deleted, or the key is removed from a reference array. |
| `SetNull` | The reference is cleared. |

Here newsletters go to Swedish customers. When a customer moves away, the next refresh deletes the customer's newsletter:

```sql
BEGIN MIGRATION 14;
CREATE MATERIALIZED VIEW [Shop].[Swedes]
WITH (REFRESH = MANUAL, PRIMARY KEY = [Id]) AS
FROM [Shop].[Customers] WHERE [Country] = 'SE' SELECT [Id], [Name];
CREATE COLLECTION [Shop].[Newsletters] WITH SCHEMA (
  [Id] INT32 PRIMARY KEY,
  [Customer] INT32 NOT NULL REFERENCES [Shop].[Swedes] ON REMOVE Cascade
);
COMMIT MIGRATION;

INSERT INTO [Shop].[Newsletters] (([Id]: 1, [Customer]: 1), ([Id]: 2, [Customer]: 3));
UPDATE [Shop].[Customers] SET ([Country]: 'NO') WHERE [Id] = 3;

BEGIN MIGRATION 15;
REFRESH MATERIALIZED VIEW [Shop].[Swedes];
COMMIT MIGRATION;

FROM [Shop].[Newsletters] SELECT [Id], [Customer];
```

Returns:

| Id | Customer |
|---|---|
| 1 | 1 |

- Writers of collections that refer to the view are held until the replacing migration commits or aborts. A held write then fails with the transient [`CATALOG_PUBLICATION_RETRY`](errors.md#catalog_publication_retry) or [`STRUCTURAL_WRITE_UNAVAILABLE`](errors.md#structural_write_unavailable), and its retry is checked against the published view. Readers do not wait.
- `ABORT MIGRATION` restores the old rows together with every row an action changed.
- A replacement cannot change the key type of a view that a collection refers to, or that the [`SET CREATEDBY COLLECTION`](maintenance.md#set-createdby) policy names: it fails with [`DEPENDENT_OBJECTS_EXIST`](errors.md#dependent_objects_exist), naming the reference or the policy. A view nothing refers to may change its key type, and its seals do not carry over.
- As the `CREATEDBY` target, the view's new rows check the actors of later writes. A key that leaves the view while a retained version names it as an actor fails the `REFRESH` or `ALTER` with [`CREATEDBY_ACTOR_REFERENCED`](errors.md#createdby_actor_referenced).

## Source schema changes

`ALTER COLLECTION` on a source succeeds only while every view that reads it still binds and still projects its key. A change that removes a field a view reads fails with [`UNKNOWN_FIELD`](errors.md#unknown_field), and the migration ends. The message names the view and the field, starting `Invalid definition for materialized view`. The check reads the migration's own earlier changes to views, and runs again at commit against the definitions committed by then. A source changed outside the migration in the meantime fails `COMMIT MIGRATION` with the transient [`MIGRATION_CONFLICT`](errors.md#migration_conflict), so run the migration again.

- A `MANUAL` view keeps its rows and fields until it is refreshed.
- An `INCREMENTAL` view is rebuilt in the migration when its fields or computed values change, or when the change writes or removes stored values the view reads. That covers the defaults `ADD SUBTYPE` writes, and a field one subtype drops while another declares it. Views that read it are rebuilt in turn, up to a `MANUAL` one.
- A change that leaves the view's fields and stored values as they are keeps its rows.
- The source's change, the views' rows, their indexes and refresh times commit together. A rebuild fires no row trigger.
- `ALTER TYPE` changes that reach a source through `EXTENDS` or a composite field apply the same way, to every affected source before a shared view is rebuilt.

<a id="maintenance-execution-classes"></a>

## How an INCREMENTAL view stays current

An `INCREMENTAL` view changes in the transaction of every write to its sources, so a read after the write's commit sees it. The work a write costs depends on the view's query, which falls into one of three classes. Every class gives the same rows a `REFRESH` of the query would.

### One row per write

A view of one ordinary, non-temporal collection, whose query filters and projects each row on its own, changes only the row of the source key a write touches:

- The query projects source fields, including the source's key, and scalar computed expressions, with an optional `WHERE` on the row's stored fields.
- `SELECT *`, qualified wildcards, an omitted `SELECT` and `EXCLUDE`, `REPLACE` and `RENAME` work, also on nested objects and arrays. The key projects the source's key, under its own name or an alias.
- Computed values, including virtual computed fields and `NOW`, are taken when the row is written, so time passing alone changes no row.
- Selecting a nested path, such as `[Dimensions].[Width]`, stores its whole parent object once.
- Subtypes keep their own fields, and a field the row's subtype lacks is `NULL`. A field the subtypes declare with types that do not agree fails with [`TYPE_MISMATCH`](errors.md#type_mismatch) when the view is created.
- `SELECT` can read the row's metadata, as `[Meta].[Revision] * 10 AS [Rev10]`. A `WHERE` on metadata fails with [`INVALID_DEFINITION`](errors.md#invalid_definition), since the stored row carries none: `INCREMENTAL mat view rejected: Unknown field 'Meta.Revision' in row predicate.`

### One group per write

A view that groups one collection without subtypes by one stored field, its `PRIMARY KEY`, changes only the groups a write's old and new rows belong to. Its `WHERE` compares stored fields with constants, and it uses no `DISTINCT`, window, ordering, paging, temporal clause or subquery. `[Shop].[ProductSales]` above is such a view. Each touched group's row changes in place:

- `COUNT(*)` and `COUNT([F])` add and subtract the changed row, and `COUNT([F])` skips `NULL`.
- `SUM([F])` of an `INT8` to `INT64` field adds and subtracts the value, and is `NULL` while the group holds no value that is not `NULL`.
- `AVG([F])` of an integer field follows from a projected `SUM([F])` and the field's count of values.
- `MIN([F])` and `MAX([F])` take a new value that passes the stored one.
- A group's first row inserts its row, and a group whose count reaches 0 is deleted.

A change these columns cannot decide recomputes only that group, by running the query for its key. That happens when a row leaves a group and the view projects no `COUNT(*)` to tell whether the group emptied, or no count of a `SUM`'s field to tell whether the sum became `NULL`. It also happens when the row that leaves holds the group's `MIN` or `MAX`, or the spelling the view stores for a `STRING` key or extremum. `HAVING`, an expression over aggregates, a `SUM` or `AVG` of a `FLOAT` or `DECIMAL` field, and an aggregate with `FILTER`, `DISTINCT` or an expression recompute every group a write touches. Without an index on the grouping key, that scans the collection.

To keep every change in place, project `COUNT(*)`, and `COUNT([F])` beside `SUM([F])` and `AVG([F])` of a nullable field:

```sql
BEGIN MIGRATION 16;
CREATE MATERIALIZED VIEW [Shop].[SkuRevenue]
WITH (REFRESH = INCREMENTAL, PRIMARY KEY = [Sku]) AS
FROM [Shop].[Lines] WHERE [Quantity] > 0 GROUP BY [Sku]
SELECT [Sku], COUNT(*) AS [Lines], SUM([Quantity]) AS [Units],
  COUNT([Quantity]) AS [Counted], AVG([Quantity]) AS [Average];
COMMIT MIGRATION;
```

A group total outside `INT64` fails the write with [`INVALID_VALUE`](errors.md#invalid_value), and a row whose grouping key is `NULL` fails it with [`NOT_NULL_VIOLATION`](errors.md#not_null_violation), as a refresh does. Text that differs only in letter case, a `DECIMAL` that differs only in scale and a `DATETIME` that differs only in offset are one value. So a group's key or extremum is spelled as one of its rows spells it, which may differ from the spelling a refresh picks, but never the value.

### The whole query per write

Every other query runs whole in the transaction of each write to any of its sources: a `JOIN`, other grouping, `DISTINCT`, windows, subqueries, ordering and paging, temporal clauses, a plain view as source, and expressions that read another `SELECT` item's alias. The result is compared with the view's rows by key: keys that left are deleted, changed rows updated and new keys inserted, and unchanged rows are not written. A result that repeats a key fails the write with [`UNIQUE_VIOLATION`](errors.md#unique_violation). The key only has to be unique in the result, and need not be a source's key.

Writers of one such view's sources take turns: a write outside a transaction waits for the transaction that maintains the view and runs again, and a write in a transaction fails with [`TX_CONFLICT_FWW`](errors.md#tx_conflict_fww) while another open transaction maintains it. In a transaction, the query also fails with `TX_CONFLICT_FWW` when a commit after `BEGIN` changed a source. These views are correct, but one write can cost the whole query. Watch the [view metrics](#observe-maintenance), and use `MANUAL` where that cost does not fit.

### Temporal sources

A view of a [temporal collection](temporal.md) runs its whole query on each write, including `CANCEL VERSION`. It also runs it when a future version starts or a current one ends, including a scheduled `DELETE ... AT`. A run that fails at such a moment is retried, and the moment counts as delivered only once the view is current. Moments that pass while the database is closed, or before its first statement after a start, are made up for in the background when that statement comes. Until that is done, a moment after the start, the view can still show the rows from before. The rows a temporal expiry's `ON REMOVE Cascade` or `SetNull` action changes maintain their own collections' views too.

A query of the collection sees a version begin or end at its instant. The view, the rows that refer to an ended version and the subscribers of the collection follow within milliseconds as a rule, and later in two cases:

- **An open transaction has written the collection.** It holds the view until it ends, so the view and the subscribers wait for that.
- **Clients write the collection without a pause.** The server lets them go first, and holds out longer against the next one each time. The change comes through in about half a second when the view's query takes 100 milliseconds. A query that takes longer needs about four times as long as it takes itself. A client that writes at that moment waits for the server and does not fail because of it.

Other collections wait in neither case. While a migration that has dropped, refreshed or altered a view is open, subscribers and the collection's other views follow as usual. That view catches up in the background after the migration ends. Some migrations do hold the beginnings and ends back until they end, so keep them short:

- One that changes the schema of the collection, or of another collection that a view reads together with it.
- One that drops a view and then creates a view over the collection.
- One that drops, refreshes or alters a view that reads another materialized view over the collection, and leaves that other view as it is.
- One that renames a view over the collection or creates an index on it.

A migration that drops two views of one temporal collection can fail with [`LOCK_TIMEOUT`](errors.md#lock_timeout) when a version begins or ends at that moment. Run it again.

A query that reads a [`SERIES`](series.md#series) runs whole when its stored collection changes, and samples `NOW` in the series bounds then. An `INCREMENTAL` query that reads no stored collection, such as a series alone, has nothing to stay current from, and fails with [`INVALID_DEFINITION`](errors.md#invalid_definition). Use `REFRESH = MANUAL` for it.

<a id="plain-views-as-maintained-sources"></a>

### Plain views as sources

An `INCREMENTAL` view can read [plain views](views.md), including chains of them and views changed earlier in the same migration. It runs its whole query when any collection underneath changes. `ALTER VIEW` and `CREATE OR REPLACE VIEW` rebuild such views in the same migration, which can move a view to another collection without recreating it. A rename of the plain view rebuilds nothing.

<a id="maintain-a-projection-through-a-plain-view"></a>

```sql
BEGIN MIGRATION 17;
CREATE VIEW [Shop].[Available] AS
FROM [Shop].[Products] WHERE [Stock] > 0 SELECT [Sku], [Stock];
CREATE MATERIALIZED VIEW [Shop].[AvailableCopy]
WITH (REFRESH = INCREMENTAL, PRIMARY KEY = [Sku]) AS
FROM [Shop].[Available] SELECT [Sku], [Stock];
COMMIT MIGRATION;

BEGIN MIGRATION 18;
ALTER VIEW [Shop].[Available] AS
FROM [Shop].[Products] WHERE [Stock] > 0 SELECT [Sku], [Products].[Stock] * 2 AS [Stock];
COMMIT MIGRATION;

UPDATE [Shop].[Products] SET ([Stock]: 50) WHERE [Sku] = 'CMP-1101';

FROM [Shop].[AvailableCopy] ORDER BY [Sku] SELECT [Sku], [Stock];
```

Returns:

| Sku | Stock |
|---|---|
| 'CMP-1101' | 100 |
| 'CMP-1102' | 90 |
| 'ELE-2001' | 50 |

The `ALTER VIEW` rebuilt the materialized view in its migration, and the update then ran the new query. The computed item qualifies `[Products].[Stock]`, because its alias repeats the input's name ([alias rules](queries.md#alias-repeating-an-input-field)).

<a id="lifecycle-and-dependency-rules"></a>

## Rules

- **Only the engine writes a view's rows.** `INSERT`, `UPDATE`, `REPLACE`, `DELETE`, `SEAL`, `UNSEAL` and `CANCEL VERSION` on a view fail with [`MATERIALIZED_VIEW_READ_ONLY`](errors.md#materialized_view_read_only), also after the database reopens.
- **Triggers on a view fire for its net changes.** A key that enters the view fires `INSERT`, a key whose row changes fires `UPDATE` with the old row as `OLD`, and a key that leaves fires `DELETE`. A row that stays the same fires nothing, so a [trigger](triggers.md)-kept copy of the view stays equal to it. `REFRESH`, `ALTER` and rebuilds fire no row triggers.
- **A view is current before `AFTER` triggers run.** A write's view maintenance completes before its `AFTER` triggers, so a trigger body reads the view's new row. A failure in either rolls back the write, the view and the trigger's effects.
- **Seals.** A sealed row of the view keeps its seal through refreshes and rebuilds, and a change that would rewrite it fails the source write with [`DOCUMENT_SEALED`](errors.md#document_sealed). A `SEAL` or `UNSEAL` of a source row changes `[Meta].[Sealed]`, so it maintains the views that read row metadata, and costs the other views nothing.
- **Statistics follow the view.** A [`CREATE STATISTICS`](analyze.md#declaring-column-group-statistics) declaration on a view moves to the rows each refresh, `ALTER` or rebuild publishes. A declaration on a field the replacement does not store as a scalar is dropped, as `DROP FIELD` drops it. The new rows start without collected statistics.
- **Nothing a view reads can be dropped under it.** `DROP COLLECTION` and `DROP VIEW` refuse a collection or plain view that a materialized view reads with [`DEPENDENT_OBJECTS_EXIST`](errors.md#dependent_objects_exist), in either mode, and for a `MANUAL` view anywhere in its query. Drop the views first. A migration's own earlier changes count, so drop a chain from the outside in, in one migration.
- **Renames keep views bound.** `ALTER COLLECTION ... RENAME TO` renames a source or the view itself, and `ALTER NAMESPACE ... RENAME TO` moves every source and view in it. A view keeps its identity, rows, indexes, creation and refresh times, and a `MANUAL` view keeps its rows. Later statements in the migration name the view by its new name. A name that another object takes later never redirects a view.
- **Chains are bounded.** A chain of `INCREMENTAL` views that read views changes in the transaction of the write. Together with foreign-key cascades and trigger bodies, a chain nests at most 100 levels: the next fails the write with [`LIMIT_EXCEEDED`](errors.md#limit_exceeded) (`Nested write depth exceeded 100: …`) and rolls it back. A write that comes back to the same view row fails with [`TRIGGERED_DATA_CHANGE_VIOLATION`](errors.md#triggered_data_change_violation).

### Errors

| Code | When | Fix |
|---|---|---|
| [`MATERIALIZED_VIEW_READ_ONLY`](errors.md#materialized_view_read_only) | A write targets a view. | Write to the view's sources. |
| [`INVALID_DEFINITION`](errors.md#invalid_definition) | The `PRIMARY KEY` is missing from the projection or of a type that cannot key a collection, an `INCREMENTAL` query reads no stored collection, or a one-row-per-write view filters on `Meta`. | Project a field of a key type, filter on stored fields, or use `MANUAL`. |
| [`UNIQUE_VIOLATION`](errors.md#unique_violation) | Two result rows share a key, or a value of a unique index of the view. | Key the view by a unique field, or by the `GROUP BY` key. |
| [`NOT_NULL_VIOLATION`](errors.md#not_null_violation) | A result row's key is `NULL`. | Filter `NULL` keys out in the query, such as `WHERE [Ref] != NULL`. |
| [`UNKNOWN_FIELD`](errors.md#unknown_field) | The query names a field its sources do not declare, or a change would remove one a view or trigger reads. | Fix the query, or change or drop the view earlier in the same migration. |
| [`TYPE_MISMATCH`](errors.md#type_mismatch) | The query projects a field that subtypes declare with different types. | Give the subtypes' fields distinct names, or one type. |
| [`RESERVED_NAME`](errors.md#reserved_name) | An output column is named `Meta` or `Envelope`, or the view's name holds `__refresh_`, `__alter_` or `__retired_`. | Name the column with `AS`, or pick another name. |
| [`RESERVED_NAMESPACE`](errors.md#reserved_namespace) | The name is in `[Mnemic]` or `[Mnemic.*]`. | Use a namespace of your own. |
| [`DUPLICATE_NAME`](errors.md#duplicate_name) | A collection, view or materialized view has the name. | Pick another name, or drop the other object first. |
| [`FEATURE_NOT_SUPPORTED`](errors.md#feature_not_supported) | An array element path stands where one value per row is read. | Read the array whole, or unnest it in the query. |
| [`DEPENDENT_OBJECTS_EXIST`](errors.md#dependent_objects_exist) | A view, a trigger or a reference depends on what is being dropped or changed. | Drop or change the dependents first. |
| [`FK_VIOLATION`](errors.md#fk_violation) | A key leaves the view while a `Restrict` reference names it. | Remove the references first, or declare `Cascade` or `SetNull`. |
| [`CREATEDBY_ACTOR_REFERENCED`](errors.md#createdby_actor_referenced) | A key leaves the view while a retained version names it as its `CreatedBy` actor. | Keep the key in the view's query. |
| [`WRONG_OBJECT_TYPE`](errors.md#wrong_object_type) | `DROP COLLECTION` or `ALTER COLLECTION` targets a view. | Use `DROP MATERIALIZED VIEW` or `ALTER MATERIALIZED VIEW`. |
| [`INVALID_TRANSACTION_STATE`](errors.md#invalid_transaction_state) | A view statement runs outside a migration, or inside `BEGIN TRANSACTION`. | Wrap it in `BEGIN MIGRATION` and `COMMIT MIGRATION`. |
| [`INVALID_VALUE`](errors.md#invalid_value) | A write takes a group's total outside `INT64`. | Sum a narrower range, or key the view by a finer group. |
| [`DOCUMENT_SEALED`](errors.md#document_sealed) | A source write would rewrite a sealed row of the view. | Unseal the view's row first. |
| [`LIMIT_EXCEEDED`](errors.md#limit_exceeded) | A write nests more than 100 levels of views, cascades and triggers. | Shorten the chain. |
| [`TRIGGERED_DATA_CHANGE_VIOLATION`](errors.md#triggered_data_change_violation) | A write comes back to the view row it is changing. | Change the triggers that write the view's sources. |
| [`STRUCTURAL_WRITE_UNAVAILABLE`](errors.md#structural_write_unavailable), [`CATALOG_PUBLICATION_RETRY`](errors.md#catalog_publication_retry) | Another session wrote to a source, or to a collection that refers to the view, while a migration held it. | Run the write again once the migration has ended. |
| [`TX_CONFLICT_FWW`](errors.md#tx_conflict_fww) | In a transaction, a write recomputes a group, or the whole query, from source rows a commit after `BEGIN` changed, or writes a source of a whole-query view another open transaction maintains. | `ROLLBACK`, then run the whole transaction again. |
| [`LOCK_TIMEOUT`](errors.md#lock_timeout) | A read waited for such a migration, or `COMMIT MIGRATION` waited for an open source transaction, for 30 seconds, the engine's lock timeout. | Run the statement again, and end long source transactions promptly. |
| [`MIGRATION_CONFLICT`](errors.md#migration_conflict) | At commit, a source that a view reads was changed outside the migration after the migration checked the view. The migration rolls back. | Run the migration again. |
| [`CATALOG_PUBLICATION_FAILED_AFTER_COMMIT`](errors.md#engine-faults), [`ROLLBACK_CLEANUP_FAILED`](errors.md#engine-faults) | Publishing a committed view, or cleaning up after a failed one, failed. | Inspect [`[Mnemic].[Health]`](health.md) before running more statements ([failures after commit](#failures-after-commit)). |
| [`IVM_SOURCE_MISSING`](errors.md#engine-faults), [`IVM_BACKING_MISSING`](errors.md#engine-faults), [`IVM_PRIMARY_KEY_MISMATCH`](errors.md#engine-faults), [`IVM_DEFINITION_UNSAFE`](errors.md#engine-faults), [`MATVIEW_REFRESH_MODE_INVALID`](errors.md#engine-faults), [`DDL_CATALOG_BODY_INVALID`](errors.md#engine-faults) | A stored view does not match its catalog, so the database does not open. | Restore from a trusted backup, or drop and recreate the view after checking its rows. |

## Details

### Writes while a view is created

Writes to a view's sources go on while `CREATE MATERIALIZED VIEW` fills it. Before `COMMIT MIGRATION`, the view takes up the final committed rows those writes left, so a row deleted while the view filled never comes back. Writes that arrive while the migration commits wait briefly and then apply to the published view. An explicit transaction that wrote a source and is still open makes the commit wait for it, for up to 30 seconds, the engine's lock timeout. Then `COMMIT MIGRATION` fails with [`LOCK_TIMEOUT`](errors.md#lock_timeout), and the migration rolls back rather than publish rows it is unsure of, so end long source transactions promptly.

### Replaced rows

The rows a refresh, `ALTER` or rebuild replaces are deleted once the statements already reading them finish. A long statement can delay that, and nothing cancels it. Until then the old rows are listed nowhere: `[Mnemic].[Collections]`, the other catalogs, `[Mnemic].[Statistics]` and [`COMPLETE`](editor-assistance.md) name only the view. They hold back no `DROP ENUM`, `ALTER ENUM ... REMOVE VALUE`, `DROP TYPE` or `DROP COLLECTION` of an object the view's current rows do not use. If the database closes first, the next open deletes them before it returns.

### Observe maintenance

`EXPLAIN ANALYZE` of a write adds an `IvmMaintain(<view> <op>)` stage for each view row it changed. Three instruments count completed view work, shown here by the names the standalone server's `/metrics` gives them ([health and metrics](../operations.md#health-and-metrics)):

| Instrument | On `/metrics` | What it measures |
|---|---|---|
| `mnemic.ivm.maintain_count` (counter) | `mnemic_ivm_maintain_count_total` | Each insert, update or delete of a view row. |
| `mnemic.ivm.maintain_us` (histogram) | The histogram `mnemic_ivm_maintain_us`, with its `_bucket`, `_sum` and `_count` series ([read a histogram](../operations.md#read-a-histogram)) | Each such change's time, in microseconds. |
| `mnemic.ivm.reconverge_count` (counter) | `mnemic_ivm_reconverge_count_total` | An insert that found its key in the view, or an update that did not. |

`/metrics` totals each instrument over every view. The instruments count work that completed, even when its transaction later rolls back, and never change a statement's result.

### Failures after commit

- A failure in publishing a view after the migration became durable makes `COMMIT MIGRATION` return [`CATALOG_PUBLICATION_FAILED_AFTER_COMMIT`](errors.md#engine-faults). The migration is not rolled back, and is no success to retry: inspect [`[Mnemic].[Health]`](health.md), which records the fault.
- A failure in cleaning up a view that a failed `CREATE` or `REFRESH` left behind returns [`ROLLBACK_CLEANUP_FAILED`](errors.md#engine-faults), and records a structural fault for the whole engine. Inspect `[Mnemic].[Health]` and recover from a trusted state before running more statements.
- When the database opens, every view is checked against its catalog. A source or a view's rows that went missing, which only a restore that does not match the catalog can cause, fail the open with [`IVM_SOURCE_MISSING`](errors.md#engine-faults) or [`IVM_BACKING_MISSING`](errors.md#engine-faults). A key that disagrees fails it with [`IVM_PRIMARY_KEY_MISMATCH`](errors.md#engine-faults), an unsafe stored query, such as views that read each other in a cycle, with [`IVM_DEFINITION_UNSAFE`](errors.md#engine-faults) and a mode outside `0` and `1` with [`MATVIEW_REFRESH_MODE_INVALID`](errors.md#engine-faults). Restore from a trusted backup, or drop and recreate the view after checking its rows.

## Common mistakes

<a id="pitfall-a-non-injective-projected-primary-key-fails-create--refresh-it-does-not-silently-drop-rows"></a>

### A key that repeats in the result

A view's key must be unique across the query's result. The view never keeps one row and drops another:

```sql
-- fails with UNIQUE_VIOLATION
BEGIN MIGRATION 19;
CREATE MATERIALIZED VIEW [Shop].[LineSkus]
WITH (REFRESH = MANUAL, PRIMARY KEY = [Sku]) AS
FROM [Shop].[Lines] SELECT [Sku], [Quantity];
```

Group by the key, as `[Shop].[ProductSales]` does, or key the view by a field whose values are unique.

<a id="pitfall-materialized-view-ddl-is-rejected-inside-an-explicit-transaction"></a>
<a id="pitfall-refresh-is-migration-scoped-and-atomically-publishes-a-shadow-backing"></a>

### Refreshing outside a migration

`REFRESH MATERIALIZED VIEW`, like every materialized-view statement, runs inside a migration:

```sql
-- fails with INVALID_TRANSACTION_STATE
REFRESH MATERIALIZED VIEW [Shop].[Swedes];
```

<a id="pitfall-alter-collection-is-rejected-when-the-target-is-a-materialized-views-backing"></a>
<a id="pitfall-rename-preserves-materialized-definitions-plain-drop-must-use-the-materialized-form"></a>

### Changing a view with collection statements

A view's fields come from its query, so `ALTER COLLECTION` and `DROP COLLECTION` refuse it with [`WRONG_OBJECT_TYPE`](errors.md#wrong_object_type):

```sql
-- fails with WRONG_OBJECT_TYPE
BEGIN MIGRATION 19;
ALTER COLLECTION [Shop].[ProductSales] ADD FIELD [Note] STRING;
```

Use `ALTER MATERIALIZED VIEW` with the query that projects the fields you want, and `DROP MATERIALIZED VIEW` to drop it.

<a id="pitfall-drop-collection-is-rejected-when-an-incremental-mat-view-depends-on-the-source"></a>
<a id="pitfall-drop-materialized-view-is-rejected-when-downstream-ivm-mat-views-depend-on-the-target"></a>

### Dropping a view's source

A collection that an `INCREMENTAL` view reads cannot be dropped, and fails with [`DEPENDENT_OBJECTS_EXIST`](errors.md#dependent_objects_exist):

```sql
-- fails with DEPENDENT_OBJECTS_EXIST
BEGIN MIGRATION 19;
DROP COLLECTION [Shop].[Lines];
```

Drop the view first, then the collection. To keep the view, move it to another source with `ALTER MATERIALIZED VIEW` before the drop.

<a id="pitfall-refresh--incremental-has-row-local-and-full-recompute-cost-classes"></a>

### Expecting every INCREMENTAL view to be cheap

A view whose query joins, groups by more than one field or reads a temporal collection runs its whole query on every write to its sources. Check which [class](#maintenance-execution-classes) a query falls into before you make it `INCREMENTAL`.

## See also

- [Views](views.md) — name a query without storing its rows
- [Indexes](indexes.md) — index a view's rows
- [Triggers](triggers.md) — keep other derived data with a write
- [System collections](system-collections.md) — `[Mnemic].[MaterializedViews]` and the other catalogs
