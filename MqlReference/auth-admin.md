# Users and roles

Create users, grant them roles on a database or on the whole server, and read who may do what.

Every connection signs in as a user, and the roles granted to that user decide which statements it may run. The statements on this page manage the server's user directory, which every database shares. They run on any connection, a server-level one or one bound to a database ([server-level connections](connecting.md#server-level-connections)), and act on the same directory either way.

```sql
CREATE USER [alice] WITH PASSWORD 'correct-horse-1';
GRANT [Writer] TO [alice] ON DATABASE [shop];
LIST GRANTS [alice];
```

Returns:

| Username | RoleName | DatabaseName | GrantedAt |
|---|---|---|---|
| 'alice' | 'Writer' | 'shop' | <instant> |

Every statement on this page needs `UserAdmin`. A statement with an `ON DATABASE` scope needs it on that database, which a grant of `[Owner]` there gives. Every other statement needs it server-wide, which `sa` and a server-wide grant of `[Owner]` give. A statement that gives, changes or takes away a server permission needs `ServerAdmin`, which only `sa` holds ([server permissions](#server-permissions)).

## Roles and permissions

<a id="roles-and-per-database-authorization"></a>

A role is a set of permissions. A user holds roles through grants, each on one database or on the whole server, and the permissions of every grant that applies to a database add up.

| Role | `Read` | `Write` | `Ddl` | `UserAdmin` | `SoftVetoBypass` |
|---|---|---|---|---|---|
| `[Reader]` | yes | no | no | no | no |
| `[Writer]` | yes | yes | no | no | no |
| `[Admin]` | yes | yes | yes | no | no |
| `[Owner]` | yes | yes | yes | yes | yes |

The four built-in roles are fixed. `CREATE ROLE` defines a role of your own with any set of the permissions. The permissions are named here as `LIST AUDIT` shows them, and `CREATE ROLE` writes them as `READ`, `WRITE`, `DDL`, `USERADMIN`, `SOFT_VETO_BYPASS`, `SERVER_MONITOR` and `SERVER_OPERATOR`. `LIST ROLES` shows the first five, and [`LIST SERVER PERMISSIONS`](#list-server-permissions) the last two:

| Permission | The statements it allows |
|---|---|
| `Read` | Every statement that only reads: queries, `EXPLAIN`, `DESCRIBE`, `LIST DATABASE`, `LIST PLUGINS`, `COMPLETE` and `VALIDATE`. Also `SUBSCRIBE` and `UNSUBSCRIBE`, `SET`, `SHOW`, `RESET`, `SET STATEMENT TIMEOUT`, `LIST QUERIES` and `CANCEL QUERY`, and transaction control: `BEGIN TRANSACTION`, `JOIN TRANSACTION`, `COMMIT` and `ROLLBACK`. |
| `Write` | `INSERT`, `UPDATE`, `REPLACE`, `DELETE`, `SEAL`, `UNSEAL` and `CANCEL VERSION`. |
| `Ddl` | Every `CREATE`, `ALTER` and `DROP` of a collection, index, enum, type, view, materialized view, trigger, diagram or statistics, `CANCEL INDEX BUILD`, `REFRESH MATERIALIZED VIEW`, migrations and `SET CREATEDBY`, and the maintenance statements `BACKUP`, `ARCHIVE WAL`, `CREATE RESTORE POINT`, `PLAN WAL ARCHIVE RETENTION`, `VERIFY DATABASE`, `DEFRAGMENT`, `SHRINK` and `ANALYZE`. Also `SET read_past_damage = 'ON'`, since that read can return rows that were deleted. |
| `UserAdmin` | Every statement on this page, including `LIST AUDIT`, but those that give, change or take away a server permission. |
| `SoftVetoBypass` | A statement that a plugin objects to only with an advisory objection, which would otherwise fail with [`PLUGIN_VETO`](errors.md#plugin_veto). A plugin's normal and critical objections apply to every user. |
| `ServerMonitor` | `FROM [Mnemic].[Health]` on a connection bound to no database, which reads the [server's own health](health.md#a-fault-belongs-to-the-engine-that-owns-it), and a server plugin's statements that read the state of the whole server. On a connection bound to any database, `LIST QUERIES` and a read of the views that watch the server's sessions, activity and health. A holder also sees every session and running statement, and every database `LIST DATABASE` names. |
| `ServerOperator` | `ALTER ENGINE RESUME`, `ALTER ENGINE SET ADMISSION` and `ALTER ENGINE SET SLOWQUERY`, and a server plugin's statements that change how the server runs, but not its data, its users or what it trusts. It resumes no fault of the audit trail, which only `sa` resumes ([health](health.md#alter-engine-resume)). It includes `ServerMonitor`. |

`ServerMonitor` and `ServerOperator` act on the whole server, so only a grant without `ON DATABASE` gives them, on every connection. No built-in role carries either, and `sa` holds both. A grant on a database of a role that carries one, and a change that gives one to a role with a grant on a database, fail with [`INVALID_GRANT_OPERATION`](errors.md#invalid_grant_operation). While the [write format ceiling](maintenance.md#write-format-ceiling) is held at level `1`, no role takes either, since 1.0 refuses to start on a data directory where a role carries one ([roll back](../upgrade.md#roll-back)).

`ServerAdmin` is no permission a role can hold: only `sa` holds it, and no grant gives it. It is needed by the statements that give, change or take away a server permission. It is also needed by the statements that act on the server, or that replace or remove a database's recovery history: `CREATE DATABASE`, `DROP DATABASE`, `REOPEN DATABASE`, every `RESTORE` and `VERIFY RESTORE`, `APPLY WAL ARCHIVE RETENTION`, `RECLAIM ORPHAN PAGES`, and the [server identity](maintenance.md#server-identity) statements `BACKUP SERVER`, `RESTORE SERVER`, `RESTORE DATABASE` and `ALTER SERVER ROTATE CERTIFICATE`. The [write format ceiling](maintenance.md#write-format-ceiling) statements `ALTER SERVER HOLD FORMAT LEVEL` and `ALTER SERVER RELEASE FORMAT LEVEL` need it too.

### Rules

- A server plugin may keep the server's users, roles and grants a copy of another server's. Then a statement the user's grants refuse first waits once, for at most 5 seconds, for the copy to catch up, and is decided again on the grants the copy then holds. The audit records only that decision, and a statement inside a transaction holds the transaction that much longer. A sign-in that succeeds and a statement the grants allow never wait, so a user disabled or a grant revoked at the source keeps working here until the copy holds the change.
- A transaction needs only `Read` to open, but each statement inside it needs its own permission, so a `[Reader]`'s `INSERT` in a transaction is refused with [`INSUFFICIENT_PRIVILEGE`](errors.md#insufficient_privilege). A `[Reader]` can run several reads in one transaction.
- `LIST QUERIES` and `[Mnemic].[ActiveQueries]` show a user without `UserAdmin` only the user's own statements, and such a user can `CANCEL QUERY` only those ([timeouts and cancellation](cancellation.md)). A holder of `ServerMonitor` sees every statement and every session, another user's statement by its kind alone, such as `FROM` or `INSERT`, and still cancels only their own.
- On a connection bound to no database, `SET`, `SHOW` and `RESET` of session parameters need no permission, since they act only on the user's own session there ([session parameters](maintenance.md#set-show-and-reset)). The audit records each as allowed, on no database. `SHOW ALL` and `COMPLETE` there name the settings the server's own database's plugins add only to a user who may run `LIST PLUGINS` there, and the engine's alone to any other. On a connection bound to a database they need `Read` on it.
- On a connection bound to no database, `LIST QUERIES` needs no permission, so every signed-in user lists their own statements there with their text. A holder of `ServerMonitor` lists every statement there, and `sa` and a holder of `UserAdmin` granted without `ON DATABASE` see the text of each.
- On a connection bound to any database, a holder of `ServerMonitor` runs `LIST QUERIES` and reads `[Mnemic].[Sessions]`, `[Mnemic].[ActiveQueries]`, `[Mnemic].[Transactions]`, `[Mnemic].[Locks]`, `[Mnemic].[LockTimeoutsBySite]`, `[Mnemic].[MigrationDrains]`, `[Mnemic].[Health]`, `[Mnemic].[Version]` and `[Mnemic].[Capabilities]`, without `Read` there. A query that also reads anything else, in a subquery or otherwise, needs `Read`, as the database's data and its other system collections do. So does a query of those views with a join, a derived source, `WITH`, a set operation, `AS OF` or `IN BETWEEN`, whatever it reads. So does one that calls a function, such as `ENUM_VALUE`, which reads the database's enums. The rows follow the rules above: the holder sees every transaction and lock, a lock's resource by the kind, collection and transaction it names ([system collections](system-collections.md#mnemiclocks)), and each fault of `[Mnemic].[Health]` by its code and class, since a fault's message is the database's data, which `Read` and `UserAdmin` read ([health](health.md#mnemichealth)).
- `sa` is the built-in superuser. It signs in with the password the server starts with, `MNEMIC_ROOT_PASSWORD` or `MNEMIC_ROOT_PASSWORD_FILE` ([credentials](../security.md#credentials)), and may run every statement.
- A grant on a database is bound to the database, not to its name: [`DROP DATABASE`](databases.md#drop-database) revokes it, and a database created again under the name starts with no grants.
- A change of grants or roles applies to a connected session at its next statement, with no reconnect.
- A statement a server plugin adds may need no permission. Any signed-in user may run it on any connection, whatever the user's grants. The server runs it only when the plugin declares that it makes no lasting change, and the plugin answers for what it shows.

### Server permissions

Only `sa` gives, changes or takes away a server permission. These statements need `ServerAdmin`:

- `CREATE ROLE` that sets `SERVER_MONITOR` or `SERVER_OPERATOR` to `TRUE`, and `ALTER ROLE` that names either key.
- `ALTER ROLE`, `DROP ROLE`, `GRANT` and `REVOKE` of a role that carries `ServerMonitor` or `ServerOperator`.
- `ALTER USER` and `DROP USER` of a user who holds either through a grant.

From any other user, including a server-wide `[Owner]`, such a statement fails with [`INSUFFICIENT_PRIVILEGE`](errors.md#insufficient_privilege) before it runs, and the audit records `ServerAdmin denied`. A database's `[Owner]` who grants such a role on their database gets this error too, not `INVALID_GRANT_OPERATION`. Every other statement on this page still needs only `UserAdmin`, so an `[Owner]` keeps managing the other users and roles. A statement that names a role or user that does not exist fails with [`UNKNOWN_OBJECT`](errors.md#unknown_object), as for any user administrator.

The statement checks again as it runs. If `sa` gives the user or the role a server permission after the statement was authorized, it fails with the same error and changes nothing, and the audit keeps the `UserAdmin granted` it recorded first.

## CREATE USER

`CREATE USER` adds a user who signs in with a password.

```
CREATE USER <user> WITH PASSWORD { '<password>' | @<parameter> }
```

```sql
CREATE USER [bob] WITH PASSWORD 'battery-staple-2';
```

### Rules

- The user is enabled at once, and holds no grants until you grant it a role.
- The server keeps only a salted hash of the password.
- User names are stored in lower case, so `CREATE USER [Bob]` and `CREATE USER [bob]` name the same user, and `LIST USERS` shows `bob`. Every statement that names a user folds it the same way. Two `CREATE USER [bob]` statements that run at once create one user, and the other fails with [`DUPLICATE_NAME`](errors.md#duplicate_name).
- Pass the password as a [parameter](parameters.md) that binds a `STRING` to keep it out of the statement's text. The statement then prints, and is audited, as `WITH PASSWORD @password`. A parameter the caller did not bind fails with [`UNKNOWN_PARAMETER`](errors.md#unknown_parameter), and one that binds anything else, including `NULL`, with [`INVALID_VALUE`](errors.md#invalid_value). Neither refusal quotes the value.
- A password written as a literal is masked as `'***'` wherever the server prints the statement ([how credentials are masked](#how-credentials-are-masked)).

```sql
-- fails with RESERVED_NAME
CREATE USER [sa] WITH PASSWORD 'not-allowed-5';
```

## ALTER USER

`ALTER USER` changes a user's password, or stops and starts the user's sign-in.

```
ALTER USER <user> { WITH PASSWORD { '<password>' | @<parameter> } | ENABLE | DISABLE }
```

```sql
ALTER USER [bob] WITH PASSWORD 'new-battery-4';
ALTER USER [bob] DISABLE;
ALTER USER [bob] ENABLE;
```

### Rules

- `DISABLE` refuses the user's next sign-in with the same `Authentication failed.` that a wrong password gets, so a refusal never tells a disabled user from an unknown one. A session the user signed in before stays open, but from its next statement it holds no permission, as a session of a dropped user does. `ENABLE` lets the user sign in again, with every grant kept, and gives an open session its grants back at its next statement.
- `WITH PASSWORD` takes a literal or a parameter, as `CREATE USER` does.
- `sa` cannot be disabled.
- Only `sa` alters a user who holds `ServerMonitor` or `ServerOperator` through a grant ([server permissions](#server-permissions)).
- Only `sa` changes `sa`'s password: `ALTER USER [sa] WITH PASSWORD '…'` from any other user, including a server-wide `[Owner]`, fails with [`INSUFFICIENT_PRIVILEGE`](errors.md#insufficient_privilege) (`Permission denied.`), since `[Owner]` ranks below `sa`.
- A password `sa` sets this way lasts across restarts. The password the server starts with replaces it only at a start where that password has changed since the last start, which is how you recover a lost `sa` password.

## DROP USER

`DROP USER` removes a user and every grant the user holds.

```
DROP USER <user>
```

```sql
DROP USER [bob];
```

`sa` cannot be dropped. Only `sa` drops a user who holds `ServerMonitor` or `ServerOperator` through a grant ([server permissions](#server-permissions)).

## LIST USERS

`LIST USERS` lists every user of the server, in no defined order. Here they are `sa` and `alice`, who has never signed in:

```sql
LIST USERS;
```

Returns:

| Username | IsEnabled | CreatedAt | LastLoginAt |
|---|---|---|---|
| ... | ... | ... | ... |
| 'alice' | TRUE | <instant> | NULL |
| ... | ... | ... | ... |

| Column | Type | Meaning |
|---|---|---|
| `Username` | `STRING` | The user's name, in lower case. |
| `IsEnabled` | `BOOL` | Whether the user may sign in. |
| `CreatedAt` | `DATETIME` | When the user was created. |
| `LastLoginAt` | `DATETIME` (nullable) | The user's last sign-in on this server, recorded at most once a minute. A failed attempt never records one, so a probe cannot make a dormant account look active. |

## CREATE ROLE

`CREATE ROLE` defines a role of your own with the permissions you name.

```
CREATE ROLE <role> [WITH (<permission>: { TRUE | FALSE } [, ...])]
```

```sql
CREATE ROLE [Auditor] WITH (READ: TRUE);
CREATE ROLE [BreakGlass] WITH (SOFT_VETO_BYPASS: TRUE);
CREATE ROLE [Monitoring] WITH (SERVER_MONITOR: TRUE);
```

### Rules

- The permission keys are `READ`, `WRITE`, `DDL`, `USERADMIN`, `SOFT_VETO_BYPASS`, `SERVER_MONITOR` and `SERVER_OPERATOR`, written in any case. A key the list leaves out is `FALSE`, and a role created without `WITH` has no permission.
- Each permission stands alone: `WRITE: TRUE` does not give `READ`, so set both when a role needs both.
- A key named twice fails with [`SYNTAX_ERROR`](errors.md#syntax_error), so a typo never overwrites the value before it.
- The built-in role names `Reader`, `Writer`, `Admin` and `Owner` fail with [`RESERVED_NAME`](errors.md#reserved_name), and a name a role has already, compared without regard to case, with [`DUPLICATE_NAME`](errors.md#duplicate_name).
- `[BreakGlass]` above holds only `SoftVetoBypass`: an operator who may override advisory objections and nothing else.
- `[Monitoring]` above holds only `ServerMonitor`, which it gives through a grant without `ON DATABASE` ([roles and permissions](#roles-and-permissions)).
- Only `sa` creates a role with `SERVER_MONITOR` or `SERVER_OPERATOR` set to `TRUE` ([server permissions](#server-permissions)). Both keys set to `FALSE` need only `UserAdmin`.
- A role with `SERVER_MONITOR` or `SERVER_OPERATOR` set fails with [`FORMAT_LEVEL_NOT_RAISED`](errors.md#format_level_not_raised) while the write format ceiling is held at level `1`.

## ALTER ROLE

`ALTER ROLE` changes the permissions of a role of your own.

```
ALTER ROLE <role> WITH (<permission>: { TRUE | FALSE } [, ...])
```

```sql
ALTER ROLE [Auditor] WITH (DDL: TRUE);
```

Every permission the list does not name keeps its value. The list names at least one permission, each once. The role keeps its name and its grants, and sessions that hold it see the change at their next statement. A built-in role fails with [`RESERVED_NAME`](errors.md#reserved_name), and a role that does not exist with [`UNKNOWN_OBJECT`](errors.md#unknown_object).

Only `sa` alters a role that carries `ServerMonitor` or `ServerOperator`, and only `sa` runs an `ALTER ROLE` whose list names `SERVER_MONITOR` or `SERVER_OPERATOR` ([server permissions](#server-permissions)).

A change after which the role carries `ServerMonitor` or `ServerOperator` fails with [`INVALID_GRANT_OPERATION`](errors.md#invalid_grant_operation) while a grant gives the role on a database. Revoke those grants first. While the write format ceiling is held at level `1`, it fails with [`FORMAT_LEVEL_NOT_RAISED`](errors.md#format_level_not_raised). A change that takes either away is accepted at every level.

## DROP ROLE

`DROP ROLE` removes a role of your own and every grant of it.

```
DROP ROLE <role>
```

```sql
DROP ROLE [BreakGlass];
```

A built-in role fails with [`RESERVED_NAME`](errors.md#reserved_name). Only `sa` drops a role that carries `ServerMonitor` or `ServerOperator` ([server permissions](#server-permissions)).

## LIST ROLES

`LIST ROLES` lists every role, built-in or your own, in no defined order. Beside the four built-in roles, it lists `[Auditor]` with the permissions `CREATE ROLE` and `ALTER ROLE` gave it, and `[Monitoring]`, whose server permission it does not show:

```sql
LIST ROLES;
```

Returns:

| Name | Description | IsBuiltIn | Read | Write | Ddl | UserAdmin | SoftVetoBypass |
|---|---|---|---|---|---|---|---|
| ... | ... | ... | ... | ... | ... | ... | ... |
| 'Auditor' | NULL | FALSE | TRUE | FALSE | TRUE | FALSE | FALSE |
| 'Monitoring' | NULL | FALSE | FALSE | FALSE | FALSE | FALSE | FALSE |
| ... | ... | ... | ... | ... | ... | ... | ... |

| Column | Type | Meaning |
|---|---|---|
| `Name` | `STRING` | The role's name. |
| `Description` | `STRING` (nullable) | For a built-in role, the statements its permissions allow. A role of your own has none. |
| `IsBuiltIn` | `BOOL` | Whether the role is one of the four built-in roles. |
| `Read`, `Write`, `Ddl`, `UserAdmin`, `SoftVetoBypass` | `BOOL` | Whether the role holds each permission. |

`LIST ROLES` does not show whether a role carries `ServerMonitor` or `ServerOperator`. `LIST SERVER PERMISSIONS` does. Both read the stored roles, so they always agree.

## LIST SERVER PERMISSIONS

`LIST SERVER PERMISSIONS` lists the roles of your own that carry `ServerMonitor` or `ServerOperator`, one row for each role and each of the two it carries. Here `[Monitoring]` from `CREATE ROLE` above carries one:

```sql
LIST SERVER PERMISSIONS;
```

Returns:

| RoleName | Permission |
|---|---|
| 'Monitoring' | 'ServerMonitor' |

| Column | Type | Meaning |
|---|---|---|
| `RoleName` | `STRING` | The role's name. |
| `Permission` | `STRING` | `ServerMonitor` or `ServerOperator`, as `LIST AUDIT` names it. |

### Rules

- Rows come ordered by the role's name, compared without regard to case, then by the permission.
- A role that carries `ServerOperator` holds `ServerMonitor` too. It has a row for `ServerMonitor` only when `CREATE ROLE` or `ALTER ROLE` set `SERVER_MONITOR`.
- No built-in role carries either, so none has a row. A role that carries neither has none either.
- It needs `UserAdmin` server-wide, as `LIST ROLES` does. Holding `ServerMonitor` or `ServerOperator` does not let a user run it.
- `LIST GRANTS` shows who holds each role. A grant without `ON DATABASE` of a role listed here gives the user its server permissions.

## GRANT

`GRANT` gives a user a role on one database, or on every database of the server.

```
GRANT <role> TO <user> [ON DATABASE <database>]
```

```sql
GRANT [Auditor] TO [alice];
GRANT [Reader] TO [alice] ON DATABASE shop;
```

### Rules

- Without `ON DATABASE` the grant is server-wide and applies to every database, including databases created later.
- `ON DATABASE` takes a database name bare when it is a plain identifier, such as `shop`, or in brackets, which any name allows, such as `[my-shop]`. The statement prints it in brackets.
- `ON DATABASE` must name a database that exists. A name no database holds fails with [`UNKNOWN_OBJECT`](errors.md#unknown_object), so a grant never waits for a database created later under the name. A database dropped while the statement runs fails it the same way, and it never applies to a database that takes the name meanwhile.
- A grant the user holds already changes nothing. `GRANT` answers `AFFECTED 1` for a new grant and `AFFECTED 0` for one the user holds.
- Only `sa` grants a role that carries `ServerMonitor` or `ServerOperator` ([server permissions](#server-permissions)).
- A role that carries `ServerMonitor` or `ServerOperator` is granted only without `ON DATABASE`, since a grant on a database never gives either. With `ON DATABASE` it fails with [`INVALID_GRANT_OPERATION`](errors.md#invalid_grant_operation):

```sql
-- fails with INVALID_GRANT_OPERATION
GRANT [Monitoring] TO [alice] ON DATABASE shop;
```

## REVOKE

`REVOKE` takes a role away from a user, in the scope the statement names.

```
REVOKE <role> FROM <user> [ON DATABASE <database>]
```

```sql
REVOKE [Auditor] FROM [alice];
REVOKE [Reader] FROM [alice] ON DATABASE shop;
```

`REVOKE` removes only the grant of the scope it names, so a server-wide `REVOKE` leaves a grant of the same role on a database in place. It answers `AFFECTED 1`, or `AFFECTED 0` when the user holds no such grant. An unknown user, role or database fails with [`UNKNOWN_OBJECT`](errors.md#unknown_object). Only `sa` revokes a role that carries `ServerMonitor` or `ServerOperator` ([server permissions](#server-permissions)).

## LIST GRANTS

`LIST GRANTS` lists grants: every grant, the grants of one user, or the grants that apply to one database.

```
LIST GRANTS
LIST GRANTS <user>
LIST GRANTS ON DATABASE <database>
```

After the revokes above, `alice` holds one grant that applies to `shop`, and nobody holds a server-wide one:

```sql
LIST GRANTS ON DATABASE [shop];
```

Returns:

| Username | RoleName | DatabaseName | GrantedAt |
|---|---|---|---|
| 'alice' | 'Writer' | 'shop' | <instant> |

| Column | Type | Meaning |
|---|---|---|
| `Username` | `STRING` | The user, as the directory stores the name, in lower case. |
| `RoleName` | `STRING` | The role granted. |
| `DatabaseName` | `STRING` (nullable) | The database's current name, or `NULL` for a server-wide grant. |
| `GrantedAt` | `DATETIME` | When the grant was made. |

### Rules

- Without a scope, it lists every grant of every user, server-wide and on each database.
- `LIST GRANTS <user>` lists the user's grants, and no rows for a user that does not exist.
- `LIST GRANTS ON DATABASE <database>` lists everyone who can act on the database: the grants on it, and every server-wide grant. For a name no database holds, it lists only the server-wide grants.
- Rows come in no defined order.

## LIST AUDIT

`LIST AUDIT` lists the authorization decisions the server recorded, while audit is on. Audit is off by default, so on a server that does not turn it on it returns no rows:

```sql
LIST AUDIT;
```

Returns:

| Timestamp | Username | Statement | Decision | Reason | TargetDatabase |
|---|---|---|---|---|---|

| Column | Type | Meaning |
|---|---|---|
| `Timestamp` | `DATETIME` | When the server decided. |
| `Username` | `STRING` | The user the statement ran as, or `Plugin <identity>` for a `CREATE DATABASE`, `DROP DATABASE` or `REOPEN DATABASE` a server plugin ran, or a sign-in a trusted server plugin vouched for ([`MNEMIC_TRUSTED_SESSION_PLUGINS`](../configuration.md#connections-and-sessions)), which no user name can be, since user names are stored in lower case. The plugin's name is in `Reason`. |
| `Statement` | `STRING` | The statement's text, with each credential masked. |
| `Decision` | `STRING` | `Allow` or `Deny`. |
| `Reason` | `STRING` | The permission decided, such as `UserAdmin denied`, or, for a server plugin's operation, the permission and the plugin, such as `ServerAdmin granted to plugin 'Catalog'`. A server plugin's operation is always allowed, and recorded only when audit records allows. A vouched sign-in names the user and the plugin, such as `Session of user 'alice' vouched for by plugin 'Gateway'`, and is denied, with why, for a user the server does not hold, a disabled one, or one who administers the server where the server does not allow that. Its `Statement` is `IServerContext.ServeSession`. |
| `TargetDatabase` | `STRING` (nullable) | The database the statement ran on, or `NULL` for a server-wide one. |

### Rules

- The server records decisions only while audit is on, which the standalone server's `MNEMIC_AUDIT_MODE` turns on ([audit](../security.md#audit)). `DenialsOnly` records every refusal, and `AllowsAndDenials` adds every statement the server allowed, except a plugin's statement that needs no permission.
- A statement that ran shows in a `LIST AUDIT` run right after it. Its record is missing only when the server could not keep it and `MNEMIC_AUDIT_FAILURE_MODE` is `DropWrite`, which counts the lost record on `/metrics`. `FailOperation` and `Shutdown` refuse the statement rather than run it without its record, and `Shutdown` also quarantines every database with [`AUDIT_FAILSTOP`](errors.md#audit_failstop).
- A plugin's statement that needs no permission keeps no record and is counted on `/metrics` instead, so `FailOperation` runs it while records cannot be kept. A database that `Shutdown` quarantined refuses it, as it refuses every statement but its health read and recovery controls.
- The server deletes rows older than `MNEMIC_AUDIT_RETENTION`, 90 days by default, in an hourly pass.
- Audit on needs an anchor file outside the data volume, its key and a binding id: `MNEMIC_AUDIT_ANCHOR_FILE`, `MNEMIC_AUDIT_ANCHOR_KEY_FILE` and `MNEMIC_AUDIT_BINDING_ID` ([audit settings](../configuration.md#audit)). At each start the server checks the trail against the anchor and refuses a trail that was rolled back or moved ahead of it. A trail that holds rows beside an anchor that holds none refuses the start with [`AUDIT_ANCHOR_MISSING`](errors.md#audit_anchor_missing), since whoever removed the anchor could have rolled the trail back. Put the anchor back, or start once with `MNEMIC_AUDIT_ANCHOR_REPROVISION=true`, which makes a new anchor at the trail's head and records that it did.
- A restore of the server's identity rolls the trail back to its backup, which the anchor accepts and records ([RESTORE SERVER](maintenance.md#restore-server--verify)).
- The trail lives in a hidden collection of the server's own database, which only `LIST AUDIT` reads.

### How credentials are masked

The server masks every credential as `'***'` in the statements it prints: in the audit trail, and in `LIST QUERIES`, `[Mnemic].[ActiveQueries]`, `[Mnemic].[SlowQueries]`, the slow-query log and `[Mnemic].[StatementStats]` ([system collections](system-collections.md)).

- The mask follows the statement's shape rather than its literal, so it covers a password the parser refuses: one unquoted or in brackets, one followed by more words, one after a misspelt `PASSWORD` or a missing `WITH`, and one inside text that [`COMPLETE` or `VALIDATE`](editor-assistance.md) reads.
- Comments before or after the password cannot move it out of the mask.
- A statement that carries a credential but does not parse fails with [`SYNTAX_ERROR`](errors.md#syntax_error) and a withheld message, since the parser's message could quote the credential: `The statement does not parse. Its parser diagnostic is withheld because the statement text carries a credential.`
- A password bound as a parameter is no text to mask: the parameter stays as written.
- A server plugin says which literals of its own statements are credentials, such as a one-time token, and the server masks them in the same places. When a plugin fails to say, the server masks every string and number of the statement.
- The log never holds the text of a statement that does not parse, since a password after a misspelt word looks like any other word. It says where the text fails and the MQL words it begins with. The client that sent it gets the parser's message:

  ```text
  MQL text sent to database 'shop' does not parse: SYNTAX_ERROR at line 1, column 8. It has 41 characters and begins with CREATE.
  ```

## Sign-in

A sign-in that fails, for an unknown user, a wrong password or a disabled user, fails with [`AUTHENTICATION_FAILED`](errors.md#authentication_failed) and the message `Authentication failed.`, so a refusal never tells which. The server spends the same work on each, so its answer's timing does not tell either. A statement the user may not run fails with [`INSUFFICIENT_PRIVILEGE`](errors.md#insufficient_privilege) and the message `Permission denied.`.

The server limits failed sign-ins per client address and per address and user name, and bounds how long a connection may take to sign in ([authentication](../Protocol/connection.md#authentication)). A statement sent before sign-in succeeds fails with [`AUTHENTICATION_REQUIRED`](errors.md#authentication_required).

## Errors

The statements on this page fail with these codes, all of class `User`:

| Code | When it happens |
|---|---|
| [`RESERVED_NAME`](errors.md#reserved_name) | `CREATE USER [sa]`, `ALTER USER [sa] DISABLE` or `DROP USER [sa]`, and `CREATE ROLE`, `ALTER ROLE` or `DROP ROLE` of a built-in role. |
| [`DUPLICATE_NAME`](errors.md#duplicate_name) | `CREATE USER` or `CREATE ROLE` of a name that exists. User names compare in lower case, role names without regard to case. |
| [`UNKNOWN_OBJECT`](errors.md#unknown_object) | `ALTER USER`, `DROP USER`, `ALTER ROLE` or `DROP ROLE` of one that does not exist, `GRANT` or `REVOKE` of an unknown role or user, and `ON DATABASE` naming a database that does not exist or was dropped while the statement ran. |
| [`INSUFFICIENT_PRIVILEGE`](errors.md#insufficient_privilege) | The caller lacks `UserAdmin` at the statement's scope, a user other than `sa` gives, changes or takes away a server permission, or a user other than `sa` changes `sa`'s password. |
| [`INVALID_GRANT_OPERATION`](errors.md#invalid_grant_operation) | `GRANT … ON DATABASE` of a role that carries `ServerMonitor` or `ServerOperator`, or `ALTER ROLE` after which a role with a grant on a database carries one. |
| [`FORMAT_LEVEL_NOT_RAISED`](errors.md#format_level_not_raised) | `CREATE ROLE` or `ALTER ROLE` after which a role carries `ServerMonitor` or `ServerOperator`, while the write format ceiling is held at level `1`. |
| [`UNKNOWN_PARAMETER`](errors.md#unknown_parameter), [`INVALID_VALUE`](errors.md#invalid_value) | A password parameter the caller did not bind, or one that binds no `STRING`. |
| [`SYNTAX_ERROR`](errors.md#syntax_error) | A statement that does not parse, including a permission key named twice. |

`REVOKE` of a grant the user does not hold, and a repeated `GRANT`, succeed with `AFFECTED 0`.

### Details

The statements that change users, roles or grants each commit on their own, and need the engine they run on to accept writes: the bound database's, or the server's own on a server-level connection. A database that its role made read-only or fenced refuses them with [`ENGINE_READ_ONLY`](errors.md#engine_read_only), and one that is draining with [`ENGINE_DRAINING`](errors.md#engine_draining), even inside an open transaction ([engine roles](health.md#read-only-draining-and-fenced-databases)). The `LIST` statements change nothing and run in every role.

## Common mistakes

- **Granting `[Writer]` and expecting migrations to run.** Migrations need `Ddl`, which `[Admin]` and `[Owner]` hold. Grant `[Admin]` to the user that runs migrations and `[Writer]` to the application ([create an application user](../operations.md#create-an-application-user)).
- **Granting before the database exists.** `GRANT … ON DATABASE` of a missing database fails with [`UNKNOWN_OBJECT`](errors.md#unknown_object). Create the database first, and grant again after a drop and re-create.
- **Expecting `DISABLE` to end sessions.** It refuses the user's next sign-in, and a session already signed in fails its next statement with [`INSUFFICIENT_PRIVILEGE`](errors.md#insufficient_privilege), but stays open until it closes.
- **Writing a password into a script.** A literal password is masked in what the server prints, but it is in your script. Bind it as a parameter.

## See also

- [Security](../security.md) — credentials, certificates and audit for an operator
- [Databases](databases.md) — what `DROP DATABASE` does to grants
- [Sessions](connecting.md) — server-level connections and sign-in
- [Errors](errors.md) — every code and what to do
- [Who may run cluster statements](../Clustering/permissions.md) — **Enterprise.** Accounts that watch or run a cluster.
