# Backup and maintenance

Back up and restore a database or the server's identity, check a database's pages, and give back the space deleted rows leave.

These statements act on the database the connection is bound to, except the [server identity](#server-identity) and [write format ceiling](#write-format-ceiling) statements, which act on the server. [Back up and restore](../backup-restore.md) walks an operator through backups and restores on the container image, and [point-in-time recovery](../wal-archiving-pitr.md) through the WAL archive.

```sql
BACKUP TO '/backups/shop.mnemic';
```

The backup is one committed state of the database, written while reads and writes go on.

Each statement needs the permission this table names:

| Statements | Permission |
|---|---|
| `BACKUP`, `ARCHIVE WAL`, `CREATE RESTORE POINT`, `PLAN WAL ARCHIVE RETENTION`, `VERIFY DATABASE`, `DEFRAGMENT`, `SHRINK` and `SET CREATEDBY` | `Ddl`, which `[Admin]` and `[Owner]` hold |
| `RESTORE`, `VERIFY RESTORE`, `APPLY WAL ARCHIVE RETENTION`, `RECLAIM ORPHAN PAGES`, `REOPEN DATABASE`, which promotes a restore, `DISCARD RESTORE` and `DISCARD RESTORE DATABASE`, which withdraw one, the server identity statements `BACKUP SERVER`, `RESTORE SERVER`, `RESTORE DATABASE` and `ALTER SERVER ROTATE CERTIFICATE`, and the write format ceiling statements `ALTER SERVER HOLD FORMAT LEVEL` and `ALTER SERVER RELEASE FORMAT LEVEL` | `ServerAdmin`, which only `sa` holds |
| `SET`, `SHOW` and `RESET` | `Read` |

The permissions are on [users and roles](auth-admin.md#roles-and-per-database-authorization).

The statements that act on the bound database run outside a transaction or a migration, except `SET`, `SHOW` and `RESET`, which also run inside one, and `SET CREATEDBY`, which runs only inside a migration. Inside one the others fail with [`INVALID_TRANSACTION_STATE`](errors.md#invalid_transaction_state), such as `Cannot backup while a transaction is active. COMMIT or ROLLBACK first.`

The [server identity](#server-identity) and [write format ceiling](#write-format-ceiling) statements, `REOPEN DATABASE` and `DISCARD RESTORE DATABASE` act on the server, apart from the session's transaction or migration. An open one neither refuses them nor holds their effect, so a `ROLLBACK` undoes nothing they did.

## BACKUP

`BACKUP` writes a copy of the database, and a manifest that a restore checks the copy against, while the database keeps serving.

```
BACKUP TO '<file>' [REQUIRE PITR]
```

```sql
BACKUP TO '/backups/shop-2026-11-28.mnemic';
```

Returns:

| Destination | SnapshotCommitSequenceNumber | IsPointInTimeRecoveryCapable |
|---|---|---|
| '/backups/shop-2026-11-28.mnemic' | <n> | TRUE |

The examples on this page run on a server that archives every database's WAL ([configure the archive](../wal-archiving-pitr.md#configure-the-archive)), so this backup can start a point-in-time restore. On a server without a WAL archive, such as the quickstart's, `IsPointInTimeRecoveryCapable` is `FALSE`.

Beside the file it writes `<file>.manifest.json`. It returns one row:

| Column | Type | Meaning |
|---|---|---|
| `Destination` | `STRING` | The backup's path. |
| `SnapshotCommitSequenceNumber` | `INT64` | The last commit the backup holds. |
| `IsPointInTimeRecoveryCapable` | `BOOL` | Whether the WAL archive held the backup's cut when the backup was taken, so that a [point-in-time restore](#wal-archiving-and-point-in-time-recovery) can start from it. |

### Rules

- The destination is a path on the server or a `file://` URI, as a string literal. The statement takes no parameter or expression there, so build the path in your program before you send the statement.
- A string literal escapes only `''`, so write a Windows path with single backslashes: `'C:\Backups\shop.mnemic'`. On Windows, a `file://` URI that names a host is a UNC path, so `file://host/share/path` is `\\host\share\path`.
- The directory must exist: a backup never creates it, so a misspelt or unmounted destination cannot fall back to a directory of its own.
- The backup holds every commit up to `SnapshotCommitSequenceNumber` and none after it. Writes go on during the copy and are left out of it.
- `BACKUP` writes the file and its manifest to disk before it answers, as PostgreSQL's `pg_basebackup --sync` does, so a crash right after it loses neither. The manifest takes its name last, once both files are complete.
- Each file is its owner's alone: mode `0600` on Linux and macOS, and on Windows an access list that grants only the account that wrote it and inherits nothing from its directory.
- A server with an archive key, `MNEMIC_ARCHIVE_KEY_FILE`, seals every backup under it ([encrypted backups](../backup-restore.md#encrypted-backups)). A sealed backup reveals nothing without the key, and its manifest stays readable. A restore needs that key, or a previous one the key file still lists, and fails with [`WAL_ARCHIVE_KEY_MISSING`](errors.md#wal_archive_key_missing) without it.
- A backup of a database encrypted at rest is encrypted under its storage key as well ([data at rest](../security.md#data-at-rest)).
- A failed or cancelled backup leaves no file behind, and an earlier backup of the same name stays as it was.

```sql
-- fails with BACKUP_DIRECTORY_NOT_FOUND
BACKUP TO '/no-such-directory/shop.mnemic';
```

### Errors

Nothing is written when a backup is refused.

| Code | When it happens | What to do |
|---|---|---|
| [`BACKUP_DIRECTORY_NOT_FOUND`](errors.md#backup_directory_not_found) | The destination's directory does not exist. The message names it. | Create the directory, mount its volume, or name one that exists. |
| [`BACKUP_DIRECTORY_UNWRITABLE`](errors.md#backup_directory_unwritable) | The directory exists and the server's user cannot write it: `The backup directory '/backups' exists, and the server's user cannot write it. Give that user write access to it, mount it writable, or name a directory it can write.` | Give the server's user write access, as [installation](../installation.md) does for the container's `/backups` volume. |
| [`INVALID_VALUE`](errors.md#invalid_value) | The destination names a directory rather than a file, the database's own file or WAL or an alias of either, or a place inside the WAL archive. On Linux and macOS, a `file://` URI that names a host. | Name a new file outside the database's and the archive's folders. |
| [`OBJECT_NOT_IN_PREREQUISITE_STATE`](errors.md#object_not_in_prerequisite_state) | `REQUIRE PITR` on a database opened without a WAL archive. | Configure the archive ([configure the archive](../wal-archiving-pitr.md#configure-the-archive)). |
| [`WAL_ARCHIVE_BACKUP_NOT_COVERED`](errors.md#wal_archive_backup_not_covered) | `REQUIRE PITR`, and the archive could not prove that it holds the backup's cut. The class is `Transient`. | Restore the archive's health and retry. |
| [`ENGINE_QUARANTINED`](errors.md#engine_quarantined) | A fault quarantines the database ([engine health](health.md)). A copy of a quarantined database could hold a state no commit made. | Clear or recover the fault first. |
| [`COMMIT_APPLY_FAILED_AFTER_MARKER`](errors.md#commit_apply_failed_after_marker) | A commit was recorded but not finished in this process. | Reopen the database, whose recovery finishes it, then back up. |

### Details

- Before the copy starts, the engine waits until every commit up to one point is applied to the pages and no later one is, so the backup describes exactly one commit point. The wait is bounded, and cancelling the statement stops it.
- On a server, the destination's directory is opened once, and the backup is created, checked and published inside that open directory. Swapping a symbolic link, a junction or a writable parent directory after `BACKUP` starts cannot move the file or its cleanup to another place, and an uncertain file identity or permission fails the backup.
- The engine reports each backup on its meter as `mnemic.backup.duration_us`, the time it took, `mnemic.backup.pages_copied` and `mnemic.backup.before_images_saved`, the pages that writes during the backup made it keep aside.

<a id="pitr-capable-backup"></a>

### Point-in-time base backups

`REQUIRE PITR` takes a backup that a [point-in-time restore](#wal-archiving-and-point-in-time-recovery) can start from:

```sql
BACKUP TO '/backups/shop-pitr.mnemic' REQUIRE PITR;
```

Returns:

| Destination | SnapshotCommitSequenceNumber | IsPointInTimeRecoveryCapable |
|---|---|---|
| '/backups/shop-pitr.mnemic' | <n> | TRUE |

It publishes neither the backup nor its manifest until the archive durably holds, and has read back, every commit up to the backup's cut. Commits made during the copy stay available to replay. Without that coverage the statement fails, rather than writing an ordinary backup. A plain `BACKUP` reports in `IsPointInTimeRecoveryCapable` whether its backup can start one.

## RESTORE … VERIFY

`RESTORE … VERIFY` checks a backup against its manifest and stages it to replace the database at its next open.

```
RESTORE FROM '<file>' VERIFY [USING ARCHIVE '<archive>' [ON TIMELINE '<timeline>'] TO <target>]
```

```sql
RESTORE FROM '/backups/shop.mnemic' VERIFY;
```

It answers `Backup verified (<n> pages, <n> bytes) and staged for restore. Reopen the database to apply it (REOPEN DATABASE on a server).` The database keeps serving its current data until it opens again. With `USING ARCHIVE`, the restore also replays the WAL archive up to a target ([RESTORE … USING ARCHIVE](#restore--using-archive)).

A restore runs in two steps:

1. `RESTORE … VERIFY` stages the backup in a private directory beside the database, `.mnemic-restore-staging-*`, and checks it. It copies a backup that is not sealed and checks the copy's exact length and every page's SHA-256 against the manifest. It opens a sealed backup from its source under the archive key the seal names, checks the manifest against those bytes and authenticates the whole file under the key. It then opens a copy of the backup beside the database, as the database's next open will, and builds every index of it from the rows. Only a backup that passes every check is staged as the database's pending restore. The check of a large backup takes about as long as that next open will, and room for a second copy. The database serves on meanwhile, and cancelling the statement ends the check.
2. The database's next open promotes it: [`REOPEN DATABASE`](databases.md#reopening-a-database) on a server, a server restart, or any later open. The open checks a copy of the staged backup again, then removes the old database's WAL before it puts the restored file in place, so the old log can never be replayed over the restored data. Until then, [`DISCARD RESTORE`](#discard-restore) withdraws the staged backup.

[Restore a database](../backup-restore.md#restore-a-database) shows both steps on the container image.

### Rules

- `VERIFY` is required: MQL has no restore that skips the checks. The statement names its backup as `BACKUP` names one.
- The staging directory holds one more copy of the database, so size its volume for it. The statement removes the directory when it ends. One a crash left behind is removed by the next restore or open of a database in that directory.
- On a volume whose file locks cannot prove the old process gone, staging uses a directory named `.mnemic-restore-staging-unleased-*` instead. The statement still removes it on every exit the server survives. One that a killed server left, or whose removal failed, stays until you delete it, once that server has exited.
- It runs while the database is quarantined, since it reads only the backup ([engine health](health.md)).
- A restore staged before the database opens again replaces the restore staged earlier, even a [point-in-time restore](#restore--using-archive). The child timeline the replaced restore published stays in the archive.
- A server with an archive key restores only sealed backups, and refuses one written without a key with [`BACKUP_INVALID`](errors.md#backup_invalid). A server without one refuses a sealed backup with [`WAL_ARCHIVE_PROTECTION_UNSUPPORTED`](errors.md#wal_archive_protection_unsupported) ([restoring a sealed backup](../backup-restore.md#restoring-a-sealed-backup)).

### Database identity

Every database has an id of its own, which keys its page checksums and its encryption and names its folder in a WAL archive. `[Mnemic].[WalArchive]` shows it as `DatabaseId`.

- A restore keeps the backup's id only when it replaces the database the backup was taken of, which the database it restores proves by having that id.
- A restore into another database, such as a [restore drill's](../backup-restore.md#run-a-restore-drill), makes a new database. The restore gives the copy an id of its own before it stages the copy, so the copy archives under that id beside the database the backup was taken of.
- A database whose file is gone proves no id, so a restore into it makes a new database too, since the database the backup was taken of may still hold the backup's id. After `RESTORE SERVER` on a new data directory, the server's own database and every database [`RESTORE DATABASE`](#restore-database--verify) brings back have new ids. The archive keeps the history of the old ids, which a point-in-time restore of an earlier base backup still replays.

### Errors

A refused restore stages nothing and leaves an earlier staged restore as it was.

| Code | When it happens | What to do |
|---|---|---|
| [`BACKUP_NOT_FOUND`](errors.md#backup_not_found) | The backup does not exist. | Name the backup's path on the server. |
| [`BACKUP_INVALID`](errors.md#backup_invalid) | The backup and its manifest are no complete, consistent pair: a missing or malformed manifest, a cut or longer file, a changed page or another page size. Also a backup that does not open as a database, because its pages do not fit together or a row in it is damaged, and one written without a key, on a server with an archive key. | Restore another copy, with its own manifest. |
| [`INVALID_VALUE`](errors.md#invalid_value) | The backup is an identity backup, which `BACKUP SERVER` wrote. | Restore it with [`RESTORE SERVER`](#restore-server--verify). |
| [`WAL_ARCHIVE_KEY_MISSING`](errors.md#wal_archive_key_missing) | The backup is sealed under a key the server's key file does not list. The message names the key. The class is `Validation`. | Add the key to the key file, below the current one. |
| [`WAL_ARCHIVE_PROTECTION_UNSUPPORTED`](errors.md#wal_archive_protection_unsupported) | The backup is sealed, and the server has no archive key, or cannot open its seal. The class is `Validation`. | Start the server with the archive key file. |
| [`WAL_ARCHIVE_AUTHENTICATION_FAILED`](errors.md#wal_archive_authentication_failed) | A byte or the length of a sealed backup is not the one it was sealed with. It quarantines nothing. | Treat the copy as damaged, and restore another. |
| [`STRUCTURAL_STATEMENT_NOT_REPRODUCIBLE`](errors.md#structural_statement_not_reproducible) | A server plugin takes part in each commit of the database, and the restore, with or without `USING ARCHIVE`, would replace the database underneath it. | Restore while no plugin takes part in the database's commits. `VERIFY RESTORE` still checks the backup. |

## Server identity

The server's identity is what every database and session on it shares: its users, roles and grants, its TLS key and so its fingerprint, the catalog of its databases, and its admission and audit state. The server keeps it in a database of its own. Four statements back it up, restore it and give it a new key. Each runs on any connection, a server-level one or one bound to a database, and needs `ServerAdmin`, which only `sa` holds.

```
BACKUP SERVER TO '<file>'
RESTORE SERVER FROM '<file>' VERIFY
RESTORE DATABASE <database> FROM '<file>' VERIFY
ALTER SERVER ROTATE CERTIFICATE
```

## BACKUP SERVER

`BACKUP SERVER` backs up the server's identity while every database keeps serving.

```sql
BACKUP SERVER TO '/backups/server.mnemic';
```

Returns:

| Destination | SnapshotCommitSequenceNumber | IsPointInTimeRecoveryCapable |
|---|---|---|
| '/backups/server.mnemic' | <n> | TRUE |

It takes one committed state of the server's own database with its manifest, as [`BACKUP`](#backup) does, and returns the same one row. `IsPointInTimeRecoveryCapable` is `TRUE` here because the example server archives the WAL, and `FALSE` on a server without a WAL archive.

### Rules

- The file holds the TLS private key and the password hashes, and it is its owner's alone, as every backup is.
- A server with an archive key seals it under that key, so the file reveals neither. A server without one writes it unsealed and logs a warning for each `BACKUP SERVER`, which begins `BACKUP SERVER wrote /backups/server.mnemic unsealed` and names `MNEMIC_ARCHIVE_KEY_FILE`.
- The identity backup holds the catalog's entries, not the databases, so back up each database with `BACKUP` too ([back up the server identity](../backup-restore.md#back-up-the-server-identity)).
- Its manifest marks it as an identity backup, so only `RESTORE SERVER` restores it.
- It carries the [write format ceiling](#write-format-ceiling) and whether the operator holds it.
- It fails as `BACKUP` does for its destination: with [`BACKUP_DIRECTORY_NOT_FOUND`](errors.md#backup_directory_not_found) for a directory that does not exist, with [`BACKUP_DIRECTORY_UNWRITABLE`](errors.md#backup_directory_unwritable), class `User`, for one the server's user cannot write, and with [`INVALID_VALUE`](errors.md#invalid_value). It writes nothing then.

## RESTORE SERVER … VERIFY

`RESTORE SERVER … VERIFY` checks an identity backup and stages it to replace the server's identity at its next start.

```sql
RESTORE SERVER FROM '/backups/server.mnemic' VERIFY;
```

It checks the backup as [`RESTORE … VERIFY`](#restore--verify) checks a database backup, and answers `Server identity backup verified (<n> pages, <n> bytes) and staged for restore.` and says what the restart does. The running server keeps its identity until it restarts.

### Rules

- At the restart, the backed-up users, roles, grants, TLS key and database catalog replace the current ones, and the server presents the backed-up fingerprint again. `sa` signs in with the password the server starts with, `MNEMIC_ROOT_PASSWORD` or `MNEMIC_ROOT_PASSWORD_FILE`.
- The restored catalog lists every database the backup held, each without its file until [`RESTORE DATABASE`](#restore-database--verify) restores it. [Restore a server whose volumes are lost](../backup-restore.md#restore-a-server-whose-volumes-are-lost) runs the whole procedure.
- A sealed backup opens under the archive key that sealed it, the current one or a previous one the key file lists.
- A backup taken while the operator held the [write format ceiling](#write-format-ceiling) holds the server's ceiling once the restore is staged, at the level it is at, since the ceiling never drops. A ceiling above the backup's level is logged as a warning that names `MNEMIC_INITIAL_FORMAT_LEVEL`, with which a new data directory starts at the backup's level ([the write format ceiling](../operations.md#the-write-format-ceiling)).
- While the ceiling is held at level `1`, a backup taken at level `2` is refused before anything is staged. Its user records are in a form 1.0 reads wrongly: 1.0 would reset `sa` to the configured root password. Its role records may carry `ServerMonitor` or `ServerOperator`, which 1.0 refuses as corruption.
- With audit on, the restored audit trail ends at the backup's head, behind the one the anchor holds. The start records the restore in the anchor, naming the backup by its path and its manifest's SHA-256, and the trail goes on from that head ([audit](../security.md#audit)). A server that stops after it promoted the restore and before that record writes the record at its next start.

### Errors

| Code | When it happens |
|---|---|
| [`INVALID_VALUE`](errors.md#invalid_value) | The backup is no identity backup, such as a database's. Nothing is staged. |
| [`BACKUP_INVALID`](errors.md#backup_invalid) | The backup does not verify, or its identity mark is not the one this release writes. |
| [`BACKUP_NOT_FOUND`](errors.md#backup_not_found), [`WAL_ARCHIVE_KEY_MISSING`](errors.md#wal_archive_key_missing), [`WAL_ARCHIVE_PROTECTION_UNSUPPORTED`](errors.md#wal_archive_protection_unsupported) | As for `RESTORE … VERIFY`. |
| [`FORMAT_LEVEL_NOT_RAISED`](errors.md#format_level_not_raised) | The backup's user and role records are in a form above the server's write format ceiling. Nothing is staged. |

## RESTORE DATABASE … VERIFY

`RESTORE DATABASE … VERIFY` stages a backup for a database the server's catalog holds, whether or not the database is open or its file exists.

```
RESTORE DATABASE <database> FROM '<file>' VERIFY
```

```sql
BACKUP TO '/backups/shop.mnemic';
RESTORE DATABASE [shop] FROM '/backups/shop.mnemic' VERIFY;
```

It answers `Backup verified (<n> pages, <n> bytes) and staged for restore of database 'shop'.` and names the `REOPEN DATABASE` that applies it.

### Rules

- The backup is staged under the catalog entry the database has already, so the database keeps every grant on it. It keeps the database's id only when the backup was taken of this database. A backup of another database, or any backup while the database's file is gone, gives it a new one ([database identity](#database-identity)).
- [`REOPEN DATABASE`](databases.md#reopening-a-database), from a server-level connection or one bound to another database, promotes it, as any later open does.
- This is how a database comes back after `RESTORE SERVER` on a new data directory. The restored catalog lists it and its file is missing, and a listed database without its file opens only once a restore is staged for it: until then a connection fails with [`DATABASE_FILE_MISSING`](errors.md#database_file_missing).
- [Restore a database whose file is gone](../backup-restore.md#restore-a-database-whose-file-is-gone) shows it on the container image.

### Errors

A name the catalog does not hold fails with [`UNKNOWN_OBJECT`](errors.md#unknown_object). An identity backup fails with [`INVALID_VALUE`](errors.md#invalid_value) before anything is staged, here and in a database's own `RESTORE … VERIFY`. A database that is open, and that a server plugin takes part in each commit of, refuses the restore under every role with [`STRUCTURAL_CHANGE_REQUIRES_STATEMENT`](errors.md#structural_change_requires_statement), since it would replace the database underneath that plugin. One that is open and fenced, with no such plugin, refuses it with [`ENGINE_READ_ONLY`](errors.md#engine_read_only), or the code its role's plugin gives, also when it becomes fenced while the backup is checked. Either way nothing is staged ([engine roles](health.md#read-only-draining-and-fenced-databases)). Every other refusal is as for `RESTORE … VERIFY`.

## DISCARD RESTORE

`DISCARD RESTORE` withdraws the restore staged for the database's next open, and `DISCARD RESTORE DATABASE` the one staged for a database the server's catalog holds, open or not. It withdraws a restore that a failed open left claimed too, so the database opens as it was.

```
DISCARD RESTORE
DISCARD RESTORE DATABASE <database>
```

```sql
RESTORE DATABASE [shop] FROM '/backups/shop.mnemic' VERIFY;
DISCARD RESTORE DATABASE [shop];
```

Returns:

| RestoreDiscarded |
|---|
| TRUE |

`RestoreDiscarded` is `FALSE` when no restore was staged.

### Rules

- `DISCARD RESTORE` acts on the bound database, outside a transaction or a migration. `DISCARD RESTORE DATABASE` acts on the server, from any connection, including the database's own, since it ends no session. A database that is not open is not opened. Outside a server, `DISCARD RESTORE DATABASE` fails with [`FEATURE_NOT_SUPPORTED`](errors.md#feature_not_supported).
- It withdraws the staged backup and what travels with it, such as a point-in-time restore's target. The database keeps serving as it was, and its next open promotes nothing.
- An open that claimed a restore and failed may already have removed the database's WAL. The withdrawal is then refused, however the database was closed: that open had begun retiring what describes the old file, a database that needs its WAL would not open without it, and one that archives its WAL would go on under a new timeline that no earlier base backup reaches. Open the database again to finish the restore, then stage again what it should hold. A restore staged over the claimed one does not replace it.
- A withdrawal that a crash cut short is finished, never undone, by the database's next open, restore or withdrawal.
- A [point-in-time restore](#restore--using-archive) it withdraws leaves its child timeline in the archive, as a restore staged over it does.
- A database whose file is gone still fails with [`DATABASE_FILE_MISSING`](errors.md#database_file_missing) once its restore is withdrawn.
- A connection, `REOPEN DATABASE`, `DROP DATABASE` or `RESTORE DATABASE` of the same database that arrives during `DISCARD RESTORE DATABASE` waits for it.

### Errors

A refused withdrawal leaves the staged restore as it was.

| Code | When it happens | What to do |
|---|---|---|
| [`UNKNOWN_OBJECT`](errors.md#unknown_object) | The server holds no database of that name. | Check the name with `LIST DATABASE`. |
| [`RESERVED_NAME`](errors.md#reserved_name) | The name is `_master`, the server's own database. | Stage another identity backup with [`RESTORE SERVER`](#restore-server--verify) to replace a staged one. |
| [`DATABASE_DROP_IN_PROGRESS`](errors.md#database_drop_in_progress) | A drop of the same name has not finished. | Retry once the drop has completed. |
| [`OBJECT_NOT_IN_PREREQUISITE_STATE`](errors.md#object_not_in_prerequisite_state) | The open that claimed the restore removed the database's WAL, or the database needs a WAL that is gone. | Run `REOPEN DATABASE` to finish the restore, then stage again what the database should hold. |
| [`STRUCTURAL_STATEMENT_NOT_REPRODUCIBLE`](errors.md#structural_statement_not_reproducible) | A server plugin takes part in each commit of the database, and `DISCARD RESTORE` would withdraw a restore that plugin staged. | The plugin that staged it withdraws it. |
| [`STRUCTURAL_CHANGE_REQUIRES_STATEMENT`](errors.md#structural_change_requires_statement) | The same for `DISCARD RESTORE DATABASE` of an open database. A database that is not open has no such plugin. | The plugin that staged it withdraws it. |
| [`ENGINE_READ_ONLY`](errors.md#engine_read_only) | `DISCARD RESTORE DATABASE` while the server's own database takes no writes, as `RESTORE DATABASE` is refused. | Retry once it takes writes. |
| [`DATABASE_FILE_IN_USE`](errors.md#database_file_in_use) | Another program holds the file of a database the server has not opened. | Stop that program. |
| [`FORMAT_LEVEL_NOT_RAISED`](errors.md#format_level_not_raised) | A restore is staged and the [write format ceiling](#write-format-ceiling) is held at level 1: a release of that level would ignore the withdrawal and install the restore. | Raise the ceiling to level 2 once no earlier release needs the data directory, or, for a restore no open has claimed, stage another restore over it. |
| [`INVALID_TRANSACTION_STATE`](errors.md#invalid_transaction_state) | `DISCARD RESTORE` inside a transaction or a migration: `Cannot discard a restore while a transaction is active. COMMIT or ROLLBACK first.` | End the transaction or migration first. |

## ALTER SERVER ROTATE CERTIFICATE

`ALTER SERVER ROTATE CERTIFICATE` gives the certificate the server made for itself a new key.

On a server that made its own certificate, as it does with the default `MNEMIC_TLS=auto`, the statement returns one row:

| Column | Type | Meaning |
|---|---|---|
| `PreviousFingerprint` | `STRING` (nullable) | The fingerprint of the key it replaced. |
| `Fingerprint` | `STRING` | The fingerprint of the new key, which clients trust the server by from now on. |

The server keeps the new key in its own database and presents it to every new connection. Connections already open keep the certificate they have.

A server without TLS, such as one started with `MNEMIC_TLS=off`, has no certificate to rotate and refuses the statement:

```sql
-- fails with OBJECT_NOT_IN_PREREQUISITE_STATE
ALTER SERVER ROTATE CERTIFICATE;
```

Its message is `Cannot rotate certificate: TLS is not enabled on this server.`

### Rules

- The fingerprint names the key, so every client that trusts the server by its fingerprint needs the new one. The server's automatic renewal keeps the key and so the fingerprint ([certificate fingerprints](../security.md#certificate-fingerprints)).
- A server that presents the operator's certificate, with `MNEMIC_TLS=file`, refuses the statement with [`OBJECT_NOT_IN_PREREQUISITE_STATE`](errors.md#object_not_in_prerequisite_state) as well. Its message says how to replace that certificate: replace the file `MNEMIC_TLS_CERT_FILE` names and restart the server.

## Write format ceiling

The [write format ceiling](../operations.md#the-write-format-ceiling) is the highest [format level](../compatibility.md#format-levels) the server writes. While the operator holds it at a level an earlier release writes, that release can still start on the data directory ([keep going back possible](../upgrade.md#keep-going-back-possible)). Two statements hold and release it. Each runs on any connection, a server-level one or one bound to a database, and needs `ServerAdmin`, which only `sa` holds.

```
ALTER SERVER HOLD FORMAT LEVEL [AT <level>]
ALTER SERVER RELEASE FORMAT LEVEL
```

Each returns one row, the ceiling as the statement leaves it, with the columns of [`[Mnemic].[FormatLevel]`](system-collections.md#mnemicformatlevel) except `DatabaseLevel`.

## ALTER SERVER HOLD FORMAT LEVEL

`ALTER SERVER HOLD FORMAT LEVEL` holds the ceiling where it is, so a later release started on the data directory keeps it there.

```sql
ALTER SERVER HOLD FORMAT LEVEL;
```

`AT <level>` raises the ceiling to that level first, and holds it there.

### Rules

- The data directory records the hold before the statement returns. It lasts across restarts and later releases until `ALTER SERVER RELEASE FORMAT LEVEL`.
- The ceiling never drops. A level below it, or one the release does not write, fails with [`FORMAT_LEVEL_OUT_OF_RANGE`](errors.md#format_level_out_of_range) and changes nothing.
- While a loaded plugin holds the ceiling, `AT` a level above it fails with [`OBJECT_NOT_IN_PREREQUISITE_STATE`](errors.md#object_not_in_prerequisite_state), since the raise would break the plugin's hold. The message names the plugin. A hold at the ceiling's own level is accepted.
- A hold the ceiling already has changes nothing.
- A loaded plugin that needs a higher level may raise the ceiling past the hold, which then holds the raised level. The server logs the raise as `WRITE_FORMAT_CEILING_RAISED`, naming the plugin.

```sql
-- fails with FORMAT_LEVEL_OUT_OF_RANGE
ALTER SERVER HOLD FORMAT LEVEL AT 0;
```

## ALTER SERVER RELEASE FORMAT LEVEL

`ALTER SERVER RELEASE FORMAT LEVEL` ends the operator's hold. Unless a loaded plugin holds the ceiling, the ceiling rises to the release's newest level at once, and to each later release's newest level as it starts.

```sql
ALTER SERVER RELEASE FORMAT LEVEL;
```

### Rules

- The data directory records the release before the statement returns.
- Once the ceiling is above the levels an earlier release writes, that release cannot start on the data directory. Going back to it means restoring the backups taken before the upgrade ([roll back](../upgrade.md#roll-back)).
- A plugin's hold keeps the ceiling where it is, and `HeldBy` names the plugin.
- A ceiling the operator does not hold is left as it is.

## VERIFY DATABASE

`VERIFY DATABASE` checks every allocated page of the database, and compares every index with the rows of its collection, while the database keeps serving.

```sql
VERIFY DATABASE;
```

Returns:

| Status | PagesChecked | CorruptionCount | StartedAtUtc | CompletedAtUtc | ElapsedMicroseconds | IndexesChecked | DamagedIndexes | UnreachedRows | NotCompared |
|---|---|---|---|---|---|---|---|---|---|
| 'Healthy' | <n> | 0 | <instant> | <instant> | <n> | <n> | 0 | 0 | NULL |

| Column | Type | Meaning |
|---|---|---|
| `Status` | `STRING` | `Healthy` when it checked everything and found no damage. `Corrupt` when it found damage. `Incomplete` when it found none and `NotCompared` names what it could not check. |
| `PagesChecked` | `INT64` | The distinct pages it checked, including damaged ones. |
| `CorruptionCount` | `INT64` | The damaged pages it found, and the collections whose pages do not fit together or whose number of rows is wrong. |
| `StartedAtUtc`, `CompletedAtUtc` | `DATETIME` | When it started and finished, in UTC. |
| `ElapsedMicroseconds` | `INT64` | How long it took, in microseconds. |
| `IndexesChecked` | `INT64` | The indexes it compared with the rows of their collections, including those of primary keys. |
| `DamagedIndexes` | `INT64` | The indexes that disagree with the rows. |
| `UnreachedRows` | `INT64` | The rows that are there and that reading the whole collection does not come to. |
| `NotCompared` | `STRING NULLABLE` | What it could not check, with the reason and what to do: a collection, its number of rows, an index that is out of use, a vector index. `NULL` when there is none. |

### Rules

- It checks each page's checksum and what its header says of the page: its identity, its owner, its item count, its free space and the pages it continues on.
- When every page is intact, it reads each row whole, counts the rows, and compares each index with them. An index is damaged when it misses the entry of a row, holds an entry no row has, or holds two rows under one key of a primary key or a `UNIQUE` index. It is damaged too when its pages do not form one index, so a query can pass over a part of it.
- The database keeps serving. [`[Mnemic].[Health]`](health.md#mnemichealth) says what it found and what to do. A collection that is quarantined has that fault there instead: [resume its domain](health.md#alter-engine-resume), and run the statement again. An index that is the older side, on rows that are sound, is dropped and created again ([`VERIFY DATABASE` reports a damaged index](../troubleshooting.md#verify-database-reports-a-damaged-index)). For anything else, repair nothing in place and [save the rows](../troubleshooting.md#save-the-rows-of-a-damaged-collection). A later run that finds the index right clears its row.
- When `UnreachedRows` is not `0`, there are rows that reading the whole collection does not come to ([rows that only an index finds](../troubleshooting.md#verify-database-finds-rows-that-only-an-index-reaches)).
- `COUNT(*)` without a condition answers with a number the database keeps. When the rows are another number, `[Mnemic].[Health]` has [`COLLECTION_ROW_COUNT_WRONG`](errors.md#collection_row_count_wrong). While other sessions keep writing a large collection, its rows cannot be counted, and `NotCompared` says so.
- It checks the pages, rows and indexes of what a plugin derives from other collections, such as a vector index, and cannot tell whether that agrees with them. So a database with a vector index is `Incomplete` at best, and `NotCompared` says why.
- It cannot see that a disk lost writes when the pages are intact as they were before and agree with each other, or when only a seal or the end of a version is lost.
- It reports only what it saw while nothing of the collection changed, so writes, index builds, `DEFRAGMENT` and `SHRINK` beside it are never taken for damage.
- An index that was damaged when the database opened is out of use while the database builds it again in the background. An open transaction or migration of the collection delays that until it has ended. Queries read the rows meanwhile, and nothing keeps the values of a `UNIQUE` index unique. The statement answers `Incomplete` and names the index in `NotCompared`. Run it again later. If the index is still named after a restart, drop it and create it again in a migration.
- A collection that another session's open migration has changed cannot be compared. The statement waits as long as a query does for such a migration to end, once for all collections. After that it answers `Incomplete` and names the collection in `NotCompared`. Commit or abort the migration, and run the statement again. A collection the migration only dropped is compared as any other, since it is there until the commit.
- A migration of another session that begins or commits ends a running `VERIFY DATABASE`, as it ends other statements, with [`STATEMENT_DRAINED`](errors.md#statement_drained) or [`CATALOG_PUBLICATION_RETRY`](errors.md#catalog_publication_retry). Run it again.
- Comparing the indexes reads each collection and each of its indexes once more, and needs at most about 100 MB of memory for it, whatever their size. On the machine it was measured on, a million rows with three indexes took about a second, with the pages in memory, and 12 million rows in 16 GB took half a minute with a cache of 256 MB. It reads without holding commits back. Where many rows changed while it read, it reads again, which made that half minute five to seven beside four sessions that updated without a pause. It looks at the few that are left one by one, and commits to that collection then wait a few milliseconds at a time.
- An index that is still being built serves no query and is left out.
- It does not compare the index behind `CREATEDBY`, nor whether two rows of a temporal collection share a `UNIQUE` key at the same time.
- A damaged page does not stop the scan. Each one is reported in [`[Mnemic].[Health]`](health.md#mnemichealth), which quarantines the part of the database it belongs to.
- It checks the pages that existed when it started, each at most once. A page added later waits for the next pass, and a `SHRINK` running at the same time can lower `PagesChecked`.
- It reads only, and cancelling the statement stops it between pages.

## WAL archiving and point-in-time recovery

A database with a WAL archive can be restored to any commit since a [point-in-time base backup](#point-in-time-base-backups). A database archives its WAL when it opens with an archive: the standalone server's `MNEMIC_WAL_ARCHIVE_URI` gives each database one ([configure the archive](../wal-archiving-pitr.md#configure-the-archive)). [Point-in-time recovery](../wal-archiving-pitr.md) covers monitoring, drills, capturing the last WAL after an incident, and key rotation.

- The built-in archive takes an absolute `file:` URI. A database kept in memory cannot archive.
- The archive takes a cut of the WAL at least once a minute by default, so a healthy archive lags by at most about that.
- A server refuses an archive beside storage encryption, on every host ([limitations](../limitations.md)). Encrypted `BACKUP` and `RESTORE … VERIFY` work without one.
- [`[Mnemic].[WalArchive]`](system-collections.md#mnemicwalarchive) shows the archive's state and coverage.

### ARCHIVE WAL and CREATE RESTORE POINT

`ARCHIVE WAL` makes the archive hold everything committed so far, and `CREATE RESTORE POINT` marks a moment a restore can return to.

```
ARCHIVE WAL
CREATE RESTORE POINT '<label>'
```

```sql
ARCHIVE WAL;
```

Returns:

| DatabaseId | TimelineId | CoveredEndLsn | LastPhysicalCommitCsn | LastPhysicalCommitUtc | CoveredThroughUtc | ProgressGeneration |
|---|---|---|---|---|---|---|
| <uuid> | <uuid> | <hex> | <n> | <instant> | <instant> | <n> |

```sql
CREATE RESTORE POINT 'before-schema-v2';
```

Returns:

| RestorePointId | Label | DatabaseId | TimelineId | EndLsn | DecisionUtc | ProgressGeneration |
|---|---|---|---|---|---|---|
| <uuid> | 'before-schema-v2' | <uuid> | <uuid> | <hex> | <instant> | <n> |

`ARCHIVE WAL` closes the current WAL segment when it holds anything new and waits until the archive holds it. With nothing new, it moves the time the archive covers forward without writing an empty segment. It returns one row:

| Column | Type | Meaning |
|---|---|---|
| `DatabaseId` | `GUID` | The database the archive belongs to. |
| `TimelineId` | `GUID` | The archive timeline the database writes on. |
| `CoveredEndLsn` | `STRING` | Where the WAL the archive now holds ends, as 16 hexadecimal digits. |
| `LastPhysicalCommitCsn` | `INT64` | The commit sequence number of the last commit the archive holds. |
| `LastPhysicalCommitUtc` | `DATETIME` | The time of that commit. |
| `CoveredThroughUtc` | `DATETIME` | The moment up to which the archive holds every commit. |
| `ProgressGeneration` | `INT64` | The generation of the archive's progress record, which each publication to the archive raises. |

`CREATE RESTORE POINT` writes a mark into the WAL, waits until the archive holds it, and returns one row. Labels are for people and may repeat, so a restore names the point by its `RestorePointId`:

| Column | Type | Meaning |
|---|---|---|
| `RestorePointId` | `GUID` | The mark's id, which `TO RESTORE POINT` names. |
| `Label` | `STRING` | The label the statement gave. |
| `DatabaseId`, `TimelineId` | `GUID` | The database and the archive timeline the mark is on. |
| `EndLsn` | `STRING` | Where the mark ends in the WAL, as 16 hexadecimal digits. |
| `DecisionUtc` | `DATETIME` | The database's time when it wrote the mark. |
| `ProgressGeneration` | `INT64` | The generation of the archive's progress record that holds the mark. |

### RESTORE … USING ARCHIVE

`RESTORE … USING ARCHIVE` replays the archive onto a point-in-time base backup up to a target, and stages the result as the database's pending restore.

```
RESTORE FROM '<file>' VERIFY
USING ARCHIVE '<archive>'
[ON TIMELINE '<timeline>']
TO { LATEST | CSN <n> | TIMESTAMP '<instant>' | RESTORE POINT '<restore point>' }
```

```sql
RESTORE FROM '/backups/shop-pitr.mnemic' VERIFY
USING ARCHIVE 'file:///archives/shop'
TO LATEST;
```

| Target | Replays up to |
|---|---|
| `TO LATEST` | The last commit the archive has proved it holds, never a WAL tail that only the database's own disk holds. |
| `TO CSN <n>` | The commit with that commit sequence number, exactly. A commit applied inside a commit group is not a target on its own: recover to the group's last commit, or to the commit before its first. |
| `TO TIMESTAMP '<instant>'` | The last commit at or before the instant, which must carry its UTC offset, such as `'2026-08-22T14:30:00+00:00'`. |
| `TO RESTORE POINT '<restore point>'` | The mark whose id `CREATE RESTORE POINT` returned. |

A backup names the timeline it was taken on. When a later restore forked the history, name the branch to follow with `ON TIMELINE`: the engine never chooses among sibling timelines. The restore replays into private staging, checks the result, publishes a child timeline, and only then stages the pending restore. The database keeps serving its current data until its next open, which `REOPEN DATABASE` runs on a server, and that open needs the archive the restore published the child timeline in.

A base backup of another database restores as a new database. The restore replays that database's archive and publishes nothing in it, the copy takes an id of its own, and it archives under that id from its first open ([restore a moment into another database](../wal-archiving-pitr.md#restore-a-moment-into-another-database)).

### VERIFY RESTORE

`VERIFY RESTORE` checks a point-in-time restore before you need it, without changing anything.

```
VERIFY RESTORE FROM '<file>'
USING ARCHIVE '<archive>'
[ON TIMELINE '<timeline>']
TO <target> [REPLAY]
```

```sql
VERIFY RESTORE FROM '/backups/shop-pitr.mnemic'
USING ARCHIVE 'file:///archives/shop'
TO LATEST;

VERIFY RESTORE FROM '/backups/shop-pitr.mnemic'
USING ARCHIVE 'file:///archives/shop'
TO LATEST REPLAY;
```

Without `REPLAY`, it works out the timelines to follow, the exact target, the keys the archive needs, the bytes to read and the workspace to set aside. With `REPLAY`, it rehearses the whole restore: it copies the base into private staging, replays and checks the result, reports how long each phase took, and removes the staging without publishing a child timeline or a pending restore. Use the first before an incident and the second for a scheduled restore drill ([run restore drills](../wal-archiving-pitr.md#run-restore-drills)).

A preflight, a rehearsal and a point-in-time restore each return one row:

| Column | Type | Meaning |
|---|---|---|
| `Mode` | `STRING` | `Preflight`, `Rehearsal` or `Restore`: the form that ran. |
| `DatabaseId` | `GUID` | The database the base backup and the archive belong to. |
| `Lineage` | `ARRAY STRING` | The timelines replay follows, from the base backup's to the target's. |
| `BaseWalEndLsn` | `STRING` | The base backup's WAL end, as 16 hexadecimal digits. |
| `TargetWalEndLsn` | `STRING` | The WAL end of the target, as 16 hexadecimal digits. |
| `TargetCommitSequenceNumber` | `INT64` | The commit sequence number of the last commit replay includes. |
| `TargetCommitUtc` | `DATETIME` | The time of the target's commit. |
| `ProvenCoveredEndLsn` | `STRING` | Where the archive's proven coverage of the target timeline ends, as 16 hexadecimal digits. |
| `BytesToRead` | `INT64` | The archive bytes read up to the target. |
| `EstimatedWorkspaceBytes` | `INT64` | The most scratch space replay needs at once. |
| `RequiredKeyIds` | `ARRAY STRING` | The ids of the keys the archive's protection needs. |
| `ProtectionMode` | `STRING` | `IntegrityOnly` or `AuthenticatedEncryption`. |
| `ProtectionAlgorithm` | `STRING` | The archive's protection algorithm. |
| `SpilledTransactionCount` | `INT32` | The transactions larger than replay's memory budget, which it spills to a private file. |
| `PeakTransactionMemoryBytes` | `INT32` | The largest transaction replay holds in memory. |
| `ChildTimelineId` | `GUID` | The child timeline a restore published, and `NULL` for the other forms and for a restore of another database's base, which publishes none. |
| `OperationId` | `GUID` | The rehearsal's id, and `NULL` for the other forms. |
| `ReplayedTransactions` | `INT64` | The committed transactions replayed. |
| `ReplayedRecords` | `INT64` | The WAL records replayed. Each is counted once in one of the next four columns, which sum to it. |
| `AppliedRecords` | `INT64` | Records replay wrote to the pages they change. |
| `SkippedByPageLsn` | `INT64` | Records every page of which already held the change. |
| `SkippedByIncarnation` | `INT64` | Records that a later reuse of a page they change made stale. |
| `LeftOutRecords` | `INT64` | Records replay wrote nothing for: an index change that a later full image of its page replaces, or one that cannot be replayed up to its next full image, whose index the restored database rebuilds. |
| `ReplayedBytes` | `INT64` | The bytes of the replayed records. |
| `StagingDurationMicroseconds`, `ManifestVerificationDurationMicroseconds`, `ReplayDurationMicroseconds`, `ValidationDurationMicroseconds`, `TotalDurationMicroseconds` | `INT64` | How long each phase of a rehearsal took, and `NULL` for the other forms. |

A preflight replays nothing and reports zero in every replay count. A rehearsal and a restore of the same base, archive and target replay the same records.

### Errors

`ARCHIVE WAL`, `CREATE RESTORE POINT`, `RESTORE … USING ARCHIVE` and `VERIFY RESTORE` publish nothing when they fail.

| Code | When it happens | What to do |
|---|---|---|
| [`OBJECT_NOT_IN_PREREQUISITE_STATE`](errors.md#object_not_in_prerequisite_state) | The database opened without a WAL archive, or a publishing restore names another archive than the database's own. The base backup cannot start a point-in-time restore, as a backup whose `IsPointInTimeRecoveryCapable` was `FALSE` cannot. The target lies before the base backup, beyond the archive's proven coverage, or below a recovery floor that [retention](#wal-archive-retention) set. | Name the database's own archive and a base and target it covers. Use `VERIFY RESTORE` to check another archive. |
| [`WAL_ARCHIVE_TIMELINE_NOT_FOUND`](errors.md#wal_archive_timeline_not_found) | The archive location holds no timeline the backup replays from: the archive was moved, or the statement names another archive's location. The message names the archive, the database and the timeline. | Name the location that holds the timeline. |
| [`BACKUP_INVALID`](errors.md#backup_invalid) | A point-in-time base whose manifest lacks its archive anchor, its database identity or its protection record, or one that does not verify. | Take a new `REQUIRE PITR` backup. |
| [`WAL_ARCHIVE_KEY_MISSING`](errors.md#wal_archive_key_missing) | A key the archive's history or the sealed base needs is not in the key file. The class is `Validation`. | Add the key to the key file. |
| [`WAL_ARCHIVE_PROTECTION_UNSUPPORTED`](errors.md#wal_archive_protection_unsupported) | The engine cannot verify the protection the archive or the base records, or refuses it as weaker than it requires, such as integrity-only history on a server with an archive key. The class is `Validation`. | Configure the archive key the archive was written with. |
| [`WAL_ARCHIVE_DAMAGED`](errors.md#wal_archive_damaged) | An object of the archive does not parse, its digest or the segments' hash chain does not verify, or it contradicts the objects it is bound to. It quarantines nothing: the statement fails and the database keeps serving. | Recover the archive from an independent copy, or take a new `REQUIRE PITR` base. |
| [`WAL_ARCHIVE_AUTHENTICATION_FAILED`](errors.md#wal_archive_authentication_failed), [`WAL_ARCHIVE_METADATA_AUTHENTICATION_FAILED`](errors.md#wal_archive_metadata_authentication_failed) | A protected archive object or the base fails authentication. It quarantines nothing. | Treat the object as tampered with, and recover it from an independent copy. |
| [`STRUCTURAL_STATEMENT_NOT_REPRODUCIBLE`](errors.md#structural_statement_not_reproducible) | A server plugin takes part in each commit of the database, and `RESTORE … USING ARCHIVE` would replace the database underneath it. `VERIFY RESTORE` stays allowed. | Restore while no plugin takes part in the database's commits. |

### WAL archive retention

`PLAN WAL ARCHIVE RETENTION` works out which archive history your backups still need, and `APPLY WAL ARCHIVE RETENTION` deletes the rest once you reviewed the plan.

```
PLAN WAL ARCHIVE RETENTION KEEP BACKUPS { '<backup>' [, ...] | IN '<directory>' } [KEEP TIMELINES ('<timeline>' [, ...])]
APPLY WAL ARCHIVE RETENTION '<plan sha256>' KEEP BACKUPS { '<backup>' [, ...] | IN '<directory>' } [KEEP TIMELINES ('<timeline>' [, ...])]
```

```sql
PLAN WAL ARCHIVE RETENTION KEEP BACKUPS IN '/backups';
```

Returns:

| PlanSha256 | CanApply | Blockers | Backups | TimelineId | FloorGeneration | FirstRequiredSegment | EarliestAcceptedBaseLsn | ReleaseFirstSegment | ReleaseLastSegment |
|---|---|---|---|---|---|---|---|---|---|
| <hex> | TRUE | [] | ['/backups/shop-2026-11-28.mnemic', '/backups/shop-pitr.mnemic', '/backups/shop.mnemic'] | <uuid> | <n> | <n> | <hex> | <n> | <n> |

This plan keeps every backup of this database in `/backups` that can start a point-in-time restore, as every `REQUIRE PITR` backup can. It passes over the other backups there, which need none of the archive, and fails with [`BACKUP_INVALID`](errors.md#backup_invalid) on one that does not verify. To keep backups one by one, name each as `BACKUP` and `RESTORE` name one, such as `KEEP BACKUPS '/backups/shop-2026-08-22.mnemic', '/backups/shop-2026-09-22.mnemic'`. Every path is the server's own. Add `KEEP TIMELINES ('<timeline>' [, ...])` to keep a timeline a point-in-time restore created too, with the history its descendants need. A backup or timeline the plan leaves out is given up.

`PLAN WAL ARCHIVE RETENTION` changes nothing. It returns one row for each archive timeline the plan sets a recovery floor on, or one row with `NULL` timeline columns when it sets none:

| Column | Type | Meaning |
|---|---|---|
| `PlanSha256` | `STRING` | The plan's digest, as 64 lower-case hexadecimal digits, which `APPLY` names it by. |
| `CanApply` | `BOOL` | Whether the plan has no blockers. |
| `Blockers` | `ARRAY STRING` | Why the plan cannot be applied, such as a kept backup below a floor an earlier plan set. |
| `Backups` | `ARRAY STRING` | The backups the plan keeps. |
| `TimelineId` | `GUID` | The archive timeline this row's floor is on. |
| `FloorGeneration` | `INT64` | The generation of the recovery floor the plan publishes there. |
| `FirstRequiredSegment` | `INT64` | The first archived segment the floor requires. Every later one is kept too. |
| `EarliestAcceptedBaseLsn` | `STRING` | The earliest base backup WAL end the floor accepts, as 16 hexadecimal digits. |
| `ReleaseFirstSegment`, `ReleaseLastSegment` | `INT64` | The archived segments below the floor that the plan releases, and `NULL` when it releases none. |

Apply the plan you reviewed by its `PlanSha256`, with the same `KEEP` clauses: `APPLY WAL ARCHIVE RETENTION '<PlanSha256>' KEEP BACKUPS IN '/backups'`. `APPLY` plans again from its `KEEP` clauses and applies that plan only when its digest is the one you name. Archiving may go on between the two statements, since new segments land above every floor the plan sets. When anything the plan decided has changed since, such as a floor, a kept backup or a timeline, `APPLY` changes nothing and fails, as it does for a digest that no plan of the archive has:

```sql
-- fails with WAL_ARCHIVE_RETENTION_PLAN_STALE
APPLY WAL ARCHIVE RETENTION '5d41402abc4b2a76b9719d911017c592ae7b5d41402abc4b2a76b9719d911017'
KEEP BACKUPS IN '/backups';
```

Plan again and review the new plan.

`APPLY` publishes every floor of the plan and makes it durable before it deletes anything, then deletes each released range in ascending order. If the server stops part way, run the same `APPLY` again: it finds the floors the plan already published, on every timeline, publishes the rest and deletes what is left. A backup below the new floor cannot start a restore: `VERIFY RESTORE` from it fails with [`OBJECT_NOT_IN_PREREQUISITE_STATE`](errors.md#object_not_in_prerequisite_state). `APPLY` returns one row for each timeline the plan sets a floor on:

| Column | Type | Meaning |
|---|---|---|
| `PlanSha256` | `STRING` | The digest of the applied plan. |
| `TimelineId` | `GUID` | The archive timeline this row's floor is on. |
| `FloorGeneration` | `INT64` | The generation of the floor the archive now holds there. |
| `FirstRequiredSegment` | `INT64` | The first archived segment the floor requires. |
| `ReleaseFirstSegment`, `ReleaseLastSegment` | `INT64` | The released range below the floor, and `NULL` when the plan released none. |
| `Deleted` | `BOOL` | `TRUE` when the released range was deleted, and `FALSE` when the archive cannot delete, as a write-once or object-locked store cannot, which leaves the range to the store's own lifecycle. `NULL` when the plan released none. `FencedImmutableDeleteSupported` in [`[Mnemic].[WalArchive]`](system-collections.md#mnemicwalarchive) says which the archive does. |

[Advance retention safely](../wal-archiving-pitr.md#advance-retention-safely) walks through a retention cycle.

| Code | When it happens |
|---|---|
| [`WAL_ARCHIVE_RETENTION_PLAN_STALE`](errors.md#wal_archive_retention_plan_stale) | `APPLY` names a digest that no plan of the archive has now. Plan again. |
| [`OBJECT_NOT_IN_PREREQUISITE_STATE`](errors.md#object_not_in_prerequisite_state) | The database opened without a WAL archive, a named backup is another database's or cannot start a point-in-time restore, or `APPLY` names a plan with blockers. |
| [`BACKUP_NOT_FOUND`](errors.md#backup_not_found) | A kept backup or backup directory does not exist, or a manifest in a kept directory has lost its backup. |
| [`BACKUP_INVALID`](errors.md#backup_invalid) | A kept backup has no manifest, or does not verify. |
| [`WAL_ARCHIVE_TIMELINE_NOT_FOUND`](errors.md#wal_archive_timeline_not_found) | A kept timeline is not in the archive. |

## DEFRAGMENT

`DEFRAGMENT` gives back the space that `DELETE` and `UPDATE` leave in every collection, while the database keeps serving.

```sql
DEFRAGMENT;
SHRINK;
```

It answers `Defragmentation complete.` When [other sessions kept it out](#what-an-incomplete-answer-means) of a collection, it answers `Defragmentation incomplete.` instead and names what it left. Follow it with [`SHRINK`](#shrink) to return the freed pages to the file system.

### Rules

- It moves the live rows off pages that hold deleted ones, in small units, and follows its own moves until none of the space it found at its start is left. On a database without concurrent writes, it leaves no reclaimable space behind.
- It takes no lock on the whole database: queries and writes run beside it, and indexes stay in use.
- Space that writes leave while it runs waits for the next `DEFRAGMENT` or `DEFRAGMENT INCREMENTAL`, so a steady stream of writes cannot keep it running.
- Where sessions write a collection without a pause, it takes turns with them: it waits for the writes in flight, moves a page, and then leaves the collection alone for nine times as long as that took. It can then run for much longer than on a quiet database.
- A migration that begins while it runs ends it: it answers [`STATEMENT_DRAINED`](errors.md#statement_drained), as other running statements do. What it moved stays moved, so run it again.
- An open transaction that has deleted or updated a row keeps the pages of that collection in place. `DEFRAGMENT` waits for it for at most the lock timeout, 30 seconds by default, then goes on with the other collections and says in its answer what it left.
- A crash during `DEFRAGMENT` leaves a consistent database, and the next `DEFRAGMENT` goes on where it stopped. No repair is needed.
- It always works on every collection. To work on one, use `DEFRAGMENT INCREMENTAL`.

### What an incomplete answer means

`DEFRAGMENT`, `DEFRAGMENT INCREMENTAL` and `SHRINK` wait for other sessions for at most the lock timeout for each collection. Where that was not enough, they leave the collection's pages in place, go on with the others and name it in their answer:

```
Defragmentation incomplete. Pages left in [Shop].[Orders] (120 page(s)), because open transactions, writes or reads kept it out. Run it again once they have ended.
```

- The number is how many pages with deleted rows it had still to work on in that collection. It is left out where the statement does not count them, as `SHRINK` never does.
- A collection that another session's open migration dropped is named without a number, and the statement does not wait for that migration.
- The pages it moved stay moved, in that collection too. Nothing is lost, and running the statement again goes on from there.
- An answer names at most 10 collections and says how many more there are.
- When every commit of the database is refused, as while [WAL archiving](#wal-archiving-and-point-in-time-recovery) is too far behind, the statement fails with that error instead.

### DEFRAGMENT INCREMENTAL

`DEFRAGMENT INCREMENTAL` runs one bounded pass of the same work, over every collection or one, to run in the background or with a cap.

```
DEFRAGMENT INCREMENTAL [<collection>] [BUDGET <n>]
```

```sql
DEFRAGMENT INCREMENTAL;
DEFRAGMENT INCREMENTAL [Shop].[Orders];
DEFRAGMENT INCREMENTAL BUDGET 100;
DEFRAGMENT INCREMENTAL [Shop].[Orders] BUDGET 5;
```

It answers `Incremental defragmentation complete. <n> page(s) compacted.`, or [`incomplete`](#what-an-incomplete-answer-means) with the same count and what it left. One pass does two jobs:

- **Space.** In every collection, it moves the live rows off interior pages that hold mostly deleted ones, frees those pages, and frees pages at a collection's head and tail that hold only deleted rows.
- **Versions.** In a temporal collection, it moves the scattered versions of one key onto pages next to each other, so reading a document's history with `AS OF` or `IN BETWEEN` reads fewer pages. Every version and every `AS OF` answer stays as it was. Histories already packed as tightly as appending allows are left alone.

`BUDGET <n>` caps the pages the pass compacts. A collection name is matched without regard to case, and a name the database does not hold fails with [`COLLECTION_NOT_FOUND`](errors.md#collection_not_found), never with an empty success. The pages it frees go back to the database's free pages, and `SHRINK` returns those at the end of the file.

## SHRINK

`SHRINK` makes the database's file smaller by returning free pages at its end to the file system.

```sql
SHRINK;
```

It answers `Shrink complete.`, or [`Shrink incomplete.`](#what-an-incomplete-answer-means) with the collections whose pages it left in place.

### Rules

- It first moves the collections' data pages that sit above a free page down into the free pages, lowest first, with the overflow pages of each row it moves, then cuts the free pages at the end of the file away.
- It returns only the free pages above the highest page it cannot move. These pages stay in place: index pages, the catalog's pages, the pages that track free space, a collection's last data page, and an overflow page whose row sits below every free page. A free page below one of them stays in the file, and later writes use it.
- Rebuilding a secondary index after `DEFRAGMENT`, by `DROP INDEX` and `CREATE INDEX` in a migration, writes the new index into the lowest free pages and frees the old one, after which `SHRINK` can return more.
- It returns only pages that no running read or write still uses, and it leaves a data page that a running write holds where it is. A page a read or a write holds waits for a later `SHRINK`.
- It waits for an open transaction that has deleted or updated a row for at most the lock timeout for each collection, 30 seconds by default, and otherwise leaves the pages of that collection where they are. It does not fail for it, and names the collection in its answer.
- A migration of another session that begins or commits while it runs ends it, as it ends other statements, with [`STATEMENT_DRAINED`](errors.md#statement_drained) or [`CATALOG_PUBLICATION_RETRY`](errors.md#catalog_publication_retry). What it moved stays moved, so run it again.

## RECLAIM ORPHAN PAGES

`RECLAIM ORPHAN PAGES` asks the database's next open to find pages that nothing uses and free them.

```sql
RECLAIM ORPHAN PAGES;
```

It answers `Orphan-page reclamation requested. Reopen the database to run it (REOPEN DATABASE on a server).`

### Rules

- An unclean shutdown can leave pages allocated that no collection, index or catalog structure reaches, when recovery cannot prove a page free. Such pages are orphans.
- The statement writes a request beside the database file, `<file>.reclaim-orphans`, and returns. The repair runs at the next open, such as the one [`REOPEN DATABASE`](databases.md#reopening-a-database) runs, after recovery and before the database runs any statement or background work, since only then is nothing else allocating.
- The repair walks every structure of the database and frees each allocated page none of them reaches. The server log reports how many pages it freed. A defect anywhere in those structures stops the repair before it changes a page, and so do rows that only a primary key finds, which [releases 1.0.0 and 1.0.1 could leave](../troubleshooting.md#a-query-that-reads-a-whole-collection-misses-rows-on-100-or-101). The statement answers the same then, and only the log says why no page was freed.
- A crash can also leave a page listed as free that is not. The repair reads every page on the list, and takes one like that off it before the walk. Without the repair, a write that meets such a page keeps it and uses the next free one, and the server log names the first.
- The pages of a [staged build's](indexes.md#staged-builds) index that an open could not load, which only a damaged file leaves, are orphans too. The build itself starts again.
- A database that opens quarantined, or whose deferred page frees or WAL cannot be settled first, keeps the request for a later open.
- Run `SHRINK` afterwards to return the freed space to the file system.
- A database kept in memory has no next open and fails with [`FEATURE_NOT_SUPPORTED`](errors.md#feature_not_supported). `DROP DATABASE` removes a pending request.

## SET, SHOW and RESET

<a id="set-and-show"></a>
<a id="session-parameters--set--show"></a>

`SET` changes a setting for the current connection only, `SHOW` reads the value in force, and `RESET` takes back the connection's change, as PostgreSQL's `SET`, `SHOW` and `RESET` do. A setting is one of the engine's, such as `slow_query_threshold`, or one a plugin adds, whose name has a dot ([plugin parameters](#plugin-parameters)).

```
SET <parameter> { = | TO } { '<value>' | <n> | NONE | DEFAULT }
SHOW <parameter>
SHOW ALL
RESET <parameter>
RESET ALL

<parameter> ::= <name> | <namespace>.<name>
```

```sql
SET slow_query_threshold = '250ms';
SHOW slow_query_threshold;
```

Returns:

| Name | Value | Source | Description |
|---|---|---|---|
| 'slow_query_threshold' | '250ms' | 'session' | 'Per-session slow-query log threshold; overrides the current engine default. A non-negative duration (''0ms'', ''30s'', ''500ms'', ''2m'') or a bare integer (seconds); zero observes every statement and NONE disables observation for the session.' |

The connection keeps the setting until it closes, sets it again or resets it, and a new connection starts at the values it gives when it opens, or else the database's defaults. `SHOW` returns one row for the parameter, with four `STRING` columns: `Name`, the value in force as `Value`, `Source` and `Description`. `Source` is `session` for a setting the connection changed, `connect` for one it gave when it opened and did not change since, `plugin-default` for a plugin's setting the connection did neither for, and `engine-default` otherwise. `SHOW ALL` lists every setting `SET` can change, ordered by name.

| Parameter | Values | What it does |
|---|---|---|
| `read_past_damage` | `'ON'` or `'OFF'` | With `'ON'`, a query of a collection returns every row that can still be read, from every page the file has for the collection, and passes over what it cannot read, where it would fail otherwise. Each row comes in the newest state the file has. It is for [saving the rows of a damaged collection](../troubleshooting.md#save-the-rows-of-a-damaged-collection), which says how to tell a row that is older than it should be, or deleted. When other sessions write the collection meanwhile, it ends with [`READ_PAST_DAMAGE_WRITES`](errors.md#read_past_damage_writes). See the rules below. |
| `slow_query_threshold` | A duration such as `'500ms'`, `'30s'` or `'2m'`, a whole number of seconds, or `NONE` | Records every statement of this connection that runs longer than the threshold as a slow query ([slow queries](health.md#alter-engine-set-slowquery)). `0` records every statement, `NONE` records none, and `DEFAULT` goes back to the database's default. |

Rules for `read_past_damage`:

- `SET read_past_damage = 'ON'` needs the `Ddl` permission, as `VERIFY DATABASE` does, since a row that was deleted can come back. A server that keeps an audit trail of every statement has it there ([audit](../security.md#audit)). A connection string cannot give it: a required `set.read_past_damage` fails with [`OBJECT_NOT_IN_PREREQUISITE_STATE`](errors.md#object_not_in_prerequisite_state).
- The connection only reads until it is `'OFF'` again. A statement that writes, `BEGIN TRANSACTION` and `BEGIN MIGRATION` fail with [`READ_PAST_DAMAGE_ACTIVE`](errors.md#read_past_damage_active), so nothing that is older or was deleted gets into a view or another collection. A query in a transaction or a migration that is open already fails the same way.
- It opens no collection that a query without it does not.
- A collection in a `JOIN` is read as always.
- Of a temporal collection it returns the current versions, those of `AS OF`, or every one of `IN BETWEEN`. `LAST PER` fails with [`READ_PAST_DAMAGE_ACTIVE`](errors.md#read_past_damage_active).

After `DEFAULT`, the setting is the database's default again. On the standalone server that default records no statement until [`ALTER ENGINE SET SLOWQUERY`](health.md#alter-engine-set-slowquery) sets a threshold:

```sql
SET slow_query_threshold TO 30;
SET slow_query_threshold = NONE;
SET slow_query_threshold = DEFAULT;
SHOW ALL;
```

Returns:

| Name | Value | Source | Description |
|---|---|---|---|
| 'read_past_damage' | 'OFF' | 'engine-default' | 'Whether a query of a damaged collection returns every row that can still be read, from every page the file has for the collection, instead of failing at what it cannot read. ON or OFF.' |
| 'slow_query_threshold' | 'NONE' | 'engine-default' | 'Per-session slow-query log threshold; overrides the current engine default. A non-negative duration (''0ms'', ''30s'', ''500ms'', ''2m'') or a bare integer (seconds); zero observes every statement and NONE disables observation for the session.' |

`RESET <parameter>` does what `SET <parameter> = DEFAULT` does, and `RESET ALL` does it for every setting the connection changed. Both go back to the value the connection gave when it opened, if it gave one:

```sql
SET slow_query_threshold = '2s';
RESET ALL;
SHOW slow_query_threshold;
```

Returns:

| Name | Value | Source | Description |
|---|---|---|---|
| 'slow_query_threshold' | 'NONE' | 'engine-default' | 'Per-session slow-query log threshold; overrides the current engine default. A non-negative duration (''0ms'', ''30s'', ''500ms'', ''2m'') or a bare integer (seconds); zero observes every statement and NONE disables observation for the session.' |

### Rules

- A string value escapes a quote by doubling it, as every MQL string does: `'it''s'`.
- A parameter `SET`, `SHOW` or `RESET` does not know fails with [`UNKNOWN_OBJECT`](errors.md#unknown_object), whose message names that parameter alone, and a value `SET` does not take with [`INVALID_VALUE`](errors.md#invalid_value). `SHOW ALL` lists the parameters there are.
- `SET STATEMENT TIMEOUT` has a syntax of its own and is no parameter of this list ([timeouts and cancellation](cancellation.md#set-statement-timeout)). A name with a dot is always a parameter, so `SET statement.timeout` names a plugin's parameter, and neither `SHOW all.mode` nor `RESET all.mode` acts on every setting.
- A connection bound to no database has the settings of the server's own database: its plugins' settings and the engine's. Any signed-in user may run `SET`, `SHOW` and `RESET` there, whatever the user's grants, since they act only on the user's own connection ([server-level connections](connecting.md#server-level-connections)). `SHOW ALL` there lists the plugins' settings only to a user who may run `LIST PLUGINS` there, which needs `Read` on every database, and the engine's alone to any other. On a connection bound to a database, they need `Read` on it.
- A connection can give settings when it opens, which a client takes as session parameters. Each is checked as `SET` checks it. A setting the database lacks, or a value it does not take, refuses the connection, unless the client marked the setting optional, which skips it ([ConnectWithSessionParameters](../Protocol/connection.md#connectwithsessionparameters)). On a database that `LIST DATABASE` does not name to the user, the server reads none of them, and the connection opens as one that gave none.
- A connection's slow-query threshold sends its slow statements to the server's log even when the database's default records none. They reach `[Mnemic].[SlowQueries]` only while the database keeps a slow-query history ([slow queries](health.md#alter-engine-set-slowquery)).

### Plugin parameters

A plugin loaded on the database can add settings of its own. Each has a name in two parts, `<namespace>.<name>`, such as `myplugin.detail`. The namespace belongs to one plugin, and no other plugin of the database may use it. `SET`, `SHOW`, `SHOW ALL` and `RESET` treat these settings as the engine's own:

- A name can be written in any case, and `SHOW` reports it as the plugin wrote it. Either part may be a word MQL reserves, such as `limit`.
- The plugin checks each value. A value it does not take fails with [`INVALID_VALUE`](errors.md#invalid_value), whose message gives the plugin's reason. If the plugin fails while it checks the value, the statement fails with [`SESSION_PARAMETER_PLUGIN_FAILED`](errors.md#session_parameter_plugin_failed), and the setting keeps its value.
- Until the connection sets it, the setting has the value the connection gave when it opened, `Source` `connect`, or else the plugin's default, `Source` `plugin-default`. `DEFAULT` and `RESET` go back to it.
- A setting exists only on a database whose plugins add it. On another database, `SET` of its name fails with [`UNKNOWN_OBJECT`](errors.md#unknown_object).
- A plugin may take a setting only when the connection opens, as a value given at connect. `SHOW` reads it, and `SET` or `RESET` of it fails with [`OBJECT_NOT_IN_PREREQUISITE_STATE`](errors.md#object_not_in_prerequisite_state).

A plugin's documentation lists the settings it adds and the values each takes.

## ALTER ENGINE SET SLOWQUERY

`ALTER ENGINE SET SLOWQUERY` sets the database's slow-query default and history: see [Engine health](health.md#alter-engine-set-slowquery).

## SET CREATEDBY

`SET CREATEDBY` sets the database's attribution policy: which actors a write may name in `CREATEDBY`, and how their names read.

```
SET CREATEDBY NONE
SET CREATEDBY EXTERNAL <size> [DISPLAY AS <type>]
SET CREATEDBY COLLECTION <collection> [DISPLAY <expression>]
```

```sql
BEGIN MIGRATION 1;
SET CREATEDBY COLLECTION [Shop].[Customers] DISPLAY [Name];
ALTER COLLECTION [Shop].[Reviews] SET CREATEDBY TRUE;
COMMIT MIGRATION;
INSERT INTO [Shop].[Reviews] ([Sku]: 'HOM-3002', [Stars]: 4) CREATEDBY 1;
FROM [Shop].[Reviews] WHERE [Sku] = 'HOM-3002'
SELECT [Stars], [Meta].[CreatedBy] AS [Actor];
```

Returns:

| Stars | Actor |
|---|---|
| 4 | 'AQAAAA==' |

| Policy | The actors a write names |
|---|---|
| `NONE` | None: the database records no attribution. Every collection must have attribution off. |
| `EXTERNAL <size>` | Bytes of your own, at most `<size>` of them, which the engine stores as they are. |
| `COLLECTION <collection>` | A primary-key value of the collection, which must exist when the write runs. `Meta.CreatedBy` stores the key in its binary form: an `INT32` key is its 4 little-endian bytes, so `CREATEDBY 1` reads back as the `BYTES` value `'AQAAAA=='` in Base64. |

The statement answers with the policy in its own words, such as `CreatedBy set to COLLECTION [Shop].[Customers].`, naming the target as the catalog spells it with its display. Read the policy in force with `FROM [Mnemic].[CreatedBy]` ([system collections](system-collections.md#createdby-policy-and-collection-participation)).

### Rules

- It runs only in a migration, and so does the collection setting `(CreatedBy: TRUE)` in `CREATE COLLECTION` or `ALTER COLLECTION <collection> SET CREATEDBY TRUE`. A collection's attribution is off until a migration turns it on.
- Set an `EXTERNAL` or `COLLECTION` policy before you turn attribution on in a collection, which fails with [`CREATEDBY_POLICY_REQUIRED`](errors.md#createdby_policy_required) otherwise. Turn it off in every collection before you set `NONE`.
- Each write to a collection with attribution on names its actor, or `COPY`, in a [`CREATEDBY` clause](dml.md#createdby-attribution). A collection with attribution off refuses the clause. `SET CREATEDBY '<id>'` is no MQL: the policy names which actors a write may name, never the current one, and there is no session actor.
- A policy stays private to its migration until the commit, and an aborted migration discards it. A change of policy does not change attribution stored already.
- The policy binds its target collection by identity, so renaming the collection or its namespace keeps it. The target may be a collection or a materialized view that the same migration creates or renames, before or after `SET CREATEDBY`.
- Committing a policy that changes which actors it admits, by another mode, size or target, waits for writes in progress to finish. Under `COLLECTION` it builds the index that finds the writes naming each actor. A migration that only restates the policy, changing at most how its actors read, does neither, so it commits while transactions stay open.

### Errors

| Code | When it happens |
|---|---|
| [`INVALID_TRANSACTION_STATE`](errors.md#invalid_transaction_state) | The statement runs outside a migration. |
| [`CREATEDBY_POLICY_REQUIRED`](errors.md#createdby_policy_required) | A collection turns attribution on while the policy is `NONE`. |
| [`CREATEDBY_ACTOR_REFERENCED`](errors.md#createdby_actor_referenced) | A `DELETE` removes an actor that a stored write still names, or a materialized view target loses one. The removal is refused like a `Restrict` foreign key's. |
| [`DEPENDENT_OBJECTS_EXIST`](errors.md#dependent_objects_exist) | A change to the target's key, such as `SET PRIMARY KEY` or a view replacement keyed by another type, or a `DROP` of the target while the policy names it. Set another policy earlier in the same migration first. |
| [`CREATEDBY_SOURCE_MISSING`](errors.md#createdby_source_missing) | The engine could not find a collection whose attribution it rebuilds. It refuses the policy rather than leave a collection's actors out. |

<a id="createdby-display"></a>

### How actors read: `DISPLAY`

`DISPLAY` says how the policy's actors read, so every client shows them the same way instead of as Base64 bytes. It is part of the policy: restating the policy without it clears it, a migration sets it, and an aborted migration discards it. The engine stores it and never evaluates it.

- `COLLECTION <collection> DISPLAY <expression>` is an expression over one document of the actor collection, such as `[Name]` or `CONCAT([First], ' ', [Last])`. It reads the collection's fields, including its subtypes' fields, and only subtypes the collection declares, by `SUBTYPE IS` or a `[_type]` comparison. A polymorphic actor collection can read each subtype its own way: `DISPLAY CASE WHEN SUBTYPE IS [User] THEN [Email] ELSE [Name] END`.
- The expression evaluates to `STRING` under every subtype, so `CAST` a number `AS STRING`. Arms of different types read as `STRING`, as a `CASE` does.
- `EXTERNAL <size> DISPLAY AS <type>` says what the bytes hold: `STRING` (strict UTF-8), `BYTES` (shown in Base64), `INT8`, `INT16`, `INT32` or `INT64` (little-endian), or `GUID` (RFC 9562 byte order, the order the engine stores a `GUID` key in). It never changes which actors are admitted.
- `NONE` takes neither.

| Code | When it happens |
|---|---|
| [`INVALID_DEFINITION`](errors.md#invalid_definition) | The display reads a field the collection does not have, a subtype it does not declare, a parameter, a subquery, a window or a virtual computed field. |
| [`SYNTAX_ERROR`](errors.md#syntax_error) | The display holds an aggregate, `EXTERNAL` takes an expression or `COLLECTION` a type. |
| [`TYPE_MISMATCH`](errors.md#type_mismatch) | The display is no `STRING` under some subtype. |
| [`INVALID_VALUE`](errors.md#invalid_value) | `DISPLAY AS` names a type outside its list. |
| [`DEPENDENT_OBJECTS_EXIST`](errors.md#dependent_objects_exist) | A change to the actor collection that the display depends on, as a view depends on its source. |

`[Mnemic].[CreatedBy]` reports the expression in `Display`, in canonical text with current names, so `SUBTYPE IS [User]` reads as `[_type] = 'User'`, and the type in `DisplayType`. A client labels the actors of a result, the values of every column its result schema marks as [CreatedBy attribution](queries.md#createdby-attribution-columns), by reading the actor collection in plain MQL with the keys it holds:

```sql
FROM [Mnemic].[CreatedBy] SELECT [ReferencedCollection], [Display];
FROM [Shop].[Customers] WHERE [Id] IN (1, 2) SELECT [Id], [Name] AS [Label];
```

The read is current: an actor whose versions have all ended, or a label that evaluates to `NULL`, has no label, and the client shows the key. Over a temporal actor collection, a client can read the actors the current read does not find over their whole history, with `IN BETWEEN '0001-01-01T00:00:00Z' AND '9999-12-31T23:59:59.9999999Z'` and `[Meta].[ValidFrom]` beside the label, and label each by the version that starts latest, as Studio labels an actor that has left. Add `AS OF '9999-12-31T23:59:59.9999999Z'` for a version that starts at that last instant, which the half-open range leaves out ([`IN BETWEEN`](temporal.md#in-between-temporal-range)).

### Details

- `RENAME FIELD` or `DROP FIELD` of a field the display reads, a `SET TYPE` that converts that field's values, and `RENAME SUBTYPE` of a subtype it names fail with [`DEPENDENT_OBJECTS_EXIST`](errors.md#dependent_objects_exist) when they run. Any other change that leaves the display unable to bind or to evaluate to a `STRING`, such as `DROP SUBTYPE`, and a materialized view target's `REFRESH` or `ALTER` that drops a column it reads, fail the same way and roll the migration back. Restate the policy without `DISPLAY` earlier in the same migration to make such a change, and with the new display after it.
- A materialized view target follows `REFRESH MATERIALIZED VIEW`, `ALTER MATERIALIZED VIEW` and a rebuild of its source to the generation they publish.
- `DELETE` names no new actor: removing a row discards its attribution, while ending a temporal version keeps it.
- A physical `DELETE` of an actor checks the index of the writes that name it, including writes earlier in the same transaction, and fails at the first one it finds. In a migration that changes which actors the policy admits, it scans the collections instead until the commit builds the index, and a miss can scan the whole database. `EXPLAIN DELETE` shows which check runs, and the `mnemic.createdby.restrict_scans` counter counts the scans.
- A write that names an actor checks the actor as it is now, and as the transaction's own writes left it, never as an older snapshot saw it ([what a server transaction gets](transactions.md#what-a-server-transaction-gets)). Transactions may name the same actor at once. A `DELETE` of that actor conflicts with them until they end, with the ordinary transient conflict: retry the whole transaction.

## Common mistakes

<a id="pitfall-attribution"></a>
<a id="pitfall-set-createdby-configures-policy-not-the-current-actor"></a>

**Expecting `SET CREATEDBY` to set the current actor.** It sets the database's policy, in a migration. Name the actor of each write in its `CREATEDBY` clause, such as `INSERT INTO [Shop].[Reviews] (...) CREATEDBY @actor`, or copy the source's actor with `COPY`. Rolling back a write removes its attribution with the row, so no separate cleanup statement is needed.

<a id="pitfall-backup-requires-an-exact-applied-prefix"></a>

**Retrying `BACKUP` after [`COMMIT_APPLY_FAILED_AFTER_MARKER`](errors.md#commit_apply_failed_after_marker).** The refusal is no passing state: a commit was recorded and not finished. Reopen the database, whose recovery finishes the commit, and back up then.

<a id="pitfall-a-single-defragment-incremental-pass-may-leave-headtail-dead-space"></a>

**Expecting one `DEFRAGMENT INCREMENTAL` pass to free a collection's last page.** One pass does not move the live rows of a collection's tail page or of its only page, so a small collection whose deleted rows share its one page reports `0 page(s) compacted`. Plain `DEFRAGMENT` moves them, and `SHRINK` then returns the freed pages.

<a id="pitfall-budget-requires-incremental-scoped-full-defragment-is-rejected"></a>

**Writing `BUDGET` or a collection after plain `DEFRAGMENT`.** Only `DEFRAGMENT INCREMENTAL` takes them. `DEFRAGMENT BUDGET 5` does not parse, and `DEFRAGMENT [Shop].[Orders]` fails with [`FEATURE_NOT_SUPPORTED`](errors.md#feature_not_supported), since plain `DEFRAGMENT` always works on every collection:

```sql
-- fails with SYNTAX_ERROR
DEFRAGMENT BUDGET 5;
```

<a id="pitfall-restoring-by-copying-files"></a>

**Restoring by copying files.** Restore with `RESTORE … VERIFY`, which checks the backup and removes the old WAL first. A backup copied by hand over a database file, beside the database's old `.wal` file, fails to open with [`RESTORED_BACKUP_STALE_WAL`](errors.md#restored_backup_stale_wal). A backup copied where no `.wal` file is, or a cleanly closed database file copied without its WAL, opens, and its first open rewrites it once through a copy beside it, which needs room for one more copy of the database. A database file copied without its WAL while the database was open, or after a crash, fails to open with [`WAL_MISSING`](errors.md#wal_missing) and stays as it was: copy an open database with `BACKUP` instead.

**Keeping a backup without its manifest.** A restore checks the backup against `<file>.manifest.json` and fails with [`BACKUP_INVALID`](errors.md#backup_invalid) without it. Copy both files together.

## See also

- [Back up and restore](../backup-restore.md) — backups and restores on the container image, step by step
- [Point-in-time recovery](../wal-archiving-pitr.md) — the WAL archive, drills and retention for an operator
- [Databases](databases.md) — `REOPEN DATABASE`, which promotes a staged restore
- [Engine health](health.md) — quarantine, and the slow-query settings
- [Migrations](migrations.md) — the migration `SET CREATEDBY` runs in
- [Recipes](examples.md#full-db-maintenance-cycle) — a full maintenance cycle
- [Back up and restore a cluster](../Clustering/backups.md) — **Enterprise.** What to back up of several servers, and how to restore them.
