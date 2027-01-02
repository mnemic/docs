# Transactions

Run several statements as one with `BEGIN TRANSACTION` and `COMMIT`, so their writes take effect together or not at all.

A transaction reads one snapshot of the database, taken at `BEGIN`, and commits its writes together at `COMMIT`. Once `COMMIT` answers success, every transaction that starts afterwards, in any session, reads those writes. A statement outside a transaction runs as a transaction of its own. The examples run in order on the [sample database](sample-database.md).

Each client's way to run a transaction, and to run it again after a conflict: [.NET](../Clients/DotNet/transactions.md), [TypeScript](../Clients/TypeScript/transactions.md), [Python](../Clients/Python/transactions.md), [Go](../Clients/Go/transactions.md), [Java](../Clients/Java/transactions.md), [Rust](../Clients/Rust/transactions.md), [PHP](../Clients/PHP/transactions.md).

<a id="single-connection-transactions"></a>
<a id="syntax-7-transactions"></a>

## BEGIN TRANSACTION

`BEGIN TRANSACTION` opens a transaction on the session, `COMMIT` makes its writes durable together, and `ROLLBACK` discards them:

```
BEGIN TRANSACTION [ ISOLATION { SNAPSHOT | SERIALIZABLE } ]
COMMIT
ROLLBACK
```

Add a line to an order and take the item out of stock, as one change:

```sql
BEGIN TRANSACTION;

INSERT INTO [Shop].[Lines] (
  [OrderId]: '10000000-0000-4000-8000-000000000004',
  [Sku]: 'CMP-1102', [Quantity]: 1, [UnitPrice]: 690
);
UPDATE [Shop].[Products] SET ([Stock]: [Stock] - 1) WHERE [Sku] = 'CMP-1102';

COMMIT;
```

Both writes are now there for every session:

```sql
FROM [Shop].[Products] WHERE [Sku] = 'CMP-1102' SELECT [Sku], [Stock];
```

Returns:

| Sku | Stock |
|---|---|
| 'CMP-1102' | 44 |

`ROLLBACK` discards every write of the transaction:

```sql
BEGIN TRANSACTION;
UPDATE [Shop].[Products] SET ([Stock]: 0) WHERE [Sku] = 'CMP-1101';
ROLLBACK;

FROM [Shop].[Products] WHERE [Sku] = 'CMP-1101' SELECT [Sku], [Stock];
```

Returns:

| Sku | Stock |
|---|---|
| 'CMP-1101' | 30 |

A read inside the transaction sees the transaction's own writes before they commit:

```sql
BEGIN TRANSACTION;
UPDATE [Shop].[Customers] SET ([Email]: 'chen@example.com') WHERE [Id] = 3;

FROM [Shop].[Customers] WHERE [Id] = 3 SELECT [Name], [Email];
```

Returns:

| Name | Email |
|---|---|
| 'Chen Wei' | 'chen@example.com' |

```sql
ROLLBACK;
```

### Rules

- `COMMIT` and `ROLLBACK` take no `TRANSACTION` keyword: `COMMIT TRANSACTION` fails with [`SYNTAX_ERROR`](errors.md#syntax_error).
- A session holds one transaction at a time, and transactions do not nest: a second `BEGIN TRANSACTION` fails with [`INVALID_TRANSACTION_STATE`](errors.md#invalid_transaction_state) and leaves the first open.
- A transaction and a migration exclude each other, and a refused `BEGIN MIGRATION` leaves the transaction open ([migrations](migrations.md#rules)).
- Some statements run only outside a transaction or a migration, and inside one fail with `INVALID_TRANSACTION_STATE`, such as `Cannot analyze while a transaction is active. COMMIT or ROLLBACK first.` They are the [maintenance statements](maintenance.md) other than `SET`, `SHOW`, `RESET` and `SET CREATEDBY`, [`ANALYZE`](analyze.md), the [diagram statements](diagrams.md#diagram-statements-stand-alone), and `MERGE MIGRATION` and `SCRIPT MIGRATION` ([MERGE MIGRATION](migrations.md#merge-migration)).
- A read in a transaction sees its inserts, updates and deletes whatever path it takes: a key lookup, an index or an ordered scan. Filters, ordering and paging apply to the transaction's current rows.
- A session runs one statement at a time, so send each statement of a transaction after the answer to the one before it ([session execution ownership](connecting.md#session-execution-ownership)).

### Errors

| Code | When it happens | How to fix it |
|---|---|---|
| [`INVALID_TRANSACTION_STATE`](errors.md#invalid_transaction_state) | `BEGIN TRANSACTION` while a transaction is open (`A transaction is already in progress. COMMIT or ROLLBACK before starting a new one.`) or inside a migration, which ends the migration. `COMMIT` and `ROLLBACK` with none open (`No transaction in progress.`). A statement that runs only outside a transaction inside one, such as `BACKUP` (`Cannot backup while a transaction is active. COMMIT or ROLLBACK first.`). | End the open transaction or migration first, or open one. Run such a statement on its own. |
| [`SYNTAX_ERROR`](errors.md#syntax_error) | `COMMIT TRANSACTION` or `ROLLBACK TRANSACTION`, or an isolation level Mnemic does not have (`Expected SNAPSHOT or SERIALIZABLE after ISOLATION at position <n>; got 'READ'.`). | Write `COMMIT` or `ROLLBACK` alone, and name `SNAPSHOT` or `SERIALIZABLE`. |
| [`TX_ABORTED`](errors.md#tx_aborted) | A statement failed earlier in the transaction ([a failed statement aborts the transaction](#a-failed-statement-aborts-the-transaction)). | `ROLLBACK`, then run the whole transaction again. |
| [`TX_CONFLICT_FWW`](errors.md#tx_conflict_fww) | Another transaction changed or removed a row this one writes after `BEGIN`, or an open one wrote its data page first ([what a server transaction gets](#what-a-server-transaction-gets)). | `ROLLBACK`, then run the whole transaction again. |
| [`TX_CONFLICT_SERIALIZABLE`](errors.md#tx_conflict_serializable) | A `SERIALIZABLE` transaction's `COMMIT` found a collection it read changed ([SERIALIZABLE](#serializable)). | Run the whole transaction again. |
| [`SNAPSHOT_TOO_OLD`](errors.md#snapshot_too_old) | The transaction held its snapshot while later commits needed its history ([the history budget](#the-history-budget)). | `ROLLBACK`, then run the whole transaction again, shorter. |
| [`SNAPSHOT_SCHEMA_CHANGED`](errors.md#snapshot_schema_changed) | A migration changed a collection's schema, created or re-created a collection, or replaced a materialized view's rows, after `BEGIN`, and the transaction read it. | `ROLLBACK`, then run the whole transaction again. |
| [`ENGINE_READ_ONLY`](errors.md#engine_read_only) | A plugin set the database's role to `Fenced` while the transaction was open, and the `COMMIT` would keep changes (`COMMIT: Engine is fenced — <reason>`). Nothing of the transaction is kept and it ends, so a `ROLLBACK` after it fails with `INVALID_TRANSACTION_STATE`. | Run the whole transaction again against a writable database. |

### Details

- `ROLLBACK` answers success only after every undo of the transaction completed. When an undo fails, `ROLLBACK` fails with [`ROLLBACK_CLEANUP_FAILED`](errors.md#rollback_cleanup_failed) and still ends the transaction. The database is then quarantined until it is reopened ([what a quarantine refuses](health.md#what-a-quarantine-refuses)), so never run the work again in place.
- `COMMIT` ends the session's transaction even when it fails. A commit refusal together with a failed cleanup is reported as [`ROLLBACK_CLEANUP_FAILED`](errors.md#rollback_cleanup_failed), with both causes in its message.
- A transaction whose commit reached the write-ahead log is committed, even when `COMMIT` then fails because applying its pages failed. The database refuses ordinary statements with [`COMMIT_APPLY_FAILED_AFTER_MARKER`](errors.md#commit_apply_failed_after_marker) until it is reopened, and reopening completes the commit, so never run that transaction again.
- A trigger or plugin that runs `COMMIT`, `ROLLBACK`, `COMMIT MIGRATION` or `ABORT MIGRATION` while the statement that called it still runs fails with [`TRANSACTION_COMPLETION_INSIDE_OPERATION`](errors.md#transaction_completion_inside_operation), and that statement keeps the outcome. Called from an ordinary statement, the transaction or migration stays open. Called from the `COMMIT`, `ROLLBACK`, `COMMIT MIGRATION` or `ABORT MIGRATION` itself, as a plugin's hook is, that statement goes on to commit or roll back as it would have. A plugin that ignores a failed write it ran still leaves the transaction abort-only.
- The rows of a read inside a transaction hold what the statement read: the transaction's snapshot with its writes before the statement.
- A write or a `COMMIT` can wait briefly while another statement physically changes a page it needs or moves a row to another page, or while the server ends work of its own there, such as the deletion of an [expired row](indexes.md#expiry-indexes). That is no conflict. A write of a unique key another transaction is removing waits for that transaction's outcome ([unique indexes](indexes.md)).

## What a server transaction gets

Every transaction on a server reads at `SNAPSHOT` by default: one snapshot of the database pinned at `BEGIN`, plus the transaction's own writes. Writers conflict first-writer-wins, so lost updates cannot happen, while write skew can:

| Situation | `SNAPSHOT`, the default | `SERIALIZABLE` |
|---|---|---|
| A read in the transaction | Sees the database as it stood at `BEGIN`, plus the transaction's own writes. A second read of a row returns what the first returned. | The same. |
| A statement outside a transaction | Reads one snapshot of its own across every collection it reads, so it never sees half of a commit that spans two collections. | Not applicable: such a statement always runs at `SNAPSHOT`. |
| A transaction or statement that starts after a `COMMIT`, or a write outside a transaction, answered success | Reads that commit, in the same session and in every other session on the server. A commit answers only once it is readable, so it can wait a moment for another session's commit that started before it. | The same, so its `COMMIT` never fails for a commit that answered before its `BEGIN`. |
| An `UPDATE`, `REPLACE`, `DELETE` or `ON CONFLICT DO UPDATE` of a row that another transaction changed or removed and committed after `BEGIN` | Fails with [`TX_CONFLICT_FWW`](errors.md#tx_conflict_fww) before it writes anything, in a standard and a temporal collection. | The same. |
| An `UPDATE`, `REPLACE`, `DELETE`, `SEAL`, `UNSEAL` or `CANCEL VERSION` outside a transaction, of a row that another session changed after the statement found it | Looks at the row again. It leaves one that its `WHERE` has stopped matching as the other session left it, and does not count it. It writes one that still matches by the values it has now ([rows that change meanwhile](dml.md#rows-that-change-meanwhile)). | Not applicable. |
| A write to a data page that another open transaction has written | Fails with `TX_CONFLICT_FWW` at once, even for another row on that page. | The same. |
| Two transactions that each read the same rows and write different ones | Both commit, which can break a rule that spans the rows (write skew). Foreign-key and `CREATEDBY` references are the exception: a reference and a concurrent removal of its target never both commit ([concurrent removal](ddl.md#pitfall-a-reference-and-a-concurrent-removal-cannot-both-commit)). | The second `COMMIT` fails with [`TX_CONFLICT_SERIALIZABLE`](errors.md#tx_conflict_serializable). |
| A snapshot held while later commits outgrow the history budget | The snapshot's next read fails with [`SNAPSHOT_TOO_OLD`](errors.md#snapshot_too_old). Writers are never refused for it. | The same. |
| A migration that changed a collection's schema, created or re-created a collection, or replaced a materialized view's rows, after `BEGIN` | The transaction's next read of that collection or view fails with [`SNAPSHOT_SCHEMA_CHANGED`](errors.md#snapshot_schema_changed). | The same. |

The collections of the [`[Mnemic]`](system-collections.md#rules) namespace are no part of the snapshot. In a transaction they show the database as it is when you read them, at every isolation level, and `COMMIT` does not check what you read there.

Every code in the table is of class `Conflict`. Roll the transaction back and run all of it again from `BEGIN`: read again, decide again and write again. A new transaction reads a new snapshot. Each client has a function that runs a transaction again for you ([.NET](../Clients/DotNet/transactions.md), [TypeScript](../Clients/TypeScript/transactions.md), [Python](../Clients/Python/transactions.md), [Go](../Clients/Go/transactions.md), [Java](../Clients/Java/transactions.md), [Rust](../Clients/Rust/transactions.md), [PHP](../Clients/PHP/transactions.md)).

Two sessions that change one product's stock show the first-writer-wins rule:

| Step | Session A | Session B |
|---|---|---|
| 1 | `BEGIN TRANSACTION;` | |
| 2 | `FROM [Shop].[Products] WHERE [Sku] = 'CMP-1101' SELECT [Stock];` returns 30. | |
| 3 | | `UPDATE [Shop].[Products] SET ([Stock]: 29) WHERE [Sku] = 'CMP-1101';` commits on its own. |
| 4 | The same read returns 30 again: the snapshot is the one pinned at `BEGIN`. | |
| 5 | `UPDATE [Shop].[Products] SET ([Stock]: [Stock] - 1) WHERE [Sku] = 'CMP-1101';` fails with `TX_CONFLICT_FWW`, so session B's change is not lost. | |
| 6 | `ROLLBACK;`, then the whole transaction again: its read now returns 29. | |

A statement outside a transaction is held to no snapshot: it writes the row as the last commit left it, and retries a conflict with another transaction's write itself, before it fails with [`WRITE_CONTENTION`](errors.md#write_contention) ([statements outside a transaction](#statements-outside-a-transaction)).

### The history budget

While a snapshot is open, the server keeps in memory every version of a document that the snapshot can still read. The server's databases share one budget for that history, `MNEMIC_SNAPSHOT_HISTORY_BYTES` ([configuration](../configuration.md#standalone-server-environment)). By default it is the lower of 2 GiB and 10% of the memory available to the process.

A commit that would carry the history past the budget still commits. It revokes the oldest open snapshots instead, as many as it needs, and each revoked snapshot's next read fails with `SNAPSHOT_TOO_OLD`, whatever it reads:

- Roll a transaction back and run it again.
- A statement outside a transaction keeps its snapshot until its client has read every row, so a client that reads a large result slowly can receive rows and then the error. Run the statement again.

Keep transactions short, and read large results promptly. The history lives only in memory, so no snapshot outlives the server process.

### Schema changes

A snapshot holds data, not schema, so a transaction never reads its snapshot's rows under a schema a migration published after its `BEGIN`. That read fails with `SNAPSHOT_SCHEMA_CHANGED` instead, and the transaction runs again as for any conflict. A migration that replaces a materialized view's rows, by `REFRESH`, `ALTER MATERIALIZED VIEW` or a change to a collection the view reads, fails a transaction's next read of the view the same way, since its snapshot holds none of the new rows ([REFRESH](materialized-views.md#refresh-materialized-view)). So does a migration that creates a collection, or drops and creates it again, also by building it under another name and renaming it ([migrations](migrations.md)).

## Isolation levels

`ISOLATION` chooses what a transaction's `COMMIT` checks. Without it, a transaction reads at `SNAPSHOT`:

```sql
BEGIN TRANSACTION ISOLATION SNAPSHOT;
FROM [Shop].[Products] WHERE [Sku] = 'CMP-1101' SELECT [Sku], [Stock];
```

Returns:

| Sku | Stock |
|---|---|
| 'CMP-1101' | 30 |

```sql
COMMIT;
```

| Level | What it gives | What it costs |
|---|---|---|
| `SNAPSHOT`, the default | The table in [what a server transaction gets](#what-a-server-transaction-gets): one snapshot, first-writer-wins, no lost updates. | Write skew is possible. |
| `SERIALIZABLE` | Everything `SNAPSHOT` gives, and no write skew between serializable transactions. | `COMMIT` can fail with `TX_CONFLICT_SERIALIZABLE`, also for a write to another row of a collection it read. |

<a id="pitfall-isolation-serializable-can-abort-commit--always-retry-the-whole-transaction"></a>

### SERIALIZABLE

`ISOLATION SERIALIZABLE` checks the transaction's reads at `COMMIT`. The transaction records each collection it reads, and its `COMMIT` fails with `TX_CONFLICT_SERIALIZABLE` when another transaction committed a write to one of them after the transaction's snapshot:

```sql
BEGIN TRANSACTION ISOLATION SERIALIZABLE;

FROM [Shop].[Products] WHERE [Sku] IN ('CMP-1101', 'CMP-1102') SELECT [Sku], [Stock];
```

Returns:

| Sku | Stock |
|---|---|
| 'CMP-1101' | 30 |
| 'CMP-1102' | 44 |

```sql
UPDATE [Shop].[Products] SET ([Stock]: 0) WHERE [Sku] = 'CMP-1101';
COMMIT;
```

No other session wrote `[Shop].[Products]` meanwhile, so the `COMMIT` succeeds. Two sessions that each keep one of the two products in stock show the write skew this prevents:

| Step | Session A | Session B |
|---|---|---|
| 1 | `BEGIN TRANSACTION ISOLATION SERIALIZABLE;` and the read above: both products are in stock. | `BEGIN TRANSACTION ISOLATION SERIALIZABLE;` and the same read. |
| 2 | `UPDATE [Shop].[Products] SET ([Stock]: 0) WHERE [Sku] = 'CMP-1101';` and `COMMIT;` succeed. | |
| 3 | | `UPDATE [Shop].[Products] SET ([Stock]: 0) WHERE [Sku] = 'CMP-1102';` succeeds, and `COMMIT;` fails with `TX_CONFLICT_SERIALIZABLE`. |

At `SNAPSHOT`, session B's `COMMIT` succeeds too, and both products are out of stock, which neither session meant.

- The check is per collection. A write by another transaction to any row of a collection the transaction read fails its `COMMIT`, also when the transaction never read that row. Keep serializable transactions short, and read hot collections only where the rule needs them.
- A statement that finds no row has read the collection as well. An `UPDATE` or a `DELETE` of a row that is not there fails the `COMMIT` when another transaction wrote any row of the collection meanwhile. So does an `UPDATE` by key that is followed by an `INSERT` when it found nothing. An `UPDATE` by primary key that finds its row reads only that row.
- A write committed after the transaction's snapshot fails the `COMMIT` also when the transaction reads the collection after that write committed: the read still sees the snapshot, and a late read refreshes nothing.
- Only serializable transactions pay for the check.

## Statements outside a transaction

A statement sent outside `BEGIN TRANSACTION` runs as a transaction of its own, which commits when the statement succeeds and rolls back when it fails. What its reads see is in [what a server transaction gets](#what-a-server-transaction-gets):

```sql
UPDATE [Shop].[Products] SET ([Stock]: [Stock] + 10) WHERE [Sku] = 'HOM-3002';

FROM [Shop].[Products] WHERE [Sku] = 'HOM-3002' SELECT [Sku], [Stock];
```

Returns:

| Sku | Stock |
|---|---|
| 'HOM-3002' | 10 |

- A write that matches many rows, and a [multi-row INSERT](dml.md#multi-row-insert), is one transaction: a failure at the tenth row rolls back the first nine.
- A write retries a transient failure before it commits: a write-write conflict, a deadlock victim, an expired lock wait. It runs up to nine times in all, and then fails with [`WRITE_CONTENTION`](errors.md#write_contention). Its client sees none of the retries.
- Each pause between two attempts is random, from 1 ms up to a ceiling that doubles after each failed attempt: 2 ms after the first, 4 ms after the second, and 256 ms after the eighth.
- A write that another open transaction holds up, by writing the page it needs, owning the index state it changes or removing a unique key it inserts, waits for that transaction to commit or roll back and runs again, without spending a retry. `[Mnemic].[Locks]` shows the wait. It lasts at most the lock timeout, 30,000 ms by default ([limits](../configuration.md#limits-and-background-work)), and past it the statement fails with [`LOCK_TIMEOUT`](errors.md#lock_timeout).
- Work of the server's own in the background, such as removing the rows a [`REFRESH MATERIALIZED VIEW`](materialized-views.md) replaced, lets statements go first. A write, or the `COMMIT` of a transaction, that meets its last step waits for it, spends no retry on it and has the same lock timeout.
- The retries count by cause in `[Mnemic].[Metrics]` and appear in the server log ([virtual collections](system-collections.md#virtual-collections)).
- A statement inside `BEGIN TRANSACTION` retries nothing: its conflict fails the statement with `TX_CONFLICT_FWW`, and the transaction runs again from `BEGIN`.
- When the rollback of a failed statement cannot complete, the statement fails with [`IMPLICIT_ROLLBACK_CLEANUP_FAILED`](errors.md#implicit_rollback_cleanup_failed) instead of retrying, and the database is quarantined until it is reopened, as after a failed `ROLLBACK` ([what a quarantine refuses](health.md#what-a-quarantine-refuses)). A statement whose commit reached the write-ahead log is never rolled back, and reopening completes it.

### Errors

| Code | When it happens | How to fix it |
|---|---|---|
| [`WRITE_CONTENTION`](errors.md#write_contention) | A write met a transient failure in each of its nine attempts. | Wait a moment and run the statement again. |
| [`LOCK_TIMEOUT`](errors.md#lock_timeout) | A write waited for another open transaction past the lock timeout. | Run the statement again once that transaction ends, and keep transactions short. |
| [`SNAPSHOT_TOO_OLD`](errors.md#snapshot_too_old) | Later commits revoked the snapshot of a read whose rows the client had not read yet, which can arrive after rows ([the history budget](#the-history-budget)). | Run the statement again, and read its rows promptly. |
| [`IMPLICIT_ROLLBACK_CLEANUP_FAILED`](errors.md#implicit_rollback_cleanup_failed) | The rollback of a failed statement could not complete, and the database is quarantined. | Reopen the database before you run the statement again ([what a quarantine refuses](health.md#what-a-quarantine-refuses)). |

<a id="pitfall-a-failed-dml-statement-aborts-the-explicit-transaction--rollback-and-retry-the-whole-thing"></a>

## A failed statement aborts the transaction

A write that fails inside a transaction makes the transaction abort-only: every later statement fails with [`TX_ABORTED`](errors.md#tx_aborted) until `ROLLBACK`, and nothing of the transaction commits. It is PostgreSQL's rule, SQLSTATE `25P02`:

```sql
BEGIN TRANSACTION;
INSERT INTO [Shop].[Customers] (
  [Id]: 4, [Name]: 'Dana Ek', [Country]: 'SE', [Since]: '2026-04-01'
);
```

```sql
-- fails with UNIQUE_VIOLATION
INSERT INTO [Shop].[Customers] (
  [Id]: 1, [Name]: 'Ada again', [Country]: 'SE', [Since]: '2026-04-01'
);
```

```sql
-- fails with TX_ABORTED
FROM [Shop].[Customers] WHERE [Id] = 4 SELECT [Name];
```

```sql
-- fails with TX_ABORTED
COMMIT;
```

The `COMMIT` rolled the transaction back (`COMMIT refused — the transaction was aborted by an earlier failed statement and has been rolled back.`), so the first insert is gone too:

```sql
FROM [Shop].[Customers] WHERE [Id] = 4 SELECT [Name];
```

Returns:

| Name |
|---|

- Each refused statement reads `Current transaction is aborted — commands ignored until ROLLBACK (or COMMIT, which rolls back).`, followed by the first failure.
- `ROLLBACK` is the clean exit, and a `COMMIT` such as the one above ends the transaction the same way, with an error.
- Any failure of a write counts: a constraint or foreign-key violation, a type mismatch, a cancellation while it ran. The server cannot undo one statement of a transaction, so the only safe exit is to roll all of it back.
- Statement text that does not parse aborts the transaction too, with [`SYNTAX_ERROR`](errors.md#syntax_error) or a parser's [`LIMIT_EXCEEDED`](errors.md#limit_exceeded) or [`INVALID_VALUE`](errors.md#invalid_value), since it could have been a write.
- Over a connection, a request the server did not run aborts the transaction in its place among the requests: one refused over the pending budget or by authorization, one malformed and one cancelled before it ran ([requests the session does not run](connecting.md#requests-the-session-does-not-run)).
- A session that lost its transaction refuses its statements with `TX_ABORTED`, naming why, until `ROLLBACK` ([a transaction the session lost](connecting.md#a-transaction-the-session-lost)). After the server rolled back a transaction left idle too long, or one holding changes when its database became fenced, every statement gets it. After a fenced rollback the `COMMIT` fails with the class and code the fence gives, unless a failed statement had already aborted the transaction ([fenced databases](health.md#read-only-draining-and-fenced-databases)). A client that asks for it, as the .NET client does, reads that class and code for every other statement too ([features](../Protocol/connection.md#features)). After the creator of a joined transaction ended it, the joiner's next statement fails with `INVALID_TRANSACTION_STATE`, naming the outcome, and each later one with `TX_ABORTED` ([JOIN TRANSACTION](#join-transaction)).
- A read that parses and fails, such as one that fails with [`COLLECTION_NOT_FOUND`](errors.md#collection_not_found) or [`UNKNOWN_FIELD`](errors.md#unknown_field), writes nothing and leaves the transaction open. Here Mnemic differs from PostgreSQL, which aborts the transaction after a failed read too.
- A failed write of a session that [joined](#join-transaction) the transaction aborts it for every session bound to it, and the creator's `COMMIT` fails with `TX_ABORTED`.
- A statement outside a transaction rolls back only itself.

A `COMMIT` that answers success committed the transaction. A `COMMIT` that does not commit it fails: with `TX_ABORTED` for an abort-only or lost transaction, with [`INVALID_TRANSACTION_STATE`](errors.md#invalid_transaction_state) when no transaction is open or the session only joined it, and with a `Conflict` code when it met a conflicting transaction. Over a connection, the error's [session state](../Protocol/requests.md#session-state) says whether the session still holds the transaction ([pipelining and transactions](../Protocol/requests.md#pipelining-and-transactions)).

<a id="distributed-cross-connection-transactions"></a>

## JOIN TRANSACTION

`JOIN TRANSACTION` binds a second session of the same user to an open transaction, so several connections write one transaction that commits once:

```
JOIN TRANSACTION { @<id> | '<id>' }
```

The answer to `BEGIN TRANSACTION` carries the transaction's identity, a `GUID` ([MqlOk](../Protocol/requests.md#mqlok)). A second connection joins with that identity, bound as a `GUID` [parameter](parameters.md) or written as a quoted literal, and only the creator commits:

| Step | Connection A, the creator | Connection B, the joiner |
|---|---|---|
| 1 | `BEGIN TRANSACTION;` answers with the transaction's identity. | |
| 2 | `INSERT INTO [Shop].[Orders] ([Id]: '10000000-0000-4000-8000-000000000005', [CustomerId]: 2);` | |
| 3 | | `JOIN TRANSACTION @id;`, with `@id` bound to that identity, answers with the same identity. |
| 4 | | `INSERT INTO [Shop].[Lines] ([OrderId]: '10000000-0000-4000-8000-000000000005', [Sku]: 'HOM-3002', [Quantity]: 1, [UnitPrice]: 290);` |
| 5 | `COMMIT;` commits both inserts. | |

### Rules

- The identity names the transaction everywhere a client sees it: in `TX_CONFLICT_SERIALIZABLE` and `DEADLOCK` messages, and in `[Mnemic].[Transactions]`, `[Mnemic].[Locks]` and `[Mnemic].[SlowQueries]`.
- Only the user who began the transaction can join it. The identity is no secret, so another user's `JOIN TRANSACTION` fails with [`INSUFFICIENT_PRIVILEGE`](errors.md#insufficient_privilege) and binds nothing.
- Only the creator runs `COMMIT` or `ROLLBACK`, and a joiner's fails with `INVALID_TRANSACTION_STATE`. Every bound session reads and writes, one statement at a time across them.
- A joiner that disconnects leaves the transaction as it is.
- Once the creator commits, rolls back or disconnects, a joiner's next statement fails with `INVALID_TRANSACTION_STATE`, naming the outcome, and over a connection each later one fails with `TX_ABORTED` until the joiner's `ROLLBACK`:
  - `The distributed transaction was committed by the creator; no further statements may be submitted.`
  - `The distributed transaction was rolled back by the creator.`
  - `The creator's commit of the distributed transaction has an outcome the engine does not know (COMMIT_OUTCOME_UNKNOWN); it is resolved when the database reopens, so do not repeat the transaction's work before then.`, when the creator's commit left its outcome unknown ([`COMMIT_OUTCOME_UNKNOWN`](errors.md#commit_outcome_unknown)). After the database reopens, read whether the work is there before you run it again.
  - `Transaction has been aborted by the creator.`, when the creator disconnected.

  Use the outcome to decide whether to run the work again, so committed work is not applied twice.
- A `JOIN TRANSACTION` of a transaction that has ended, or never existed, fails with [`UNKNOWN_OBJECT`](errors.md#unknown_object) (`Transaction '<id>' not found.`).
- The joined answer reports that the session holds a joined transaction, which a connection pool reads to reset the connection before it leases it again ([session state](../Protocol/requests.md#session-state)).
- Each client exposes the identity and the join: [.NET](../Clients/DotNet/transactions.md#distributed-transactions), [TypeScript](../Clients/TypeScript/transactions.md#distributed-transactions), [Python](../Clients/Python/transactions.md#distributed-transactions), [Go](../Clients/Go/transactions.md#distributed-transactions), [Java](../Clients/Java/transactions.md#distributed-transactions), [Rust](../Clients/Rust/transactions.md#distributed-transactions), [PHP](../Clients/PHP/transactions.md#distributed-transactions).

### Errors

| Code | When it happens | How to fix it |
|---|---|---|
| [`TYPE_MISMATCH`](errors.md#type_mismatch) | The parameter is not a `GUID`, as text holding the identity is not. | Bind the identity as a `GUID`, or write it as a quoted literal. |
| [`INVALID_VALUE`](errors.md#invalid_value) | The parameter is NULL. | Bind the identity `BEGIN TRANSACTION` returned. |
| [`UNKNOWN_PARAMETER`](errors.md#unknown_parameter) | The parameter is not bound. | Bind it. |
| [`INSUFFICIENT_PRIVILEGE`](errors.md#insufficient_privilege) | Another user began the transaction. | Join as the user who began it. |
| [`UNKNOWN_OBJECT`](errors.md#unknown_object) | No open transaction has the identity, as after it ended (`Transaction '<id>' not found.`). | Join an open transaction, with the identity its `BEGIN TRANSACTION` answered. |
| [`INVALID_TRANSACTION_STATE`](errors.md#invalid_transaction_state) | The session already holds a transaction or a migration, or a joiner runs `COMMIT` or `ROLLBACK` (`COMMIT can only be issued by the transaction creator.`). | Join from a session without a transaction or migration, and commit from the creator. |
| [`DISTRIBUTED_TRANSACTION_IDENTITY_CONFLICT`](errors.md#distributed_transaction_identity_conflict) | The engine produced an empty or already registered identity, and registered nothing. | It is an engine fault, not a handle to join again ([engine faults](errors.md#engine-faults)). |

### Details

- Statements of the bound sessions run one at a time, in the order they reach the transaction. A statement sent before the creator's `COMMIT` answered is not sure to run before it: a joiner's statement queued behind the creator's `COMMIT`, `ROLLBACK` or disconnect gets that outcome's message and never runs.
- A statement's wait for its turn can be cancelled like the statement: by its caller, `SET STATEMENT TIMEOUT`, `CANCEL QUERY`, the creator's end or a migration's drain. A cancelled statement never runs.
- A trigger, plugin or nested query of a statement that holds the transaction's turn runs in that turn. Work it leaves to run later waits for a turn of its own, and checks first whether the transaction ended.
- The transaction is committed once its commit reached the write-ahead log. When the creator's `COMMIT` then fails because applying the pages failed, joiners still get the committed outcome, since reopening the database completes the commit: never run that work again as if it rolled back.

## A commit whose outcome is unknown

A commit can fail without the database knowing whether it took effect. A server plugin that takes part in each commit may have failed without refusing it ([`COMMIT_OUTCOME_UNKNOWN`](errors.md#commit_outcome_unknown)), or the log write may have failed after the commit reached it ([`WAL_FLUSH_FAILED`](errors.md#wal_flush_failed)). Committing or rolling back again does not settle it, and neither does running the work again, which may apply it twice.

The error names the transaction whose commit is in doubt: the one `BEGIN TRANSACTION` answered with, or an autocommit statement's own, which its caller sees only here unless it named it. An in-process caller reads it from the error. Over the protocol, a request that sets flag `0x08` is told it ([unknown commit outcomes](../Protocol/requests.md#unknown-commit-outcomes)). A client reports it as an error that names the transaction ([unknown commit outcomes](../Clients/conventions.md#unknown-commit-outcomes)), in .NET `TransactionOutcomeUnknownException`.

A caller can name an autocommit statement's transaction itself, so it knows the id even when the answer never arrives: in process with `MqlRequestOptions.TransactionId`, and over the protocol with flag `0x10` ([named transactions](../Protocol/requests.md#named-transactions)). The statement's own commit takes the id, on every attempt, and any other commit it makes takes an id of its own. Inside a transaction or a migration, and for an id an active transaction holds, the request is refused with [`INVALID_TRANSACTION_STATE`](errors.md#invalid_transaction_state) before the statement runs. The database keeps no record of the ids it was given, so naming a transaction makes nothing idempotent: a statement sent again under the same id commits again.

On a server without a commit participant, the transaction id in an unknown outcome is for correlation and logs. No row carries it. To learn whether the write took effect, check your data by an idempotency key of your own.

### Ask what became of a transaction

`SHOW TRANSACTION OUTCOME` asks a server of a [server group](../Protocol/server-groups.md) whether a transaction committed, by the id its client knows:

```sql
-- fails with FEATURE_NOT_SUPPORTED on a server that belongs to no group
SHOW TRANSACTION OUTCOME '0193f2a1-7b5c-7d11-8e2a-91b7c4d05f13' OPTION(AGE '12s', WAIT '5s')
```

It returns one row:

| Column | Type | Meaning |
|---|---|---|
| `Outcome` | `STRING` | `committed`, `not-committed`, `running` or `unknown`. |
| `Position` | `INT64` (nullable) | For `committed`, the [position](../Protocol/server-groups.md#positions) that covers the commit, when the server knows it. |
| `Reason` | `STRING` (nullable) | For `unknown`, why the server cannot tell, a stable code such as `RECORD_EXPIRED`, when it gives one. |

| Option | Meaning |
|---|---|
| `AGE` | How long ago the client began the transaction, by its own clock. The server needs it to tell a transaction it never saw from one it forgot. Without it, a transaction the server has no trace of is `unknown`. |
| `WAIT` | How long the server may wait for a running transaction to end, or for its own data to be complete enough to answer. It does not wait when the option is left out. |

Both are a [duration](maintenance.md#set-show-and-reset) such as `'500ms'` or `'2m'`, up to `'1d'` for `AGE` and `'1m'` for `WAIT`. The options may come in either order.

- `committed` and `not-committed` are final: every later question has the same answer. After `not-committed`, run the work again.
- `running` says that the transaction may still commit. Ask again.
- `unknown` says that no server of the group can tell. Check your data. It is always the answer for a statement that does not commit under the id its request names, such as `RESTORE DATABASE`, `CREATE DATABASE`, `BACKUP SERVER` or `CREATE USER`. A statement a server plugin adds is such a statement too, unless the plugin declares that it only reads. Look for its effect before you run it again: a second restore removes what was written since the first.

The statement needs `Write` on the database, and it names a transaction of that database only. It is refused inside a migration and may run inside a transaction, whose own outcome is `running`. Ask the server that takes writes. Another server may refuse it with a code of its group's provider.

A server that belongs to no group keeps no record of transactions and fails with [`FEATURE_NOT_SUPPORTED`](errors.md#feature_not_supported). When the plugin that provides the group fails, the statement fails with [`HOOK_SERVERGROUP_FAILED`](errors.md#hook_servergroup_failed).

## Common mistakes

<a id="pitfall-cancel-a-migration-with-abort-migration-a-transaction-with-rollback"></a>

### Mixing up ABORT MIGRATION and ROLLBACK

`ABORT MIGRATION` ends a migration and `ROLLBACK` a transaction, so an `ABORT MIGRATION` meant for a transaction fails with [`INVALID_TRANSACTION_STATE`](errors.md#invalid_transaction_state) (`No migration in progress.`) and leaves the transaction open. End a transaction with `ROLLBACK`, and a migration as [ABORT MIGRATION](migrations.md#abort-migration) says.

### Committing the statements that worked

A transaction with a failed write commits nothing: `COMMIT` rolls it back and fails with `TX_ABORTED`. Roll back and run the whole transaction again ([a failed statement aborts the transaction](#a-failed-statement-aborts-the-transaction)).

### Running only the COMMIT again

A conflict at `COMMIT` means the transaction decided on data that changed. Run the whole transaction again from `BEGIN`, so it reads what changed, not only its `COMMIT` ([SERIALIZABLE](#serializable)).

### Holding a transaction open while you wait

A transaction that waits on a person or a slow service keeps its snapshot, so later commits can revoke it with `SNAPSHOT_TOO_OLD`, and the server rolls back a transaction left idle past its limit ([idle limits](../Protocol/connection.md#idle-limits)). Gather what you need from the person or the service first, then open the transaction, read again and write, in one short go ([the history budget](#the-history-budget)).

<a id="pitfall-wal-transaction-sequence-corruption-is-not-retryable"></a>

### Running statements again after a WAL structure fault

An open that finds an impossible transaction structure in a write-ahead log whose checksums are valid fails with a message that names the defect and no code of its own ([WAL transaction structure](errors.md#wal-transaction-structure)). Do not run statements or resume the engine in place. Keep the files for diagnosis.

## See also

- [Insert, update and delete](dml.md) — `EXPECTED REVISION`, `SKIP IF UNCHANGED` and `FORCE WRITE`
- [Migrations](migrations.md) — schema changes in a transaction of their own
- [Sessions](connecting.md#session-execution-ownership) — one statement at a time, and the requests a session does not run
- [Errors](errors.md) — every code, and whether to retry it
- [How writes are replicated](../Clustering/replication.md) — **Enterprise.** When a commit is safe on several servers, and what it waits for.
