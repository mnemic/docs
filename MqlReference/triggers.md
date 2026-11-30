# Triggers

Run MQL statements automatically when a row is inserted, updated or deleted, in the same transaction as the write.

The examples run on the [sample database](sample-database.md), and write to an audit collection. This page's examples also need:

```sql
BEGIN MIGRATION 1;
CREATE COLLECTION [Shop].[Audit] WITH SCHEMA (
  [Id] INT64 PRIMARY KEY AUTOINCREMENT,
  [Sku] STRING NOT NULL,
  [Change] STRING NOT NULL,
  [Before] DECIMAL NULLABLE,
  [After] DECIMAL NULLABLE,
  [At] DATETIME NOT NULL DEFAULT NOW
);
COMMIT MIGRATION;
```

## What it is

A trigger is a named body of statements that runs for each row a write inserts, updates or deletes in one collection. The body runs inside the writing transaction: when the body fails, the write rolls back, and when the write rolls back, so does everything the body did. Use triggers for data that must always match the write that caused it, such as an audit trail, a counter or a copy kept in another shape.

This trigger records every change to a product's stock:

```sql
BEGIN MIGRATION 2;
CREATE TRIGGER [log_stock] ON [Shop].[Products] AFTER UPDATE AS BEGIN
  INSERT INTO [Shop].[Audit]
    ([Sku]: NEW.[Sku], [Change]: 'stock', [Before]: OLD.[Stock], [After]: NEW.[Stock])
END;
COMMIT MIGRATION;

UPDATE [Shop].[Products] SET ([Stock]: 11) WHERE [Sku] = 'ELE-2001';

FROM [Shop].[Audit] SELECT [Sku], [Change], [Before], [After];
```

Returns:

| Sku | Change | Before | After |
|---|---|---|---|
| 'ELE-2001' | 'stock' | 12 | 11 |

`OLD` and `NEW` are the row before and after the write. `[Id]` is `AUTOINCREMENT`, so the body needs no key, and `NOW` is the firing statement's own timestamp.

<a id="syntax-create--drop-trigger"></a>

## CREATE TRIGGER

`CREATE TRIGGER` registers a body that runs before or after each row a write changes.

```
CREATE TRIGGER <name> ON <collection>
  { BEFORE | AFTER } { INSERT | UPDATE | DELETE } [OR { INSERT | UPDATE | DELETE } ...]
  [FOR EACH ROW]
  [WHEN (<condition>)]
  AS BEGIN <statement> [; <statement> ...] [;] END
```

A trigger can fire on several events, and `WHEN` skips the rows its condition does not hold for:

```sql
BEGIN MIGRATION 3;
CREATE TRIGGER [flag_low_stock] ON [Shop].[Products] AFTER INSERT OR UPDATE
WHEN (NEW.[Stock] < 5)
AS BEGIN
  INSERT INTO [Shop].[Audit] ([Sku]: NEW.[Sku], [Change]: 'low stock', [After]: NEW.[Stock])
END;

CREATE TRIGGER [log_removed_review] ON [Shop].[Reviews] AFTER DELETE AS BEGIN
  INSERT INTO [Shop].[Audit] ([Sku]: OLD.[Sku], [Change]: 'review removed', [Before]: OLD.[Stars])
END;
COMMIT MIGRATION;
```

One update now fires both triggers on `[Shop].[Products]`, in the order of their names, and the delete fires the trigger on `[Shop].[Reviews]`:

```sql
UPDATE [Shop].[Products] SET ([Stock]: 3) WHERE [Sku] = 'CMP-1101';
DELETE FROM [Shop].[Reviews] WHERE [Stars] < 4;

FROM [Shop].[Audit] WHERE [Id] > 1 ORDER BY [Id] SELECT [Sku], [Change], [Before], [After];
```

Returns:

| Sku | Change | Before | After |
|---|---|---|---|
| 'CMP-1101' | 'low stock' | NULL | 3 |
| 'CMP-1101' | 'stock' | 30 | 3 |
| 'CMP-1101' | 'review removed' | 3 | NULL |

### Clauses

| Clause | Meaning | Default |
|---|---|---|
| `ON <collection>` | The collection whose writes fire the trigger. It exists when the trigger is created. | Required |
| `BEFORE` / `AFTER` | When the body runs: before the row and its indexes change, or after ([Timing](#timing-and-validation)). | Required |
| `INSERT`, `UPDATE`, `DELETE` | The events that fire the body. `OR` joins distinct events into one trigger, and each event fires the body once. | Required |
| `FOR EACH ROW` | The body runs once per row, which is the only kind of trigger. | Per row |
| `WHEN (<condition>)` | Runs the body only for the rows the condition holds for ([WHEN](#conditional-execution)). | Every row |
| `AS BEGIN … END` | The body: 1 to 256 statements, separated by `;`, with an optional final `;`. | Required |

### Row images

The body reads the row through two read-only images, `OLD` and `NEW`, with ordinary bracketed paths such as `NEW.[Dimensions].[Width]`. Which images an event has:

| Event | Images |
|---|---|
| `INSERT` | `NEW`, which holds the assigned key and the resolved defaults |
| `UPDATE` | `OLD` and `NEW` |
| `DELETE` | `OLD` |

A trigger on several events may use only the images every one of them has: `NEW` for `INSERT OR UPDATE`, `OLD` for `UPDATE OR DELETE`, and neither for all three. An image is a value, never something to assign to: write `SET ([Stock]: OLD.[Stock])`, not `SET (NEW.[Stock]: …)`. A field the row's subtype lacks reads `NULL`, as does a field under a `NULL` object. A pinned reference reads as its identifier, as in every expression. A stored computed field reads as the value stored, including generated keys.

An image path must name a field the row image stores. A path that the collection's subtypes declare with different types fails with [`TYPE_MISMATCH`](errors.md#type_mismatch), and a virtual computed field, or a field inside one, fails with [`INVALID_DEFINITION`](errors.md#invalid_definition), since the row image does not hold it. Read the fields its value is computed from, or declare the field `STORED`.

<a id="conditional-execution"></a>
<a id="pitfall-trigger-when-runs-only-for-true"></a>

### WHEN

`WHEN (<condition>)` stands after the optional `FOR EACH ROW` and before `AS BEGIN`. The body runs only when the condition is `TRUE`: `FALSE` and `NULL` skip it.

- The condition is a `BOOL` expression over `OLD` and `NEW`, or the trigger fails with [`TYPE_MISMATCH`](errors.md#type_mismatch).
- Name each field through its image, as `NEW.[Stock]`. A bare field name and a caller's parameter fail with [`FEATURE_NOT_SUPPORTED`](errors.md#feature_not_supported).
- A window function and an `IN` subquery fail with [`SYNTAX_ERROR`](errors.md#syntax_error), and a scalar subquery with [`INVALID_STATEMENT`](errors.md#invalid_statement).
- Scalar functions and `NOW` read the firing statement's clock, as the body does.
- The condition is checked when the trigger is created, and again when the database opens: its images, paths, function arguments and `BOOL` result.
- It is evaluated right before the body, at the trigger's own `BEFORE` or `AFTER` point, and reads no row but the images. An error in it rolls back the write, as an error in the body does.
- A skipped row counts as no firing in the [trigger metrics](#observe-triggers).

### Rules

- The body holds only DML (`INSERT`, `UPDATE`, `REPLACE`, `DELETE`, `SEAL`, `UNSEAL`, `CANCEL VERSION`) and read queries. Transaction and migration control, DDL of any kind, maintenance, subscriptions, `LIST`, `DESCRIBE` and `EXPLAIN` fail with [`SYNTAX_ERROR`](errors.md#syntax_error), and the message names the statement.
- The body binds when the trigger is created, without running. Every field it reads or writes must be one its collection declares ([`UNKNOWN_FIELD`](errors.md#unknown_field)), and a write must set every `NOT NULL` field ([`NOT_NULL_VIOLATION`](errors.md#not_null_violation)). An array element path cannot stand where one value is read ([element paths read no single value](queries.md#array-element-paths-read-no-single-value)).
- A trigger's name is unique in the database, whatever collection it is on ([`DUPLICATE_NAME`](errors.md#duplicate_name)).
- A collection of the `[Mnemic]` or `[Mnemic.*]` namespaces cannot have triggers ([`RESERVED_NAMESPACE`](errors.md#reserved_namespace)).
- Each statement of the body runs in order, and consumes its whole result before the next starts. A failure in any of them rolls back the body and the write. The failure keeps its own code, and its message starts with `Trigger '<name>' on <collection> failed:`.
- `CREATE TRIGGER` and `DROP TRIGGER` are schema changes and run inside a migration ([`INVALID_TRANSACTION_STATE`](errors.md#invalid_transaction_state) outside one). The trigger takes effect when the migration commits: until then, writes in the migration fire the triggers committed before it.

<a id="timing-and-validation"></a>
<a id="pitfall-before-sees-the-pending-image-but-cannot-replace-it"></a>

### Timing

- **`BEFORE`** runs once the new row is resolved, before the row and its indexes change. A query in the body still reads the stored row. The body can refuse the write by failing, but cannot change `NEW`.
- **`AFTER`** runs once the row is written and the [incremental materialized views](materialized-views.md) that read the collection are maintained, so a query in the body reads the view's new row.
- Several triggers of one timing and event fire in the order of their names, compared regardless of letter case, never in the order they were created.
- A write of several rows fires per row, in its row order: a multi-row `UPDATE`, `REPLACE` or `DELETE` in the order it matched its rows, and a [multi-row INSERT](dml.md#multi-row-insert) in document order. Each row's `BEFORE` triggers, write, view maintenance and `AFTER` triggers complete before the next row starts.
- Schema, `CHECK`, attribution and outgoing foreign-key checks may run before `BEFORE`, and uniqueness is checked as the row is written. `DELETE` runs `BEFORE` before its foreign keys' removal actions. Any later failure rolls back every body.
- A row that a write does not find, and an update that `SkipUnchangedUpdates` suppresses, fire no trigger.
- A body's own writes are checked like any other write, even when a foreign key's `Cascade` or `SetNull` action fired the trigger. A body write that references a row that does not exist fails with [`FK_VIOLATION`](errors.md#fk_violation), and the write that fired the trigger rolls back with the body.
- A rewrite from an `AFTER` body is a new write, and runs `BEFORE` again for its row. A `BEFORE` body that writes its own pending row, directly or through other triggers or cascades, fails the statement with [`TRIGGERED_DATA_CHANGE_VIOLATION`](errors.md#triggered_data_change_violation).

## Read the triggers

`[Mnemic].[Triggers]` holds one row per trigger:

```sql
FROM [Mnemic].[Triggers] ORDER BY [Name]
SELECT [Name], [CollectionName], [Timing], [Event], [WhenText];
```

Returns:

| Name | CollectionName | Timing | Event | WhenText |
|---|---|---|---|---|
| 'flag_low_stock' | '[Shop].[Products]' | 1 | 3 | 'NEW.[Stock] < 5' |
| 'log_removed_review' | '[Shop].[Reviews]' | 1 | 4 | NULL |
| 'log_stock' | '[Shop].[Products]' | 1 | 2 | NULL |

| Field | Type | Notes |
|---|---|---|
| `Id` | `GUID` | The trigger's identity, made at `CREATE TRIGGER`. |
| `Name` | `STRING` | The trigger's name, unique regardless of letter case. |
| `CollectionId` | `INT32` | The collection the trigger is on, or zero when it is on a materialized view. |
| `MaterializedViewId` | `GUID` | The materialized view the trigger is on, or empty when it is on a collection. |
| `CollectionName` | `STRING` | The current name of the collection or materialized view. |
| `Timing` | `INT8` | `0` for `BEFORE`, `1` for `AFTER`. |
| `Event` | `INT8` | The events added up: `1` for `INSERT`, `2` for `UPDATE` and `4` for `DELETE`, so `3` is `INSERT OR UPDATE`. |
| `BodyText` | `STRING` | The body, with the current names of the objects it reads and the `OLD` and `NEW` references as written. |
| `WhenText` | `STRING NULLABLE` | The `WHEN` condition, with current enum names, or `NULL`. |
| `CreatedAt` | `DATETIME` | When the trigger was created. |

## DROP TRIGGER

`DROP TRIGGER` deletes a trigger.

```
DROP TRIGGER <name> ON <collection>
```

```sql
BEGIN MIGRATION 4;
DROP TRIGGER [log_removed_review] ON [Shop].[Reviews];
COMMIT MIGRATION;
```

The `ON` clause names the collection the trigger is on. Another collection fails with [`UNKNOWN_OBJECT`](errors.md#unknown_object), so a typo never drops another trigger ([Common mistakes](#pitfall-drop-trigger-requires-the-same-on-clause-as-create)).

<a id="pitfall-triggers-on-temporal-collections-dispatch-on-document-existence-not-the-mql-verb"></a>

## Temporal collections

On a [temporal collection](temporal.md), triggers fire by whether the document already has versions, not by the statement that wrote it. `INSERT`, `UPDATE` and an upsert ([`INSERT ... ON CONFLICT`](dml.md#insert--on-conflict-upsert)) all add a version, and a new version of a document that exists is an update:

- The first version of a document fires the `INSERT` triggers.
- Every later version fires the `UPDATE` triggers, including a version that an `INSERT` adds to a document that has versions, and whether or not a version is valid at its start.
- `OLD` is the version the write replaces: the version valid at the new version's start, which an `UPDATE ... VALID FROM` ends. An insert into a gap in the document's history reads the nearest earlier version, or, before the first version, the nearest later one.
- `DELETE`, including a future `DELETE ... AT`, fires the `DELETE` triggers when the statement runs, not when the version ends. `OLD` is the version the delete ends, and the scheduled versions it cancels fire no triggers.
- `CANCEL VERSION` fires no triggers: it edits a document's history, and changes no row.

This trigger on the sample database's prices fires for a new price of a product that has one:

```sql
BEGIN MIGRATION 5;
CREATE TRIGGER [log_price] ON [Shop].[Prices] AFTER UPDATE AS BEGIN
  INSERT INTO [Shop].[Audit]
    ([Sku]: NEW.[Sku], [Change]: 'price', [Before]: OLD.[Price], [After]: NEW.[Price])
END;
COMMIT MIGRATION;

INSERT INTO [Shop].[Prices] ([Sku]: 'HOM-3002', [Price]: 310) VALID FROM '2026-06-01T00:00:00Z';

FROM [Shop].[Audit] WHERE [Change] = 'price' SELECT [Sku], [Before], [After];
```

Returns:

| Sku | Before | After |
|---|---|---|
| 'HOM-3002' | 290 | 310 |

<a id="pitfall-collection-lifecycle-preserves-and-validates-trigger-definitions"></a>

## Rules

- **A collection's triggers go with it.** `DROP COLLECTION` deletes the collection's triggers in the same migration. A trigger is bound to its collection's identity, never its name, so a collection that later takes the name starts without triggers.
- **A trigger protects what its body names.** `DROP COLLECTION`, `DROP VIEW` (also with `CASCADE`), `DROP MATERIALIZED VIEW`, `DROP ENUM` and `DROP TYPE` refuse an object that another collection's trigger reads, writes or names in its body or `WHEN`, with [`DEPENDENT_OBJECTS_EXIST`](errors.md#dependent_objects_exist). The refusal names the trigger and ends the migration. Drop or replace the trigger earlier in the same migration, then drop the object.
- **A schema change must leave every trigger able to bind.** `ALTER COLLECTION` checks the triggers that read or write the collection: `OLD` and `NEW` paths, `WHEN`, read queries, assignments, predicates and `RETURNING`. A change that breaks one names the trigger and ends the migration, such as a dropped field the trigger reads with [`UNKNOWN_FIELD`](errors.md#unknown_field). A body write's `RETURNING` is checked as the write admits it when the body runs ([`RETURNING`](dml.md#returning)).
- **Renames keep triggers bound.** Renaming a collection or a namespace keeps every trigger on its collection, and every body bound to the objects it reads. `BodyText` shows the current names, and a name that another object takes later never redirects a trigger.
- **Triggers on a materialized view** fire for the view's net row changes ([materialized views](materialized-views.md#lifecycle-and-dependency-rules)).

### Errors

| Code | When | Fix |
|---|---|---|
| [`SYNTAX_ERROR`](errors.md#syntax_error) | The body holds a statement a body cannot, assigns to an image or uses an image its events lack, or `WHEN` holds a window function or an `IN` subquery. | Keep the body to DML and read queries, read the images on the right of an assignment, and keep `WHEN` to the row's images. |
| [`TYPE_MISMATCH`](errors.md#type_mismatch) | `WHEN` is not a `BOOL` condition, or an image path's subtypes declare it with different types. | Compare the images' fields, as in `WHEN (NEW.[Stock] < 5)`, and read a field of one type. |
| [`INVALID_DEFINITION`](errors.md#invalid_definition) | An image path reads a virtual computed field, or a field inside one. | Read the fields it is computed from, or declare it `STORED`. |
| [`INVALID_STATEMENT`](errors.md#invalid_statement) | `WHEN` holds a scalar subquery, or is empty. | Read only the images in `WHEN`, and query other rows in the body. |
| [`FEATURE_NOT_SUPPORTED`](errors.md#feature_not_supported) | `WHEN` names a bare field or a caller's parameter. | Name the field through `OLD` or `NEW`. |
| [`DUPLICATE_NAME`](errors.md#duplicate_name) | Another trigger, on any collection, has the name. | Pick another name. |
| [`UNKNOWN_OBJECT`](errors.md#unknown_object) | `DROP TRIGGER` names no trigger, or a collection the trigger is not on. | Check `[Mnemic].[Triggers]` for its name and `CollectionName`. |
| [`COLLECTION_NOT_FOUND`](errors.md#collection_not_found) | `ON` names no collection. | Create the collection first. |
| [`RESERVED_NAMESPACE`](errors.md#reserved_namespace) | `ON` names a collection of `[Mnemic]` or `[Mnemic.*]`. | Put triggers on your own collections. |
| [`UNKNOWN_FIELD`](errors.md#unknown_field) | The body or `WHEN` names a field its collection does not declare, or a schema change would remove one a trigger reads. | Fix the trigger, or replace it in the same migration first. |
| [`NOT_NULL_VIOLATION`](errors.md#not_null_violation) | A write in the body leaves out a `NOT NULL` field without a default. | Set every `NOT NULL` field the target collection declares. |
| [`FK_VIOLATION`](errors.md#fk_violation) | A write in the body references a row that does not exist. | Write the referenced row first, or skip the row with `WHEN`. |
| [`DEPENDENT_OBJECTS_EXIST`](errors.md#dependent_objects_exist) | A drop removes an object a trigger's body or `WHEN` names. | Drop or replace the trigger first. |
| [`TRIGGERED_DATA_CHANGE_VIOLATION`](errors.md#triggered_data_change_violation) | A `BEFORE` body writes its own pending row. | Change the row in an `AFTER` trigger, or in the statement itself. |
| [`LIMIT_EXCEEDED`](errors.md#limit_exceeded) | Triggers, foreign-key cascades and view maintenance nest deeper than 100 levels. | Break the chain of writes. |
| [`INVALID_TRANSACTION_STATE`](errors.md#invalid_transaction_state) | `CREATE TRIGGER` or `DROP TRIGGER` runs outside a migration. | Wrap it in `BEGIN MIGRATION` and `COMMIT MIGRATION`. |
| [`TRIGGER_TARGET_MISSING`](errors.md#engine-faults), [`TRIGGER_TIMING_INVALID`](errors.md#engine-faults), [`TRIGGER_EVENT_INVALID`](errors.md#engine-faults) | A stored trigger has no collection, or a timing or an event outside the catalog's values, so the database does not open ([damaged catalog](#when-the-catalog-is-damaged)). | Restore from a backup, or remove the trigger after an audit. |

## Details

<a id="pitfall-caller-cancellation-reaches-nested-trigger-statements"></a>

### Nesting, cancellation and seals

- Foreign-key cascades, trigger bodies and incremental view maintenance that one write sets off share a nesting bound of 100 levels. The next level fails the statement with [`LIMIT_EXCEEDED`](errors.md#limit_exceeded) and rolls back the write.
- Cancelling the firing statement stops the body's statements too, and rolls back the body and the write. A body never runs on after its statement ends.
- A body may run `SEAL` and `UNSEAL`, which change no row and so fire no `INSERT`, `UPDATE` or `DELETE` trigger. They maintain the incremental views that read row metadata, whose own triggers then fire for the view rows that change ([materialized views](materialized-views.md#lifecycle-and-dependency-rules)).
- A body obeys the seal of the row it writes, also when an enum rewrite fired it.
- A body's writes are its transaction's writes, held to its snapshot as the firing statement's are. In a transaction at `SNAPSHOT`, the default on every engine, a body that writes a row another session's commit changed after `BEGIN` fails the write with [`TX_CONFLICT_FWW`](errors.md#tx_conflict_fww). A write outside a transaction takes no snapshot, and its body writes the row as the last commit left it ([what a server transaction gets](transactions.md#what-a-server-transaction-gets)).
- Triggers run for writes made through MQL. A write the engine makes on its own, such as in recovery at open, in defragmentation or for a plugin, has no session to run a body in. It skips the matching triggers and logs a warning that says `matching trigger(s) skipped`.

### When the catalog is damaged

Every trigger is checked when the database opens: its collection, its timing, its events and the image paths of its body, before any trigger can fire. A trigger whose collection is gone, which a restore that does not match its catalog can leave behind, fails the open with [`TRIGGER_TARGET_MISSING`](errors.md#engine-faults). A timing or an event outside the values above fails it with [`TRIGGER_TIMING_INVALID`](errors.md#engine-faults) or [`TRIGGER_EVENT_INVALID`](errors.md#engine-faults), and a body whose image paths do not bind with [`DDL_CATALOG_BODY_INVALID`](errors.md#engine-faults). Mnemic never keeps such a trigger dormant: restore from a backup, or remove the trigger after an audit.

### Observe triggers

[`EXPLAIN`](explain.md) of an `INSERT`, `UPDATE`, `REPLACE`, `DELETE` or upsert names in `Notes` the triggers that can fire:

```sql
EXPLAIN UPDATE [Shop].[Products] SET ([Stock]: 1) WHERE [Sku] = 'HOM-3002';
```

Returns:

| Operation | Strategy | Index | Direction | EarlyExit | FilterCount | Notes | EstimatedRows | Collection |
|---|---|---|---|---|---|---|---|---|
| 'Update' | 'PkEquality' | 'Sku' | 'None' | TRUE | 1 | 'Fires 2 AFTER UPDATE trigger(s): [flag_low_stock], [log_stock]' | 1 | '[Shop].[Products]' |

- An upsert lists the `INSERT` triggers, and with `DO UPDATE` the `UPDATE` triggers too. An `INSERT` on a temporal collection lists both, since it fires the `UPDATE` triggers of a document that has versions. `CANCEL VERSION`, which fires no triggers, lists none.
- `EXPLAIN ANALYZE` adds a `TriggerFire(<name> ON <collection>)` stage for each body it ran, with its time and the rows it produced.
- The counter `mnemic.trigger.fired_count` counts each body run, including failed and cancelled runs, and the histogram `mnemic.trigger.body_us` holds each run's time in microseconds.
- The standalone server's `/metrics` shows them as `mnemic_trigger_fired_count_total`, and `mnemic_trigger_body_us_count` with `mnemic_trigger_body_us_sum`, totalled over every trigger ([health and metrics](../operations.md#health-and-metrics)). An embedded .NET engine's `Mnemic.Engine` meter also tags the counter with `trigger` and `collection`, and the histogram with `trigger`.

## Common mistakes

<a id="pitfall-drop-trigger-requires-the-same-on-clause-as-create"></a>

### Dropping a trigger with the wrong `ON` clause

`DROP TRIGGER` names the trigger's own collection. Any other fails with [`UNKNOWN_OBJECT`](errors.md#unknown_object) and the message `Trigger 'log_stock' is registered ON [Shop].[Products], not ON [Shop].[Orders].`:

```sql
-- fails with UNKNOWN_OBJECT
BEGIN MIGRATION 6;
DROP TRIGGER [log_stock] ON [Shop].[Orders];
```

<a id="pitfall-trigger-names-are-globally-unique-per-database"></a>

### Reusing a trigger's name on another collection

Trigger names are unique in the database, not per collection:

```sql
-- fails with DUPLICATE_NAME
BEGIN MIGRATION 6;
CREATE TRIGGER [log_stock] ON [Shop].[Reviews] AFTER INSERT AS BEGIN
  INSERT INTO [Shop].[Audit] ([Sku]: NEW.[Sku], [Change]: 'review')
END;
```

<a id="pitfall-trigger-row-image-aliases-are-event-specific-and-read-only"></a>

### Reading an image the event does not have

A `DELETE` has no `NEW`, and an `INSERT` has no `OLD`. A trigger on both may read neither, and fails with [`SYNTAX_ERROR`](errors.md#syntax_error) and the message `NEW is not available in an INSERT OR DELETE trigger`:

```sql
-- fails with SYNTAX_ERROR
BEGIN MIGRATION 6;
CREATE TRIGGER [log_reviews] ON [Shop].[Reviews] AFTER INSERT OR DELETE AS BEGIN
  INSERT INTO [Shop].[Audit] ([Sku]: NEW.[Sku], [Change]: 'review')
END;
```

Write one trigger per event when each needs its own image.

<a id="pitfall-trigger-bodies-cannot-contain-transaction-control-migration-control-or-ddl"></a>

### Putting DDL or transaction control in a body

A body runs inside the firing write's transaction, so it cannot begin, commit or roll back one, run a migration or change the schema:

```sql
-- fails with SYNTAX_ERROR
BEGIN MIGRATION 6;
CREATE TRIGGER [index_audit] ON [Shop].[Reviews] AFTER INSERT AS BEGIN
  CREATE INDEX ON [Shop].[Audit] ([Sku])
END;
```

<a id="pitfall-multiple-same-event-triggers-fire-in-trigger-name-order-not-creation-order"></a>

### Relying on the order triggers were created in

Triggers of one timing and event fire in the order of their names, which stays the same across restarts. Name them to set the order, such as `[a_first]` and `[b_second]`.

<a id="pitfall-alter-enum-remove-value--replace-can-be-blocked-by-check-constraints-and-triggers"></a>

### Dropping a trigger in the migration it should stop firing in

Writes inside a migration fire the triggers committed before it, so a `DROP TRIGGER` earlier in the same migration does not stop the trigger from firing on that migration's writes. That includes the rows `ALTER ENUM ... REMOVE VALUE ... REPLACE` rewrites, which a failing `AFTER UPDATE` body refuses ([ALTER ENUM](enums.md#alter-enum)). Drop such a trigger in an earlier migration that has committed.

## See also

- [Materialized views](materialized-views.md) — derived data the engine maintains itself
- [Insert, update and delete](dml.md) — the writes that fire triggers
- [Migrations](migrations.md) — where trigger statements run
- [System collections](system-collections.md) — `[Mnemic].[Triggers]` and the other catalogs
