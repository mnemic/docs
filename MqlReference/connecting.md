# Sessions

Run statements in a session, which keeps your database, transaction, settings and subscriptions from one statement to the next.

A session is what one connection holds on a server: its database, a transaction or migration, settings, subscriptions and the order of its statements. You open a session by connecting to a server, and every statement you send on that connection runs in it, one at a time and in order. Statements on different connections run at the same time, each in a session of its own. Each client's guide shows how to connect: [.NET](../Clients/DotNet/connecting.md), [TypeScript](../Clients/TypeScript/connecting.md), [Python](../Clients/Python/connecting.md), [Go](../Clients/Go/connecting.md), [Java](../Clients/Java/connecting.md), [Rust](../Clients/Rust/connecting.md), [PHP](../Clients/PHP/connecting.md).

<a id="connecting-to-a-mnemic-server"></a>

## What a session holds

A session keeps state between its statements only through the settings its connection gave when it opened ([session parameters at connect](../Protocol/connection.md#connectwithsessionparameters)) and the statements that begin a transaction or a migration, join a transaction, change a setting with `SET`, or subscribe. This session sets a statement timeout and begins a transaction, and its next statement sees the transaction's own write:

```sql
SET STATEMENT TIMEOUT '30s';
BEGIN TRANSACTION;
UPDATE [Shop].[Products] SET ([Stock]: [Stock] + 1) WHERE [Sku] = 'HOM-3002';

FROM [Shop].[Products] WHERE [Sku] = 'HOM-3002' SELECT [Sku], [Stock];
```

Returns:

| Sku | Stock |
|---|---|
| 'HOM-3002' | 1 |

The transaction stays open until the session ends it, so a later statement of the session rolls it back:

```sql
ROLLBACK;

FROM [Shop].[Products] WHERE [Sku] = 'HOM-3002' SELECT [Sku], [Stock];
```

Returns:

| Sku | Stock |
|---|---|
| 'HOM-3002' | 0 |

- A session binds one database for its life and keeps no prepared statements.
- Every answer reports what the session holds once the statement settled ([session state](../Protocol/requests.md#session-state)), whatever the statement was. A raw statement and a client's own transaction or subscription call count the same, since the server decides.
- A connection whose session holds any of this goes back to a pool only through a reset that succeeded ([ResetSession](../Protocol/connection.md#resetsession)). The reset rolls back an open transaction or migration, ends the subscriptions and clears what `SET` changed, returning each setting to the value the connection opened with, so the next holder gets a session as a new connection does. It also ends a transaction the session lost, which would otherwise refuse the next holder's statements with [`TX_ABORTED`](errors.md#tx_aborted).
- A reset that fails or does not answer in time closes the connection. A reset clears only the state that existed when it began.

<a id="plain-tcp"></a>

## The session's database

A connection names its database in its URL, `tcps://app:<password>@localhost:5150/shop`, and the session is bound to that database for its life. Another database takes a new session: a client opens one, or signs in again on the same connection, which replaces the old session ([rebinding](../Protocol/connection.md#rebinding)).

- Connecting as `sa` to a database the server does not hold creates it, as `CREATE DATABASE` does ([databases](databases.md)). `sa` holds the server-administration right no role grants, which `CREATE DATABASE` needs too.
- Any other user's connect to a database that does not exist is refused with [`INSUFFICIENT_PRIVILEGE`](errors.md#insufficient_privilege) (`Permission denied.`), and nothing is created, so a database-scoped role cannot make a database by naming it.
- A server whose master database is read-only refuses the creation with its role's error, while it still opens the databases that exist.
- A server plugin may keep the server's databases a copy of another server's. Then a connect to a database the server does not hold first waits once, for at most 5 seconds, for the copy to catch up, so a database created at the source opens here too.

## Server-level connections

<a id="the-database-segment-is-optional--server-level-connections"></a>

A URL whose database is empty, such as `tcps://sa:<password>@localhost:5150/`, opens a session bound to no database, to work on the server itself:

- **Server-level statements run.** `LIST DATABASE`, `LIST PLUGINS`, `CREATE DATABASE`, `DROP DATABASE` and `REOPEN DATABASE` act on the server, and so do the [server identity](maintenance.md#server-identity) statements (`BACKUP SERVER`, `RESTORE SERVER`, `RESTORE DATABASE` and `ALTER SERVER ROTATE CERTIFICATE`), the [write format ceiling](maintenance.md#write-format-ceiling) statements and the [user and role statements](auth-admin.md), which run on the master database.
- **Session parameters are the server's own database's.** The connection gives them when it opens, and `SET`, `SHOW` and `RESET` change and read them for any signed-in user, whatever the user's grants ([session parameters](maintenance.md#set-show-and-reset)). `SHOW ALL` lists the settings the database's plugins add only to a user who may run `LIST PLUGINS` there. `SET STATEMENT TIMEOUT` needs a database.
- **A statement that needs a database is refused** with [`NO_DATABASE_SELECTED`](errors.md#no_database_selected), `No database is selected`, including every query, write and schema statement. Connect again with a database name to run them.
- **The master database's health is readable and resumable** for `sa`, for a holder of `ServerMonitor`, who reads it, and for a holder of `ServerOperator`, who resumes it: `FROM [Mnemic].[Health]` and `ALTER ENGINE RESUME '<domain>'` run on the master database ([health](health.md#a-fault-belongs-to-the-engine-that-owns-it)). A database's own faults are read and resumed on a connection bound to it, where a holder of `ServerMonitor` reads them too.
- **The statements the server runs are listable** by every signed-in user: [`LIST QUERIES`](cancellation.md#list-queries) lists the user's own statements, and every statement the server runs for `sa`, a holder of `ServerMonitor` and a holder of `UserAdmin` granted without `ON DATABASE`.

The connect reports schema level `0`, since no database is bound. List the databases first and then connect to one, as a SQL Server connection to a server rather than a database lets you. `LIST DATABASE` runs on a connection bound to a database too:

```sql
LIST DATABASE;
```

Returns:

| Name |
|---|
| 'shop' |

## A database that cannot be opened

A connect to a database whose files cannot be opened is refused with the error the server's check found, and the connection stays open:

| Class and code | When |
|---|---|
| `StructuralCorruption` / `PAGE_CHECKSUM` | A page's checksum does not verify. |
| `StructuralCorruption` / `WAL_DATABASE_MISMATCH` | The recovery log belongs to another database. |
| `StructuralCorruption` / `DATABASE_FILE_MISSING` | The server registers the database, but its data file is missing and no restore is staged for it: `Database 'shop' is registered, but its data file '<path>' does not exist and no restore is staged for it.` |

- The server never creates an empty database in place of a missing file. Put the file back, or restore a backup under the database's catalog entry, which keeps its grants ([restore a database whose file is gone](../backup-restore.md#restore-a-database-whose-file-is-gone)).
- The database is not left half open. Every later connect and `REOPEN DATABASE` opens its files again and reports the same error until they are repaired, and `DROP DATABASE` removes it as any other.
- Only that database is affected. The fault is not recorded against the master database, so other databases, `CREATE DATABASE`, `CREATE USER` and `/health/ready` work on.

## Session execution ownership

One connection is one session. Statements on different sessions run and commit concurrently, each with its own transaction and settings.

- **One statement at a time.** Statements sent on one session at the same time run one after another, so a transaction and its [snapshot](transactions.md#what-a-server-transaction-gets), a migration, a cancellation and `SET` never cross between them. Send each statement after the answer to the one before it whenever their order matters, especially around `BEGIN`, `COMMIT` and `ROLLBACK`.
- **Whole results.** The next statement runs once the one before it delivered every row.
- **Parallel work.** Open more connections to run statements in parallel.

### Cancel a statement

A client cancels a statement it sent on its own connection, and an operator cancels another connection's statement with `CANCEL QUERY` ([cancellation](cancellation.md)). The statement's own answer says how it ended:

- A statement cancelled while it waits its turn never runs and answers [`CANCELLED`](errors.md#cancelled), `Statement cancelled.`, leaving the session's state as it was.
- A cancel, or a statement timeout, that arrives after a write completed, committed or staged in an open transaction, changes nothing: the write answers as it would have, with its affected count or all of its `RETURNING` rows.
- A `LIST` that reads its rows as it sends them, such as `LIST AUDIT`, or one that replays rows that outgrew memory, stops at the cancel. It changed nothing, so nothing is lost.

### Requests the session does not run

A server queues at most 64 requests and 16 MiB of them behind the running statement, and refuses one more at once with [`REQUEST_QUEUE_FULL`](errors.md#request_queue_full) ([pending-request budget](../Protocol/requests.md#pending-request-budget)). A client keeps within that budget, so concurrent calls on one connection never meet the refusal.

A request the session does not run ends its open work in its place, once every request sent before it ran. That holds for one refused over the budget, cancelled before it started, refused by authorization, or malformed:

- an open transaction becomes abort-only, so the statements behind it are refused with [`TX_ABORTED`](errors.md#tx_aborted) until `ROLLBACK`, and a `COMMIT` sent behind it commits nothing ([a failed statement aborts the transaction](transactions.md#a-failed-statement-aborts-the-transaction));
- an open migration rolls back, and nothing resumes it, so the statements queued behind it run outside it: its DDL is refused, while its DML runs and commits on its own ([a failed statement ends the migration](migrations.md#a-failed-statement-ends-the-migration)).

So send a transaction's statements only behind a `BEGIN` whose answer succeeded, since the statements behind a refused `BEGIN` run and commit one by one. Send `COMMIT` only after every statement of the transaction succeeded, and a migration's statements one at a time ([pipelining and transactions](../Protocol/requests.md#pipelining-and-transactions)). A client's batch runs a list of statements as one transaction by these rules ([batches](../Clients/conventions.md#batches)).

### A transaction the session lost

The server rolls back a transaction that sat idle past its limit, 5 minutes by default, and the creator of a transaction a session joined ends it for every session that joined ([idle limits](../Protocol/connection.md#idle-limits)). When a database becomes fenced, the server also rolls back each waiting transaction or migration whose `COMMIT` the database would refuse ([fenced databases](health.md#read-only-draining-and-fenced-databases)). The session then refuses each statement with [`TX_ABORTED`](errors.md#tx_aborted), naming why it lost the transaction, until its `ROLLBACK`. After a fenced rollback, a client that asks for it reads the class and code the fence gives in place of `TX_ABORTED` ([features](../Protocol/connection.md#features)), as the .NET client does. No statement sent behind the loss runs outside the transaction it was sent into. After a fenced rollback, the `COMMIT` or `COMMIT MIGRATION` fails with the class and code the fence gives, unless a failed statement had already aborted the transaction, whose `COMMIT` fails as it would have. A lost migration answers `ROLLBACK`, `ABORT MIGRATION` and a plain `COMMIT` as an open migration does.

### When the server ends a session

The server ends a session when its database is dropped, or closed for maintenance or a restore ([databases](databases.md)), and when the server stops gracefully, which ends every session ([session termination](../Protocol/connection.md#session-termination)). It cancels the running statement, runs none of the queued ones and closes the connection after one last notice:

- Every statement still waiting for its answer, and every later one on that connection, fails with [`SESSION_TERMINATED`](errors.md#session_terminated) (`Cancellation`), and the connection is never pooled again. Open a new connection to continue: it binds the database that then holds the name.
- The session's subscriptions end with it, each with the same failure ([subscriptions](../Clients/conventions.md#subscriptions)). A subscription also ends while its session goes on when a drop removes the collection it watches ([a committed drop ends the subscription](subscriptions.md#a-committed-drop-ends-the-subscription)).
- How the server closes a connection, and what a client does at the end of its stream, are in [closing](../Protocol/connection.md#closing).

## Request options

An [`ExecuteMql`](../Protocol/requests.md#executemql) request carries beside the statement's text and parameters how its result is delivered ([flags](../Protocol/requests.md#flags)): whether it reports its total count, whether it reports its [read sources](read-sources.md), and which [page](queries.md#paging-a-statements-result) of it to return. None of them changes what the statement computes, and the text is sent as written.

- A page's offset and limit take the values `SKIP` and `LIMIT` take, and a value outside them makes the request malformed.
- Read sources and a page of a statement that reads no rows are refused with [`FEATURE_NOT_SUPPORTED`](errors.md#feature_not_supported) before the statement runs.
- The count arrives in the closing [`ResultEnd`](../Protocol/requests.md#resultend) frame, `-1` when it was not asked for, and the read sources in the [result schema frame](../Protocol/requests.md#result-schema-frame).

Each client's request options: [.NET](../Clients/DotNet/queries.md#request-options), [TypeScript](../Clients/TypeScript/queries.md#request-options), [Python](../Clients/Python/queries.md#request-options), [Go](../Clients/Go/queries.md#request-options), [Java](../Clients/Java/queries.md#request-options), [Rust](../Clients/Rust/queries.md#request-options), [PHP](../Clients/PHP/queries.md#request-options).

## Sign-in

<a id="roles-and-per-database-authorization"></a>
<a id="programmatic-credentials"></a>

<a id="exact-protocol-version-and-diagnostics"></a>

Every connection signs in with a user name and a password before it runs a statement ([authentication](../Protocol/connection.md#authentication)), and a refused sign-in answers [`AUTHENTICATION_FAILED`](errors.md#authentication_failed). The same handshake checks that the client and the server speak protocol version `1`, and refuses any other with [`PROTOCOL_VERSION_UNSUPPORTED`](errors.md#protocol_version_unsupported) ([protocol version](../Protocol/connection.md#protocol-version)). What each role may run, how a grant is scoped to a database and how the server limits failed sign-ins are in [users and roles](auth-admin.md#roles-and-per-database-authorization).

<a id="heartbeat-survives-tls"></a>

## Idle connections

A client keeps an idle connection open with a heartbeat, which works the same over TLS, and the server closes a connection that sends nothing past its keep-alive limit ([heartbeat](../Protocol/connection.md#heartbeat), [idle limits](../Protocol/connection.md#idle-limits)).

## Connection URLs

A URL names the server, the database and the user, and every client reads it by one grammar ([URLs](../Protocol/connection.md#urls)). Each client's connecting page shows it in its language: [.NET](../Clients/DotNet/connecting.md#the-connection-string), [TypeScript](../Clients/TypeScript/connecting.md#the-connection-string), [Python](../Clients/Python/connecting.md#the-connection-url), [Go](../Clients/Go/connecting.md#the-connection-url), [Java](../Clients/Java/connecting.md#the-connection-url), [Rust](../Clients/Rust/connecting.md#the-connection-url), [PHP](../Clients/PHP/connecting.md#the-connection-url).

<a id="tls--tcps-scheme"></a>
<a id="tls--certificate-pinning-self-signed-servers"></a>
<a id="tls--certificate-fingerprints-self-signed-servers"></a>
<a id="tls--mutual-auth-mtls"></a>

## TLS

A `tcps://` URL connects over TLS, and a client trusts a server's own certificate by its [fingerprint](../security.md#certificate-fingerprints). Each client's connecting page shows how to give it: [.NET](../Clients/DotNet/connecting.md#a-servers-own-certificate), [TypeScript](../Clients/TypeScript/connecting.md#a-servers-own-certificate), [Python](../Clients/Python/connecting.md#a-servers-own-certificate), [Go](../Clients/Go/connecting.md#a-servers-own-certificate), [Java](../Clients/Java/connecting.md#a-servers-own-certificate), [Rust](../Clients/Rust/connecting.md#a-servers-own-certificate), [PHP](../Clients/PHP/connecting.md#a-servers-own-certificate).

## Connection pooling

A client keeps a pool of signed-in connections and lends each to one holder at a time, resetting its session before the next ([connection pools](../Clients/conventions.md#connection-pools)). Each client's pool: [.NET](../Clients/DotNet/pooling.md), [TypeScript](../Clients/TypeScript/pooling.md), [Python](../Clients/Python/pooling.md), [Go](../Clients/Go/pooling.md), [Java](../Clients/Java/pooling.md), [Rust](../Clients/Rust/pooling.md), [PHP](../Clients/PHP/pooling.md).

<a id="server-side-configuration"></a>
<a id="server-certificate-lifecycle"></a>

## Server configuration

The server's port, listen address, TLS mode, root password and diagnostics listener are set by its arguments and environment ([configuration](../configuration.md)).

## See also

- [Transactions](transactions.md) — what a session's transaction sees and when it aborts
- [Timeouts and cancellation](cancellation.md) — `SET STATEMENT TIMEOUT` and `CANCEL QUERY`
- [Databases](databases.md) — `CREATE`, `DROP`, `REOPEN` and `LIST DATABASE`
- [Connection](../Protocol/connection.md) — the URL, the handshake and the session's frames
