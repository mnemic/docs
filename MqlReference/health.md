# Engine health

See which part of a database a fault took out of service, what it refuses, and clear the fault once its cause is dealt with.

A database is healthy until the engine detects damage or a failure it cannot recover from in place. It then records a fault against the part of the database involved, its fault domain, as a row of `[Mnemic].[Health]`:

```sql
FROM [Mnemic].[Health] SELECT [Domain], [State], [Code], [Resumable], [ReadsAdmitted];
```

Returns:

| Domain | State | Code | Resumable | ReadsAdmitted |
|---|---|---|---|---|

A healthy database returns no rows. A fault is `Degraded`, and statements keep running, or `Quarantined`, and the database refuses ordinary statements until the fault is cleared or the database is reopened.

## [Mnemic].[Health]

`[Mnemic].[Health]` has one row for each faulted domain of the database the connection is bound to. Reading it needs `Read` on the database or [`ServerMonitor`](auth-admin.md#roles-and-permissions).

```
FROM [Mnemic].[Health] [WHERE <condition>] [SELECT <columns>]
```

These read the quarantined domains, the faults only a reopen clears, and the newest fault first. On the healthy sample database each returns no rows, as the last one shows:

```sql
FROM [Mnemic].[Health] WHERE [State] = 'Quarantined' SELECT [Domain], [Code], [Message];
FROM [Mnemic].[Health] WHERE [Resumable] = FALSE SELECT [Domain], [Code];
FROM [Mnemic].[Health] ORDER BY [LastObservedAtUtc] DESC SELECT [Domain], [Code], [LastObservedAtUtc];
```

Returns:

| Domain | Code | LastObservedAtUtc |
|---|---|---|

| Column | Type | Meaning |
|---|---|---|
| `Domain` | `STRING` | The fault domain, in the form `ALTER ENGINE RESUME` takes ([fault domains](#fault-domains)). |
| `State` | `STRING` | `Degraded` or `Quarantined`. |
| `Code` | `STRING` | The detector's code, such as [`PAGE_CHECKSUM`](errors.md#page_checksum), as the server's log and the refused statement name it ([engine faults](errors.md#engine-faults)). |
| `Resumable` | `BOOL` | Whether `ALTER ENGINE RESUME` can clear the fault. `FALSE` for a [fault that requires recovery](#faults-that-require-recovery), which only reopening the database clears. A fault of the audit trail that reads `TRUE` is cleared by `sa` alone. |
| `ReadsAdmitted` | `BOOL` | Whether ordinary reads keep running while the fault stands: `TRUE` for a `Degraded` fault and for a lone [`WAL_FLUSH_FAILED`](#reads-after-a-failed-wal-flush), and `FALSE` for every other quarantined one. The database runs an ordinary read exactly while every row's is `TRUE`. |
| `Message` | `STRING` | The detector's message, such as the page and byte offset, for `sa` and a holder of `Read` or `UserAdmin` on the database. A message can carry a value of the database's data, so a holder of `ServerMonitor` without `Read` reads the code and the class the [error catalog](system-collections.md#mnemicerrorcatalog) gives it, such as `PAGE_CHECKSUM (StructuralCorruption)`, or the code alone where the catalog has none, as for a plugin's code. It is for people: read `Code` in a program. |
| `FirstObservedAtUtc` | `DATETIME` | When the first fault of the domain was recorded since the database opened. |
| `LastObservedAtUtc` | `DATETIME` | When the latest was recorded. |

Read `Resumable` and `ReadsAdmitted` rather than keeping a list of codes: the engine sets them by the rules it admits statements and `ALTER ENGINE RESUME` by.

The database keeps its faults in memory. Reopening it starts with no rows after recovery has run: a cause that is still there, such as a damaged page, is reported again when the open or a later statement meets it.

### Fault domains

| Domain | The part of the database |
|---|---|
| `EngineWide` | The whole database. |
| `Catalog` | Its catalog of collections, indexes and types. |
| `Wal` | Its write-ahead log. |
| `PageStore{<collection>}` | One collection's pages, such as `PageStore{[Shop].[Orders]}`. |
| `Index{<collection>/<index>}` | One index, named as [`[Mnemic].[Indexes]`](system-collections.md#mnemicindexes) names it, such as `Index{[Shop].[Orders]/secondary_PlacedAt}`. A compound index has a name such as `compound1_…`. |
| `Plugin{<plugin>}` | One plugin, by the id `LIST PLUGINS` lists. |
| `Transaction{<transaction>}` | One transaction, by the id `BEGIN TRANSACTION` returned. |

## What a quarantine refuses

While any domain is quarantined, the database refuses every ordinary read and write with [`ENGINE_QUARANTINED`](errors.md#engine_quarantined), since a proven fault leaves no way to tell which results it reaches. These statements still run:

- `FROM [Mnemic].[Health]`, read directly;
- `ROLLBACK`, `ABORT MIGRATION` and `CANCEL QUERY`;
- `ALTER ENGINE RESUME`;
- `RESTORE FROM '<file>' VERIFY`, which reads only the backup and stages it for the next open ([RESTORE … VERIFY](maintenance.md#restore--verify));
- `UNSUBSCRIBE`, which only removes one of the connection's own subscriptions.

`BACKUP` is refused under every quarantine: a copy of a quarantined database could hold a state no commit made.

### Reads after a failed WAL flush

A lone [`WAL_FLUSH_FAILED`](errors.md#wal_flush_failed) refuses less. Every write stays refused until the database is reopened, but the database keeps one consistent image to read, so these run:

- queries, including set operations and `WITH`;
- `EXPLAIN`, `DESCRIBE`, [`COMPLETE` and `VALIDATE`](editor-assistance.md), `LIST DATABASE`, `LIST PLUGINS`, `LIST QUERIES`, `SCRIPT MIGRATION`, `SHOW` and `VERIFY DATABASE`.

`BACKUP` and `SUBSCRIBE` stay refused, and so does every statement that changes the database. Any other quarantining fault beside it closes the reads too. A flush that failed in the middle of a write files [`WAL_WRITE_FAILED`](errors.md#wal_write_failed) beside it, and a commit not applied to its pages files [`COMMIT_APPLY_FAILED_AFTER_MARKER`](errors.md#commit_apply_failed_after_marker), so both close reads until recovery decides what was committed.

## Refusal message shape

A statement a quarantine refuses fails with a message such as:

```text
INSERT: Engine is quarantined; mutating statements refused — PAGE_CHECKSUM: Page 42 failed checksum verification: stored=0x..., computed=0x.... The page is damaged on the disk. If the server is running, do not restart it, since the database may not open again. ...
FROM: Engine is quarantined; only direct [Mnemic].[Health] queries and recovery controls are allowed — PAGE_CHECKSUM: Page 7 failed checksum verification.
BACKUP: Engine is quarantined and requires recovery on reopen; only ordinary reads, direct [Mnemic].[Health] queries and recovery controls are allowed — WAL_FLUSH_FAILED: The data-file flush after a commit was incomplete; writes are quarantined until reopen recovery succeeds.
```

- The message begins with the kind of statement refused, by the MQL words that begin it, such as `INSERT`, `FROM` or `BACKUP`.
- The message then says what the database still runs.
- After the dash it names each fault that refuses this statement, oldest first, by its code and its own message. A read names the rows whose `ReadsAdmitted` is `FALSE`, and any other statement every quarantined row. A `Degraded` row is never named.
- A holder of `ServerMonitor` without `Read` on the database reads each fault as its `Message` column shows it to them, by its code and class, such as `FROM: Engine is quarantined; only direct [Mnemic].[Health] queries and recovery controls are allowed — PAGE_CHECKSUM (StructuralCorruption).`
- `requires recovery on reopen` appears when a fault it names requires recovery, so only reopening the database clears the refusal. Otherwise, resuming the named domains clears it.

## ALTER ENGINE RESUME

<a id="clearing-quarantine--alter-engine-resume"></a>

`ALTER ENGINE RESUME` clears the fault of one domain, once you have dealt with its cause.

```
ALTER ENGINE RESUME { 'EngineWide' | 'Catalog' | 'Wal' | 'PageStore{<collection>}' | 'Index{<collection>/<index>}' | 'Plugin{<plugin>}' | 'Transaction{<transaction>}' }
```

Write the domain as `[Mnemic].[Health]` gives it, such as `'PageStore{[Shop].[Orders]}'` or `'Index{[Shop].[Orders]/secondary_PlacedAt}'`. It answers `Resumed fault domain 'PageStore{[Shop].[Orders]}'.`

A healthy database has no fault to clear, so the sample database refuses it:

```sql
-- fails with OBJECT_NOT_IN_PREREQUISITE_STATE
ALTER ENGINE RESUME 'EngineWide';
```

### Rules

- It clears only the refusal. The cause stays: restore a known-good backup before you expect writes to the domain to work, since a detector reports the fault again at its next touch of a damaged page.
- It runs while the database is quarantined, and needs `ServerOperator`, which `sa` holds and a role with `SERVER_OPERATOR` granted without `ON DATABASE` gives ([roles and permissions](auth-admin.md#roles-and-permissions)).
- Only `sa` resumes a fault of the audit trail, whose code starts with `AUDIT_`, such as [`AUDIT_FAILSTOP`](errors.md#audit_failstop), since clearing one runs the database on without its audit trail.
- On a server-level connection it acts on the server's own database, as `FROM [Mnemic].[Health]` reads it there ([a fault belongs to the engine that owns it](#a-fault-belongs-to-the-engine-that-owns-it)).

### Errors

| Code | When it happens | What to do |
|---|---|---|
| [`INVALID_VALUE`](errors.md#invalid_value) | The domain is not in a form the table above names: `invalid fault domain '<domain>'`. | Copy the domain from `[Mnemic].[Health]`. |
| [`OBJECT_NOT_IN_PREREQUISITE_STATE`](errors.md#object_not_in_prerequisite_state) | No fault is recorded for the domain: `domain 'EngineWide' is not faulted; nothing to clear`. Or its fault requires recovery: `domain '<domain>' requires recovery on reopen`. | Reopen the database for a fault that requires recovery. |
| [`FAULT_STATE_CHANGED`](errors.md#fault_state_changed) | A detector replaced the fault, or another `ALTER ENGINE RESUME` cleared it, after the statement read it. Nothing was cleared. The class is `Transient`. | Read `[Mnemic].[Health]` again and resume the fault it shows. |
| [`INSUFFICIENT_PRIVILEGE`](errors.md#insufficient_privilege) | The caller does not hold `ServerOperator`. Or the caller is not `sa` and the fault is one of the audit trail: `fault AUDIT_FAILSTOP of domain 'EngineWide' is a fault of the server's audit trail, which only the server's administrator resumes`. | Run it as `sa`, or as a user granted a role with `SERVER_OPERATOR` without `ON DATABASE`. Only `sa` resumes a fault of the audit trail. |

### Faults that require recovery

`ALTER ENGINE RESUME` refuses these codes, and their rows read `Resumable = FALSE`. Each says that the database running now may disagree with what is on disk, or the audit trail with its anchor, so only the recovery that reopening the database runs can clear it:

| Code | What happened |
|---|---|
| [`COMMIT_APPLY_FAILED_AFTER_MARKER`](errors.md#commit_apply_failed_after_marker) | A commit was recorded in the WAL but not applied to all its pages in this process. |
| [`IMPLICIT_ROLLBACK_CLEANUP_FAILED`](errors.md#implicit_rollback_cleanup_failed) | A write outside a transaction failed, and undoing its index, count or catalog changes failed too. |
| [`ROLLBACK_CLEANUP_FAILED`](errors.md#rollback_cleanup_failed) | A rollback could not undo every change the transaction made in memory. |
| [`CATALOG_PUBLICATION_FAILED_AFTER_COMMIT`](errors.md#catalog_publication_failed_after_commit) | A schema change committed, but the database could not publish a consistent set of the changed definitions. |
| [`REBUILD_INCOMPLETE`](errors.md#rebuild_incomplete) | Replacing an index began and did not produce a complete one. |
| [`REBUILD_REPEATED_FAILURE`](errors.md#rebuild_repeated_failure) | Repeated rebuilds of an index failed. |
| [`WAL_WRITE_FAILED`](errors.md#wal_write_failed) | A write to the WAL left its end uncertain, so the WAL takes no more writes. |
| [`WAL_FLUSH_FAILED`](errors.md#wal_flush_failed) | A WAL flush, or the apply of committed pages, could not prove it finished, so the WAL must be replayed at the next open. |
| [`PLUGIN_RECOVERY_REQUIRED`](errors.md#plugin_recovery_required) | A plugin's derived state, such as a vector index after the server ran out of memory, cannot prove that it covers every commit. The next open rebuilds it from its source. |
| [`COMMIT_OUTCOME_UNKNOWN`](errors.md#commit_outcome_unknown) | A server plugin that takes part in each commit may disagree with the database on whether a commit happened, so commits are halted until the database reopens and its recovery decides it. Reads go on. |
| [`COMMIT_PARTICIPANT_CONTRACT`](errors.md#commit_participant_contract) | A statement succeeded after a commit of its was written, but the statement never reached the server plugin that takes part in each commit, so the plugin may lack a change the database holds. Commits are halted until the database reopens. Reads go on. |
| [`AUDIT_ANCHOR_FAILSTOP`](errors.md#audit_anchor_failstop) | A change of the external audit anchor did not reach both of its records, so the audit trail may have forked. The reconciliation of the server's next start settles it. |

Reopen the database: on a server, [`REOPEN DATABASE`](databases.md#reopening-a-database) from a server-level connection reopens a database, which ends the sessions connected to it. The server's own database is no database `REOPEN DATABASE` can name, so a fault of it that requires recovery needs a server restart. A server plugin may instead reopen it in process, which ends every session that sent a connect before it, as a restart ends them.

## A fault belongs to the engine that owns it

Every database has its own health, and so does the server's own database, which holds the server's catalog and users. A fault is recorded against the database whose files or statements raised it:

- A structural fault in one database quarantines that database alone. Every other database keeps working, and so do `CREATE DATABASE`, `DROP DATABASE`, `REOPEN DATABASE` (of the faulted database too), `CREATE USER` and the server's `/health/ready`.
- A database whose files cannot be opened has no engine to quarantine. Each connection to it, and each `REOPEN DATABASE` of it, fails with the fault's code ([a database that cannot be opened](connecting.md#a-database-that-cannot-be-opened)), and the server's own database records nothing.
- A statement that fails always answers its client with the fault's class and code, including a failure that surfaces while the session cleans up after text that did not parse.
- The faults of the server's own database show on a server-level connection, where `FROM [Mnemic].[Health]` and `ALTER ENGINE RESUME` act on it. Reading them needs `ServerMonitor` and resuming them `ServerOperator`, which `sa` holds and only a grant without `ON DATABASE` gives ([roles and permissions](auth-admin.md#roles-and-permissions)). Their messages show to `sa` and a holder of `UserAdmin` granted without `ON DATABASE`, and every other reader reads each fault by its code and class. A user other than `sa` reads only `[Mnemic].[Health]` there: a query that also reads another collection, through a subquery or a join, fails with [`INSUFFICIENT_PRIVILEGE`](errors.md#insufficient_privilege). While it is quarantined, `/health/ready` answers `503` and the statements it serves, `CREATE DATABASE` and `CREATE USER`, are refused ([health and metrics](../operations.md#health-and-metrics)).

## Faults the engine reports

A detector in background work, such as checkpointing, statistics refresh, expiry or a plugin's service, reports a fault at once, as a statement's detector does. A fault in it appears in `[Mnemic].[Health]` before the work retries or stops, never only at shutdown. Each code is in [engine faults](errors.md#engine-faults):

| Code | State | What it means |
|---|---|---|
| [`PAGE_CHECKSUM`](errors.md#page_checksum) | Quarantined | A page failed its checksum, in the domain its owner names. |
| [`DOCUMENT_PAYLOAD_CORRUPT`](errors.md#document_payload_corrupt) | Quarantined | A stored row breaks its schema's layout. Reading stops. |
| [`ARRAY_PAYLOAD_CORRUPT`](errors.md#array_payload_corrupt) | Quarantined | A stored array has a wrong element count, a cut element, or bytes after its elements. |
| [`CHECK_EXPRESSION_INVALID`](errors.md#check_expression_invalid), [`COMPUTED_EXPRESSION_INVALID`](errors.md#computed_expression_invalid) | Quarantined, on `Catalog` | A stored `CHECK` or computed-field expression cannot be read. It fails a database's first statement, even a read ([CHECK constraints](ddl.md#check-constraints)). |
| [`INDEX_POINTER_INVALID`](errors.md#index_pointer_invalid) | Quarantined | An index entry points at a page or slot that cannot hold its row. A query that meets it fails rather than return part of its result. |
| [`INDEX_ENTRIES_DISAGREE`](errors.md#index_entries_disagree) | Degraded, on the index's domain | [`VERIFY DATABASE`](maintenance.md#verify-database) found an index that disagrees with its collection's rows, so queries through it can miss rows. The message says whether to create the index again or to save the rows. A later `VERIFY DATABASE` that finds the index right clears the row. |
| [`COLLECTION_ROWS_UNREACHED`](errors.md#collection_rows_unreached) | Degraded, on the collection's domain | [`VERIFY DATABASE`](maintenance.md#verify-database) found rows, through an index or on a page where no read looks for them, that reading the whole collection does not reach. The message says how to save the rows. |
| [`COLLECTION_PAGES_DAMAGED`](errors.md#collection_pages_damaged) | Degraded, on the collection's domain | [`VERIFY DATABASE`](maintenance.md#verify-database) found pages of a collection that are each intact and do not fit together. Save the collection's rows before you stop the server, as the message says. |
| [`COLLECTION_ROW_COUNT_WRONG`](errors.md#collection_row_count_wrong) | Degraded, on the collection's domain | [`VERIFY DATABASE`](maintenance.md#verify-database) counted another number of rows than the database has for the collection. Save the rows and look at them before you reopen the database, which counts them again, as the message says. |
| [`INDEX_REDO_DIVERGED`](errors.md#index_redo_diverged) | Degraded, on the index's domain | Recovery could not replay an index from the WAL, so the open rebuilds it from its collection's rows. A secondary index answers by scans until its rebuild is done. |
| [`INDEX_ROOT_SHARED`](errors.md#index_root_shared) | Degraded, on the index's domain | The catalog named, as the root of an index, a page that is another index's or was given to something else since, as a crash after a restore on 1.0.0 or 1.0.1 can leave it. The open built every index of the database again from the rows, so nothing is lost ([after a restore](../troubleshooting.md#a-restored-database-does-not-open-after-a-crash-on-100-or-101)). |
| [`TYPED_INDEX_RECORD_DIVERGED`](errors.md#typed_index_record_diverged) | Degraded, on `Wal` | A commit's compact record of an index change did not reproduce the page it logs. The page is logged whole instead, compact records stay off until the database reopens, and a checkpoint runs, so recovery does not depend on them. `ALTER ENGINE RESUME 'Wal'` clears the row and does not turn the records back on. |
| [`BACKGROUND_WORKER_FAILING`](errors.md#background_worker_failing) | Degraded, on `EngineWide` | The last ten turns or more of a maintenance worker that goes on after a failed turn, expiry or the reclamation of pages, all failed, so its work is not being done. The row's message names the worker and the last failure, which the log also has. The first turn that succeeds clears the row, so put right what the failure names. `ALTER ENGINE RESUME 'EngineWide'` clears it too, until ten more turns have failed. |
| [`BACKGROUND_WORKER_STOPPED`](errors.md#background_worker_stopped) | Degraded, on `EngineWide` | A maintenance worker ended on a failure it could not absorb, such as memory running out, and does not run again until the database reopens. The log's row of the same code names the worker. `ALTER ENGINE RESUME 'EngineWide'` clears the row and starts nothing. |
| [`COMMIT_OUTCOME_UNKNOWN`](errors.md#commit_outcome_unknown) | Degraded, on `EngineWide` | A server plugin that takes part in each commit failed without refusing a commit, did not answer within its deadline, or accepted a commit the database then failed to write. Every later commit fails with [`COMMITS_HALTED`](errors.md#commits_halted) until the database reopens, and reads go on. `ALTER ENGINE RESUME` refuses the row. |
| [`COMMIT_PARTICIPANT_CONTRACT`](errors.md#commit_participant_contract) | Degraded, on `EngineWide` | A statement succeeded after a commit of its was written without the statement reaching the server plugin that takes part in each commit. Every later commit fails with [`COMMITS_HALTED`](errors.md#commits_halted) until the database reopens, and reads go on. `ALTER ENGINE RESUME` refuses the row, and the server's log has an error that names the statement. |
| [`HOOK_STATEMENTANSWERANNOTATOR_FAILED`](errors.md#hook_statementanswerannotator_failed) | Degraded, on the plugin's domain | A plugin that sets values on statement answers failed. The answer went out as it was, without that plugin's values, and no statement was refused. |
| `HOOK_<NAME>_LATE_FAILED` | Degraded | A plugin's hook that went on after its timeout failed later. |

The standalone server stops on a worker's failure that ends the process, and exits with code `3` ([server log](../configuration.md#standalone-server-log)), so there the fault is seen in the log, not in a later read of `[Mnemic].[Health]`.

## Where a fault began

A fault keeps the failure its detector met, with its type, message and stack trace, beside its code and message. That failure stays inside the server's process: `[Mnemic].[Health]` and every answer on the wire carry the code and message only, so no stack reaches a remote client.

The standalone server writes the failure on the log row of the fault ([server log](../configuration.md#standalone-server-log)).

## Read-only, draining and fenced databases

A plugin can set a database's role to take it out of service in steps, beside its health:

| Role | What runs |
|---|---|
| `Writable` | Every statement the caller may run. |
| `ReadOnly` | Reads, and the end of work already begun: `COMMIT` and `ROLLBACK` run, so changes staged earlier can settle. A statement that writes fails with [`ENGINE_READ_ONLY`](errors.md#engine_read_only), whose message names the role's reason. |
| `Draining` | As `ReadOnly`, and a write inside a transaction or migration already open goes on. A new transaction or migration, and a write outside one, fails with [`ENGINE_DRAINING`](errors.md#engine_draining), which you retry once the role changes. |
| `Fenced` | Reads, `ROLLBACK`, the changes a plugin applies to the database, and upkeep no plugin applies. That upkeep runs through `DEFRAGMENT`, `SHRINK`, `RECLAIM ORPHAN PAGES`, `ANALYZE`, `ARCHIVE WAL`, `CREATE RESTORE POINT`, `APPLY WAL ARCHIVE RETENTION` and `ALTER ENGINE SET SLOWQUERY` for the database's own files, statistics, archive and settings, and through [`ALTER ENGINE SET ADMISSION`](#alter-engine-set-admission) for the memory budget, which on a server every database shares. `ALTER SERVER ROTATE CERTIFICATE`, `ALTER SERVER HOLD FORMAT LEVEL` and `ALTER SERVER RELEASE FORMAT LEVEL` run too, for the server's certificate and write format ceiling, when the server's own database is fenced. Any other statement that writes fails with [`ENGINE_READ_ONLY`](errors.md#engine_read_only), inside a transaction or migration already open too, and so does schema a plugin replays into it as statements. So does the `COMMIT` or `COMMIT MIGRATION` of changes made before the role changed, so do rows a plugin replays, and so does a `RESTORE DATABASE` of the database while it is open and no plugin takes part in each of its commits. While one does, that restore fails under every role, with [`STRUCTURAL_CHANGE_REQUIRES_STATEMENT`](errors.md#structural_change_requires_statement). |

The plugin that sets a role can give its refusals a class and code of its own in place of `ENGINE_READ_ONLY` or `ENGINE_DRAINING`, such as a retryable one when the write can succeed against another database. The message keeps its form, `INSERT: Engine is fenced — <reason>`, and the plugin's documentation lists its codes.

Reads run in every role, including `BACKUP` and `SCRIPT MIGRATION`. `EXPLAIN ANALYZE` counts as the statement it runs. Database management statements and the connection that creates its database follow the role of the server's own database, and every other statement that of the bound database. A quarantine can refuse a statement that the role runs.

Work the database does on its own pauses with its role. An [expiry index](indexes.md#expiry-indexes) removes rows only while the database is `Writable`, so in other roles its rows stay until the role changes back. While the database is `Fenced`, temporal boundaries wait too: no referential action or view maintenance runs at a version's start or end, and no [subscription](subscriptions.md) is sent `VersionActivated` or `VersionExpired`. Only a boundary already under way when the role becomes `Fenced` can still reach its subscriptions. Any change it would make waits as well. Once the role changes, every boundary that fell due meanwhile runs at once. In the other roles boundaries run when they are due.

When a database becomes `Fenced`, the server rolls back each transaction and migration of a connection to it that is waiting for its next statement and holds changes, since its `COMMIT` would fail anyway. Left open, it would keep its locks, and a change the plugin applies could wait for them. A transaction that only read stays open and commits. The statements of a rolled-back transaction fail until its `ROLLBACK` ([a transaction the session lost](connecting.md#a-transaction-the-session-lost)). A transaction a failed statement had already aborted is rolled back too, and answers as it did: [`TX_ABORTED`](errors.md#tx_aborted) naming that failure, at its `COMMIT` as well. A statement running at that moment finishes: a `COMMIT` fails as above, and changes any other statement made are rolled back as it ends, after its answer ([idle limits](../Protocol/connection.md#idle-limits)). A transaction several connections [joined](transactions.md#join-transaction) is rolled back once, through the connection that began it.

The connection stays open, as long as it would have with the work still open. Its next statements fail naming the role's reason, with [`TX_ABORTED`](errors.md#tx_aborted) or, to a client that asks for [the refusal a lost transaction names](../Protocol/connection.md#features), with the class and code the commit would have met. Its `COMMIT` or `COMMIT MIGRATION` fails with that class and code, and `ROLLBACK` or `ABORT MIGRATION` ends it ([a transaction the session lost](connecting.md#a-transaction-the-session-lost)). A role that changes back soon after does not bring the work back, so run it again. In the other roles open work waits for its session to end it.

## ALTER ENGINE SET ADMISSION

<a id="tuning-admission-watermarks--alter-engine-set-admission"></a>

`ALTER ENGINE SET ADMISSION` changes the memory budget queries are admitted against, and the points at which the database warns, spills and refuses, without a restart.

```
ALTER ENGINE SET ADMISSION (<key> = <value> [, ...])
```

```sql
ALTER ENGINE SET ADMISSION (SpillHighWaterPct = 80);
ALTER ENGINE SET ADMISSION (WarnHighWaterPct = 0.6, SpillHighWaterPct = 0.8, RejectHighWaterPct = 0.92);
ALTER ENGINE SET ADMISSION (MaxBytes = 268435456, WarnHighWaterPct = 60);
```

It answers with the policy in force, such as `Admission updated: maxBytes=268435456, warn=60%, spill=80%, reject=92%.`

| Key | Default | What it sets |
|---|---|---|
| `WarnHighWaterPct` | `0.70` | Crossing it reports a warning of memory pressure. |
| `SpillHighWaterPct` | `0.85` | Crossing it reports that queries should spill to disk. A query still decides when to spill from its own limit. |
| `RejectHighWaterPct` | `0.95` | A new reservation above it fails with [`RESOURCE_PRESSURE`](errors.md#resource_pressure). |
| `MaxBytes` | The server's `MNEMIC_ADMISSION_MAX_BYTES` ([memory settings](../configuration.md#memory-settings)) | The budget, in bytes, that the three points are fractions of. It counts what queries reserve, not the whole process's memory, and work in progress that may spill stays admitted. |

### Rules

- Name each key at least once and at most once, in any case.
- A percentage may be a fraction, `0.70`, or a percent, `70`: a value above 1 is divided by 100. After the change the three must hold `warn < spill < reject`, each strictly between 0 and 1. `MaxBytes` is a positive whole number, and the three points must fall on different whole bytes of it.
- On a server, every database shares one budget, so the statement changes it for all of them. The server keeps the policy in its own database and applies it again at its next start.
- The engine checks the whole new policy and writes it down before it applies it, so a failed or cancelled statement leaves the policy as it was. Two statements that change different keys at once both take effect.
- It runs outside a transaction or migration, since `ROLLBACK` could not undo it, and needs `ServerOperator`. A `ReadOnly` database refuses it, and so does a `Draining` one. A `Fenced` one runs it.
- `EXPLAIN ANALYZE` shows the reservations a statement made and the policy in force in its `AdmissionDecisions` column, as `reserved=X/max=Y warn=W%/spill=S%/reject=R% crossings=Z`. `crossings` counts every crossing during the statement, including those of statements running beside it.

### Errors

| Code | When it happens |
|---|---|
| [`INVALID_VALUE`](errors.md#invalid_value) | The points are out of order (`Watermarks must be strictly ordered: warn < spill < reject`), not strictly between 0 and 1, fall on one byte, or `MaxBytes` is not positive. |
| [`INVALID_TRANSACTION_STATE`](errors.md#invalid_transaction_state) | The statement runs in a transaction or migration: `Cannot ALTER ENGINE SET ADMISSION while a transaction is active. COMMIT or ROLLBACK first.` It ends the migration, or makes the transaction abort-only, as any failed statement does. |
| [`LOCK_TIMEOUT`](errors.md#lock_timeout) | Another change of the policy held the setting longer than the lock wait allows. Nothing changed. |

A policy stored in the database that is not one the statement writes fails the database's open with [`DOCUMENT_PAYLOAD_CORRUPT`](errors.md#document_payload_corrupt), rather than fall back to the defaults.

## ALTER ENGINE SET SLOWQUERY

`ALTER ENGINE SET SLOWQUERY` sets which statements the database records as slow, and how many it keeps in `[Mnemic].[SlowQueries]`.

```
ALTER ENGINE SET SLOWQUERY (<key> = <value> [, ...])
```

```sql
ALTER ENGINE SET SLOWQUERY (Threshold = '100ms', RingCapacity = 2048);
ALTER ENGINE SET SLOWQUERY (Threshold = 2);
ALTER ENGINE SET SLOWQUERY (Threshold = NONE);
ALTER ENGINE SET SLOWQUERY (RingCapacity = 512);
```

It answers with the policy in force, such as `Slow-query policy updated: threshold=100ms, ringCapacity=2048.`

| Key | Value | What it sets |
|---|---|---|
| `Threshold` | A duration such as `'0ms'`, `'500ms'`, `'30s'` or `'2m'`, a whole number of seconds, or `NONE` | The database's default: a statement that runs longer is slow. `0` records every statement and `NONE` none. |
| `RingCapacity` | A positive `INT32` | How many recent slow statements `[Mnemic].[SlowQueries]` keeps. |

### Rules

- Name each key at least once and at most once, in any case. A key you leave out keeps its value, even when another administrator changes it at the same time.
- A session that set no `slow_query_threshold` of its own uses the default in force when each of its statements starts. A session's own setting, including `NONE`, wins over it, and `SET slow_query_threshold = DEFAULT` goes back to it ([SET and SHOW](maintenance.md#set-and-show)). A statement keeps the threshold it started with.
- Every successful statement turns the history on, even with `Threshold = NONE` or a change of `RingCapacity` alone. With `NONE`, the history keeps what it holds, and sessions with their own threshold add to it.
- A smaller `RingCapacity` keeps the newest statements. The history lives in memory, so it is empty after the database reopens.
- The database writes the policy down before it applies it, so a failed or cancelled statement leaves it as it was, and the next open applies it again over the host's settings.
- It acts on the database the connection is bound to. It runs outside a transaction or migration and needs `ServerOperator`, which only a grant without `ON DATABASE` gives.
- Waiting behind another change of the policy longer than the lock wait allows fails with [`LOCK_TIMEOUT`](errors.md#lock_timeout) and changes nothing.

`[Mnemic].[Capabilities]` shows whether the default records statements as `SlowQueryLog`, and the history's size as `SlowQueryRingCapacity`, zero until the history is on ([system collections](system-collections.md#mnemiccapabilities)). The server's log records each slow statement too, as a warning of the `Mnemic.Mql.SlowQuery` category.

## Metrics

`[Mnemic].[Health]` shows the faults of one moment. For alerts, the engine counts each change of a domain's state on its meter:

| Instrument | Tags | Counts |
|---|---|---|
| `mnemic.health.transitions` | `domain`, `state` | Each change: a domain becoming `Degraded` or `Quarantined` when a detector reports, or `Healthy` again after `ALTER ENGINE RESUME`. |

`domain` is the domain's kind, so the count has few series: `engine_wide`, `page_store`, `catalog`, `wal`, `index`, `plugin` or `transaction`. `state` is `degraded`, `quarantined` or `healthy`. A second fault of the same state counts nothing. Alert on `state="quarantined"` to hear of damage without polling `[Mnemic].[Health]` ([health and metrics](../operations.md#health-and-metrics)).

## Common mistakes

<a id="pitfall-executable-metadata-initialization"></a>

**Expecting damaged definitions to wait for the statement that reads them.** Before a database runs its first statement, it checks every stored `CHECK` and computed expression, view, materialized view and trigger. A definition it cannot read fails the statement, rather than let a later one run on it. Cancelling the first statement during this check leaves nothing changed, and the next statement checks again.

<a id="pitfall-engine-slow-query-defaults-and-session-overrides-have-separate-scope"></a>

**Changing the slow-query default and expecting a session's own threshold to follow.** `ALTER ENGINE SET SLOWQUERY` changes the database's default, and a session that set `slow_query_threshold` keeps its own. Run `SET slow_query_threshold = DEFAULT` in that session to follow the default again.

**Resuming a domain before its cause is fixed.** `ALTER ENGINE RESUME` clears the refusal, not the damage, and the next touch of the damaged page reports the fault again. Restore a backup, or reopen the database for a fault that requires recovery.

## See also

- [System collections](system-collections.md) — `[Mnemic].[Health]` beside the other views of a database
- [Databases](databases.md) — `REOPEN DATABASE`, which runs recovery
- [Backup and maintenance](maintenance.md) — `VERIFY DATABASE` and restoring a backup
- [Operations](../operations.md#health-and-metrics) — the server's health endpoints and metrics
- [Errors](errors.md#engine-faults) — every fault code
