# Timeouts and cancellation

Bound how long a statement may run, see the statements running on the server, and cancel one.

```sql
SET STATEMENT TIMEOUT '30s';
FROM [Shop].[Orders] WHERE [CustomerId] = 1 ORDER BY [PlacedAt] SELECT [PlacedAt] OPTION(TIMEOUT '5s');
```

Returns:

| PlacedAt |
|---|
| '2026-03-02T09:15:00Z' |
| '2026-03-18T08:05:00Z' |

The first statement gives every later statement of the connection 30 seconds, and `OPTION(TIMEOUT '5s')` gives this read 5. A deadline cancels a statement that runs past it. So does its caller, an operator's `CANCEL QUERY`, the loss of its connection, a stop of the server, and a drop or close of its database. A cancelled statement fails with [`CANCELLED`](errors.md#cancelled), class `Cancellation`, and its message says why ([why a statement was cancelled](#why-a-statement-was-cancelled)).

Each client's way: [.NET](../Clients/DotNet/cancellation.md), [TypeScript](../Clients/TypeScript/cancellation.md), [Python](../Clients/Python/cancellation.md), [Go](../Clients/Go/cancellation.md), [Java](../Clients/Java/cancellation.md), [Rust](../Clients/Rust/cancellation.md), [PHP](../Clients/PHP/cancellation.md).

## SET STATEMENT TIMEOUT

`SET STATEMENT TIMEOUT` sets a deadline for every later statement of the connection.

```
SET STATEMENT TIMEOUT { '<duration>' | <n> | NONE }
```

```sql
SET STATEMENT TIMEOUT '500ms';
SET STATEMENT TIMEOUT '5m';
SET STATEMENT TIMEOUT 30;
SET STATEMENT TIMEOUT NONE;
```

When the deadline passes, the statement fails with [`CANCELLED`](errors.md#cancelled) and the message:

```text
Statement cancelled: timeout exceeded after 30s (elapsed 30.04s).
```

### Rules

- A duration is a number and its unit: `ms`, `s`, `m`, `h` or `d`, such as `'500ms'` or `'2h'`. A quoted duration needs its unit.
- A bare whole number is seconds, not milliseconds as PostgreSQL's `statement_timeout` reads it: `SET STATEMENT TIMEOUT 1000` is 1,000 seconds. Write `'1000ms'` for one second.
- A deadline is positive and at most `4294967294ms`, about 49.7 days. A longer one does not parse.
- `NONE` clears the connection's own deadline, so the server's default applies again ([where a deadline comes from](#where-a-deadline-comes-from)). It does not turn the server's default off.
- It needs only `Read`, since a deadline only limits the connection.
- A duration in a message, a `SET` answer or a `SHOW` value writes its decimal point as `.`, such as `1.5s`, whatever the server's culture.

### Where a deadline comes from

The nearest deadline applies, and it replaces the others rather than taking the shortest:

| Deadline | Set by | Applies to |
|---|---|---|
| `OPTION(TIMEOUT '<duration>')` | The statement ([OPTION](#option)) | That statement. |
| `SET STATEMENT TIMEOUT` | The connection | Every later statement of the connection. |
| The server's default | The standalone server's `MNEMIC_STATEMENT_TIMEOUT` ([connections and sessions](../configuration.md#connections-and-sessions)) | Every statement of every connection. |
| None | | A statement runs until it ends. |

So a longer `OPTION(TIMEOUT …)` can give one statement more time than the connection's deadline. The server refuses to start with a default of zero, a negative one, or one over `4294967294ms`.

### Cancelling inside a transaction

- Cancelling a read that has started leaves the transaction usable when the read staged nothing.
- A request cancelled before the session took it, while it was queued, parsed or authorized, never ran, so it makes the transaction abort-only in its place ([a failed statement aborts the transaction](transactions.md#a-failed-statement-aborts-the-transaction)). Your client cannot tell whether the cancel reached a read before or after the session took it, so after cancelling a read inside a transaction, expect [`TX_ABORTED`](errors.md#tx_aborted) and end the transaction with `ROLLBACK`.
- Cancelling a write makes the transaction abort-only, since part of the write may have run. End it with `ROLLBACK`: a `COMMIT` rolls it back and reports the refusal.
- Cancelling a statement of a migration rolls the whole migration back.

## OPTION

<a id="option---per-statement-options"></a>

A statement may end with one `OPTION (...)` list, which sets its deadline and its parallelism for that one run.

```
<statement> OPTION ( { TIMEOUT '<duration>' | MAXDOP <n> } [, ...] )
```

```sql
FROM [Shop].[Products] WHERE [Stock] > 0 ORDER BY [Sku] SELECT [Sku], [Stock] OPTION(TIMEOUT '5s', MAXDOP 4);
```

Returns:

| Sku | Stock |
|---|---|
| 'CMP-1101' | 30 |
| 'CMP-1102' | 45 |
| 'ELE-2001' | 12 |

### Rules

- The list ends a top-level statement. It never stands inside a subquery, a `WITH` body or an `EXISTS (...)`.
- Each key appears at most once, in any order. An unknown key, such as `OPTION(TIMOUT '5s')`, or a key written twice, does not parse, and the message names the keys the list takes. A plugin may add keys of its own.
- The list changes nothing about the connection. The delivery of the result, its total count, its [read sources](read-sources.md) and a [page](queries.md#paging-a-statements-result) of it, is no key: your client asks for it beside the statement ([request options](connecting.md#request-options)).
- A read the list ends streams and is cancelled as the same read without it, whether it asks for read sources or a page or not.

<a id="optiontimeout-duration--per-statement-override"></a>

### TIMEOUT

`TIMEOUT` sets the deadline of one run of the statement, and the connection's own deadline is the same afterwards. It ends a read of a system collection as it ends any other read:

```sql
FROM [Mnemic].[ErrorCatalog] WHERE [Code] = 'CANCELLED' SELECT [Class], [Code] OPTION(TIMEOUT '500ms');
```

Returns:

| Class | Code |
|---|---|
| 'Cancellation' | 'CANCELLED' |

- It takes the durations `SET STATEMENT TIMEOUT` takes, with the same maximum. It does not take `NONE`: clear a deadline with `SET STATEMENT TIMEOUT NONE`.
- The deadline covers the whole statement, including every iteration of a recursive `WITH` and every run of a correlated subquery. For a deadline per part, split the statement.
- The deadline stays armed until the last row of the result is read. When it passes, the message is the one `SET STATEMENT TIMEOUT` gives.

A `WITH` statement takes the list after its last query, and the deadline covers its common table expressions too:

```sql
WITH [Recent] AS (FROM [Shop].[Orders] WHERE [PlacedAt] >= '2026-03-15T00:00:00Z')
FROM [Recent] ORDER BY [PlacedAt] SELECT [CustomerId] OPTION(TIMEOUT '10s');
```

Returns:

| CustomerId |
|---|
| 1 |
| 3 |

<a id="optionmaxdop-n--per-statement-parallelism-override"></a>

### MAXDOP

`MAXDOP <n>` sets how many workers each stage of the statement that runs in parallel may use.

```sql
FROM [Shop].[Lines] GROUP BY [Sku] ORDER BY [Sku] SELECT [Sku], SUM([Quantity]) AS [Units] OPTION(MAXDOP 4);
```

Returns:

| Sku | Units |
|---|---|
| 'CMP-1101' | 2 |
| 'CMP-1102' | 3 |
| 'ELE-2001' | 2 |

- The stages that run in parallel are a full scan and its `WHERE`, `GROUP BY`, the sort of an `ORDER BY`, the build side of a hash join, and `UNION`, `INTERSECT` and `EXCEPT`.
- `MAXDOP 1` runs the statement serially, even on a database set for parallelism. Use it to cap one statement's CPU.
- `MAXDOP <n>` above 1 lets one statement run in parallel on a database that runs serially, as every database does by default.
- `<n>` is a positive whole number, and `MAXDOP 0` or a negative one fails with [`INVALID_VALUE`](errors.md#invalid_value). The engine treats it as a maximum: a stage uses at most 256 workers, and fewer when its work, such as its page count, is smaller. It bounds each stage, not the whole server.
- It covers every row the statement produces, including the rows read after the statement returned.
- Some reads stay serial at any `MAXDOP`: a `LIMIT` or `SKIP` scan without `ORDER BY`, so the rows it picks do not depend on the workers, and an `EXISTS` body, which reads at most one row. MQL never promises the order of rows a query does not sort.
- A statement reads at its snapshot ([what a server transaction gets](transactions.md#what-a-server-transaction-gets)). A read that needs its whole input, such as a sort, a grouping, an aggregate or an exact count, scans a standard collection in parallel while no commit after its snapshot changed it. A full scan streamed to the client walks a standard collection serially. The stages above the scan, and a scan of a temporal collection, run in parallel.

This sort runs on one worker, whatever the database's parallelism:

```sql
FROM [Shop].[Orders] ORDER BY [PlacedAt] SELECT [CustomerId], [PlacedAt] OPTION(MAXDOP 1);
```

Returns:

| CustomerId | PlacedAt |
|---|---|
| 1 | '2026-03-02T09:15:00Z' |
| 2 | '2026-03-10T14:40:00Z' |
| 1 | '2026-03-18T08:05:00Z' |
| 3 | '2026-03-20T19:30:00Z' |

## LIST QUERIES

`LIST QUERIES` lists the statements running on the server, as `FROM [Mnemic].[ActiveQueries]` does.

```sql
FROM [Mnemic].[ActiveQueries] SELECT [Username], [DatabaseName];
```

Returns:

| Username | DatabaseName |
|---|---|
| 'sa' | 'shop' |

| Column | Type | Meaning |
|---|---|---|
| `QueryId` | `GUID` | The statement's id, which `CANCEL QUERY` names. |
| `ConnectionId` | `GUID` (nullable) | The connection that runs it. |
| `Username` | `STRING` (nullable) | The user it runs as. |
| `DatabaseName` | `STRING` (nullable) | The database it runs on. |
| `Mql` | `STRING` | The statement's text, as the server prints it, with every credential as `'***'`. A plugin's statement that has no printed form shows as `STATEMENT`. |
| `StartedAtUtc` | `DATETIME` | When it started. |
| `ElapsedMs` | `INT64` | How long it has run, in milliseconds. |

### Rules

- A read of the list sees its own statement, as PostgreSQL's `pg_stat_activity` does.
- It needs `Read` or [`ServerMonitor`](auth-admin.md#roles-and-permissions) on a connection bound to a database. On a [server-level connection](connecting.md#server-level-connections), bound to no database, it lists the same statements of the whole server and needs no permission, so every signed-in user lists their own statements there.
- A user without `UserAdmin` sees only the statements of their own user name, and a statement no user name is recorded for is hidden from them. `UserAdmin` and `sa` see every statement, and on a server-level connection only `UserAdmin` granted without `ON DATABASE` does. A holder of [`ServerMonitor`](auth-admin.md#roles-and-permissions) sees every statement too, but `Mql` shows another user's, or one no user name is recorded for, by its kind alone, the words that begin it, such as `FROM` or `INSERT`, and is empty when the server holds only its text.
- A statement that another runs inside it, such as a trigger's body or the upkeep of a materialized view, is part of it: the list shows only the statement that set it off.
- While a server plugin checks a server-level statement, such as `DROP DATABASE`, or a database a connect would create, the list shows the check as that statement, a connect's as its `CREATE DATABASE`. `CANCEL QUERY` and the statement timeout end the check as they end a statement.

`LIST QUERIES` itself returns every column, so it lists its own statement too:

```sql
LIST QUERIES;
```

Returns:

| QueryId | ConnectionId | Username | DatabaseName | Mql | StartedAtUtc | ElapsedMs |
|---|---|---|---|---|---|---|
| <uuid> | <uuid> | 'sa' | 'shop' | 'LIST QUERIES' | <instant> | <n> |

## CANCEL QUERY

`CANCEL QUERY` cancels a running statement by its id, from any connection.

```
CANCEL QUERY '<query id>'
```

```sql
CANCEL QUERY '8f3c7e6a-1d4b-4e2c-9a3f-1234567890ab';
```

The cancelled statement fails with [`CANCELLED`](errors.md#cancelled) and a message that names who cancelled it:

```text
Statement cancelled by user 'sa'.
```

### Rules

- Cancelling a statement that has ended, or an id no statement has, does nothing and succeeds.
- It needs `Read`. A user without `UserAdmin`, even one who holds `ServerMonitor`, cancels only statements of their own user name. Another user's statement, and one no user name is recorded for, needs `UserAdmin`.
- Cancelling a statement cancels the statements running inside it, such as a trigger's body.
- An id that is not a GUID does not parse.

## CANCEL INDEX BUILD

`CANCEL INDEX BUILD` ends an online index build by its id, from any connection, and nothing of the index is kept.

```
CANCEL INDEX BUILD '<build id>'
```

The id is the `BuildId` that [`[Mnemic].[IndexBuilds]`](system-collections.md) shows while the build scans, or that `[Mnemic].[StagedIndexBuilds]` shows for a build a plugin runs in steps ([staged builds](indexes.md#staged-builds)). The statement that runs the build fails with [`CANCELLED`](errors.md#cancelled), and so does every statement waiting for a staged build:

```text
The online build of index 'secondary_Name' on '[App].[Items]' (build 6f1c…) was ended by CANCEL INDEX BUILD; nothing of the index was kept.
```

An id that no build in progress has, such as that of a build that has ended, is refused:

```sql
-- fails with INDEX_BUILD_NOT_FOUND
CANCEL INDEX BUILD '6f1c2a90-3b7d-4e1a-9c55-0a7d2e4b8f31';
```

### Rules

- A build of a whole statement ends as its statement is cancelled, and `CANCEL INDEX BUILD` returns at once.
- A staged build is dropped by its last commit, and `CANCEL INDEX BUILD` returns once that commit is made. One whose index took effect before the cancel reached it is kept, and the cancel fails with [`OBJECT_NOT_IN_PREREQUISITE_STATE`](errors.md#object_not_in_prerequisite_state): drop the index with `DROP INDEX` instead.
- A build of a plugin's own index ends in the same way, by the `BuildId` that [`[Mnemic].[IndexBuildStates]`](system-collections.md#mnemicindexbuildstates) shows. One that the plugin runs by itself, without a statement, is refused with `OBJECT_NOT_IN_PREREQUISITE_STATE`.
- A staged build's record that `[Mnemic].[IndexBuildStates]` shows as [`Defective`](system-collections.md#mnemicindexbuildstates) is cleared at once. Until then, no statement can change the definition of its collection. The record of a plugin's own index keeps only the collection from being dropped or replaced and that index from being built.
- A build whose collection an open migration has dropped stays listed until the migration ends, and can be cancelled until then.
- An id that neither a build in progress nor such a record has fails with [`INDEX_BUILD_NOT_FOUND`](errors.md#index_build_not_found). An id that is not a GUID does not parse.
- It writes, so a database that refuses writes refuses it, as [`ENGINE_READ_ONLY`](errors.md#engine_read_only) and a plugin's own refusals do ([engine roles](health.md#read-only-draining-and-fenced-databases)).
- It needs `Ddl`, whoever started the build ([permissions](auth-admin.md)).
- A build that applies a statement another database made, as a plugin applies changes, ends only where it was started: there `CANCEL INDEX BUILD` fails with `OBJECT_NOT_IN_PREREQUISITE_STATE`.

## Connection loss

While a connection has a request queued or running, the server watches its socket and cancels its statements when the operating system reports that the client closed it or that it failed:

```text
Statement cancelled: client connection lost.
```

An idle connection is not watched this way: the server reads it, and the read ends when the client closes it. A connection that went silent without closing is caught by the server's keep-alive limit ([idle limits](../Protocol/connection.md#idle-limits)). How soon a lost client is noticed depends on the operating system's TCP state and on scheduling, so it has no fixed bound.

## Why a statement was cancelled

| Cause | Message |
|---|---|
| Its deadline passed | `Statement cancelled: timeout exceeded after 30s (elapsed 30.04s).` |
| Its connection was lost | `Statement cancelled: client connection lost.` |
| `CANCEL QUERY` | `Statement cancelled by user 'sa'.` |
| `CANCEL INDEX BUILD` of the index build it runs or waits for | `The online build of index 'secondary_Name' on '[App].[Items]' (build 6f1c…) was ended by CANCEL INDEX BUILD; nothing of the index was kept.` |
| The server stopped | `Statement drained: the server is stopping; retry the statement on a new session.`, with the retryable [`STATEMENT_DRAINED`](errors.md#statement_drained). A client that does not ask to read it gets `Statement cancelled: server shutting down.` |
| `DROP DATABASE` of its database | `Statement cancelled: database dropped.` |
| The server ended a session whose client left more notifications unread than it keeps ([unread pushes](../Protocol/push.md#unread-pushes)) | `Statement cancelled: the client left its pushes unread.` |
| A server plugin ended its session, which did not end within the grace period the plugin gave ([ended sessions](databases.md#ended-sessions)) | `Statement cancelled: a server plugin ended the session.` |
| Its caller cancelled it | `Statement cancelled.` |

The database itself also stops the statements running on it: when another session's `BEGIN MIGRATION` begins a migration, when the database closes, as `REOPEN DATABASE` closes it, and when a server plugin reopens the server's own database. A statement stopped this way did nothing wrong, so it answers the retryable [`STATEMENT_DRAINED`](errors.md#statement_drained), whose message names the cause, rather than `CANCELLED`, to a client that asks for it in its `Connect`, as the .NET client does, and to every embedded session. A client of 1.0 reads `CANCELLED` for it, as 1.0 answered it. Run it again: after a migration's start on the same connection, after a close or a reopen on a new one. A statement that a migration's commit stops answers [`CATALOG_PUBLICATION_RETRY`](errors.md#catalog_publication_retry) the same way.

- An online index build that a plugin runs in steps goes on when its statement is cancelled after the build's first commit ([staged builds](indexes.md#staged-builds)). The statement still answers `CANCELLED` with its cause. A sentence follows that names the build, says it goes on and says that running the statement again waits for its outcome, as in `The staged build of index 'secondary_Name' on '[App].[Items]' (build 6f1c…) that the statement began goes on; …`. A migration's start or a close of the database never answers `STATEMENT_DRAINED` for it, since the build changed the database.
- When the server stops, it cancels every running statement before it waits for connections to finish, so a long query does not hold the stop open, as PostgreSQL's fast shutdown ends the running query.
- A drop or close of a database stops the running statement of each session it ends before it closes the database, so it does not wait for that statement. The session then ends with [`SESSION_TERMINATED`](errors.md#session_terminated) ([ended sessions](databases.md#ended-sessions)).
- A statement that was cancelled already when another cause came keeps the first cause: one that a deadline or an operator cancelled before the database stopped it answers `CANCELLED`, and so does one whose caller cancelled it, whichever came first, since a caller who asked to stop is never told to retry.
- The engine counts each cancelled or stopped statement on its meter as `mnemic.statement.cancellations`, tagged with its `reason`: `timeout`, `connection_lost`, `user_cancel`, `server_shutdown`, `database_dropped`, `database_closed`, `pushes_unread`, `master_database_reopened`, `session_ended_by_plugin` or `none`, which also counts a statement a migration's start or commit stopped. A climbing `timeout` count can point at runaway work or a deadline set too short, `connection_lost` at unstable clients or networks, and `user_cancel` at operators stepping in.

## What a cancelled statement returns

Your client cancels a statement of its own connection by sending a cancel request for it ([cancellation](../Protocol/requests.md#cancellation)), then reads the statement's answer to its end. That answer decides what the client reports:

| The answer | What your client reports |
|---|---|
| [`CANCELLED`](errors.md#cancelled) | Cancellation. It discards any rows of a query that arrived first, which are no complete result. |
| A write's success, including one that committed before the cancel arrived | The write's result: a committed write is never reported as cancelled. |
| A write's `RETURNING` rows | The rows, whole: they are the outcome of a write that ran to its end. |
| Another error | That error. |

- Your client waits a bounded time for the answer, 5 seconds by default. When none arrives, or the cancel cannot be sent, it closes the connection and reports that the statement's outcome is unknown ([client defaults](../Clients/conventions.md#defaults)).
- A confirmed cancellation keeps the connection usable.
- A sign-in or a session reset cannot be cancelled: your client closes the connection instead, since either may have changed the session.

### Details

- A cancelled stream never ends as if it were complete: discard the rows read from it. Cleanup at the end of a result finishes first, and the read then reports the cancellation, or a stronger failure such as damage, never a clean end.
- A result your program reads row by row keeps its deadline, its cancellation and its row in `LIST QUERIES` until the rows are read to the end or the result is closed. A cancel that arrives after the statement returned its result, but before its last row is read, still fails it. Close a result you will not read, since an abandoned one stays active.
- A write's `RETURNING` rows are the exception: the write has run, so its statement ends when it returns them, and only closing their reader stops them.
- Cancellation stops a statement cooperatively, at the points where it checks, such as between rows, between pages and during long sorts and joins. It has no fixed time bound.
- A schema change and `COMMIT MIGRATION` can be cancelled while they wait for running statements to leave, and then roll back. Once the commit is durable, they finish whatever cancellation arrives, so the database and the reported outcome agree.
- The rollback or cleanup that follows a cancellation always runs to its end.

## Common mistakes

<a id="pitfall-cancellation-remains-live-after-target-or-input-materialisation"></a>

**Treating a statement whose scan finished as past cancellation.** `UPDATE`, `DELETE` and `CANCEL VERSION` keep checking for cancellation after they found their rows and before they write, and grouping and sorting keep checking through their whole work. A cancelled statement can fail after its scan ended and before its writes or its result. Discard any rows you read from it.

<a id="pitfall-structural-publication-cancellation-stops-only-before-durability"></a>

**Expecting to cancel a schema change after its commit.** A schema change can be cancelled only until its commit is durable. After that it finishes, so a cancel that arrives late changes nothing.

**Reading a bare number as milliseconds.** `SET STATEMENT TIMEOUT 500` is 500 seconds. Write `'500ms'`.

## See also

- [System collections](system-collections.md) — `[Mnemic].[ActiveQueries]` beside the other views
- [Sessions](connecting.md) — what a session holds, and its request options
- [Transactions](transactions.md) — what a cancelled statement does to its transaction
- [Requests](../Protocol/requests.md#cancellation) — the cancel request on the wire
- [Client conventions](../Clients/conventions.md#cancellation) — how every client cancels
