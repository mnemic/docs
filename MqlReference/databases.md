# Databases

Create, drop, reopen and list the databases a server holds, and list the plugins it loads.

A server holds any number of databases, each in a file of its own in its data directory. A connection binds one database, or none at all ([server-level connections](connecting.md#server-level-connections)), and the statements on this page run on either kind of connection.

```sql
CREATE DATABASE [inventory];
LIST DATABASE;
```

Returns:

| Name |
|---|
| 'shop' |
| 'inventory' |

Only `sa` creates, drops and reopens databases: they need `ServerAdmin`, which no grant gives ([users and roles](auth-admin.md#roles-and-per-database-authorization)).

## CREATE DATABASE

`CREATE DATABASE` creates an empty database under a name the server does not hold yet.

```
CREATE DATABASE <database>
```

```sql
CREATE DATABASE [reports];
```

It answers `Database 'reports' created.`

### Rules

- Write the name in brackets. Names compare without regard to case, so `[Reports]` names the same database as `[reports]`.
- The server creates the database's file, `<name>.mnemic` in its data directory, and opens it before it registers the database. Before it makes the file it saves a record of its intent, so a create that fails, or a server that stops, before the registration is saved leaves no file behind: the server deletes what the create made, at once or when it next starts, and the name stays free.
- A database file the server does not list, left under the name, becomes the database with what it holds. Files an open or a file's creation leaves beside a database, such as a lock file, are not a database and are replaced.
- Connecting as `sa` to a database the server does not hold creates it too ([the session's database](connecting.md#the-sessions-database)). Any other user's connection is refused with [`INSUFFICIENT_PRIVILEGE`](errors.md#insufficient_privilege) and creates nothing.
- There is no `IF NOT EXISTS`. Run `LIST DATABASE` first when a script must work whether or not the database exists.
- A name must work as a file name on every platform, so the rules below hold for `CREATE DATABASE`, `DROP DATABASE` and a connection that creates its database.

```sql
-- fails with DUPLICATE_NAME
CREATE DATABASE [shop];
```

### Errors

| Code | When it happens | What to do |
|---|---|---|
| [`DUPLICATE_NAME`](errors.md#duplicate_name) | The server holds a database of that name: `Database 'shop' already exists.` | Use the database, or choose another name. |
| [`INVALID_VALUE`](errors.md#invalid_value) | The name holds a path separator, `..`, `:`, a NUL or control character, or one of `< > * ? " \|`, or ends with a dot or a space: `Invalid database name: 'a/b'. Names must not contain path separators.` | Choose a name that is a portable file name. |
| [`RESERVED_NAME`](errors.md#reserved_name) | The name is `_master`, which holds the server's own catalog, or a Windows device name such as `CON`, `NUL` or `COM1`, alone or before an extension (`CON.db`). | Choose another name. |
| [`SYNTAX_ERROR`](errors.md#syntax_error) | The brackets hold nothing or only white space: `CREATE DATABASE []`. | Write a name. |
| [`DATABASE_DROP_IN_PROGRESS`](errors.md#database_drop_in_progress) | A drop of the same name has not finished: `Database 'reports' is being dropped. Retry once the drop has completed.` Also a create of the name the server cannot settle until it starts again or reopens its own database. The class is `Transient`. | Retry once the drop has finished, or after the server restarted or reopened its own database. |
| [`INSUFFICIENT_PRIVILEGE`](errors.md#insufficient_privilege) | The caller is not `sa`. | Run it as `sa`. |

A server plugin that keeps state for each database records it in the same step as the create, and may refuse the create, as one that enforces a quota of databases does. When a plugin refuses or fails there, the create fails with that plugin's error, with its class and code, and creates nothing. A connection that would have created its database fails the same way.

## DROP DATABASE

`DROP DATABASE` deletes a database, its files and every grant on it.

```
DROP DATABASE <database>
```

> [!CAUTION]
> `DROP DATABASE` deletes the database's files and cannot be undone. Back it up first ([BACKUP](maintenance.md#backup)).

```sql
DROP DATABASE [reports];
```

It answers `Database 'reports' dropped.`

### Rules

- Run it from a server-level connection, or from one bound to another database. The connection's own database is refused with [`OBJECT_IN_USE`](errors.md#object_in_use).
- It ends every other session connected to the database instead of refusing the drop, as PostgreSQL's `DROP DATABASE … WITH (FORCE)` does ([ended sessions](#ended-sessions)). The drop returns once each of them has released the database.
- It revokes every grant on the database in the same step as it removes the database from the server's catalog, so a crash keeps both or neither. A database created again under the name is a new database and starts with no grants ([GRANT](auth-admin.md#grant)).
- There is no `IF EXISTS`.

### Errors

| Code | When it happens | What to do |
|---|---|---|
| [`UNKNOWN_OBJECT`](errors.md#unknown_object) | The server holds no database of that name: `Database 'reports' does not exist.` | Check the name with `LIST DATABASE`. |
| [`OBJECT_IN_USE`](errors.md#object_in_use) | The connection is bound to the database. | Drop it from a server-level connection. |
| [`DATABASE_DROP_IN_PROGRESS`](errors.md#database_drop_in_progress) | Another drop of the same name has not finished. | Retry once it has finished. |
| [`INSUFFICIENT_PRIVILEGE`](errors.md#insufficient_privilege) | The caller is not `sa`. | Run it as `sa`. |

A server plugin that keeps state for the database retires it in the same step as the drop. When a plugin fails there, the drop fails with that plugin's error and leaves the database, its grants and every plugin's state as they were, so you can retry the drop at once.

### Details

- A successful drop deletes the database file, its WAL file, WAL control and checkpoint files and WAL segment directory, a restore staged for it, a pending [orphan-page reclamation](maintenance.md#reclaim-orphan-pages), and the lock file `<file>.lock` that a killed server process left.
- A WAL segment directory that is a symbolic link loses the link, and the directory it points to stays.
- When a file cannot be deleted, the drop leaves a durable record of its intent, and the server refuses the name until a restart, or a reopen of its own database, finishes deleting the files.

## REOPEN DATABASE

<a id="reopening-a-database"></a>

`REOPEN DATABASE` closes a database and opens it again, as a server restart would open it.

```
REOPEN DATABASE <database>
```

```sql
REOPEN DATABASE [inventory];
```

Returns:

| TerminatedSessions | RestorePromoted |
|---|---|
| 0 | FALSE |

The open that `REOPEN DATABASE` runs does what a server restart's open of the database does:

- it promotes a restore that [`RESTORE`](maintenance.md#restore--verify) or [`RESTORE DATABASE`](maintenance.md#restore-database--verify) staged for the database, except one that [`DISCARD RESTORE`](maintenance.md#discard-restore) withdrew, and `RestorePromoted` reports it;
- it runs recovery, and the reconstruction a fault that requires recovery waits for ([engine health](health.md#clearing-quarantine--alter-engine-resume));
- it runs a requested [`RECLAIM ORPHAN PAGES`](maintenance.md#reclaim-orphan-pages).

A database that is not open is opened. `TerminatedSessions` counts the sessions the reopen ended.

### Rules

- Run it from a server-level connection, or from one bound to another database.
- It runs while the database is quarantined, since the server runs it rather than the database's engine.
- It ends every session connected to the database, as `DROP DATABASE` does, with the close as the reason ([ended sessions](#ended-sessions)). Clients connect again, and a pooled client opens a new connection, which binds the reopened database. A server plugin's own sessions, such as Studio's, end the same way.
- A connection, `DROP DATABASE` or another `REOPEN DATABASE` of the same database that arrives during the reopen waits for it. A connection made then binds the reopened database, a drop removes the reopened database, and a second reopen closes and opens it once more.

```sql
-- fails with OBJECT_IN_USE
REOPEN DATABASE [shop];
```

### Errors

A refused reopen changes nothing.

| Code | When it happens | What to do |
|---|---|---|
| [`OBJECT_IN_USE`](errors.md#object_in_use) | The connection is bound to the database: `Cannot reopen database 'shop' while connected to it. Reopen it from a server-level connection or one bound to another database.` | Reopen it from a server-level connection. |
| [`UNKNOWN_OBJECT`](errors.md#unknown_object) | The server holds no database of that name. The reopen creates nothing. | Check the name with `LIST DATABASE`. |
| [`RESERVED_NAME`](errors.md#reserved_name), [`INVALID_VALUE`](errors.md#invalid_value) | No database could hold the name, as for `CREATE DATABASE`, including `_master`. | Name a database the server holds. |
| [`DATABASE_DROP_IN_PROGRESS`](errors.md#database_drop_in_progress) | A drop of the database has not finished. | Retry once it has finished. |
| [`INSUFFICIENT_PRIVILEGE`](errors.md#insufficient_privilege) | The caller is not `sa`. | Run it as `sa`. |

When the open fails, the database stays closed and the statement reports the open's failure as a connection to the database would. Files that are structurally damaged report the detector's code, such as [`PAGE_CHECKSUM`](errors.md#page_checksum), and a registered database whose file is missing reports [`DATABASE_FILE_MISSING`](errors.md#database_file_missing). The fault is recorded against that database alone ([a database that cannot be opened](connecting.md#a-database-that-cannot-be-opened)), and the next connection or `REOPEN DATABASE` opens the files again.

## LIST DATABASE

`LIST DATABASE` lists the databases the caller may read, and every database to a holder of `ServerMonitor`.

```sql
LIST DATABASE;
```

Returns:

| Name |
|---|
| 'shop' |
| 'inventory' |

### Rules

- It returns one row for each database on which the caller holds `Read`. A server-wide `Reader` and `sa` see every database, and a user whose grants name databases sees those. A holder of [`ServerMonitor`](auth-admin.md#roles-and-permissions) sees every database too, so it connects to one to watch the server's sessions and activity there.
- A server-level connection is the place to list the databases before choosing one ([server-level connections](connecting.md#server-level-connections)).

## LIST PLUGINS

<a id="server-plugins"></a>

`LIST PLUGINS` lists the plugins the server loads, each once and ordered by name, so a client can tell what the server offers before it chooses a database.

On a server that loads the vector-index plugin, as the container image does, its row comes before the auth plugin's. The image's Studio plugin follows them ([installation](../installation.md)):

```sql
LIST PLUGINS;
```

Returns:

| Id | Name | Version | ContractVersion | Server | Database |
|---|---|---|---|---|---|
| 'c4c3c374-72eb-42e5-bd91-6c6879ee4f1c' | 'Managed Vamana vector index' | '1.0.0' | '1.0' | FALSE | TRUE |
| '175fc97b-a6cb-489d-b64e-b5df63d276fb' | 'Mnemic Auth' | '1.0.0' | '1.0' | FALSE | TRUE |
| ... | ... | ... | ... | ... | ... |

| Column | Type | Meaning |
|---|---|---|
| `Id` | `GUID` | The plugin's identity, which `SUBSCRIBE TO PLUGIN` names it by ([subscriptions](subscriptions.md)). |
| `Name` | `STRING` | The name people read. |
| `Version` | `STRING` | The plugin's release, such as `1.0.0`. |
| `ContractVersion` | `STRING` | The version of what the plugin offers clients, as `major.minor`. The major part changes when a client written for the previous contract could break, and the minor part when the plugin only adds to it. |
| `Server` | `BOOL` | Whether the plugin starts and stops with the server process, as Studio does. |
| `Database` | `BOOL` | Whether the plugin loads into each database the server opens, as the auth and vector-index plugins do. |

### Rules

- The list always holds the auth plugin, which every server loads.
- Compare a plugin's contract version with the one your client was written for. The same major works, a higher minor on the server adds what your client does not use, and another major means that one side needs an upgrade.
- It needs `Read` at the connection's scope, as `LIST DATABASE` does.

## Ended sessions

When a database is dropped or closed, the server ends every session bound to the database. When the server shuts down, it ends every session, and when a server plugin reopens the server's own database, every session that sent a connect before the reopen began. A connection that sent none, or whose connect the reopen refused, stays open. A statement such a session is running is stopped, and requests it has queued never run: a drop or a shutdown answers the statement with [`CANCELLED`](errors.md#cancelled), and a close or a reopen of the server's own database with the retryable [`STATEMENT_DRAINED`](errors.md#statement_drained), since the statement can run again on a new connection. A client of 1.0, which does not ask for that code ([features](../Protocol/connection.md#features)), reads `CANCELLED` for it instead. The server then sends its final notice and closes the connection, and every request of that session the client has not seen complete, and every later one, fails with [`SESSION_TERMINATED`](errors.md#session_terminated):

| Cause | The running statement's message | The session's message |
|---|---|---|
| `DROP DATABASE` | `Statement cancelled: database dropped.` | `The session was terminated: database 'shop' was dropped.` |
| `REOPEN DATABASE`, or another close of the database | `Statement drained: database 'shop' closed; retry the statement on a new session.` | `The session was terminated: database 'shop' was closed.` |
| The server shuts down | `Statement cancelled: server shutting down.` | `The session was terminated: the server is shutting down.` |
| A server plugin reopens the server's own database, which holds the users, to clear a fault | `Statement drained: the server's own database reopened; retry the statement on a new session.` | `The session was terminated: the server's own database was reopened.` |

- An ended session never continues against a database created later under the same name. Open a new connection, which binds whatever database then holds the name.
- A pooled client never hands out an ended connection again ([the client conventions](../Clients/conventions.md#connection-pools)).
- A statement that cannot stop, such as one blocked sending rows to a client that stopped reading, has its connection closed after a short grace, so a client cannot hold a drop open.
- The wire form of the notice is [SessionTerminated](../Protocol/push.md#sessionterminated).

A server plugin can also end a single session, for a reason of its own such as maintenance of the machine the server runs on. That end waits for what the session is doing instead of stopping it:

- The statement the session runs is answered with its own result, so the client knows whether a `COMMIT` it sent committed.
- A transaction or migration the session holds runs until its `COMMIT` or `ROLLBACK`. A transaction the server rolls back on its own, as idle ([idle transactions](../configuration.md#idle-transactions)) or because its database became fenced, still holds the session: its statements fail as without the end, with [`TX_ABORTED`](errors.md#tx_aborted) or, to a client that asks for [the refusal a lost transaction names](../Protocol/connection.md#features), the refusal the loss names, until the client sends `ROLLBACK`.
- The requests queued behind them never run. When the server shuts down, each is answered with the retryable [`STATEMENT_DRAINED`](errors.md#statement_drained) for a client that asks to read it. The server then sends its final notice and closes the connection.

Every request the client has not seen complete fails with the retryable [`SESSION_ENDED`](errors.md#session_ended), with a message such as `The session was ended by the server: MAINTENANCE.` The reason is a code the plugin documents. None of those requests ran, and none was sent inside a transaction, so the client sends them again on a new connection. A transaction whose `BEGIN` failed this way never began, and runs again whole. A client that does not ask for that code ([features](../Protocol/connection.md#features)), as no client of 1.0 does, reads `SESSION_TERMINATED` with the same message. The wire form of the notice is [SessionEnded](../Protocol/push.md#sessionended).

The plugin gives the end a grace period. When the session has not ended once it passed, the server ends it as a drop does. It stops the running statement, which fails with `CANCELLED` and the message `Statement cancelled: a server plugin ended the session.`, and rolls back the transaction or migration the session holds. Every client, whatever it asked for, reads `SESSION_TERMINATED`, with a message such as `The session was terminated by the server: MAINTENANCE; it did not end within its grace period of 30s.` A client that stopped reading has its connection closed after a short grace, as for a drop.

A session a server plugin routed to another server may be ended by a plugin on either of the two servers ([routed sessions](../Protocol/connection.md#routed-sessions)). The server the client reached waits until the other server answered every statement it sent there, including a `COMMIT`, and until no transaction or migration is open there. A statement the client sends meanwhile outside a transaction waits on the server it reached and never runs. The client reads one final notice.

The server's log has an `info` row for each plugin that asks to end a session, naming the plugin, the reason and the grace period, and one when a plugin withdraws its ask. The end itself is an `info` row under `SESSION_ENDED` that names the plugin and the reason, or, when the grace period forced it, a `warning` row under `SESSION_TERMINATED`.

## Common mistakes

- **Dropping or reopening the connection's own database.** Both are refused with [`OBJECT_IN_USE`](errors.md#object_in_use). Connect without a database, which leaves the URL's database segment empty, and run them there.
- **Expecting `IF EXISTS`.** Neither `CREATE DATABASE` nor `DROP DATABASE` has it. Read `LIST DATABASE` first.
- **Creating a database as an ordinary user.** Only `sa` creates databases, and a connection to a missing database creates it only for `sa`. Have `sa` create it and grant your user a role on it ([GRANT](auth-admin.md#grant)).

## See also

- [Sessions](connecting.md) — server-level connections and what a connection holds
- [Users and roles](auth-admin.md) — the grants a database's users hold
- [Backup and maintenance](maintenance.md) — backing up and restoring a database
- [Engine health](health.md) — what a fault of one database does to the others
- [Connection](../Protocol/connection.md) — the wire form of connecting to a database
