# Migrations

Change a database's schema with a migration, statements between `BEGIN MIGRATION` and `COMMIT MIGRATION` that take effect together and raise the schema level.

A database's schema level counts the migrations it has committed: a new database is at level 0, and each `COMMIT MIGRATION` adds one. `BEGIN MIGRATION` names the level the migration starts from, so each migration of an application runs once, in order, on every database. The examples run in order on a new, empty database `shop`.

> [!IMPORTANT]
> Run every statement that changes the schema inside a migration. Outside one, the server refuses it with [`INVALID_TRANSACTION_STATE`](errors.md#invalid_transaction_state) (`CREATE COLLECTION requires a migration context. Use BEGIN MIGRATION / COMMIT MIGRATION.`).

<a id="syntax-8-migrations"></a>

## BEGIN MIGRATION

`BEGIN MIGRATION` opens a migration at the database's current schema level, `COMMIT MIGRATION` applies all of it and raises the level by one, and `ABORT MIGRATION` discards it:

```
BEGIN MIGRATION <level>
<statement> ...
{ COMMIT MIGRATION | ABORT MIGRATION }
```

The first migration of a database starts from level 0:

```sql
BEGIN MIGRATION 0;

CREATE COLLECTION [Shop].[Customers] WITH SCHEMA (
  [Id] INT32 PRIMARY KEY,
  [Name] STRING NOT NULL,
  [Country] STRING NOT NULL
);

COMMIT MIGRATION;
```

`[Mnemic].[Migrations]` records each committed migration under the level it produced:

```sql
FROM [Mnemic].[Migrations] ORDER BY [Level] SELECT [Level];
```

Returns:

| Level |
|---|
| 1 |

The next migration starts from level 1, and every statement in it sees the ones before it:

```sql
INSERT INTO [Shop].[Customers] (
  ([Id]: 1, [Name]: 'Ada Lindqvist', [Country]: 'SE'),
  ([Id]: 2, [Name]: 'Bruno Costa', [Country]: 'PT')
);

BEGIN MIGRATION 1;

ALTER COLLECTION [Shop].[Customers] ADD FIELD [Email] STRING;
CREATE INDEX ON [Shop].[Customers] ([Country]);

COMMIT MIGRATION;
```

`BEGIN MIGRATION` names the exact level, not a minimum. A migration from any other level fails with [`SCHEMA_LEVEL_MISMATCH`](errors.md#schema_level_mismatch), naming the level the database is at, and nothing starts:

```sql
-- fails with SCHEMA_LEVEL_MISMATCH
BEGIN MIGRATION 1;
```

The message is `Schema level mismatch: expected 1 but database is at 2.` And a schema statement outside a migration fails, as the notice above says:

```sql
-- fails with INVALID_TRANSACTION_STATE
CREATE COLLECTION [Shop].[Notes] WITH SCHEMA ([Id] INT32 PRIMARY KEY);
```

Each client's way to check the schema level its types were built for: [.NET](../Clients/DotNet/types.md#new-and-existing-collections), [TypeScript](../Clients/TypeScript/codegen.md#schema-levels), [Python](../Clients/Python/codegen.md#schema-levels), [Go](../Clients/Go/codegen.md#schema-levels), [Java](../Clients/Java/codegen.md#schema-levels), [Rust](../Clients/Rust/codegen.md#schema-levels), [PHP](../Clients/PHP/codegen.md#schema-levels).

### Rules

- **These statements run only inside a migration:** `CREATE`, `ALTER` and `DROP COLLECTION`, `ALTER NAMESPACE … RENAME TO`, `CREATE`, `ALTER` and `DROP INDEX`, `CREATE` and `DROP STATISTICS`, `CREATE`, `ALTER` and `DROP ENUM` and `TYPE`, `SET CREATEDBY`, `CREATE` and `DROP TRIGGER`, `CREATE`, `ALTER` and `DROP VIEW`, and `CREATE`, `ALTER`, `REFRESH` and `DROP MATERIALIZED VIEW`. A collection, enum, type or view is renamed by its `ALTER … RENAME TO`.
- **An online index build runs only outside one.** `CREATE INDEX … WITH (ONLINE = ON)` and `ALTER INDEX … INCLUDE … WITH (ONLINE = ON)` commit on their own while writers continue, as PostgreSQL's `CREATE INDEX CONCURRENTLY` does. Inside a migration they fail with `INVALID_TRANSACTION_STATE` (`Online index build (WITH (ONLINE = ON)) cannot run inside a migration — …`), which ends the migration ([online builds](indexes.md#online-builds)).
- **A read of the schema runs anywhere:** `DESCRIBE COLLECTION` and `EXPLAIN` need no migration.
- **The current level** is the highest `Level` in `[Mnemic].[Migrations]`, or 0 when the history is empty. A committed migration raises it by one, and an aborted or failed one leaves it as it was.
- **The history** keeps each migration's `Level`, its schema statements as `Statements`, and its `Timestamp` ([system collections](system-collections.md)). It keeps none of the migration's writes, such as a backfilling `UPDATE`.
- **A migration and a transaction exclude each other.** `BEGIN MIGRATION` inside a transaction fails with `INVALID_TRANSACTION_STATE` (`Cannot begin migration while a transaction is active.`) and leaves the transaction open. `BEGIN TRANSACTION` inside a migration fails with `INVALID_TRANSACTION_STATE` (`Cannot begin a transaction inside a migration: a migration's statements run in its own transaction.`) and ends the migration ([a failed statement ends the migration](#a-failed-statement-ends-the-migration)).
- **A migration is atomic.** When it ends without committing, every schema change in it is undone: created collections, enums and types disappear, dropped ones come back with their data, and renames and index changes revert.
- **Each connection learns a new level.** A committed migration sends every connection bound to the database a [`SchemaChanged`](../Protocol/push.md#schemachanged) notification with the new level, and a client reads the level when it connects.

### Errors

| Code | When it happens | How to fix it |
|---|---|---|
| [`SCHEMA_LEVEL_MISMATCH`](errors.md#schema_level_mismatch) | The database is at another level than `BEGIN MIGRATION` names. | Start from the level the message names, after checking that the migrations up to it are the ones you meant. |
| [`INVALID_TRANSACTION_STATE`](errors.md#invalid_transaction_state) | A schema statement runs outside a migration (`CREATE COLLECTION requires a migration context. …`), `BEGIN MIGRATION` runs inside a transaction (`Cannot begin migration while a transaction is active.`) or another migration, or a statement that cannot run in a migration runs in one, such as `BEGIN TRANSACTION` or an online index build, which ends the migration. | Open the migration first, end the transaction first, or run the statement outside the migration. |
| [`MIGRATION_IN_PROGRESS`](errors.md#migration_in_progress) | Another session's migration is open on the database. | Run the migration again once that one ends ([concurrent migrations](#concurrent-migrations)). |

## Multi-step migration

The statements of a migration share its transaction, so each sees the effect of the ones before it. Add a field with a default, fill it with an `UPDATE`, then index it, without a commit in between:

```sql
BEGIN MIGRATION 2;

CREATE ENUM [Shop].[Tier] (INT32) VALUES (1 = 'Standard', 2 = 'Gold');
ALTER COLLECTION [Shop].[Customers] ADD FIELD [Tier] [Shop].[Tier] DEFAULT 1;
UPDATE [Shop].[Customers] SET ([Tier]: 2) WHERE [Country] = 'SE';
CREATE INDEX ON [Shop].[Customers] ([Tier]);

COMMIT MIGRATION;

FROM [Shop].[Customers] ORDER BY [Id] SELECT [Name], ENUM_LABEL([Tier]) AS [TierName];
```

Returns:

| Name | TierName |
|---|---|
| 'Ada Lindqvist' | 'Gold' |
| 'Bruno Costa' | 'Standard' |

- An `ALTER` that rewrites rows, and an index statement, read the rows the migration wrote before them, through the schema as the migration has changed it so far. Later statements see the complete result, and `COMMIT MIGRATION` or a rollback settles the rows, indexes and schema together.
- A rewrite may move rows to new pages as they grow. The rows and index entries the migration writes stay the migration's own through a rollback, a commit and recovery after a crash.
- One migration can drop and create a materialized view again under its name, in either mode, also an incremental view it created earlier in the same migration ([materialized views](materialized-views.md)). A rollback restores the view as it was before the migration, or leaves a new name absent.
- More steps in one migration are in the [recipes](examples.md#migration-with-multiple-ddl-steps).

## A failed statement ends the migration

Any statement in a migration that fails rolls the whole migration back before its error returns, whatever the failure:

```sql
BEGIN MIGRATION 3;
CREATE COLLECTION [Shop].[Drafts] WITH SCHEMA ([Id] GUID PRIMARY KEY SEQUENTIAL);
```

```sql
-- fails with SYNTAX_ERROR
ALTER COLECTION [Shop].[Drafts] ADD FIELD [Title] STRING;
```

The typo ended the migration, so nothing of it was applied, and its `COMMIT MIGRATION` finds no migration:

```sql
-- fails with INVALID_TRANSACTION_STATE
COMMIT MIGRATION;
```

```sql
-- fails with COLLECTION_NOT_FOUND
FROM [Shop].[Drafts];
```

Correct the script and run the migration again from its `BEGIN MIGRATION`, at the same level.

- **Every failure ends it:** a statement that fails while it runs, text that does not parse ([`SYNTAX_ERROR`](errors.md#syntax_error), or a parser's [`LIMIT_EXCEEDED`](errors.md#limit_exceeded) or [`INVALID_VALUE`](errors.md#invalid_value)), and a statement the server refuses before running it.
- **The refusals that end it** are an online index build, a write to a view or a materialized view, a read a plugin's read gate refuses, a refusal by the engine's role or health, and a session control that cannot run in a migration: `BEGIN TRANSACTION`, `JOIN TRANSACTION`, a second `BEGIN MIGRATION`, `COMMIT`, `MERGE MIGRATION` and `SCRIPT MIGRATION`.
- **Over a connection, a request the server did not run ends it too,** in that request's place among the requests: one refused over the pending budget once the requests before it ran, one refused by authorization, one malformed and one cancelled before it ran ([requests the session does not run](connecting.md#requests-the-session-does-not-run)).
- **A statement a plugin runs inside the migration's completion ends only itself.** While `COMMIT MIGRATION` decides and publishes the migration, or while `ABORT MIGRATION` or a failure rolls it back, a statement a plugin's hook runs on the session leaves the outcome to that completion, and one that would complete the migration, `COMMIT MIGRATION`, `ABORT MIGRATION` or `ROLLBACK`, fails with [`TRANSACTION_COMPLETION_INSIDE_OPERATION`](errors.md#transaction_completion_inside_operation).
- **Nothing resumes a migration that ended.** Statements a client sent behind the failure run outside it, against the schema as committed: their schema statements are refused, while a write such as a backfilling `UPDATE` runs and commits on its own. Only the trailing `COMMIT MIGRATION` then reports `No migration in progress.` So send a migration's statements one at a time, each after the answer to the one before it.

## COMMIT MIGRATION

`COMMIT MIGRATION` applies the migration's schema, rows and indexes as one, and raises the level by one. It also checks what the migration's statements could not check alone:

- **Foreign keys are checked at the commit.** A `CREATE COLLECTION` may name a collection that a later statement of the migration creates, so a collection can reference itself (`[Parent]` to its own collection) and two can reference each other. At `COMMIT MIGRATION` every such key must name a collection, its field must have the type of the target's primary key, and a `PINNED REFERENCES` target must be temporal. A missing target fails with `COLLECTION_NOT_FOUND`, a field of another type with `TYPE_MISMATCH`, and a pinned reference to a standard collection with `INVALID_DEFINITION`. Each rolls the whole migration back with an error naming the collection and the field. A key `ALTER … ADD FIELD` adds is checked at once instead ([ALTER COLLECTION](ddl.md#alter-collection)).
- **A key follows the collection it named, not the name.** A key to an existing collection binds to it when the statement is accepted. A key to a collection that does not exist yet binds to the first relation that takes the name in the migration, through `CREATE COLLECTION`, `CREATE MATERIALIZED VIEW`, `ALTER COLLECTION … RENAME TO` or `ALTER NAMESPACE … RENAME TO`. Renaming that relation away keeps the key on it.
- **A failure before the commit reached the write-ahead log rolls the migration back** and ends it, so correct it and run it again. A failure after its pages applied still commits: the schema is published, `COMMIT MIGRATION` succeeds, and the server log records the failure.
- **A commit that reached the log but did not finish applying** fails, and the database refuses ordinary statements with [`COMMIT_APPLY_FAILED_AFTER_MARKER`](errors.md#commit_apply_failed_after_marker) until it is reopened. Reopening completes the commit, so never run that migration again.

### Errors

| Code | When it happens | How to fix it |
|---|---|---|
| [`INVALID_TRANSACTION_STATE`](errors.md#invalid_transaction_state) | No migration is open (`No migration in progress.`), as after a failed statement ended it. | Run the whole migration again from its `BEGIN MIGRATION`. |
| [`MIGRATION_CONFLICT`](errors.md#migration_conflict) | Structural work that committed meanwhile, such as an online index build, changed something the migration depends on. The migration rolls back. | Check that the change still fits, then run the migration again. |
| [`COLLECTION_NOT_FOUND`](errors.md#collection_not_found) | A foreign key names a collection that no statement of the migration created. The migration rolls back. | Create the target in the migration, or fix its name. |
| [`TYPE_MISMATCH`](errors.md#type_mismatch) | A foreign key's field does not have the type of its target's primary key (`FK '[Shop].[A].B': field type STRING does not match PK type INT32 of referenced collection '[Shop].[B]'.`). The migration rolls back. | Give the field the target key's type. |
| [`INVALID_DEFINITION`](errors.md#invalid_definition) | A `PINNED REFERENCES` target is not temporal. The migration rolls back. | Make the target temporal, or reference it without `PINNED`. |
| [`DEPENDENT_OBJECTS_EXIST`](errors.md#dependent_objects_exist) | A foreign key's target was dropped and another collection created under its name. The migration rolls back. | Point the key at the new collection. |
| [`COMMIT_APPLY_FAILED_AFTER_MARKER`](errors.md#commit_apply_failed_after_marker) | The commit reached the write-ahead log but did not finish applying, so the migration is committed. | Reopen the database, which completes the commit, and never run the migration again. |
| [`TRANSACTION_COMPLETION_INSIDE_OPERATION`](errors.md#transaction_completion_inside_operation) | A trigger or plugin runs `COMMIT MIGRATION` while the statement that called it still runs. Called from an ordinary statement, the migration stays open. Called from a `COMMIT MIGRATION` or `ABORT MIGRATION`, that statement goes on to commit or roll the migration back ([transactions](transactions.md#details)). | Commit the migration from the session, after the statement. |

## ABORT MIGRATION

`ABORT MIGRATION` discards an open migration you decided against, leaves the level as it was and frees the database for the next migration:

```sql
BEGIN MIGRATION 3;
CREATE COLLECTION [Shop].[Drafts] WITH SCHEMA ([Id] GUID PRIMARY KEY SEQUENTIAL);
ABORT MIGRATION;

FROM [Mnemic].[Migrations] ORDER BY [Level] DESC LIMIT 1 SELECT [Level];
```

Returns:

| Level |
|---|
| 3 |

- `ABORT MIGRATION` outside a migration fails with `INVALID_TRANSACTION_STATE` (`No migration in progress.`), and inside a transaction it leaves the transaction open. A transaction ends with `ROLLBACK`, not `ABORT`.
- Inside a migration, `ROLLBACK` aborts it as `ABORT MIGRATION` does, and so does closing the session.
- A failed statement already rolls the migration back, so you never need `ABORT MIGRATION` after an error.

### Errors

| Code | When it happens | How to fix it |
|---|---|---|
| [`INVALID_TRANSACTION_STATE`](errors.md#invalid_transaction_state) | No migration is open (`No migration in progress.`), also inside a transaction, which stays open. | End a transaction with `ROLLBACK`. |
| [`TRANSACTION_COMPLETION_INSIDE_OPERATION`](errors.md#transaction_completion_inside_operation) | A trigger or plugin runs `ABORT MIGRATION` while the statement that called it still runs. Called from an ordinary statement, the migration stays open. Called from a `COMMIT MIGRATION` or `ABORT MIGRATION`, that statement goes on to commit or roll the migration back. | Abort the migration from the session, after the statement. |
| [`ROLLBACK_CLEANUP_FAILED`](errors.md#rollback_cleanup_failed) | An undo of the migration could not complete. The migration ends, and the database is quarantined until it is reopened. | Reopen the database before you run the migration again ([what a quarantine refuses](health.md#what-a-quarantine-refuses)). |

## What other sessions see

Other sessions see a migration's changes only once it commits. When it begins, `BEGIN MIGRATION` stops the statements other sessions are running on the database and waits for them to leave. Each answers the transient [`STATEMENT_DRAINED`](errors.md#statement_drained) (`Statement drained: a migration of database 'shop' began; retry the statement.`), except under the database's first migration, which creates its migration history and publishes it as a migration's commit publishes its changes, so each answers [`CATALOG_PUBLICATION_RETRY`](errors.md#catalog_publication_retry). Run it again: the sessions stay open, and statements that arrive after the start run beside the migration. Until the migration commits:

- The migration's own catalog, enums and types stay private to the migrating session.
- Once the migration changes a collection's fields or subtypes, other sessions' reads and writes of that collection wait until `COMMIT MIGRATION` publishes, or a rollback restores, the collection's schema, rows and indexes together. The migrating session's own statements read and write the changed collection without waiting.
- A transaction of another session that has already written the collection goes on reading and writing it, and commits. So does a session that is still reading rows of it, and a statement or a transaction that began before the migration's statement. That statement waits until they are done with the collection, and fails with [`LOCK_TIMEOUT`](errors.md#lock_timeout) once it has waited 30 seconds, the engine's lock timeout ([limits and background work](../configuration.md#limits-and-background-work)). A statement or a transaction that begins while it waits may wait behind it.
- A statement of another session that waits this way may fail with a transient error, such as [`LOCK_TIMEOUT`](errors.md#lock_timeout). Run it again once the migration ends. A query that arrives while the collection waits reads the published schema when it runs.
- A migration that gives a collection a new reference does not hold back deletes in the reference's target. A `DELETE` there that commits beside the migration can leave a document whose parent is gone. Let no other session delete from the target until the migration has ended ([change a reference](ddl.md#change-a-reference)).

When the migration commits:

- A statement of another session that was running on the old schema is cancelled with the transient [`CATALOG_PUBLICATION_RETRY`](errors.md#catalog_publication_retry). Run the whole statement again: it reads the committed schema.
- A result read before the migration changed a collection, but whose rows are read only after the commit, fails before its next row with the transient [`SCHEMA_GENERATION_CHANGED`](errors.md#schema_generation_changed). Run the statement again.
- A cached plan that names a subtype's fields is built again once a migration changes the collection's subtypes.
- A statement reads one schema of each collection throughout. Every reference to a collection in it reads the schema the statement found first, in a self-join, a CTE or view read twice, the branches of a set operation and nested queries, and the statement `EXPLAIN ANALYZE` runs.
- A statement of another session that reads a collection the migration created or re-created, also one it built under another name and renamed into place, or a materialized view whose rows it replaced, reads all of its rows, never an empty collection. Until the commit is visible, such a statement waits for it.
- A transaction that began before the commit fails its next read of the changed collection, of a collection the migration created or re-created, or of a materialized view whose rows the migration replaced, with [`SNAPSHOT_SCHEMA_CHANGED`](errors.md#snapshot_schema_changed) ([what a server transaction gets](transactions.md#what-a-server-transaction-gets)).

Within the migrating session:

- A result the session read before an `ALTER` keeps its schema while the session reads its rows. If the migration commits while such a result is open, a later rewrite of the collection waits until the result is closed, while a rollback ends the result, so its next row fails as after a transaction's `ROLLBACK` ([transactions](transactions.md#details)).
- A later statement of the migration that changes a collection while the session still reads an earlier statement's rows makes the nested queries of those rows, such as scalar subqueries, APPLY bodies and correlated `HAVING` and `WHERE` subqueries, read the changed collection.

## Concurrent migrations

A database runs one migration at a time, including its setup and its cleanup. Another session's `BEGIN MIGRATION` fails at once with the transient [`MIGRATION_IN_PROGRESS`](errors.md#migration_in_progress), also when the two would touch different collections. Migrations of different databases run independently.

- The migrating session holds the database's migration until it commits, aborts, fails or disconnects, and a `BEGIN MIGRATION` that fails holds nothing.
- Other statements continue against the committed schema meanwhile, within the waits above.
- Run a refused migration again once the other one ends, from its original level. When the other migration committed, that level is stale and fails with `SCHEMA_LEVEL_MISMATCH`: the change you meant may already be applied, so check it before you run it from the new level.
- The exclusion covers one migration, not an application's upgrade of several or a registry of named migrations.
- Online index builds and maintenance can publish structural changes while a migration is open. When one changed what the migration depends on, `COMMIT MIGRATION` rolls the migration back with [`MIGRATION_CONFLICT`](errors.md#migration_conflict). Run it again.

<a id="merge--script-migration"></a>

## MERGE MIGRATION

`MERGE MIGRATION` folds a range of the history into one record, so `[Mnemic].[Migrations]` stays short. It leaves the schema level as it is:

```
MERGE MIGRATION <from> TO <to>
```

```sql
MERGE MIGRATION 1 TO 3;

FROM [Mnemic].[Migrations] ORDER BY [Level] SELECT [Level];
```

Returns:

| Level |
|---|
| 1 |
| 3 |

- The range is the migrations that raised the level from `from` to `to`: the records at levels `from + 1` to `to` become one record at `to`. The record at `from` stays.
- The merged record keeps each migration's statements as a group of its own, so `SCRIPT MIGRATION` still replays them as separate migrations.
- A range must start where a retained record ends and cover every level up to `to`. A range that cuts through an earlier merge, or crosses a gap in the history, fails with `INVALID_VALUE` instead of moving or dropping statements.
- Both levels are zero or more, `from` is below `to`, and `to` is at most the current level, or the statement fails with `INVALID_VALUE` (`Cannot merge through level 5: committed schema level is 3.`).
- Run it outside a transaction or migration: inside one it fails with [`INVALID_TRANSACTION_STATE`](errors.md#invalid_transaction_state) (`Cannot merge migrations while a transaction is active. COMMIT or ROLLBACK first.`), which ends a migration. The rewrite commits in one transaction, and it waits for a `COMMIT MIGRATION` or another `MERGE MIGRATION` that runs at the same time.
- It needs a writable database. A read-only or fenced one refuses it with [`ENGINE_READ_ONLY`](errors.md#engine_read_only), and a draining one with [`ENGINE_DRAINING`](errors.md#engine_draining) ([engine roles](health.md#read-only-draining-and-fenced-databases)).

### Errors

| Code | When it happens | How to fix it |
|---|---|---|
| [`INVALID_VALUE`](errors.md#invalid_value) | A level is negative (`Migration levels must be non-negative.`), `from` is not below `to`, `to` is past the current level, or the range cuts through a merge or crosses a gap. | Name a range of whole records up to the current level. |
| [`INVALID_TRANSACTION_STATE`](errors.md#invalid_transaction_state) | A transaction or a migration is open (`Cannot merge migrations while a migration is in progress.`). | Run it on its own. |
| [`ENGINE_READ_ONLY`](errors.md#engine_read_only) | The database is read-only or fenced. | Merge once the database is writable. |
| [`ENGINE_DRAINING`](errors.md#engine_draining) | The database is draining. | Merge once the role changes. |
| [`LIMIT_EXCEEDED`](errors.md#limit_exceeded) | The merged record would be larger than a document may be (`Merged migration history exceeds the configured <n>-byte document limit.`). | Merge a shorter range. |
| [`DDL_CATALOG_STRING_INVALID`](errors.md#ddl_catalog_string_invalid) | A history record's `Statements` is NULL, empty, cut short or malformed. Nothing is merged. | It is an engine fault: keep the database for diagnosis, and never delete the record to get past it ([engine faults](errors.md#engine-faults)). |

## SCRIPT MIGRATION

`SCRIPT MIGRATION` returns the schema statements that replay a range of the history, in one row with a `Script` column:

```
SCRIPT MIGRATION <from> TO <to>
```

```sql
SCRIPT MIGRATION 0 TO 3;
```

Returns:

| Script |
|---|
| 'BEGIN MIGRATION 0<U+0000>CREATE COLLECTION [Shop].[Customers] WITH SCHEMA ([Id] INT32 NOT NULL PRIMARY KEY, [Name] STRING NOT NULL, [Country] STRING NOT NULL)<U+0000>COMMIT MIGRATION<U+0000>BEGIN MIGRATION 1<U+0000>ALTER COLLECTION [Shop].[Customers] ADD FIELD [Email] STRING<U+0000>CREATE INDEX ON [Shop].[Customers] ([Country])<U+0000>COMMIT MIGRATION<U+0000>BEGIN MIGRATION 2<U+0000>CREATE ENUM [Shop].[Tier] (INT32) VALUES (1 = ''Standard'', 2 = ''Gold'')<U+0000>ALTER COLLECTION [Shop].[Customers] ADD FIELD [Tier] [Shop].[Tier] DEFAULT 1<U+0000>CREATE INDEX ON [Shop].[Customers] ([Tier])<U+0000>COMMIT MIGRATION' |

The script starts with `BEGIN MIGRATION 0`, `CREATE COLLECTION [Shop].[Customers] WITH SCHEMA ([Id] INT32 NOT NULL PRIMARY KEY, [Name] STRING NOT NULL, [Country] STRING NOT NULL)` and `COMMIT MIGRATION`, and the migrations to level 3 follow in the same way. A NUL character stands between each two statements, which the table shows as `<U+0000>`.

- The script holds each statement as the server prints it, without its semicolon. Valid MQL never holds a NUL, while a string literal can hold a line break, so split the script at each NUL and run each part that is not empty.
- It holds only schema statements. The `UPDATE` in the [multi-step migration](#multi-step-migration) is not in it, so a script rebuilds the schema of the range, not its data.
- The script restores each migration's `BEGIN MIGRATION` and `COMMIT MIGRATION`, also across a merged record, which matters for two rewriting `ALTER`s that must commit apart. A migration that was empty stays an empty pair.
- The range rules are `MERGE MIGRATION`'s, and the range is read in one go, so a script never mixes records from before and after a concurrent merge.
- Run it outside a transaction or migration: inside one it fails with `INVALID_TRANSACTION_STATE` (`Cannot script migrations while a transaction is active. COMMIT or ROLLBACK first.`), which ends a migration. It is a read, so it runs on a read-only, draining or fenced database, while `MERGE MIGRATION` needs a writable one. A migration already open may continue on a draining database, and can still commit or abort.

### Errors

| Code | When it happens | How to fix it |
|---|---|---|
| [`INVALID_VALUE`](errors.md#invalid_value) | A level is negative, `from` is not below `to`, `to` is past the current level (`Cannot script through level 5: committed schema level is 3.`), or the range cuts through a merge or crosses a gap. | Name a range of whole records up to the current level. |
| [`INVALID_TRANSACTION_STATE`](errors.md#invalid_transaction_state) | A transaction or a migration is open (`Cannot script migrations while a migration is in progress.`). | Run it on its own. |
| [`LIMIT_EXCEEDED`](errors.md#limit_exceeded) | The script would be larger than a document may be. | Script a shorter range. |
| [`DDL_CATALOG_STRING_INVALID`](errors.md#ddl_catalog_string_invalid) | A history record's `Statements` is NULL, empty, cut short or malformed. Nothing is scripted. | It is an engine fault: keep the database for diagnosis, and never delete the record to get past it ([engine faults](errors.md#engine-faults)). |

### Details

- A history record holds its statements framed exactly as `MQLH1`, NUL separated, with a count of groups and of statements. A record of any other shape fails with [`DDL_CATALOG_STRING_INVALID`](errors.md#ddl_catalog_string_invalid) ([compatibility](../compatibility.md)).
- Building the record or the script fails with `LIMIT_EXCEEDED` as soon as it passes the largest document a database stores, and publishes nothing. The identities of the records `MERGE MIGRATION` folds spill to temporary storage past the in-memory query budget.
- Once its rewrite committed, `MERGE MIGRATION` succeeds even when a later step fails, which the server log records, since the rewrite cannot be undone.
- The stored catalogs of triggers, views and materialized views fail the database's open with `DDL_CATALOG_STRING_INVALID` when a stored name, body, target or key is empty or malformed, with [`DDL_CATALOG_DUPLICATE_NAME`](errors.md#ddl_catalog_duplicate_name) for two stored under one name, and with [`DDL_CATALOG_ID_INVALID`](errors.md#ddl_catalog_id_invalid) for an empty or repeated identity. Mnemic never guesses which record wins, and never deletes one.

## Common mistakes

<a id="pitfall-begin-migration-takes-the-exact-current-level"></a>

### Naming the level a migration should reach

`BEGIN MIGRATION n` names the level the database is at when the migration starts, so the migration that creates the first collections is `BEGIN MIGRATION 0`, and the next is `BEGIN MIGRATION 1`. Read the current level from `[Mnemic].[Migrations]`, or from the message of a refused `BEGIN MIGRATION`.

<a id="pitfall-ddl-outside-a-migration-block"></a>

### Running a schema statement on its own

A schema statement outside `BEGIN MIGRATION` and `COMMIT MIGRATION` fails with `INVALID_TRANSACTION_STATE`. Wrap it in a migration, except an online index build, which runs only on its own ([rules](#rules)).

### Sending a migration's statements without waiting for their answers

A statement that fails ends the migration, and the statements sent behind it run outside it: a backfill `UPDATE` commits on its own while the schema change it went with does not. Send each statement after the answer to the one before it ([a failed statement ends the migration](#a-failed-statement-ends-the-migration)).

<a id="pitfall-concurrent-migrations-are-rejected"></a>

### Running a migration again from the new level

After `MIGRATION_IN_PROGRESS`, run the migration again from its original level. When the other migration committed, the level is stale and `BEGIN MIGRATION` fails with `SCHEMA_LEVEL_MISMATCH`, which tells you the database moved on: check what it holds before you change your migration. A statement cancelled with `CATALOG_PUBLICATION_RETRY` runs again whole, never from where it stopped.

<a id="pitfall-merge-preserves-migration-boundaries-ranges-cannot-cut-through-a-merge"></a>

### Merging a range that starts inside an earlier merge

A merged record covers whole migrations, so a later `MERGE MIGRATION` or `SCRIPT MIGRATION` must start at a level where a record ends. A range that starts inside an earlier merge, or crosses a gap, fails with `INVALID_VALUE`.

<a id="pitfall-dropcreate-name-reuse-follows-migration-order"></a>

### Expecting a recreated collection to keep the foreign keys of the dropped one

A foreign key binds to a collection, not a name, so a collection dropped and created again under its name in one migration is another collection. `COMMIT MIGRATION` refuses a key the drop left with `DEPENDENT_OBJECTS_EXIST`, naming the key and the dropped collection.

## See also

- [Collections and fields](ddl.md) — every `CREATE`, `ALTER` and `DROP` a migration runs
- [Indexes](indexes.md) — index statements in a migration, and online builds outside one
- [System collections](system-collections.md) — `[Mnemic].[Migrations]`, the history
- [Recipes](examples.md#schema-level-sync-with-begin-migration-fromlevel) — keeping an application's schema level in step
