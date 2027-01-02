# Errors

Look up an error by its code to see what it means, how to fix it and whether to run the statement again.

Every statement the server refuses fails with a class and a code, such as `User` and `UNIQUE_VIOLATION`. Find the code on this page, or search it for the message you see.

<a id="classified-error-surface"></a>

## Reading an error

A refused statement answers with its class, its code and a message, and the message of a statement that does not parse ends with the position where parsing stopped:

```sql
-- fails with SYNTAX_ERROR
SELECT [Name] FROM [Shop].[Products];
```

The [shell](../shell.md) prints it as `ERROR SYNTAX_ERROR (User): Expected FROM but found 'SELECT' (Select) at position 0.`

| Part | In the example | What it tells you |
|---|---|---|
| Class | `User` | What kind of failure it is, and whether to run the statement again ([should I retry?](#should-i-retry)). |
| Code | `SYNTAX_ERROR` | Which error it is. Look it up on this page, and branch on it in a program. |
| Message | `Expected FROM but found 'SELECT' (Select) at position 0.` | What went wrong, for people to read. Its wording can change, so never parse it. |
| Position | `at position 0` | Where in the statement's text parsing stopped, counted in characters from 0. Only a statement that does not parse has one. |

Each client raises the error with its class and its code: [.NET](../Clients/DotNet/errors.md), [TypeScript](../Clients/TypeScript/errors.md), [Python](../Clients/Python/errors.md), [Go](../Clients/Go/errors.md), [Java](../Clients/Java/errors.md), [Rust](../Clients/Rust/errors.md), [PHP](../Clients/PHP/errors.md).

### Details

- Every error carries a class and a code, and `FROM [Mnemic].[ErrorCatalog]` lists every code the engine reports ([system collections](system-collections.md)).
- A statement that fails inside an explicit transaction leaves the transaction abort-only, so every later statement fails with [`TX_ABORTED`](#tx_aborted) until `ROLLBACK` ([a failed statement aborts the transaction](transactions.md#a-failed-statement-aborts-the-transaction)). A statement that fails inside a migration ends the migration ([migrations](migrations.md#a-failed-statement-ends-the-migration)).
- `EXPLAIN` fails with the code that running the statement would fail with.
- A failure that depends on the rows read, such as an overflow, a division by zero, a failed cast or a scalar subquery that returns two rows, has the same code whether it ends the statement or arrives while rows stream. `TRY(<expression>)` turns an expression's failure into NULL ([TRY](functions.md#cast-try_cast-and-try)).
- A client receives the class, the code and the message, and no stack trace ([where a fault began](health.md#where-a-fault-began)).

### Multi-row INSERT refusals name their row

A [multi-row INSERT](dml.md#multi-row-insert) refused because of one of its documents reports the code and class that an INSERT of that document alone would report, and its message is that statement's message after `INSERT row <n>: `. The ordinal `n` counts the statement's documents from 1:

```text
INSERT row 3: Duplicate primary key: document with ID 'ELE-2001' already exists in collection '[Shop].[Products]'.
```

- A document's refusal is its admission (an unknown field, a type mismatch, a `NOT NULL` or `CHECK` violation, a clause of its own row that fails) or its write (a duplicate key, a missing foreign-key target, a trigger body that fails).
- Only `User` and `Validation` errors carry the prefix. A failure of the whole statement carries none, such as a clause it states once, its size limit, a cancellation, [`WRITE_CONTENTION`](#write_contention), a commit failure or an engine fault, and neither does a single-document INSERT.
- Every row of a refused statement is rolled back, and the prefix is the only position in a message that a client may read.

### The examples on this page

The examples run on the [sample database](sample-database.md). A few codes need a `CHECK`, a view and a materialized view, so the page adds them in one migration, which leaves the database at schema level 2, the level the page's migrations name. This page's examples also need:

```sql
BEGIN MIGRATION 1;
ALTER COLLECTION [Shop].[Products] ADD CHECK [PricePositive] ([Price] > 0);
CREATE VIEW [Shop].[InStock] AS
FROM [Shop].[Products] WHERE [Stock] > 0 SELECT [Sku], [Name], [Price], [Stock];
CREATE MATERIALIZED VIEW [Shop].[ProductSales]
WITH (REFRESH = INCREMENTAL, PRIMARY KEY = [Sku]) AS
FROM [Shop].[Lines] GROUP BY [Sku]
SELECT [Sku], COUNT(*) AS [Lines], SUM([Quantity]) AS [Units];
COMMIT MIGRATION;
```

## Should I retry?

The class decides it. A transaction function, which each client offers, runs the whole transaction again on an error of a retryable class, and on no other error:

| Class | What to do | Retryable |
|---|---|---|
| `User` | Fix the statement, its parameters, the session's state or the request. The same statement fails the same way. | No |
| `Validation` | Provide the key, the anchor or the protection the message names. | No |
| `Conflict` | Run the whole transaction again. A new attempt reads a new snapshot ([what a server transaction gets](transactions.md#what-a-server-transaction-gets)). | Yes |
| `Transient` | Wait a moment and run the statement again, or the whole transaction it ran in. | Yes |
| `ResourcePressure` | Wait for the load to drop and run it again, or make it need less memory. | Yes |
| `Cancellation` | Decide yourself: you, a timeout, an operator or the server stopped the statement. Run it again if you still want its result. | No |
| `StructuralCorruption` | Read `[Mnemic].[Health]` and restore the damaged data ([engine faults](#engine-faults)). | No |
| `ContractViolation` | Report an engine defect, with the statement and the server's log. | No |
| `PluginFault` | Check the plugin the message names. | No |
| `Internal` | Read the server's log, and report the failure. | No |

- A `COMMIT` whose answer never arrived, because the connection ended, is never run again: it may have committed. Read the data to find out.
- [`REVISION_MISMATCH`](#revision_mismatch) and [`SCHEMA_LEVEL_MISMATCH`](#schema_level_mismatch) are `User` errors, because the statement names the revision or level it expected and fails again. Read the current value, and decide whether the change still applies.
- What a client's transaction function retries, and how often, is in [retrying transactions](../Clients/conventions.md#retrying-transactions) and each client's transactions page.

## User

A `User` error means the statement, its parameters, the session's state or the request is wrong. None is retryable: the same statement fails the same way until you change it.

### `AMBIGUOUS_FIELD`

Message, for example: `Field reference 'Id' is ambiguous after the JOIN: it matches more than one joined collection (outer.Id, inner.Id). Qualify it with the collection alias or full collection name.`

A bare field name matches fields of several joined collections, or an input field and an alias beside it.

```sql
-- fails with AMBIGUOUS_FIELD
FROM [Shop].[Orders] [o]
JOIN [Shop].[Customers] [c] ON [o].[CustomerId] = [c].[Id]
SELECT [Id];
```

To fix it, qualify the name with its alias, as `[o].[Id]` ([qualified and unqualified fields](joins.md#qualified-and-unqualified-fields)). Not retryable. SQLSTATE `42702`.

### `ARITY_MISMATCH`

Message, for example: `Function UPPER expects 1..1 args, got 2.`

A function, a subquery or a set operation receives another number of arguments or columns than it takes.

```sql
-- fails with ARITY_MISMATCH
FROM [Shop].[Products] SELECT UPPER([Name], [Sku]) AS [Label];
```

To fix it, pass the arguments the [function](functions.md) takes, or select one column in the subquery. Not retryable. SQLSTATE `42601` or `42883`.

### `AUTHENTICATION_FAILED`

Message: `Authentication failed.`

The server refused a sign-in. It answers the same whether the user does not exist, the password is wrong, the account is disabled or too many attempts failed, and never says which ([sign-in](auth-admin.md#sign-in)).

To fix it, check the user name and password in the connection URL ([connection URLs](connecting.md#connection-urls)). Not retryable with the same credentials. SQLSTATE `28P01`.

### `AUTHENTICATION_REQUIRED`

Message: `Authentication required. Send a Connect frame first.`

A request arrived on a connection that has not signed in. A client signs in when it connects, so this means a client that does not follow the [protocol](../Protocol/connection.md).

To fix it, sign in before the first statement. Not retryable. SQLSTATE class `28`.

### `AUTH_PORTABLE_STATE_INVALID`

Message, for example: `The authorization state the change leaves is invalid: Role 'auditors' holds the reserved identity of the built-in role 'Owner'.`

A server plugin applied or installed a change of the server's users, roles, grants or custom-role permissions on the master database, and the change would leave them invalid: a check the server's start runs fails, the root user is missing or its record does not match its password, or the change alters or removes a built-in role. A change for another database, which holds none of them, is refused with this code too. The server refused the change, and nothing of it was applied ([roles and permissions](auth-admin.md#roles-and-permissions)).

To fix it, correct the users, roles and grants the change carries, then apply it again. Not retryable unchanged. No SQLSTATE analogue.

### `BACKUP_DIRECTORY_NOT_FOUND`

Message: `The backup directory '/backups/missing' does not exist. A backup never creates its directory: create it, mount its volume, or name a directory that exists.`

`BACKUP TO` or `BACKUP SERVER TO` names a file in a directory that does not exist. Nothing is written, and a backup never creates its directory, so a misspelt or unmounted path cannot fill a directory of its own making.

```sql
-- fails with BACKUP_DIRECTORY_NOT_FOUND
BACKUP TO '/backups/missing/shop.mnemic';
```

To fix it, create the directory, mount its volume, or name one that exists ([BACKUP](maintenance.md#backup)). Not retryable. SQLSTATE `58P01`.

### `BACKUP_DIRECTORY_UNWRITABLE`

Message: `The backup directory '/backups' exists, and the server's user cannot write it. Give that user write access to it, mount it writable, or name a directory it can write.`

`BACKUP TO` or `BACKUP SERVER TO` names a file in a directory that exists and that the server's operating-system user cannot write. The statement fails before it writes anything.

To fix it, give the server's user write access to the directory, mount the volume writable, or name a directory it can write ([back up a database](../backup-restore.md#back-up-a-database)). Not retryable. SQLSTATE `42501`.

### `BACKUP_INVALID`

Message, for example: `RESTORE verification failed: <reason>`

A backup and its manifest are not a complete, consistent pair. `RESTORE … VERIFY`, `RESTORE SERVER … VERIFY`, `VERIFY RESTORE` and a retention plan's `KEEP BACKUPS` check every backup they name:

- The manifest is missing or malformed, or the file is cut short, longer, changed, or of another page size.
- A server with an archive key refuses a backup written without one ([the archive key](../security.md#the-archive-key)).
- A point-in-time base backup lacks its archive anchor, its database identity or its protection record.
- An identity backup carries a server-identity mark of a version this server does not write.
- The file is not a whole, undamaged database image.

Nothing is staged. To fix it, restore another copy of the backup, with its own manifest ([RESTORE … VERIFY](maintenance.md#restore--verify)). Not retryable. No SQLSTATE analogue.

### `BACKUP_NOT_FOUND`

Message, for example: `RESTORE names a backup that does not exist: '/backups/none.mnemic'.`

`RESTORE`, or a retention plan's `KEEP BACKUPS`, names a backup or a backup directory that does not exist, or a directory whose manifest has no backup beside it. A missing file of the WAL archive is a failed read, not a missing backup.

```sql
-- fails with BACKUP_NOT_FOUND
RESTORE FROM '/backups/none.mnemic' VERIFY;
```

To fix it, name the backup's path as the server sees it, inside its container when it runs in one. Not retryable. SQLSTATE `58P01`.

### `BTREE_ENTRY_TOO_LARGE`

Message: `B+Tree '<index>': single entry size <n> bytes plus its worst-case HighKey charge of <n> bytes (key=<n>, include=<n>) exceeds the per-entry cap of <n> bytes at the configured page size of <n> bytes.`

An index entry, its key with the fields the index covers, is too large to fit an index page. The write that would add it fails.

To fix it, index a shorter value, cover fewer fields with `INCLUDE`, or index a derived, shorter field ([indexes](indexes.md)). Not retryable. SQLSTATE `54000`.

### `CARDINALITY_VIOLATION`

Message, for example: `Scalar subquery returned more than one row; expected at most one.`

A scalar subquery returns more than one row, or an `EXPECTED REVISION` or `SEAL` precondition matches more than one document. The failure depends on the rows read, so it can arrive while rows stream.

```sql
-- fails with CARDINALITY_VIOLATION
FROM [Shop].[Customers]
SELECT [Name], (FROM [Shop].[Orders] SELECT [PlacedAt]) AS [Placed];
```

To fix it, narrow the subquery to one row, with a correlation or an aggregate, or the predicate to one document ([scalar subqueries](queries.md#scalar-subqueries-in-projections)). Not retryable. SQLSTATE `21000`.

### `CHECK_VIOLATION`

Message, for example: `CHECK constraint 'PricePositive' failed on collection '[Shop].[Products]'.`

A write's document makes a `CHECK` false. A `CHECK` that a migration adds also fails this way when a stored version breaks it, as does a schema change that writes a value a `CHECK` reads. NULL passes a `CHECK`.

```sql
-- fails with CHECK_VIOLATION
UPDATE [Shop].[Products] SET ([Price]: 0) WHERE [Sku] = 'HOM-3002';
```

To fix it, write a value the condition accepts, or change the `CHECK` in a migration ([CHECK constraints](ddl.md#check-constraints)). Not retryable. SQLSTATE `23514`.

### `COLLECTION_NOT_FOUND`

Message: `Collection '[Shop].[Product]' not found.`

A statement names a collection the database does not have. A change subscription ends with this code too, when a committed drop removes the collection it watches or one its filter reads ([a committed drop ends the subscription](subscriptions.md#a-committed-drop-ends-the-subscription)).

```sql
-- fails with COLLECTION_NOT_FOUND
FROM [Shop].[Product];
```

To fix it, check the name and its namespace, `FROM [Mnemic].[Collections]` lists them, or create the collection in a migration. Not retryable. SQLSTATE `42P01`.

### `CREATEDBY_ACTOR_INVALID`

Message, for example: `CreatedBy references non-existent document in '<collection>'.`

Under a `COLLECTION` attribution policy, the actor a write names is no current document of the policy's actor collection.

To fix it, name an existing actor, or insert the actor first ([CREATEDBY attribution](dml.md#createdby-attribution)). Not retryable. SQLSTATE `23503`.

### `CREATEDBY_ACTOR_REFERENCED`

Message: `Cannot delete document from '<collection>': it is referenced as CreatedBy in collection '<collection>'. Remove or reassign all CreatedBy references first.`

A `DELETE`, or a materialized view's replacement or maintenance, removes an actor that stored writes still name as their author. The removal is refused as a `Restrict` foreign key's is.

To fix it, reassign or remove the writes that name the actor first ([SET CREATEDBY](maintenance.md#set-createdby)). Not retryable. SQLSTATE `23503`.

### `CREATEDBY_ACTOR_TOO_LARGE`

Message: `CreatedBy exceeds maximum size: <n> bytes > <n> max.`

Under an `EXTERNAL` attribution policy, the actor a write names is longer than the policy's byte limit.

To fix it, name a shorter actor, or raise the limit with `SET CREATEDBY EXTERNAL <bytes>` in a migration ([SET CREATEDBY](maintenance.md#set-createdby)). Not retryable. SQLSTATE `22001`.

### `CREATEDBY_COLLECTIONS_ENABLED`

Message: `Disable CreatedBy on every enabled collection before setting the database policy to NONE.`

`SET CREATEDBY NONE` runs while a collection still records its authors.

To fix it, turn attribution off on each collection first, with `ALTER COLLECTION … SET CREATEDBY FALSE` in the same migration ([SET CREATEDBY](ddl.md#set-createdby)). Not retryable. SQLSTATE `55000`.

### `CREATEDBY_COPY_SOURCE_MISSING`

Message: `CREATEDBY COPY requires an existing attributed source row.`

`CREATEDBY COPY` finds no author on the row the write selects, such as a row an upsert inserts.

To fix it, write `CREATEDBY COPY OR <actor>`, which names the actor to use when there is none to copy ([CREATEDBY attribution](dml.md#createdby-attribution)). Not retryable. No SQLSTATE analogue.

### `CREATEDBY_DISABLED`

Message: `CreatedBy is disabled for collection '[Shop].[Customers]'.`

A write names an author for a collection that does not record authors.

```sql
-- fails with CREATEDBY_DISABLED
INSERT INTO [Shop].[Customers] ([Id]: 9, [Name]: 'Dana', [Country]: 'NO', [Since]: '2026-01-01')
CREATEDBY 'ada';
```

To fix it, leave out `CREATEDBY`, or turn attribution on for the collection in a migration ([SET CREATEDBY](ddl.md#set-createdby)). Not retryable. No SQLSTATE analogue.

### `CREATEDBY_POLICY_REQUIRED`

Message, for example: `Enable an EXTERNAL or COLLECTION database CreatedBy policy before enabling collection attribution.`

`CreatedBy: TRUE`, or `ALTER COLLECTION … SET CREATEDBY TRUE`, runs while the database's attribution policy is `NONE`.

```sql
-- fails with CREATEDBY_POLICY_REQUIRED
BEGIN MIGRATION 2;
CREATE COLLECTION [Shop].[Notes] (CreatedBy: TRUE) WITH SCHEMA ([Id] INT32 PRIMARY KEY);
```

To fix it, run [`SET CREATEDBY`](maintenance.md#set-createdby) earlier in the same migration. Not retryable. SQLSTATE `55000`.

### `CREATEDBY_REQUIRED`

Message, for example: `CreatedBy is required for collection '<collection>'; specify an actor, COPY, or COPY OR an actor.`

A write to a collection that records its authors names none, or names NULL or an empty actor.

To fix it, add `CREATEDBY <actor>`, `CREATEDBY COPY` or `CREATEDBY COPY OR <actor>` to the write ([CREATEDBY attribution](dml.md#createdby-attribution)). Not retryable. SQLSTATE `23502`.

### `DATABASE_FILE_IN_USE`

Message, for example: `The database file '/data/shop.mnemic' is already open, in another process or in this one: its lock file '/data/shop.mnemic.lock' is held. One open at a time may hold a database file.`

On Windows, another program can keep the lock file open: `The database file '<file>' cannot be opened while another program, such as a virus scanner, keeps its lock file '<file>.lock' open. Open it again once that program lets go of the file.`

An open names a database file that another open holds. Every open holds an exclusive lock on the `.lock` file beside the database file until it closes, and the operating system releases the lock of a process that ends. Nothing is opened or changed.

To fix it, close the other open, or open the file again once the other program lets go of its `.lock` file ([troubleshooting](../troubleshooting.md#an-open-fails-with-database_file_in_use)). Not retryable while the other open holds the file. SQLSTATE `55006`.

### `DATABASE_FILE_LOCK_UNVERIFIED`

Message: `The database file '/data/shop.mnemic' is on a file system whose file locks cannot be verified, so another process could open it at the same time. Keep the database on a volume with working file locks, or set AllowUnverifiedDatabaseFileLock to open it without that protection.`

The database file lies on a file system that does not enforce file locks, so the open cannot prove that no other process holds the file.

To fix it, keep the database on a volume with working file locks. A server started with `MNEMIC_UNSAFE_ALLOW_UNVERIFIED_DATA_LOCK=true` opens it without that protection ([configuration](../configuration.md#data-directory-plugins-and-log)). Not retryable. No SQLSTATE analogue.

### `DEPENDENT_OBJECTS_EXIST`

Message, for example: `Cannot drop enum '[Shop].[OrderStatus]': field 'Status' in collection '[Shop].[Orders]' uses it.`

A `DROP`, `RENAME` or `ALTER` would break a definition that depends on its target: a view, a materialized view, a trigger, a partial index, a computed field, a `CHECK`, a field of the dropped enum or type, a collection that `EXTENDS` the dropped type, or the attribution policy. `COMMIT MIGRATION` fails with it too when a foreign key still names a collection the migration dropped. The message names the dependent.

```sql
-- fails with DEPENDENT_OBJECTS_EXIST
BEGIN MIGRATION 2;
DROP ENUM [Shop].[OrderStatus];
```

To fix it, drop or change the dependent first, in the same migration. Not retryable. SQLSTATE `2BP01`.

### `DOCUMENT_NOT_FOUND`

Message: `Document not found in collection '<collection>'.`

A write that needs an existing document names a key no document has. An MQL statement that matches no row changes nothing and reports 0 rows instead.

To fix it, insert the document, or write it with an upsert ([.NET documents](../Clients/DotNet/documents.md)). Not retryable. SQLSTATE `02000`.

### `DOCUMENT_PAYLOAD_INVALID`

Message, for example: `Invalid document payload for collection '[Shop].[Customers]': NOT NULL field row.Email has no value.`

A document does not fit its collection's schema, or a schema change would leave a stored version without a value for a `NOT NULL` field:

- `ALTER FIELD … SET NOT NULL` over a missing value;
- a `NOT NULL` field without a default, which `ADD SUBTYPE` gives a subtype that has documents, `FOR EXISTING DOCUMENTS` gives the documents a collection holds, or `SET EXTENDS` inherits.

```sql
-- fails with DOCUMENT_PAYLOAD_INVALID
BEGIN MIGRATION 2;
ALTER COLLECTION [Shop].[Customers] ALTER FIELD [Email] SET NOT NULL;
```

Nothing is written. To fix it, give the field a default or fill the missing values first ([SET NOT NULL](ddl.md#set-not-null-and-drop-not-null)). Not retryable. SQLSTATE `22P03`, or `23502` for a missing value.

### `DOCUMENT_SEALED`

Message: `Document in collection '[Shop].[Orders]' is sealed. UNSEAL it before applying row mutations.`

A write targets a document that `SEAL` froze: an `UPDATE`, `REPLACE`, `DELETE`, a change to its versions, a conflict update, or a write a trigger, a plugin or a foreign key's action makes. `ON CONFLICT DO NOTHING` passes, since it changes nothing.

```sql
SEAL [Shop].[Orders] WHERE [Id] = '10000000-0000-4000-8000-000000000001';
```

```sql
-- fails with DOCUMENT_SEALED
UPDATE [Shop].[Orders] SET ([Status]: 5)
WHERE [Id] = '10000000-0000-4000-8000-000000000001';
```

```sql
UNSEAL [Shop].[Orders] WHERE [Id] = '10000000-0000-4000-8000-000000000001';
```

To fix it, run `UNSEAL` on purpose before the change ([SEAL and UNSEAL](dml.md#seal-and-unseal)). A failed statement of many rows rolls back every row. Not retryable until the document is unsealed. SQLSTATE `55000`.

### `DUPLICATE_NAME`

Messages include `Duplicate field 'Name' in document literal.` and `SELECT produces a duplicate output column 'Name': two output columns named 'Name' cannot share one binary layout. Each AS alias must be distinct from every projected field and alias.`

A statement names one thing twice where a name must be unique, comparing names without regard to case:

- a field in one document literal, nested object or `SUBTYPE` literal, or an assignment list;
- an output column or alias;
- a field, enum value, index field or subtype field of a definition;
- a new or renamed object, such as a database, a collection, a view, a type or an enum, whose name is taken.

```sql
-- fails with DUPLICATE_NAME
INSERT INTO [Shop].[Products] ([Sku]: 'TOY-4001', [Name]: 'Kite', [Name]: 'Red kite',
  [Price]: 990, [Stock]: 5);
```

To fix it, rename one of the two. Not retryable. SQLSTATE `42701`, `42712` or `42710`.

### `ENCRYPTION_DOWNGRADE`

Messages include `The backup is a plaintext database and this database is encrypted, so the backup cannot be restored into it. Restore a backup of an encrypted database.` and, at a server's start, `Invalid server configuration: MNEMIC_STORAGE_KEY_FILE is set, and the databases of the data directory '/data' are not encrypted (ENCRYPTION_DOWNGRADE).`

A storage key is given for a database that is not encrypted, or an encrypted database meets plaintext data. A database is encrypted only when it is created, so neither turns into the other:

- A server started with `MNEMIC_STORAGE_KEY_FILE` on a data directory of plaintext databases exits with code `2`.
- `RESTORE` refuses a backup of a plaintext database on an encrypted server, and the database keeps serving its rows.
- An encrypted database whose file holds a plaintext page refuses it.

To fix it, unset `MNEMIC_STORAGE_KEY_FILE` for this data directory, or start the server on a new one and load the data, and take the backups an encrypted server restores from that server ([what storage encryption refuses](../security.md#what-storage-encryption-refuses)). Not retryable. SQLSTATE `55000`.

### `ENCRYPTION_KEY_ID_INVALID`

Message: `The <current or retained> encryption key has an empty identifier.`

A storage key has the nil UUID, `00000000-0000-0000-0000-000000000000`, as its id. The server's key file refuses that id when the server starts, naming the file and its line ([key files](../configuration.md#key-files)), so a server never meets this code.

To fix it, give the key a stable, non-empty id. Not retryable. No SQLSTATE analogue.

### `ENCRYPTION_KEY_CHANGE_UNFINISHED`

Message: `A change of the storage key has not ended, so the key cannot change to another one yet. Nothing was written. Put the key '<id>' first in the key file to end the change, or '<id>' to go back, and keep the other keys below it. Once the database has opened, its key can change again.`

A change of the storage key was interrupted, or refused at a damaged page, and the key file now has a third key first. The database's pages are under the old key and the one the change goes to, so one of those two goes first. The database stays closed, and nothing in it changed:

- When it is the server's own database, the server exits with code `2`. Its line begins `Invalid server configuration: the first key of MNEMIC_STORAGE_KEY_FILE does not fit`.
- When it is a user database, the server serves the others. Every connect to that one fails with this code.

To fix it, put one of the two keys the message names first in the key file, keep the other below it, and start the server again. The key to go back to opens the database as before the change, also when a page is damaged. The key that ends the change does not: the start then answers [`PAGE_AUTHENTICATION`](#page_authentication), and the message names the key to go back to. Once the database has opened, any key can go first ([rotate the storage key](../security.md#rotate-the-storage-key)). Not retryable until the key file has changed. SQLSTATE `55000`.

### `ENCRYPTION_KEY_ID_MISMATCH`

Message: `The key provider returned identifier '<id>' while resolving '<id>'.`

A storage key comes back under another id than the one asked for. The engine refuses the key rather than decrypt under a key it cannot name. The server's key file names each key by its own id ([key files](../configuration.md#key-files)), so a server never meets this code.

To fix it, give each key the id it was written under. Not retryable. No SQLSTATE analogue.

### `ENCRYPTION_KEY_MISSING`

Messages include `Encryption key '<id>' is required by durable storage but was not provisioned.` and, at a server's start, `Invalid server configuration: MNEMIC_STORAGE_KEY_FILE lists no key the databases of the data directory '/data' were encrypted under (ENCRYPTION_KEY_MISSING): they need the key '<id>'.`

A page, a WAL frame or a backup is encrypted under a key the storage key file does not list, such as after a rotation dropped the old key too early. Nothing is decrypted or replayed:

- A key the server's own database needs stops the server at its start with exit code `2`.
- A key one user database needs leaves that database closed, logged at the start, while the server serves the others. Every connect to it fails with this code.
- `RESTORE` refuses a backup encrypted under a key the file does not list.

To fix it, put the key back in the key file below the current one, and start the server again ([rotate the storage key](../security.md#rotate-the-storage-key)). Not retryable until the key is back. SQLSTATE `55000`.

### `ENCRYPTION_KEY_REQUIRED`

Messages include `This database is encrypted; provision EncryptionKey or EncryptionKeyProvider before opening it.` and, at a server's start, `Invalid server configuration: MNEMIC_STORAGE_KEY_FILE is not set, and the databases of the data directory '/data' are encrypted (ENCRYPTION_KEY_REQUIRED). Set it to the key file they were encrypted under.`

An encrypted database is opened without a storage key, such as by a server started without `MNEMIC_STORAGE_KEY_FILE` on an encrypted data directory, which exits with code `2`. `RESTORE` also refuses an encrypted backup where no storage key is provisioned. Nothing is read or written.

To fix it, set `MNEMIC_STORAGE_KEY_FILE` to the key file the databases were encrypted under ([data at rest](../security.md#data-at-rest)). Not retryable. SQLSTATE `55000`.

### `ENCRYPTION_KEY_SIZE_INVALID`

Message: `The <current or retained> encryption key must contain exactly 32 bytes.`

A storage key is not exactly 32 bytes, the size AES-256 takes. The database stays closed. The server's key file refuses such a key when the server starts, so a server never meets this code.

To fix it, provide a key of 32 random bytes. The server's key file holds each key as the base64 of 32 bytes ([key files](../configuration.md#key-files)). Not retryable. SQLSTATE `22023`.

### `ENCRYPTION_KEY_ZERO`

Message: `The key provider answered the encryption key '<id>' with 32 zero bytes, which protect nothing, as a key provider answers once it was disposed. No file of a server plugin is sealed, opened or checked under it.`

A server plugin sealed, opened or checked a file of its own under a storage key whose 32 bytes are all zero. Anyone can derive the same keys from such a key, so the server protects no plugin file with it. A key provider answers so once it was disposed and wiped its keys, such as when a program that hosts the server disposes the server's engine settings before the server stops. The server's databases are not affected.

To fix it, keep the key provider until the server has stopped. If the key file holds a key of zero bytes, put a new key of 32 random bytes first and keep the old one below it ([rotate the storage key](../security.md#rotate-the-storage-key)). Not retryable. SQLSTATE `22023`.

### `ENGINE_READ_ONLY`

Messages include `INSERT: Engine is read-only — <reason>`, `INSERT: Engine is fenced — <reason>`, `COMMIT: Engine is fenced — <reason>` and `Restoring a backup over this database: Engine is fenced — <reason>`. After a fenced rollback, a `COMMIT` answers `COMMIT refused — the transaction was rolled back when its engine was fenced — <reason>; nothing was committed.` and a `COMMIT MIGRATION` answers `COMMIT MIGRATION refused — the migration was rolled back when its engine was fenced — <reason>; nothing was committed.`

The database's role is `ReadOnly` or `Fenced`, which a plugin set, and the statement writes. Reads and `ROLLBACK` still run, and under `ReadOnly` so does `COMMIT`, so changes staged earlier can settle. Under `Fenced` the upkeep of the database's own files, statistics, archive and settings runs too, such as `DEFRAGMENT`, `ANALYZE` and `ARCHIVE WAL` ([fenced databases](health.md#read-only-draining-and-fenced-databases)).

Under `Fenced`, a commit that would keep changes to your collections' rows or to the schema fails too, even when the changes were made before the role changed: that of a `COMMIT`, of a `COMMIT MIGRATION`, or of a write outside a transaction admitted before the change. Nothing of the changes is kept, and the failure ends the transaction or migration. A commit already under way when the role changes is not refused. A `RESTORE DATABASE` of a fenced database that is open fails as well, before it stages anything, unless a plugin takes part in each of its commits: then it fails under every role, with [`STRUCTURAL_CHANGE_REQUIRES_STATEMENT`](#structural_change_requires_statement). The message names the statement's kind, `COMMIT` for a refused commit, the role and its reason. A plugin can give a role's refusals a class and code of its own instead, with the same message.

On a server, a transaction or migration that holds changes when its database becomes fenced is rolled back by the server, and its `COMMIT` or `COMMIT MIGRATION` then fails with the `… was rolled back when its engine was fenced` message: nothing of it was kept. The session's other statements meanwhile failed with [`TX_ABORTED`](#tx_aborted), or with the `COMMIT`'s class and code for a client that asks for them ([a transaction the session lost](connecting.md#a-transaction-the-session-lost)).

To fix it, send the write to a writable database, or wait for the role to change ([read-only, draining and fenced databases](health.md#read-only-draining-and-fenced-databases)). Not retryable against this database. SQLSTATE `25006`.

### `FEATURE_NOT_SUPPORTED`

Messages include `Cannot update primary key field 'Sku' on collection '[Shop].[Products]'. To change a document's primary key, delete it and re-insert with the new key.` and `A scalar subquery is not supported in this position; evaluate it separately and bind its result as a parameter.`

A statement uses a construct where MQL does not support it, and the message names what to write instead. Common cases:

- an `UPDATE` that sets the primary key;
- a scalar subquery as an `INSERT` or `UPDATE` value, or inside an array edit;
- an array element path, such as `[Items][]`, where one value per row is read, such as a `SELECT` column, a key of `GROUP BY` or `ORDER BY`, or a function's argument;
- read sources or a page asked for around a statement that reads no rows ([read sources](read-sources.md#where-it-applies));
- a `BACKUP` destination of a scheme no backup provider serves, such as `s3:` on a server that has only the `file:` provider;
- a WAL archive URI of a scheme no archive provider serves, such as `s3:` on a server that has only the `file:` provider ([point-in-time recovery](../wal-archiving-pitr.md));
- a WAL archive, or `VERIFY RESTORE … USING ARCHIVE`, on an engine whose write-ahead log is in memory, which has no durable log to archive or to replay an archive into;
- a backup that `RESTORE`, `VERIFY RESTORE` or a retention plan's `KEEP BACKUPS` names by a URI of another scheme than `file:`, which needs a backup provider of that scheme;
- `RESTORE`, or a point-in-time restore rehearsal, on an engine held in memory, which has no data file to replace or to rehearse beside;
- `BACKUP` on a platform other than Windows, Linux or macOS, whose file system the engine cannot publish a backup on without a race.

```sql
-- fails with FEATURE_NOT_SUPPORTED
UPDATE [Shop].[Products] SET ([Sku]: 'ELE-2002') WHERE [Sku] = 'ELE-2001';
```

To fix it, write what the message names. Not retryable. SQLSTATE `0A000`.

### `FK_VIOLATION`

Messages include `FK violation: document in '[Shop].[Orders]' references non-existent document in '[Shop].[Customers]' via field 'CustomerId'.` and `Cannot remove document from '[Shop].[Customers]': referenced by documents in '[Shop].[Orders]' via FK 'CustomerId' with Restrict action.`

A write references a document that does not exist, or a removal is blocked by a reference whose `ON REMOVE` action is `Restrict`, or by a `Restrict` that a `Cascade` or `SetNull` action reaches.

```sql
-- fails with FK_VIOLATION
DELETE FROM [Shop].[Customers] WHERE [Id] = 3;
```

To fix it, insert the referenced document first, or remove the documents that reference it first ([references](ddl.md#references)). Not retryable. SQLSTATE `23503`.

### `FORMAT_LEVEL_NOT_RAISED`

Message, for example: `Registering a commit participant needs format level 2, above the write format ceiling at level 1, which the operator holds. Raise the ceiling to level 2 first.`

What was asked would write a format of a level above the [write format ceiling](../operations.md#the-write-format-ceiling), which a release the ceiling is held for cannot read ([format levels](../compatibility.md#format-levels)). Nothing was written.

- Opening a database whose file is above the ceiling is refused before the open changes it. The message names the file.
- Restoring a backup or a plugin's snapshot whose database is above the ceiling is refused once its copy is read, before the restore is staged. So is a point-in-time restore or rehearsal whose replay would raise it there, once the replay reaches it. The copy is removed. Installing a snapshot from another host is refused before anything is copied.
- Restoring the server identity from a backup taken at a level above the ceiling, whose user and role records are in that level's form, is refused before the restore is staged.
- What a plugin does that needs a higher level is refused before it writes: registering a commit participant, which fails the database's open unless the plugin opens it without one, applying a change from another database at an origin position, writing or installing a portable state cut, and recording that the data directory requires the plugin.
- A `CREATE ROLE` or `ALTER ROLE` after which a role carries `ServerMonitor` or `ServerOperator` is refused before it writes ([roles and permissions](auth-admin.md#roles-and-permissions)).
- [`DISCARD RESTORE`](maintenance.md#discard-restore), `DISCARD RESTORE DATABASE` and a plugin's withdrawal of a staged restore are refused before they write the record of the withdrawal, which an earlier release would ignore and so install what was withdrawn. The staged restore stays as it was.

The message names what needed the level, the level, the ceiling and what holds it: the operator, the plugins that claim a hold, or an embedded engine's options.

To fix it, raise the ceiling to the level the message names once no earlier release needs to read the data directory, with [`ALTER SERVER HOLD FORMAT LEVEL AT <level>`](maintenance.md#alter-server-hold-format-level) or [`ALTER SERVER RELEASE FORMAT LEVEL`](maintenance.md#alter-server-release-format-level), or do without what needed it. Not retryable until the ceiling is raised. SQLSTATE `55000`.

### `FORMAT_LEVEL_OUT_OF_RANGE`

Message, for example: `The write format ceiling is at level 2 and never drops, so it cannot be held at level 1. Hold it at level 2 or above.`

A refused start writes, for example, `Invalid server configuration: MNEMIC_INITIAL_FORMAT_LEVEL is 3, a level this build does not write: it writes levels 1 to 2. Set a level from 1 to 2, or unset it.`

A hold on the [write format ceiling](../operations.md#the-write-format-ceiling) names a level the ceiling cannot take: below the ceiling, which never drops, or outside the levels the build writes.

- [`ALTER SERVER HOLD FORMAT LEVEL AT <level>`](maintenance.md#alter-server-hold-format-level), and a plugin's hold while the server runs, are refused and change nothing.
- At a start, three things refuse the start before any database opens, with exit code `2`: `MNEMIC_INITIAL_FORMAT_LEVEL` outside those levels for a data directory without a record, a loaded plugin's hold outside them, and a plugin that fails as the server asks for its hold. The message names the variable or the plugin.

To fix it, hold the ceiling at a level the message offers, set `MNEMIC_INITIAL_FORMAT_LEVEL` to one, or fix or remove the plugin the message names. Not retryable. SQLSTATE `22023`.

### `FORMAT_LEVEL_UNSUPPORTED`

Message, for example: `Invalid server configuration: The data directory /data records its write format ceiling at level 3, which a later release wrote: this build writes levels 1 to 2. Run a later release on it, or restore a backup this release reads.`

The data directory records a [write format ceiling](../operations.md#the-write-format-ceiling) this build does not write: above its newest level, below its oldest writable level, or in a record of a later version. The server, `--capture-wal-tail` and `--restore-server` refuse to start before they open any database, with exit code `2`. For a level below the oldest writable one, the message names a release that writes it.

To fix it, run the release the message names on the data directory, or restore a backup this release reads. Not retryable. SQLSTATE `0A000`.

### `GROUPING_ERROR`

Message, for example: `SELECT field 'Quantity' is neither a GROUP BY key nor an aggregate output.`

A grouped statement's `SELECT`, `HAVING`, `ORDER BY` or window reads a field that is neither a grouping key nor an aggregate, or a statement has `HAVING` without grouping. A name the relation does not declare is [`UNKNOWN_FIELD`](#unknown_field).

```sql
-- fails with GROUPING_ERROR
FROM [Shop].[Lines] GROUP BY [Sku] SELECT [Sku], [Quantity];
```

To fix it, add the field to `GROUP BY`, or aggregate it, as `SUM([Quantity])` ([GROUP BY](aggregation.md#group-by)). Not retryable. SQLSTATE `42803`.

### `INDEX_BUILD_IN_PROGRESS`

Message, for example: `A staged build of index 'secondary_Name' (build 6f1c…) is in progress on collection '[App].[Items]', which holds the collection's definition until the build ends. Run the statement again once it has ended, or end the build with CANCEL INDEX BUILD '6f1c…'.`

A plugin runs an online index build of the collection in steps, and the build is between its first commit and the commit that makes the index take effect or drops it ([staged builds](indexes.md#staged-builds)). Until then the collection's definition cannot change: a schema change, another index's build or change, `DROP INDEX` and `DROP COLLECTION` fail at once, before they hold up a read or a write. The statement changed nothing, and in a migration it ends the migration. Renaming the collection is allowed.

A build of a plugin's own index keeps only the collection itself. While a statement builds such an index in one piece, another statement for the same index fails with this error, and its message begins `A statement is building index`. While it runs in steps, `DROP COLLECTION`, a refresh or change that would replace the materialized view it reads, and a statement that defines the same index in another way fail with this error, and other changes of the definition go on. `COMMIT MIGRATION` fails with it too when such a build began after the statement of the migration that drops or replaces the collection. The migration is rolled back: run it again once the build has ended.

To fix it, run the statement again once the build has ended, or end the build first with [`CANCEL INDEX BUILD`](cancellation.md#cancel-index-build). Not retryable while the build runs. SQLSTATE `55006`.

A message that begins `The record of a staged build of index` names a build the database could not continue when it opened, which never ends on its own. Clear its [`Defective`](system-collections.md#mnemicindexbuildstates) record with the `CANCEL INDEX BUILD` the message gives, then run the statement again.

### `INDEX_BUILD_NOT_FOUND`

Message: `No online index build in progress has id '6f1c…'. It may have ended already; [Mnemic].[IndexBuilds] and [Mnemic].[StagedIndexBuilds] list the builds in progress.`

`CANCEL INDEX BUILD` names an id that no online index build in progress has. The build may have ended already, by taking effect or not.

```sql
-- fails with INDEX_BUILD_NOT_FOUND
CANCEL INDEX BUILD '00000000-0000-0000-0000-000000000000';
```

To fix it, take the id from `[Mnemic].[IndexBuilds]` or `[Mnemic].[StagedIndexBuilds]` ([system collections](system-collections.md)). Not retryable. SQLSTATE `42704`.

### `INSUFFICIENT_PRIVILEGE`

Message, for example: `Permission denied.`

The user lacks the permission a statement or a connect needs, such as a write without `Write`, a schema change without `Ddl`, a statement that only `sa` may run, or a connect to a missing database without the right to create it. A `JOIN TRANSACTION` of another user's transaction fails with it too, as does a `CANCEL QUERY` of another user's statement without `UserAdmin`. A session a server plugin signs in for a user who administers the server fails with it at its connect, unless the server allows that ([`MNEMIC_TRUSTED_SESSION_ALLOW_ADMINISTRATORS`](../configuration.md#connections-and-sessions)).

To fix it, run it as a user whose roles give the permission, or have an administrator grant one ([roles and permissions](auth-admin.md#roles-and-permissions)). Not retryable without the grant. SQLSTATE `42501`.

### `INVALID_DEFINITION`

Message, for example: `Primary key field 'Id' has type FLOAT64 which is not supported as a primary key. Only INT8, INT16, INT32, INT64, GUID, STRING and BYTES are allowed.`

A `CREATE` or `ALTER` breaks a rule of its kind of object: a primary key of an unsupported type or a nullable one, a key generator or default on a field that cannot carry one, an invalid computed field or `CHECK`, a foreign-key action its field cannot honour, or a materialized view its refresh mode cannot keep. A statement that expands a cyclic view fails with it too.

```sql
-- fails with INVALID_DEFINITION
BEGIN MIGRATION 2;
CREATE COLLECTION [Shop].[Notes] WITH SCHEMA ([Id] FLOAT64 PRIMARY KEY);
```

To fix it, change the definition as the message says ([schema definition](ddl.md)). Not retryable. SQLSTATE `42P16` or `42P17`.

### `INVALID_GRANT_OPERATION`

Message, for example: `Role 'Monitoring' carries a server permission, which only a server-wide grant gives: grant it without ON DATABASE.`

A grant or a role change would give a permission over the whole server through a grant on one database: a `GRANT … ON DATABASE` of a role that carries `ServerMonitor` or `ServerOperator`, or an `ALTER ROLE` that gives one of them to a role with a grant on a database ([roles and permissions](auth-admin.md#roles-and-permissions)). Nothing was changed.

To fix it, grant the role without `ON DATABASE`, or revoke the role's grants on databases before you give it the permission. Not retryable unchanged. SQLSTATE `0LP01`.

### `INVALID_STATEMENT`

Messages include `Polymorphic collection '[Shop].[Payments]' requires a SUBTYPE clause on INSERT.` and `SELECT aliases contain a dependency cycle.`

The statement is invalid in a way no more specific code names, such as an `INSERT` into a collection with subtypes that names no `SUBTYPE`, aliases that depend on each other, a `WITH` definition that reads itself outside a recursive member's join, an uncompared element count, a missing clause, or a recursive `WITH` member that does not join its result.

```sql
-- fails with INVALID_STATEMENT
INSERT INTO [Shop].[Payments] ([OrderId]: '10000000-0000-4000-8000-000000000004', [Amount]: 3980);
```

To fix it, write the statement as the message says. Not retryable. SQLSTATE class `42`.

### `INVALID_TRANSACTION_STATE`

Messages include `No transaction in progress.`, `A transaction is already in progress. COMMIT or ROLLBACK before starting a new one.` and `CREATE COLLECTION requires a migration context. Use BEGIN MIGRATION / COMMIT MIGRATION.`

A transaction or migration statement does not fit the session's state: `COMMIT` or `ROLLBACK` without a transaction, a `BEGIN` inside one, a schema change outside a migration, maintenance inside a transaction or migration, an online index change inside a transaction that has written the collection, or `COMMIT MIGRATION` without one. A joined transaction's statement after its creator ended it names the creator's outcome. A request that names the transaction of its statement is refused inside a transaction or migration, and when an active transaction holds the id ([named transactions](../Protocol/requests.md#named-transactions)).

```sql
-- fails with INVALID_TRANSACTION_STATE
COMMIT;
```

To fix it, run the statement where it belongs: a schema change between `BEGIN MIGRATION` and `COMMIT MIGRATION` ([migrations](migrations.md)), or maintenance on its own. Not retryable. SQLSTATE class `25`.

### `INVALID_VALUE`

Messages include `Attempted to divide by zero.` and `LIMIT value must be positive, got 0 at position 29.`

A value cannot be held by its type, or lies outside what its clause accepts. Common cases:

- arithmetic that overflows or divides by zero, a cast that fails, or a `SUM` or `AVG` that overflows;
- a literal or parameter its field's type cannot hold, such as text that names no date, GUID or enum member, or a number DECIMAL cannot hold exactly;
- a count or a bound out of range, such as `LIMIT 0`, a negative `SKIP`, a statement timeout past 49.7 days or a `VECTOR` of another size than its field's;
- a destination or a backup the statement cannot use: a `BACKUP` destination, or a backup `RESTORE` or a retention plan's `KEEP BACKUPS` names, that is a directory rather than a file, and a `BACKUP` destination among the database's own files ([BACKUP](maintenance.md#backup));
- a restore of the other kind of backup, such as `RESTORE` of an identity backup or `RESTORE SERVER` of a database's ([RESTORE SERVER](maintenance.md#restore-server--verify));
- a WAL archive URI that embeds credentials, such as a password or a token in its query, which an archive provider takes from its own configuration instead;
- a session parameter value the parameter does not take, given by `SET` or, for a required parameter, at connect ([ConnectWithSessionParameters](../Protocol/connection.md#connectwithsessionparameters)).

```sql
-- fails with INVALID_VALUE
FROM [Shop].[Products] SELECT [Price] / 0 AS [Ratio];
```

To fix it, change the value. `TRY(<expression>)` turns an expression's failure into NULL ([TRY](functions.md#cast-try_cast-and-try)). Not retryable with the same value. SQLSTATE class `22`.

### `LIMIT_EXCEEDED`

Message, for example: `Nested write depth exceeded 100: the foreign-key cascades, trigger bodies and incremental materialized-view maintenance one write sets off share this bound. Possible circular reference or trigger chain.`

A statement goes past a fixed limit of the engine, which does not depend on load:

- text past a parser bound, such as too many fields, list entries, nesting levels or tokens;
- a schema nested deeper than 16 levels, or more `EXTENDS` bases or fields than a schema holds;
- a recursive `WITH` deeper than its limit, or writes that one write sets off nested deeper than 100 levels;
- a primary key or an attribution value larger than a page holds, or a partial index's filter longer than 4,096 bytes;
- a document larger than the configured maximum document size, or an array edit whose elements or bytes pass it.

A statement within the bounds whose nesting exhausts the execution stack fails with this code and `Statement nesting exhausts the execution stack; …` rather than ending the process. To fix it, split or simplify the statement. Not retryable. SQLSTATE class `54`.

### `MALFORMED_REQUEST`

The message names the field of the request that breaks its layout.

A request's body breaks the layout the [protocol](../Protocol/framing.md#malformed-frames) defines, such as a field cut short, bytes after the last field or text that is not UTF-8. The request runs nothing, and the connection keeps serving. A `ConnectWithSessionParameters` whose parameter list breaks its layout, such as a flag no release defines, a name given twice or a name with a character other than an ASCII letter, a digit, `_` and `.`, names the parameter's field, for example `ConnectWithSessionParameters.parameters[0].flags`, and never the name.

To fix it, correct the client that sent it. Not retryable. SQLSTATE `08P01`.

### `MATERIALIZED_VIEW_READ_ONLY`

Message, for example: `Materialized view backing '[Shop].[ProductSales]' is engine-owned and read-only to user DML.`

A write targets a materialized view, whose rows only the engine's maintenance writes.

```sql
-- fails with MATERIALIZED_VIEW_READ_ONLY
DELETE FROM [Shop].[ProductSales] WHERE [Sku] = 'ELE-2001';
```

To fix it, write the view's source collection ([materialized views](materialized-views.md)). Not retryable. SQLSTATE `55000`.

### `NO_DATABASE_SELECTED`

Message: `No database is selected: this connection reaches the server, not a database. Name a database at the end of the connection URL, such as tcps://localhost:5150/shop, or bind the shell to one with \c <database>.`

A statement that needs a database arrives on a server-level connection, which no database is bound to ([server-level connections](connecting.md#server-level-connections)). `SET`, `SHOW` and `RESET` of a session parameter run there, on the server's own database's settings. `SET STATEMENT TIMEOUT` fails with this code.

To fix it, connect to a database, with its name in the connection URL. Not retryable. SQLSTATE `3D000`.

### `NOT_NULL_VIOLATION`

Message, for example: `Field 'Name' is NOT NULL and cannot be omitted on '[Shop].[Products]'.`

A write sets a `NOT NULL` field to NULL, or leaves out one that has no default, including the primary key.

```sql
-- fails with NOT_NULL_VIOLATION
INSERT INTO [Shop].[Products] ([Sku]: 'TOY-4001', [Price]: 990, [Stock]: 5);
```

To fix it, give the field a value, or a default in a migration ([nullability](ddl.md#nullability)). Not retryable. SQLSTATE `23502`.

### `OBJECT_IN_USE`

Messages include `Cannot drop database 'shop' while connected to it. Disconnect first.` and `Value '2' is in use by collection '[Shop].[Orders]'. Provide a REPLACE value.`

A statement removes something that live state still uses: `ALTER ENUM … REMOVE VALUE` of a member stored documents hold, or `DROP DATABASE` or `REOPEN DATABASE` of the database the connection is bound to.

```sql
-- fails with OBJECT_IN_USE
DROP DATABASE [shop];
```

To fix it, add `REPLACE <value>` to `REMOVE VALUE` ([enums](enums.md)), or drop or reopen a database from a server-level connection ([database management](databases.md)). Not retryable while the use stands. SQLSTATE `55006`.

### `OBJECT_NOT_IN_PREREQUISITE_STATE`

Message, for example: `ALTER ENGINE RESUME: domain 'EngineWide' is not faulted; nothing to clear.`

The statement is valid, and what it targets is not in the state it requires:

- `CANCEL VERSION … UPDATE PREVIOUS` finds no version immediately before the cancelled one, or `SEAL` would freeze a document whose kept foreign key still acts in a gap of its target's history ([CANCEL VERSION](dml.md#cancel-version)).
- `ALTER COLLECTION … SET TEMPORAL FALSE` meets a version or an end scheduled after now, or `SET PRIMARY KEY` a field some version lacks.
- `ALTER ENGINE RESUME` names a domain that is not faulted, or whose fault only a reopen clears ([ALTER ENGINE RESUME](health.md#alter-engine-resume)).
- `CREATE VECTOR INDEX` runs after the vector plugin's change capture overflowed, which a reopen clears.
- Archive work runs on a database opened without a WAL archive: `ARCHIVE WAL`, `CREATE RESTORE POINT`, `BACKUP … REQUIRE PITR`, a point-in-time `RESTORE`, or a retention plan.
- A point-in-time restore names a backup whose `IsPointInTimeRecoveryCapable` was `FALSE`, one below the floor an applied retention plan set, or a target the archive does not cover. `APPLY WAL ARCHIVE RETENTION` names a plan with blockers ([point-in-time recovery](maintenance.md#wal-archiving-and-point-in-time-recovery)).
- A server plugin replays a captured row onto a temporal version whose window differs from the one it was captured from, or whose preceding version starts at another instant. Nothing of the row is written.
- [`ALTER SERVER HOLD FORMAT LEVEL AT <level>`](maintenance.md#alter-server-hold-format-level) names a level above the write format ceiling while a loaded plugin holds it. The message names the plugin, and nothing changes.
- `SET` or `RESET` names a plugin's setting that the plugin takes only when the connection opens ([plugin parameters](maintenance.md#plugin-parameters)).
- `DISCARD RESTORE` or `DISCARD RESTORE DATABASE` would withdraw a restore whose open already removed the database's WAL ([DISCARD RESTORE](maintenance.md#discard-restore)). The message is `An open began installing the restore claimed for '/data/shop.mnemic' and retired the recovery log of the file it replaces, so the restore can no longer be withdrawn. Open the database to finish the install, then stage again what it should hold.`
- A restore no open claimed would be withdrawn from a database that needs a WAL that is gone. The message is `The log '/data/shop.mnemic' needs is gone, so only the restore staged for it opens it. Open the database to install the restore, or stage another restore over it.`

```sql
-- fails with OBJECT_NOT_IN_PREREQUISITE_STATE
ALTER ENGINE RESUME 'EngineWide';
```

To fix it, establish the state first, as the message says. Not retryable. SQLSTATE `55000`.

### `PLUGIN_VETO`

The message lists each plugin's objection with the plugin's id.

A plugin's read gate or write guard refused the statement. A gate that failed counts as an objection ([`HOOK_READGATE_FAILED`](#hook_readgate_failed), [`HOOK_WRITEGUARD_FAILED`](#hook_writeguard_failed)).

To fix it, meet the plugin's policy, as its objection says. Not retryable while the policy holds. No SQLSTATE analogue.

### `PROTOCOL_VERSION_UNSUPPORTED`

Message: `Protocol version <n> is unsupported; this server accepts version 1.`

A client connects with another protocol version than the server's. The server refuses the connection before sign-in ([compatibility](../compatibility.md)).

To fix it, use a client of the server's major version. Not retryable. SQLSTATE `0A000`.

### `RANGE_LITERAL_OUT_OF_SIGNED_RANGE`

Message: `Range comparison against '3000000000' on an INT32 field is not supported: INT32 is stored signed, so a value outside its signed range has no defined ordering. Use an equality comparison, or store the value in a wider integer type.`

An ordered comparison (`<`, `<=`, `>`, `>=` or a `BETWEEN` bound) of an integer field with a whole number outside the field's signed range. Equality with such a number matches no row and fails nothing.

```sql
-- fails with RANGE_LITERAL_OUT_OF_SIGNED_RANGE
FROM [Shop].[Products] WHERE [Stock] > 3000000000;
```

To fix it, compare with a number in the field's range, or store the value in a wider integer type ([comparison value notes](queries.md#comparison-value-notes)). Not retryable. SQLSTATE `22003`.

### `READ_PAST_DAMAGE_ACTIVE`

Messages include:

- `<statement> cannot run while the session reads past damage. Run RESET read_past_damage first.`
- `<collection> cannot be read in a transaction while the session reads past damage. Run RESET read_past_damage first.`, or `in a migration`.
- `<collection> cannot be read with LAST PER, and with IN BETWEEN for every version, while the session reads past damage. Run RESET read_past_damage first.`

The connection has [`read_past_damage`](maintenance.md#set-show-and-reset) `'ON'`, and with it only reads. A statement that writes could store rows that are older than they should be or were deleted. A query in a transaction or a migration would pass over what the session itself has written there.

To fix it, run `RESET read_past_damage`, and then the statement again. To [save the rows of a damaged collection](../troubleshooting.md#save-the-rows-of-a-damaged-collection), query it outside a transaction. Not retryable. No SQLSTATE analogue.

### `RESERVED_NAME`

Messages include `Field name 'Meta' is reserved for internal use.` and `Invalid database name: '_master'. The name '_master' is reserved for the internal catalog.`

A definition uses a name the engine keeps for itself: a field or discriminator named `Meta` or `Envelope`, a name holding field-path syntax or a materialized view's backing segment, or a database named `_master` or a Windows device name, such as `CON`.

```sql
-- fails with RESERVED_NAME
CREATE DATABASE [_master];
```

To fix it, choose another name. Not retryable. SQLSTATE `42939`.

### `RESERVED_NAMESPACE`

Messages include `Cannot INSERT on '[Mnemic].[Health]': virtual system collections are read-only metadata views.` and `Cannot create collections in the [Mnemic] or [Mnemic.*] namespace. It is reserved for internal use.`

A statement writes, or creates an object, in the `[Mnemic]` namespace, which holds the system collections.

```sql
-- fails with RESERVED_NAMESPACE
INSERT INTO [Mnemic].[Health] ([Domain]: 'EngineWide');
```

To fix it, use a namespace of your own. Not retryable. SQLSTATE `42939`.

### `REVISION_MISMATCH`

Message, for example: `Optimistic concurrency conflict. Expected revision 7, actual 1.`

An `EXPECTED REVISION` precondition fails: the document is at another revision, or its current version is gone. A temporal `UPDATE` checks the revision of the version valid at its `VALID FROM`, and `ALTER DIAGRAM` the diagram's.

```sql
-- fails with REVISION_MISMATCH
UPDATE [Shop].[Products] SET ([Stock]: 11) WHERE [Sku] = 'ELE-2001' EXPECTED REVISION 7;
```

To fix it, read the document again and decide whether the change still applies ([EXPECTED REVISION](dml.md#expected-revision)). Not retryable unchanged: the statement names the stale revision. SQLSTATE `55000`.

### `SCHEMA_LEVEL_MISMATCH`

Message: `Schema level mismatch: expected 0 but database is at 2.`

`BEGIN MIGRATION` names another level than the database's schema level, usually because another migration already ran.

```sql
-- fails with SCHEMA_LEVEL_MISMATCH
BEGIN MIGRATION 0;
```

To fix it, read the level, `FROM [Mnemic].[Migrations]` lists it, and decide which migration still applies ([BEGIN MIGRATION](migrations.md#begin-migration)). Not retryable unchanged. SQLSTATE `55000`.

### `STRUCTURAL_CHANGE_REQUIRES_STATEMENT`

Messages include:

- `Creating the collection '[Shop].[Orders]' cannot happen outside an MQL statement while a plugin takes part in this database's commits: make the change with an MQL statement, and open an existing collection only with options that match its definition.`
- For a restore, which no statement can carry either, `Restoring a backup over this database cannot happen while a plugin takes part in this database's commits: it would replace the database underneath that plugin; restore while no plugin takes part in its commits, or check the backup without replacing the database, as VERIFY RESTORE does.`
- For a withdrawal of a staged restore, `Withdrawing the restore staged for this database cannot happen while a plugin takes part in this database's commits: the plugin that staged it withdraws it.`

A server plugin takes part in each commit of the database, and an application that embeds the engine, or a plugin, changed the database's structure through an engine API instead of an MQL statement. Only a statement's text can be handed to the plugin, so these calls are refused: creating a collection, opening an existing one with options that differ from its definition, altering, renaming or dropping a collection, and defining or dropping an index. So are registering or dropping an enum or named type, renaming a namespace, setting the created-by policy, and restoring a backup over the database through the engine's restore calls, as a [`RESTORE DATABASE`](maintenance.md#restore-database--verify) of the database while it is open does. The call is refused before its change takes effect, or the commit that carries the change is refused before it takes part, so nothing of it remains. Collections in the `[Mnemic]` and `[Mnemic.*]` system namespaces are never refused, verifying or rehearsing a point-in-time restore, which leaves the database unchanged, stays allowed, and so does a plugin's snapshot install, which only stages an image that the next open of the database installs.

To fix it, make the change with an MQL statement, such as [`CREATE COLLECTION`](ddl.md#create-collection) or [`ALTER COLLECTION`](ddl.md#alter-collection), open an existing collection only with options that match its definition, or restore while no plugin takes part in the database's commits. Not retryable unchanged. SQLSTATE `0A000`.

### `STRUCTURAL_STATEMENT_NOT_REPRODUCIBLE`

Messages include:

- `RESTORE cannot run while a plugin takes part in this database's commits: it would replace the database underneath that plugin; restore while no plugin takes part in its commits, or check the backup with VERIFY RESTORE.`
- `DISCARD RESTORE cannot run while a plugin takes part in this database's commits: it would withdraw a restore that a plugin taking part in commits staged; that plugin withdraws it.`
- For a plugin's statement, `<statement> cannot run while a plugin takes part in this database's commits: it is a plugin statement that defines structure of the plugin's own, which another engine can reproduce only from text its plugin gives for a statement that commits on its own; run it while no plugin takes part in the database's commits.`
- For a plugin's statement whose plugin gives no such text, `<statement> cannot run while a plugin takes part in this database's commits: its plugin gives no text that reproduces it, as for a statement that reads a parameter its text cannot carry; write the values into the statement, or run it while no plugin takes part in the database's commits.`

A server plugin takes part in each commit of the database, and the statement would change the database in a way the plugin cannot be handed as the statement's text. These statements do:

- a [`RESTORE … VERIFY`](maintenance.md#restore--verify), with or without `USING ARCHIVE`, which would replace the database underneath the plugin
- a [`DISCARD RESTORE`](maintenance.md#discard-restore), which would withdraw a restore the plugin staged
- a statement a plugin adds to MQL that changes the database and needs DDL permission, which defines structure of that plugin's own that no user row carries
- a statement that reads a parameter its text cannot carry

A plugin's statement runs all the same when it commits on its own and its plugin gives the text that reproduces it, every parameter written in as its value, as [`CREATE VECTOR INDEX` and `DROP VECTOR INDEX`](vectors.md#vector-indexes) do unless the index's `WHERE` reads a parameter. The statement is refused before it runs, so nothing changed. [`VERIFY RESTORE`](maintenance.md#verify-restore), which replaces nothing, stays allowed.

A statement in a migration that writes rows is refused too when it writes them outside the steps whose rows the plugin is handed as written. These steps do:

- filling a materialized view, and the referential actions for the keys it loses when it is refreshed or rebuilt
- reconciling an incremental view at `COMMIT MIGRATION`
- the deletes of `DROP SUBTYPE`
- the referential actions of `DROP COLLECTION`
- the rewrite of `ALTER ENUM … REPLACE`

That refusal comes as the statement writes the rows, and the migration rolls back, so nothing it changed remains.

To fix it, restore the database, or run the plugin's statement, while no plugin takes part in its commits, write the parameter's value into the statement, or run the migration while no plugin takes part in the database's commits. Not retryable. SQLSTATE `0A000`.

### `SYNTAX_ERROR`

Message, for example: `Expected FROM but found 'SELECT' (Select) at position 0.`

The text does not parse, so nothing ran. An open migration rolls back, and an open transaction becomes abort-only. A statement that carries a credential, such as `CREATE USER … WITH PASSWORD`, reports a message that withholds its text ([auth administration](auth-admin.md)). Well-formed text past a parser bound fails with [`LIMIT_EXCEEDED`](#limit_exceeded) instead, and a well-formed literal outside its clause's range with [`INVALID_VALUE`](#invalid_value).

The parser messages SQL users meet most are in [common mistakes](#common-mistakes). Not retryable. SQLSTATE `42601`.

### `TRIGGERED_DATA_CHANGE_VIOLATION`

Messages include `A BEFORE trigger cannot recursively mutate its pending source row in '<collection>'.` and `Incremental materialized view maintenance cycle detected for '<view>'. The source write and derived backing update were rolled back together.`

A change a statement set off would change a row the statement is already changing: a `BEFORE` trigger's body writes its own pending row, or a trigger on a maintained view writes back into the view's source. Everything rolls back.

To fix it, change the trigger so that it writes other rows ([triggers](triggers.md)). Not retryable. SQLSTATE `27000`.

### `TX_ABORTED`

Messages include `Current transaction is aborted — commands ignored until ROLLBACK (or COMMIT, which rolls back). First failure: <message>` and, at a `COMMIT`, `COMMIT refused — the transaction was aborted by an earlier failed statement and has been rolled back. First failure: <message>`

A statement other than `ROLLBACK` reaches an explicit transaction that is over. An earlier statement failed and made it abort-only, a request the server did not run aborted it, or the session lost it, because the server rolled back an idle transaction or one its fenced database would refuse to commit, or the creator of a joined one ended it. Nothing of the transaction commits:

```sql
-- fails with UNIQUE_VIOLATION
BEGIN TRANSACTION;
INSERT INTO [Shop].[Products] ([Sku]: 'ELE-2001', [Name]: 'Aurora headphones', [Price]: 2490,
  [Stock]: 1);
```

```sql
-- fails with TX_ABORTED
FROM [Shop].[Products] SELECT [Sku];
```

```sql
ROLLBACK;
```

To fix it, `ROLLBACK`. Whether running the transaction again can succeed is the first failure's class to say. A transaction rolled back because its database became fenced, and not already aborted by a failed statement, names the class and code its commit would have met, which its `COMMIT` fails with ([fenced databases](health.md#read-only-draining-and-fenced-databases)). A client that asks for it reads that class and code in place of `TX_ABORTED` for every statement of such a transaction ([features](../Protocol/connection.md#features)). Any other lost transaction reports no failure, so that is the application's decision ([a failed statement aborts the transaction](transactions.md#a-failed-statement-aborts-the-transaction)). Not retryable. SQLSTATE `25P02`.

### `TX_ALREADY_COMPLETED`

Message: `Transaction already completed.`

A commit, a rollback or a write reaches a transaction that is already over, such as one that lost a race to another completer. A second `COMMIT` on a connection fails with [`INVALID_TRANSACTION_STATE`](#invalid_transaction_state) instead.

To fix it, complete each transaction once ([.NET transactions](../Clients/DotNet/transactions.md)). Not retryable. SQLSTATE class `25`.

### `TYPE_MISMATCH`

Message, for example: `UPPER argument must be a string; got DECIMAL.`

A value has a type its position cannot take:

- a function's argument of a kind it does not read, or arithmetic on text, a date, a BOOL or a GUID;
- an ordered comparison of values without a common order, such as a date with a number, or a join key of another type;
- a document literal for a scalar field, or a bare value for an object;
- a set operation's or a recursive query's branches of different types, including a NULL a recursive member gives a column its seed declares non-null.

```sql
-- fails with TYPE_MISMATCH
FROM [Shop].[Products] SELECT UPPER([Price]) AS [Label];
```

To fix it, pass a value of the type the position takes, or `CAST` it ([functions](functions.md)). Not retryable. SQLSTATE `42804`.

### `UNIQUE_VIOLATION`

Message, for example: `Duplicate primary key: document with ID 'ELE-2001' already exists in collection '[Shop].[Products]'.`

A write repeats a primary key, or a value a `UNIQUE` index holds for another document. On a temporal collection the value repeats in an overlapping validity interval.

```sql
-- fails with UNIQUE_VIOLATION
INSERT INTO [Shop].[Products] ([Sku]: 'ELE-2001', [Name]: 'Aurora headphones', [Price]: 2490,
  [Stock]: 1);
```

To fix it, change the value, or write with `ON CONFLICT` to skip or update the document that holds it ([upserts](dml.md#insert--on-conflict-upsert)). Not retryable: the same write collides again. An insert that leaves out an `AUTOINCREMENT` key is the exception: it fails when another session [forces](dml.md#force-id) the number it was given, and gets the next number when you send it again, in a transaction after `ROLLBACK`. SQLSTATE `23505`.

### `UNKNOWN_FIELD`

Message, for example: `Column 'Colour' does not exist. Available columns: Sku, Name, Price, Stock, Tags, Dimensions, Embedding, Meta`

A projection, filter, ordering, grouping, join key, index, assignment or other clause names a field its relation does not declare.

```sql
-- fails with UNKNOWN_FIELD
FROM [Shop].[Products] SELECT [Colour];
```

To fix it, check the name against the list the message gives, or `DESCRIBE COLLECTION` ([fields a relation does not declare](joins.md#fields-a-relation-does-not-declare)). Not retryable. SQLSTATE `42703`.

### `UNKNOWN_FUNCTION`

Message, for example: `Unknown function 'SOUNDEX'.`

A call names a function MQL does not have, or an `OVER` names no window function MQL supports, such as `FIRST_VALUE`. The statement fails when it binds, in every clause and over any input, including an empty collection and `EXPLAIN`.

```sql
-- fails with UNKNOWN_FUNCTION
FROM [Shop].[Products] SELECT SOUNDEX([Name]) AS [Sound];
```

To fix it, use a function [functions](functions.md) or [window functions](windows.md#functions) lists. Not retryable. SQLSTATE `42883`.

### `UNKNOWN_OBJECT`

Message, for example: `Unknown subtype 'cash'. Known subtypes: card, invoice.`

A statement names something that is not in scope, other than a collection: an alias, a subtype, a type, an enum, a view, an index, a trigger, a namespace, a database, a session parameter, a transaction or a subscription. A missing collection fails with [`COLLECTION_NOT_FOUND`](#collection_not_found). A connect that gives a required session parameter the database does not have fails with this code too, naming only that parameter, and the connection stays open ([ConnectWithSessionParameters](../Protocol/connection.md#connectwithsessionparameters)).

```sql
-- fails with UNKNOWN_OBJECT
FROM [Shop].[Payments] WHERE SUBTYPE IS [cash];
```

To fix it, check the name, as the message lists the known ones. Not retryable. SQLSTATE `42704`.

### `UNKNOWN_OPCODE`

Message: `Unknown opcode: 0x<nn>`

A client sent a request frame of a kind the server does not take. The server answers that request with this code and keeps the connection ([framing](../Protocol/framing.md)).

To fix it, correct the client. Not retryable. SQLSTATE `08P01`.

### `UNKNOWN_PARAMETER`

Message: `Parameter '@maxPrice' was not provided.`

A statement reads a parameter the request does not bind, including an operand of `SUBSCRIBE` or `UNSUBSCRIBE`. Every clause that reads a parameter refuses an unbound one in this one wording.

```sql
-- fails with UNKNOWN_PARAMETER
FROM [Shop].[Products] WHERE [Price] < @maxPrice;
```

To fix it, bind the parameter with the statement ([parameters](parameters.md)). Not retryable unchanged. SQLSTATE `42P02`.

### `VIEW_READ_ONLY`

Message: `View '[Shop].[InStock]' is read-only and cannot be used as a DML target.`

A write (`INSERT`, `UPDATE`, `REPLACE`, `DELETE`, `SEAL`, `UNSEAL` or `CANCEL VERSION`) targets a plain view, which is a stored query.

```sql
-- fails with VIEW_READ_ONLY
UPDATE [Shop].[InStock] SET ([Stock]: 1) WHERE [Sku] = 'ELE-2001';
```

To fix it, write the collection the view reads ([views](views.md)). Not retryable. SQLSTATE `55000`.

### `WAL_ARCHIVE_DESTINATION_UNSUPPORTED`

Message, for example: `The WAL archive destination failed its immutable create-if-absent capability proof.`

The WAL archive location cannot hold the archive: its storage lacks a guarantee the archive relies on, or failed to prove one when the database opened over it. The archive needs immutable objects created only if absent, a conditional replace that refuses a stale one, durable reads after an acknowledgement and bounded streaming reads. Nothing is published.

To fix it, move the archive to storage that keeps these guarantees, such as a local volume, and open the database again ([point-in-time recovery](../wal-archiving-pitr.md)). Not retryable unchanged. No SQLSTATE analogue.

### `WAL_ARCHIVE_RETENTION_PLAN_STALE`

Message, for example: `The archive, its recovery floors or the backups the statement keeps changed after the retention plan was made, so planning them again gives another plan. Plan again and review the new plan.`

`APPLY WAL ARCHIVE RETENTION` names a plan that does not describe the archive as it is: since `PLAN WAL ARCHIVE RETENTION` made it, a timeline's manifest, a recovery floor, the kept backups or the archive's progress changed. A digest no plan returned fails the same way. Nothing is removed.

To fix it, plan again, review the new plan and apply its digest ([WAL archive retention](maintenance.md#wal-archive-retention)). Not retryable unchanged. No SQLSTATE analogue.

### `WAL_ARCHIVE_TIMELINE_NOT_FOUND`

Message: `The WAL archive '<archive>' holds no timeline <timeline> of database <database>. <what to do>`

A WAL archive location holds no timeline the database needs from it: the one its WAL archives to, when it opens with the archive, the one a backup replays from, for `RESTORE … USING ARCHIVE` or `VERIFY RESTORE`, or one a retention statement keeps. The archive was moved, or the statement names another archive's location. Nothing is opened, staged or published.

To fix it, name the location that holds the timeline ([point-in-time recovery](../wal-archiving-pitr.md)). A database pointed at a new, empty location keeps archiving its timeline, so it opens only over that timeline's archive. Not retryable. SQLSTATE `58P01`.

### `WAL_ARCHIVE_WRITER_IN_USE`

Message, for example: `WAL archive writer ownership for database '<id>' is held by another process or owner: its lock file '<file>' is locked. One writer at a time may hold it.`

One writer at a time writes a database's folder of the WAL archive, the folder its database id names, and its active WAL. An open of the database, which a connect or `REOPEN DATABASE` makes, `RESTORE … USING ARCHIVE`, an offline WAL tail capture or `APPLY WAL ARCHIVE RETENTION` finds that another open holds them, in this server or in another that writes the same archive, such as a second copy of the database. A publication that finds a progress record of the timeline that another writer published since this one published its own is refused the same way, with the message `Mutable WAL archive metadata changed since its expected generation was read.` A progress record changed into bytes no writer publishes, or removed, is [`WAL_ARCHIVE_DAMAGED`](#wal_archive_damaged) instead. Nothing is opened, published or changed.

To fix it, find the other writer of the archive, and close or drop it, then open the database again ([point-in-time recovery](../wal-archiving-pitr.md)). Not retryable while the other writer holds the archive. SQLSTATE `55006`.

### `WAL_ARCHIVE_WRITER_LOCK_UNVERIFIED`

Message, for example: `WAL archive writer ownership for database '<id>' cannot be proved exclusive: the file system or host of its lock file '<file>' does not enforce file locks.`

The engine cannot prove that it alone writes a database's folder of the WAL archive, or its active WAL: the lock file cannot be opened, such as one the server may not write, or the file system or host does not enforce file locks, so a second writer could go unnoticed. Nothing is opened or published.

To fix it, keep the archive and the WAL on a volume with working file locks that the server can write ([point-in-time recovery](../wal-archiving-pitr.md)). Not retryable unchanged. No SQLSTATE analogue.

### `WRONG_OBJECT_TYPE`

Message, for example: `AS OF is not valid on non-temporal collection '[Shop].[Products]'. Only temporal collections support point-in-time queries.`

A clause is applied to a kind of relation that cannot support it, such as `AS OF`, a validity window, `DELETE … AT`, `LAST PER` or `SUBTYPE` on a collection without versions or subtypes, a view, a system collection or a `SERIES`, or a collection's DDL on a view.

```sql
-- fails with WRONG_OBJECT_TYPE
FROM [Shop].[Products] AS OF '2026-01-01T00:00:00Z';
```

To fix it, apply the clause to a relation of the kind it takes, such as a temporal collection ([temporal queries](temporal.md)). Not retryable. SQLSTATE `42809`.

## Conflict

A `Conflict` error means another transaction's commit, or the engine's budget for old versions, made this transaction's work invalid. Run the whole transaction again: a new attempt reads a new snapshot ([what a server transaction gets](transactions.md#what-a-server-transaction-gets)), and a transaction function does it for you ([isolation levels](transactions.md#isolation-levels)).

### `SNAPSHOT_SCHEMA_CHANGED`

Message, for example: `The schema of [Shop].[Products] changed after this transaction's snapshot was taken, so the transaction cannot read it without mixing schema generations. Retry the transaction; a new one reads the published schema.`

A transaction reads a collection or materialized view that a migration changed, created or re-created after the transaction began. A transaction's snapshot ([what a server transaction gets](transactions.md#what-a-server-transaction-gets)) holds data, not schema, so the read fails rather than mix two schemas or answer without rows its snapshot cannot see ([schema changes](transactions.md#schema-changes)). The message names the cause:

| Cause | Message |
|---|---|
| A migration published a new schema of the collection | `The schema of [Shop].[Products] changed after this transaction's snapshot was taken, so the transaction cannot read it without mixing schema generations. Retry the transaction; a new one reads the published schema.` |
| A migration replaced the rows of the materialized view, by `REFRESH`, `ALTER MATERIALIZED VIEW` or a change to a collection the view reads ([REFRESH](materialized-views.md#refresh-materialized-view)), or dropped and created the collection again, also by building it under another name and renaming it | `[Shop].[StockSnapshot] was replaced by a new generation of its rows after this transaction's snapshot was taken, so the transaction cannot read it. Retry the transaction; a new one reads the replacement.` |
| A migration created the collection or the materialized view ([migrations](migrations.md)) | `[Shop].[Returns] was created after this transaction's snapshot was taken, so the transaction cannot read it. Retry the transaction; a new one reads it.` |

To fix it, run the whole transaction again. Retryable. SQLSTATE `40001`.

### `SNAPSHOT_TOO_OLD`

Message: `The snapshot at commit sequence <n> is too old: a later commit needed the history it held to stay within the snapshot history budget, so its reads can no longer see the state they began from. Retry the transaction; a new one reads a new snapshot.`

A transaction's read fails because later commits needed the old versions its snapshot held ([what a server transaction gets](transactions.md#what-a-server-transaction-gets)). A commit that would take the kept history past its budget ends the oldest open snapshots and frees what only they could read. The writer commits, and the ended snapshot's next read fails. The budget is one for every database of a server, `MNEMIC_SNAPSHOT_HISTORY_BYTES` ([the history budget](transactions.md#the-history-budget)).

To fix it, run the whole transaction again. When it happens often, keep transactions short, or raise the budget ([configuration](../configuration.md#memory-settings)). Retryable. SQLSTATE `72000`.

### `TX_CONFLICT_FWW`

Messages include `Write conflict on page <n>: transaction <n> (<transaction>) conflicts with <n> (<transaction>).`, `A commit after this transaction's snapshot removed the row of '[Shop].[Products]' it writes; retry the transaction.` and `A streaming index read of '[Shop].[Products]' could not follow a concurrent commit's index changes; retry the query.`

Another transaction wrote the same document first: it holds the document's pages, it committed a change to the document after this transaction's snapshot, or it inserted the key an upsert's conflict target names after the snapshot. A trigger body's write is its transaction's write and meets the rule too. Maintaining an incremental view meets the same rule: a recomputation from rows a commit after the snapshot changed fails, and so does a write to the source of a view that recomputes its whole query while another open transaction maintains that view. The first writer wins, and this transaction's write fails ([what a server transaction gets](transactions.md#what-a-server-transaction-gets)).

To fix it, run the whole transaction again, which reads the committed change. Retryable. SQLSTATE `40001`.

### `TX_CONFLICT_SERIALIZABLE`

Message, for example: `Serializable transaction <id> read collection <id> at mutation CSN <n>, but it is now <n>; commit aborted to preserve serializability.`

A `SERIALIZABLE` transaction's `COMMIT` finds that a collection it read changed after the read, so committing could give a result no serial order gives ([SERIALIZABLE](transactions.md#serializable)).

To fix it, run the whole transaction again. Retryable. SQLSTATE `40001`.

## Transient

A `Transient` error means the engine was busy or changing when the statement ran, such as a lock held too long or a schema change in flight. Nothing the statement asked for was committed. Wait a moment and run the statement again, or the whole transaction when it ran in one.

### `AUDIT_UNAVAILABLE`

Message: `Operation refused: its authorization audit record could not be persisted under AuditFailureMode.<mode>.`

The server could not record a statement's authorization in its audit trail, and its audit policy refuses work it cannot record ([audit](../security.md#audit)).

To fix it, restore the audit trail's storage, then run the statement again. Retryable. No SQLSTATE analogue.

### `AUTHORIZATION_STATE_UNKNOWN`

Message: `Statement refused: the outcome of a change to the authorization state is not known until the master database reopens, which a restart of the server does.`, or for a sign-in `Authentication is unavailable: …`, and for a server plugin's question about what a user holds `Authorization is unavailable: …`.

A change of the server's users, roles or grants failed, and whether it committed is known only once the server's own database reopens and its recovery runs, as after the write fault [`WAL_FLUSH_FAILED`](#wal_flush_failed). Until then the server refuses every sign-in and every statement of a session but `sa`'s, since it cannot tell what each session may do. Sessions of `sa` keep working, and so does a statement a server plugin adds that needs no permission ([troubleshooting](../troubleshooting.md#sign-ins-and-statements-fail-with-authorization_state_unknown)).

To fix it, restart the server once the fault beneath is corrected, then sign in and run the statement again. Retryable. No SQLSTATE analogue.

### `AUTHORIZATION_UNAVAILABLE`

Message: `Authorization is unavailable: no server run serves the server's users, roles and grants, as while its plugins start and once it stopped.`

A server plugin asked whether a user holds a server permission, `ServerMonitor` or `ServerOperator`, while the server could not tell: while its plugins start, before it serves, or once it stopped. Only a server plugin meets it.

To fix it, ask again once the server runs. Retryable. No SQLSTATE analogue.

### `CASCADE_PLAN_STALE`

Message, for example: `View '<view>' changed while CASCADE …; CASCADE made no changes.`, which says `was replaced` for a view replaced in that time.

A `DROP … CASCADE` found a dependent view changed or replaced between planning the drop's order and dropping it, and made no changes ([views](views.md)).

To fix it, run the statement again: a new plan reads the current views. Retryable. SQLSTATE `40001`.

### `CATALOG_PUBLICATION_RETRY`

Message, for example: `Statement yielded for atomic catalog publication; retry the statement.`

A migration or a schema change published new definitions while the statement ran against the old ones, so the statement stopped rather than go on with them. Maintenance such as `ANALYZE` or `DEFRAGMENT` yields the same way. A statement that its caller, a deadline or an operator cancelled first reports that cancellation instead. A statement the publication stopped whose work the engine refused before it applied anything also reports this code, as 1.0 did, in place of [`STRUCTURAL_WRITE_UNAVAILABLE`](#structural_write_unavailable) for a write or an index change whose collection's admission was closed, or [`SCHEMA_GENERATION_CHANGED`](#schema_generation_changed) for a read that could not start under the definitions it was prepared against. A statement that failed for a reason of its own before it could stop reports that failure instead, such as [`COMMIT_OUTCOME_UNKNOWN`](#commit_outcome_unknown) for a commit whose outcome is unknown, which no client retries, or an error a plugin raised.

To fix it, run the statement again: it reads the new definitions. Retryable. SQLSTATE `40001`.

### `CHANGE_STAGING_TIMEOUT`

Message: `The commit participant did not take part of the transaction's changes within the commit participant deadline; nothing was committed.`

A server plugin takes part in each commit of the database and takes a transaction's changes in parts while the transaction runs. It did not take one part within its deadline ([`MNEMIC_COMMIT_PARTICIPANT_DEADLINE`](../configuration.md#locks-and-commits)), so the statement that handed it over failed and nothing was committed. Outside a transaction, the statement wrote nothing. Inside one, the transaction becomes abort-only, and its `COMMIT` fails with [`TX_ABORTED`](#tx_aborted) and rolls it back ([transactions](transactions.md)).

To fix it, run the transaction again, once the plugin answers in time. Retryable. No SQLSTATE analogue.

### `COMMITS_CLOSING`

Message: `The engine is closing, so it refused the commit and nothing was committed. Run the transaction again once the database is open.`

The database was closing, as when the server stops or `REOPEN DATABASE` closes it, while a server plugin takes part in each of its commits. A commit the plugin had not received yet is refused and writes nothing. The commits the plugin had already received get a short grace period, 10 seconds by default, for the plugin to answer, and each finishes with that answer. One the plugin has not answered when the grace period ends returns [`COMMIT_OUTCOME_UNKNOWN`](#commit_outcome_unknown).

To fix it, run the transaction again once the database is open. Retryable. No SQLSTATE analogue.

### `DATABASE_DROP_IN_PROGRESS`

Message: `Database 'shop' is being dropped. Retry once the drop has completed.`

A connect, `CREATE DATABASE`, `DROP DATABASE` or `REOPEN DATABASE` names a database whose drop is still closing it and deleting its files ([DROP DATABASE](databases.md#drop-database)). The same code answers for a database whose create the server cannot settle until it starts again or reopens its own database, because whether its registration was saved is unknown (`Database 'shop' was being created, and the server cannot tell whether its registration committed. …`). It also answers for a name whose earlier create or drop left files the server could not delete yet.

To fix it, run it again once the drop finishes, or once the server has restarted, or reopened its own database, for a create it could not settle. The name is free then, or the database is there, and a second `DROP` of a dropped name fails with [`UNKNOWN_OBJECT`](#unknown_object). Retryable. SQLSTATE `55006`.

### `DATABASE_OPENING`

Message: `The database is still opening and takes no work yet. Retry once it is open.`

A server plugin's own work, such as a background job, reached the database before its open had finished, and nothing was done. A client never sees this for its own statements, because the server lets no client into a database until its open has finished.

To fix it, retry once the database is open. The plugin's author can have the work wait for the open instead. Retryable. SQLSTATE `57P03`.

### `DEADLOCK`

Message: `Transaction <id> was chosen as the victim of a lock-wait deadlock (<n>-transaction cycle) — caller should back off and retry the transaction.`

Transactions waited for each other's locks in a cycle, and the engine ended one of them, the one that had changed the fewest pages. [`LOCK_TIMEOUT`](#lock_timeout) is a wait that ran out without a cycle.

To fix it, run the whole transaction again. When it happens often, take locks in the same order in every transaction. Retryable. SQLSTATE `40P01`.

### `ENGINE_DRAINING`

Message: `INSERT: Engine is draining — <reason>`

The database's role is `Draining`, which a plugin set to take it out of service in steps. Work already begun finishes, and a new transaction, migration or write outside one fails ([read-only, draining and fenced databases](health.md#read-only-draining-and-fenced-databases)).

To fix it, run it again once the role changes, or against another database. Retryable. SQLSTATE `57P03`.

### `FAULT_STATE_CHANGED`

Message: `ALTER ENGINE RESUME: fault state for domain '<domain>' changed concurrently; inspect [Mnemic].[Health] and retry.`

`ALTER ENGINE RESUME` found the domain's fault replaced by a new one, or cleared by another resume, after it read it, and cleared nothing.

To fix it, read `[Mnemic].[Health]` again and resume the fault it shows ([ALTER ENGINE RESUME](health.md#alter-engine-resume)). Retryable. No SQLSTATE analogue.

### `FK_CASCADE_SOURCE_CHANGED`

Message, for example: `Foreign-key cascade source '<collection>' changed after its reference probe.`

A document that a foreign key's `Cascade` or `SetNull` action was to change changed after the action checked it. The statement rolls back.

To fix it, run the statement again. Retryable. SQLSTATE `40001`.

### `LOCK_TIMEOUT`

Message: `Bounded wait on lock '<lock>' exceeded <n> ms — caller should back off and retry.`

An operation waited for a lock longer than its bound, 30 seconds by default, such as a write behind a schema change or a migration behind running statements. `MNEMIC_LOCK_TIMEOUT` sets the bound of a lock, and `MNEMIC_MIGRATION_DRAIN_TIMEOUT` that of a migration's wait for running statements ([locks and commits](../configuration.md#locks-and-commits)). The message names the lock and how long the wait took.

To fix it, run it again, and keep transactions and migrations short ([limits and background work](../configuration.md#limits-and-background-work)). Retryable. SQLSTATE `55P03`.

### `MASTER_DATABASE_REOPENING`

Message: `The server's own database is reopening. Retry.`

A server plugin was reopening the server's own database in process to clear a fault that only a reopen clears. Meanwhile a connect arrived, or an operation that reads or changes the server's list of databases or the server's own database, such as a server plugin creating, dropping or listing databases or reading one of its collections in the server's own database. Nothing was done, and a refused connect leaves its connection open, unless its session sent a connect before the reopen began, which the reopen ends.

To fix it, run it again once the reopen completes. Retryable. No SQLSTATE analogue.

### `MIGRATION_CONFLICT`

Message, for example: `Collection '<collection>' is being created by a concurrent migration; this migration conflicts on that name and must be retried.`

A migration conflicted with a schema change another session published, such as one creating the same name or an online index build, and rolled back.

To fix it, check that the change is still wanted, then run the migration again ([concurrent migrations](migrations.md#concurrent-migrations)). Retryable. SQLSTATE `40001`.

### `MIGRATION_IN_PROGRESS`

Message: `A migration is already in progress on this database. Retry after it completes.`

Another session holds the database's migration. One migration runs at a time.

To fix it, run `BEGIN MIGRATION` again with the same level once the other ends. When it committed, the level has moved and the retry fails with [`SCHEMA_LEVEL_MISMATCH`](#schema_level_mismatch). Retryable. SQLSTATE `55006`.

### `READ_PAST_DAMAGE_WRITES`

Message: `Other sessions wrote <collection> while its rows were read past damage, so a row can be missing from what was read, or be there twice. Stop writing to it, and run the query again.`

A query with [`read_past_damage`](maintenance.md#set-show-and-reset) gave its rows, and other sessions wrote the collection meanwhile. A write moves a row to another page, which the query can have passed already.

To fix it, stop the writes, as when you [save the rows of a damaged collection](../troubleshooting.md#save-the-rows-of-a-damaged-collection), and run the query again. Retryable. No SQLSTATE analogue.

### `SCHEMA_GENERATION_CHANGED`

Message, for example: `The query stream cannot start because its schema generation changed after the query was prepared; retry the statement so it reads the published generation.`

A read prepared against a collection's schema started after a migration replaced that schema, so it failed rather than read rows under the wrong layout. Inside a migration, rows a statement returned lazily meet it when a later statement of the migration changes the collection they read.

A statement that reads a collection while the migration that created, re-created or replaced it commits waits until the commit is visible, and then reads its rows. That holds for a materialized view a `REFRESH` replaced ([REFRESH](materialized-views.md#refresh-materialized-view)), and wherever the statement reads the collection, in a subquery or a lateral apply too. The wait ends as the statement does, when it is cancelled, reaches its timeout or a migration drains it. Only a statement that cannot wait fails with this code, before it returns any row: one in work a commit is waiting for, such as a plugin's commit participant. Its message is then `[Shop].[StockSnapshot] was replaced by a new generation of its rows that this statement's snapshot does not cover; retry the statement so it reads the replacement.` For a collection the migration created, it is `[Shop].[Returns] was created by a commit that this statement's snapshot does not cover; retry the statement so it reads it.`

To fix it, run the statement again. Retryable. SQLSTATE `40001`.

### `SESSION_ENDED`

Message, for example: `The session was ended by the server: MAINTENANCE.`

A server plugin ended the session, for the reason the message names, and the server closed its connection ([ended sessions](databases.md#ended-sessions)). The reason is a code the plugin documents, such as `MAINTENANCE`. The end was graceful: the server answered the request the session was running, including a `COMMIT`, and let a transaction or migration the session held run to its `COMMIT` or `ROLLBACK` first. That includes a transaction the server had already rolled back, as idle or because its database became fenced: its statements fail with [`TX_ABORTED`](#tx_aborted) until the client's `ROLLBACK`, and the session ends after that. Every request of the session that had not been answered fails with this code, and so does every later one. None of them ran, and none was sent inside a transaction.

An end that does not come within the grace period the plugin gave is forced, and fails the session with [`SESSION_TERMINATED`](#session_terminated) instead.

Only a client that asks for this code in its `Connect` reads it ([features](../Protocol/connection.md#features)), as the .NET client does. A client that does not ask, as no client of 1.0 does, reads [`SESSION_TERMINATED`](#session_terminated) for the same end, with the same message.

To fix it, open a new connection and send the request again. A transaction whose `BEGIN` failed with this code never began, so run the whole transaction again. Retryable. SQLSTATE `57P01`.

### `SESSION_ROUTE_LOST`

Message, for example: `The route to the server the session was routed to ended before that server answered its connect. Connect again.`

A server plugin routed the session to another server, and that server neither accepted nor refused the connect before the route to it ended or the deadline to sign in passed ([routed sessions](../Protocol/connection.md#routed-sessions)). A final notice that server sends in place of its answer ends the route too. The connection stays open and holds the session it held before.

To fix it, send the connect again. Retryable. No SQLSTATE analogue.

### `STATEMENT_DRAINED`

Message, for example: `Statement drained: a migration of database 'shop' began; retry the statement.`

The database stopped the statements running on it, and this statement was one of them. The message names the cause, and says to retry the statement, or, for a statement that ran in an explicit transaction, `retry its transaction`:

| Cause | Message |
|---|---|
| Another session's `BEGIN MIGRATION`, which ends the statements running when the migration begins ([what other sessions see](migrations.md#what-other-sessions-see)) | `Statement drained: a migration of database 'shop' began; retry the statement.` |
| A close of the database, such as `REOPEN DATABASE` runs, which also applies a staged restore ([ended sessions](databases.md#ended-sessions)) | `Statement drained: database 'shop' closed; retry the statement on a new session.` |
| A server plugin reopened the server's own database ([ended sessions](databases.md#ended-sessions)) | `Statement drained: the server's own database reopened; retry the statement on a new session.` |
| The server stopped. Nothing of the statement took effect, so run it on another server, or on this one once it is back | `Statement drained: the server is stopping; retry the statement on a new session.` |
| The server stopped before it began this request, which waited behind another one of its connection | `Statement drained: the server is stopping; retry the statement, or its transaction, on a new session.` |

The statement committed nothing of its own. Inside a transaction, a write it stopped makes the transaction abort-only and a `COMMIT` it stopped rolled the transaction back, as for a cancelled statement, while a read it stopped leaves the transaction usable. A close or a reopen ends the session, which rolls its transaction back. A statement that its caller cancelled, or that a deadline or an operator cancelled before the database stopped it, reports [`CANCELLED`](#cancelled) instead. A statement whose commit may have taken effect is never answered with this code, which would run it again: it keeps its own answer, which names the transaction that may have committed ([unknown commit outcomes](../Protocol/requests.md#unknown-commit-outcomes)).

Only a client that asks for this code in its `Connect` reads it ([features](../Protocol/connection.md#features)), as the .NET client does, and so does every embedded session. A client that does not ask, as no client of 1.0 does, reads `CANCELLED` for the same statement, with the message 1.0 gave it: `Statement cancelled.`, `Statement cancelled: database closed.` or `Statement cancelled: the server's own database reopened.` A client whose caller cancelled the statement reports this code as that cancellation, as it reports `CANCELLED`.

To fix it, run the statement again, or the whole transaction it ran in. A migration's start leaves the session open. A close or a reopen ended it, so run it on a new connection. Retryable. No SQLSTATE analogue.

### `STRUCTURAL_WRITE_UNAVAILABLE`

Message: `Collection write admission at '<site>' is temporarily closed for a structural operation — caller should back off and retry.`

A write met a drop or a schema rewrite of its collection, such as `ALTER ENUM … REMOVE VALUE`, and its wait for the change to finish ran out, or the drop won while it waited. An online `CREATE INDEX` or `ALTER INDEX` that reaches the collection meanwhile fails the same way. `ANALYZE` fails with it at once while a migration that dropped the collection is open in another session.

To fix it, run the statement again: it reads the changed schema. Retryable. SQLSTATE `55P03`.

### `WAL_ARCHIVE_BACKUP_NOT_COVERED`

Message: `The requested PITR backup could not prove exact durable archive coverage.`

`BACKUP … REQUIRE PITR` could not prove that the WAL archive holds the backup's cut, for example because archiving failed. The backup is not written, and never becomes a plain backup in its place ([point-in-time base backups](maintenance.md#point-in-time-base-backups)).

To fix it, restore the archive's health, then run the backup again. Retryable. No SQLSTATE analogue.

### `WAL_ARCHIVE_OPERATION_TIMEOUT`

Message, for example: `WAL archive immutable segment publication exceeded its 00:00:30 timeout; the engine revoked the writer lease it carried, and the next publication acquires the lease again.`

An operation on the WAL archive ran past the archive operation timeout, 30 seconds: its open, the acquisition of its writer lease, a publication or a read back. The archive's storage did not answer in time, such as a network share that stalled. The engine revoked the lease the operation carried, so the operation publishes nothing if it completes late, and the archive reads `Degraded` until a publication succeeds ([monitor the archive](../wal-archiving-pitr.md#monitor-the-archive)).

To fix it, restore the storage's health, then run the statement again, such as `ARCHIVE WAL`, or open the database again. Retryable. No SQLSTATE analogue.

### `WAL_ARCHIVE_UNAVAILABLE`

Message, for example: `WAL archive retention requires <n> bytes, exceeding the <n>-byte admission limit that preserves one physical segment of emergency headroom.`

The WAL archive fell so far behind that the WAL it still has to archive passed its time or size budget, so the database refuses writes. Reads go on ([monitor the archive](../wal-archiving-pitr.md#monitor-the-archive)).

To fix it, restore the archive's health. Writes run again once the archive catches up. Retryable. No SQLSTATE analogue.

After a crash, writes can stay refused although the archive works, when the server's log also names [a directory with the files of an interrupted transaction](../troubleshooting.md#a-confirmed-transaction-is-missing-after-a-log-file-was-lost). If no transaction is missing, stop the server, move that directory out of the data directory and start the server. If writes are still refused, restart it once more.

### `WAL_ARCHIVE_WRITER_LEASE_LOST`

Messages include `The WAL archive write carried a writer lease that was revoked; nothing was published, and the next publication acquires the lease again.` and, at a restore, `The archive writer lease of the restored database was revoked before its child timeline was published; nothing was published.`

A write to the WAL archive carried a writer lease the engine had revoked, so it is refused. The engine revokes a lease when an operation under it runs past its timeout, which that operation's caller receives as [`WAL_ARCHIVE_OPERATION_TIMEOUT`](#wal_archive_operation_timeout). A write begun under the lease before then, such as the child timeline a restore publishes, is refused with this code. Nothing is published.

To fix it, run the statement again, such as `RESTORE … USING ARCHIVE`, which acquires the lease again. Retryable. No SQLSTATE analogue.

### `WRITE_CONTENTION`

Message: `Write contention at '<site>' exhausted <n> retry attempts — caller should back off and retry.`

Concurrent writes to the same document, index key or page kept colliding until the engine's own retries ran out. [`TX_CONFLICT_FWW`](#tx_conflict_fww) is a conflict between transactions, and [`LOCK_TIMEOUT`](#lock_timeout) one wait that ran out.

To fix it, wait a moment and run the statement again. Retryable. SQLSTATE `40001`.

## ResourcePressure

A `ResourcePressure` error means a statement or a connection needed more memory, queue room or budget than was free. Run it again when the load drops, or make it need less.

### `ADMISSION_PRESSURE`

The health row `Sustained admission pressure: <n> consecutive <level> events at <n>/<n> bytes. …`

A health signal, never a statement's error: statements kept spilling to disk or being refused for lack of memory, so `[Mnemic].[Health]` reports the domain `Degraded`. The row clears itself once the budget recovers ([engine health](health.md)).

To fix it, reduce the concurrent load, or give the server more memory. No SQLSTATE analogue.

### `BUFFER_POOL_EXHAUSTED`

Message: `Buffer pool exhausted: all <n> frames are pinned; cannot fetch another page.`

A statement needed a page while every frame of the buffer pool that holds it was in use by the statements running at once, so the pool is too small for the pages they hold together. The statement fails before it reads the page.

To fix it, run the statement again when the load drops, or give each database a larger buffer pool, the server's `MNEMIC_BUFFER_POOL_BYTES` ([memory settings](../configuration.md#memory-settings)). Retryable. SQLSTATE `53200`.

### `COMMIT_CHANGESET_TOO_LARGE`

Message: `The transaction's row changes need <n> bytes, more than the <n> bytes one commit may carry, so the write failed and nothing was committed. Split the work into smaller transactions.`

A server plugin takes part in each commit of the database, and a write would take the rows its transaction changed past what one commit may hand it. That is 256 MiB unless [`MNEMIC_MAX_COMMIT_CHANGESET_BYTES`](../configuration.md#locks-and-commits) sets another. Each changed row, including a row a statement derives, such as a view's, counts its key, its row images before and after the change and the `CreatedBy` attribution of each, plus 256 bytes for the row itself. So a statement that changes many small rows, such as a large `DELETE`, can meet the limit too. The write fails before the commit. Outside a transaction, the statement writes nothing. Inside one, the transaction becomes abort-only, and only a rollback ends it ([transactions](transactions.md)).

A plugin that takes a transaction's changes in parts while the transaction runs takes them as the transaction writes them, so the limit then counts only the changes it has not taken yet. Then only a single row fails, one whose own changes and those of its triggers and referential actions pass the limit.

To fix it, split the work into smaller transactions, such as a large `UPDATE` or `DELETE` into ranges of keys. Retryable by its class, but running the same transaction again meets the same limit. SQLSTATE `54000`.

### `COVERED_STATE_LIMIT`

Message: `Covered range preparation for '<collection>' index '<index>' exceeds its <n>-byte retained candidate budget.`

A range read that an index answers from its own copies of fields needed more memory than the statement's state budget. The statement is refused before it holds more.

To fix it, narrow the range or add `LIMIT`. The budget is the in-memory query state limit, 64 MiB, which no setting of the server changes ([limits and background work](../configuration.md#limits-and-background-work)). Retryable. SQLSTATE `53200`.

### `LOG_FILE_RESUMED`

The log row `The log file '<file>' is written again; <n> rows before this one reached standard output only`

A row of the standalone server's log, never a statement's error: the log file is written again after [`LOG_FILE_UNWRITABLE`](#log_file_unwritable), and the row counts the rows that reached standard output only ([server log](../configuration.md#standalone-server-log)).

Nothing to fix. No SQLSTATE analogue.

### `LOG_FILE_UNWRITABLE`

The log row `The log file '<file>' cannot be written; rows reach standard output only until it can`

A row of the standalone server's log, never a statement's error: the log file cannot be written, so rows go to standard output, which keeps every row, and the server tries the file again.

To fix it, free space on the log's volume or give the server's user write access to it ([server log](../configuration.md#standalone-server-log)). No SQLSTATE analogue.

### `LOG_ROWS_DROPPED`

The log row `Log rows dropped: <n>; rows were logged faster than they could be written`

A row of the standalone server's log, never a statement's error: the log writer fell behind and dropped rows, those below warning first. No statement waited or failed.

To fix it, lower the log level, or write the log to a faster volume ([server log](../configuration.md#standalone-server-log)). No SQLSTATE analogue.

### `ONLINE_BUILD_CAPACITY_EXCEEDED`

Message: `Online-build reconciliation capacity of <n> distinct pointers was exceeded. Retry with less concurrent churn, increase MaxInMemoryStreamingState, or build offline.`

An online index build tracked more concurrent changes than its budget holds, so it cannot publish, and the write that crossed the budget can fail ([online builds](indexes.md#online-builds)).

To fix it, build the index again when fewer writes run, or build it in a migration. The budget, 64 MiB, is one no setting of the server changes ([limits and background work](../configuration.md#limits-and-background-work)). Retryable. SQLSTATE `53000`.

### `REQUEST_QUEUE_FULL`

Message: `The connection's pending request budget is full.`

A client sent more requests, or more bytes, ahead of their answers than one connection may have waiting. The server refused this request before it ran. Inside an explicit transaction, the transaction becomes abort-only in its place once the requests before it ran ([pending-request budget](../Protocol/requests.md#pending-request-budget)).

To fix it, wait for answers before sending more. Outside a transaction, send the refused request again. Inside one, roll back and run the transaction again. Retryable. SQLSTATE `53000`.

### `RESOURCE_PRESSURE`

Message, for example: `Admission rejected for <kind> on <domain>: engine reservation <n>/<n> would exceed reject threshold <n> with <n> more bytes.`

The server's shared memory budget for statements, such as sorts, hash joins and windows, is full, so it refused this statement's reservation ([ALTER ENGINE SET ADMISSION](health.md#alter-engine-set-admission)). A server plugin that asks the server to serve a session while every connection is taken (`MNEMIC_MAX_CONNECTIONS`) is refused with it too. Its message is `The server is at its connection limit (<n>) and serves no further session.`

A client that signs in while every place for its connection is taken reads it, mostly before its password is checked, and the server then closes the connection. So does one that waited for its password check when the last place went. The message is `The server is at its connection limit and serves no further session. Try again later.` for a session (`MNEMIC_MAX_CONNECTIONS`), and `The server is at its limit of watches and serves no further one. Try again later.` for a [watch](../Protocol/connection.md#watches) (`MNEMIC_MAX_WATCHES`). The first statement on a watch is refused with it when no session is free, and the watch stays: `The server is at its connection limit, so this connection, which only watched the server until now, cannot run a statement. Try again later.`

A server plugin's rehearsal of a snapshot install, or its preparation of an install from a backup, is refused with it too, before anything is written, when the database's volume has less free space than the copy and its open need. Its message is `<what> needs up to <n> bytes beside the database for its copy and the open of that copy, more than the <n> bytes free on the database's volume, so nothing was written. Free space on that volume and try again.`

To fix it, run the statement again when the load drops, or make it need less memory. For a connection, try again after a pause, use smaller pools, or raise the limit ([server settings](../configuration.md)). For a rehearsal or a preparation, free space on the database's volume first. Retryable. SQLSTATE `53000`.

## Cancellation

A `Cancellation` error means the statement stopped before it finished, because you, a timeout, an operator or the server stopped it. Its effects are rolled back, or, inside a transaction, the transaction becomes abort-only ([what a cancelled statement returns](cancellation.md#what-a-cancelled-statement-returns)).

### `CANCELLED`

Messages include `Statement cancelled: timeout exceeded after 30s (elapsed 30.04s).`, `Statement cancelled by user 'sa'.` and `Statement cancelled: client connection lost.`

The statement was cancelled. The message says why: its timeout, a client's cancel, `CANCEL QUERY` by an operator, the end of its connection, the server stopping, a drop of its database, or `CANCEL INDEX BUILD` of the online index build it ran or waited for, which then kept nothing of the index ([why a statement was cancelled](cancellation.md#why-a-statement-was-cancelled)). A statement that a migration's start or a close of its database ended reports the retryable [`STATEMENT_DRAINED`](#statement_drained) instead, to a client that asks for it in its `Connect`. Any other client reads this code for it, as 1.0 answered it, with the message `Statement cancelled.`, `Statement cancelled: database closed.` or `Statement cancelled: the server's own database reopened.`

To fix it, run the statement again if you still want it, with a longer timeout if it ran out. Not retryable by class. SQLSTATE `57014`.

### `COMMIT_OUTCOME_UNKNOWN`

Message: `The commit's outcome is not known to this engine; it is resolved when the engine reopens.`

The database does not know whether your commit happened. A server plugin takes part in each commit of the database, and it failed without refusing your commit, did not answer within its deadline ([`MNEMIC_COMMIT_PARTICIPANT_DEADLINE`](../configuration.md#locks-and-commits)) or before the database finished closing, or accepted the commit and the database then failed before writing it. Unlike other `Cancellation` errors, nothing is rolled back: the database wrote nothing of the commit, but the plugin may have acted on it. Committing or rolling back the transaction again returns the same error. A session joined to the transaction is told the outcome is unknown, never that it was rolled back ([`JOIN TRANSACTION`](transactions.md#join-transaction)).

The database then stops accepting commits ([`COMMITS_HALTED`](#commits_halted)), and `[Mnemic].[Health]` shows a `Degraded` row with this code that only reopening the database clears ([faults the engine reports](health.md#faults-the-engine-reports)). Reads go on.

The error names the transaction whose commit is in doubt, the one the plugin received and the server's log names: an autocommit statement's own, the one `BEGIN TRANSACTION` named, or the one a statement such as `COMMIT MIGRATION` committed in. An in-process caller reads it from the error. Over the protocol, with flag `0x08` the Error says whether the outcome is unknown and names the transaction ([unknown commit outcomes](../Protocol/requests.md#unknown-commit-outcomes)).

To fix it, find the cause in the server's log, then open the database again with [`REOPEN DATABASE`](databases.md#reopen-database) or a server restart. After that, read whether your change is there before you run it again. Not retryable by class. No SQLSTATE analogue.

### `COMMITS_HALTED`

Message: `Commits are halted until the engine reopens: <reason>`, where the reason says what halted them.

The database stopped accepting commits. A server plugin that takes part in each commit left a commit's outcome unknown ([`COMMIT_OUTCOME_UNKNOWN`](#commit_outcome_unknown)), a commit the plugin accepted could not be written, the plugin gave a commit a position that does not follow the one before it, or a statement completed without its change reaching the plugin ([`COMMIT_PARTICIPANT_CONTRACT`](#commit_participant_contract)). A later commit could then be written behind one whose outcome the database does not know, or behind a change the plugin lacks, so it refuses every commit until it opens again. `[Mnemic].[Health]` shows the cause as a `Degraded` row that only reopening the database clears ([faults the engine reports](health.md#faults-the-engine-reports)). Nothing of a refused commit is written, and reads go on.

To fix it, find the cause in the message and the server's log, then open the database again with [`REOPEN DATABASE`](databases.md#reopen-database) or a server restart. Not retryable by class. No SQLSTATE analogue.

### `SESSION_TERMINATED`

Message, for example: `The session was terminated: database 'shop' was dropped.`

The server ended the session and closes its connection: its database was dropped, or closed as `REOPEN DATABASE` closes it, the server is stopping, a server plugin reopened the server's own database or ended the session, or the client left more notifications unread than the server keeps. A client that asks for [`SESSION_ENDED`](#session_ended) reads that code instead when a server plugin ended the session gracefully. A plugin's end that did not come within the grace period the plugin gave stops the running statement and rolls back the open transaction. Every client reads this code for it, with a message such as `The session was terminated by the server: MAINTENANCE; it did not end within its grace period of 30s.` Every request of the session that had not finished, and every later one, fails with it ([ended sessions](databases.md#ended-sessions)).

A session a server plugin carries ends when the plugin ends it. A session a server plugin routed to another server ends when that route ends or a new connect would bind its database on another server. It also ends when a request refused over the pending-request budget while a connect routed the session would leave a transaction or migration open there without it ([routed sessions](../Protocol/connection.md#routed-sessions)).

To fix it, open a new connection. Not retryable on this session. SQLSTATE `57P01`.

## Validation

A `Validation` error means a key or an anchor the server needs to verify protected data is missing or does not fit. Provide it, as the message says, before you run the statement again.

### `AUDIT_ANCHOR_MISSING`

Message: `The external audit anchor '<file>' holds no frame, but the authorization audit chain holds <n> rows, so the anchor was lost or replaced …`

The server's start found its external audit anchor empty while its audit trail holds rows, so the anchor was lost or replaced. The start is refused rather than set up a new anchor at the trail's end, which would hide a rollback of the trail made with it. Nothing is quarantined.

To fix it, restore the anchor file, or set it up again on purpose with `MNEMIC_AUDIT_ANCHOR_REPROVISION`, which the trail records ([audit](../security.md#audit)). Not retryable. No SQLSTATE analogue.

### `WAL_ARCHIVE_KEY_MISSING`

Message, for example: `The archive key '<id>' is unavailable: the archive key file lists no key with that id. Add the key back to the key file, as a previous key if another now seals, to open what it sealed.`

A sealed backup, a plugin snapshot or the WAL archive's history is sealed under an archive key the archive key file, `MNEMIC_ARCHIVE_KEY_FILE`, does not list:

- `RESTORE` and `RESTORE SERVER` of such a backup fail, naming the key.
- A server whose WAL archive needs such a key exits at its start with code `2`, naming the variable, the code and the key.

Nothing is opened. To fix it, add the key to the key file below the current one, and keep each key for as long as a backup or archive it sealed is kept ([key files](../configuration.md#key-files), [rotate archive keys](../wal-archiving-pitr.md#rotate-archive-keys)). Not retryable until the key is back. No SQLSTATE analogue.

### `WAL_ARCHIVE_PROTECTION_UNSUPPORTED`

Message, for example: `Invalid server configuration: MNEMIC_ARCHIVE_KEY_FILE is not set, and the WAL archive '<archive>' … is sealed under the archive key (WAL_ARCHIVE_PROTECTION_UNSUPPORTED). Set it to the key file the archive was sealed under.`

The server cannot verify, or may not accept, the protection a backup, a plugin snapshot or the WAL archive records:

- A server started without `MNEMIC_ARCHIVE_KEY_FILE` refuses a sealed backup, naming the key and the algorithm it was sealed under. Its answer also names the variable, whichever statement meets the sealed backup, as in `The backup '<file>' is sealed under the archive key '<key id>' with AES-256-GCM-HKDF-CHUNKED-v1, and MNEMIC_ARCHIVE_KEY_FILE is not set, so the server has no archive key to open it. Set MNEMIC_ARCHIVE_KEY_FILE to a key file that lists that key, and start the server again.`
- A server started with an archive key refuses history written without one, and a point-in-time base protected only by a digest, which anyone who can write the archive or the backups can compute again. Such an object is refused as a downgrade.
- A server whose WAL archive does not fit its archive key setting exits at its start with code `2`, naming the variable and the code.

To fix it, start the server with the archive key file the objects were sealed under, or keep sealed and unsealed data apart ([the archive key](../security.md#the-archive-key), [key settings the data directory refuses](../configuration.md#key-settings-the-data-directory-refuses)). Not retryable. No SQLSTATE analogue.

## Engine faults

The codes of four classes mean that the engine found damaged data, or a defect of its own or of a plugin, rather than a mistake in the statement. Running the statement again does not help:

| Class | What it means |
|---|---|
| `StructuralCorruption` | Stored data, a backup or an archive object is damaged. Damage in the database quarantines the part of it involved, and the database refuses ordinary statements until the fault is cleared or the database reopened ([engine health](health.md)). A damaged backup or archive object quarantines nothing: the statement that read it fails. |
| `ContractViolation` | An invariant of the engine broke: a defect of the engine. |
| `PluginFault` | A plugin's hook failed or ran out of time. |
| `Internal` | A failure no other class names, such as a disk error. |

Read `[Mnemic].[Health]` first: it names each fault, its part of the database and whether `ALTER ENGINE RESUME` can clear it ([engine health](health.md#mnemichealth)). `[Mnemic].[ErrorCatalog]` gives each code's class and the engine's own description:

```sql
FROM [Mnemic].[ErrorCatalog] WHERE [Code] = 'PAGE_CHECKSUM' SELECT [Class], [Code];
```

Returns:

| Class | Code |
|---|---|
| 'StructuralCorruption' | 'PAGE_CHECKSUM' |

Some codes are rows of `[Mnemic].[Health]` or of the server's log, never a statement's error, such as [`INDEX_REDO_DIVERGED`](#index_redo_diverged) and [`BACKGROUND_WORKER_STOPPED`](#background_worker_stopped). A plugin's hook that went on past its timeout and failed later files a `Degraded` row whose code is `HOOK_<NAME>_LATE_FAILED` ([faults the engine reports](health.md#faults-the-engine-reports)).

<a id="wal-transaction-structure"></a>

### A WAL whose transactions cannot have been written

An open refuses a write-ahead log whose checksums are valid and whose transactions have a structure no commit writes, such as records out of order or a transaction without its `Commit` record. It fails before replaying anything, with a message that names the defect, such as `Recovery mini-transaction has no canonical Commit record.` The condition has no code of its own. Do not run statements or resume the database in place: keep the files for diagnosis, and restore a backup ([restore a database](../backup-restore.md#restore-a-database)).

### The codes

| Code | Class | What to do | See |
|---|---|---|---|
| <a id="admission_config_schema_invalid"></a>`ADMISSION_CONFIG_SCHEMA_INVALID` | ContractViolation | A defect of the engine's build, not of stored settings. Report it. | [Support](../troubleshooting.md#requesting-support) |
| <a id="array_index_format_unsupported"></a>`ARRAY_INDEX_FORMAT_UNSUPPORTED` | StructuralCorruption | An array index has a key format this engine does not read, so the open is refused. Create the database with this engine and load its data again. | [Restore](../backup-restore.md#restore-a-database) |
| <a id="array_key_corrupt"></a>`ARRAY_KEY_CORRUPT` | StructuralCorruption | An index is damaged and its domain is quarantined. Rebuild it: resume its domain, then drop and create the index in a migration. Or restore a backup. | [Resume](health.md#alter-engine-resume) |
| <a id="array_payload_corrupt"></a>`ARRAY_PAYLOAD_CORRUPT` | StructuralCorruption | A stored array has a wrong element count, a cut element or bytes after its elements, and the database is quarantined. Restore a backup. | [Restore](../backup-restore.md#restore-a-database) |
| <a id="audit_anchor_failstop"></a>`AUDIT_ANCHOR_FAILSTOP` | StructuralCorruption | A change of the external audit anchor did not finish, and the database is quarantined. No `ALTER ENGINE RESUME` clears it. Restart the server, whose start settles the anchor. | [Audit](../security.md#audit) |
| <a id="audit_failstop"></a>`AUDIT_FAILSTOP` | StructuralCorruption | The audit trail cannot be written under a fail-stop policy, so every database of the server is quarantined. Restore the audit storage, then restart the server. Only `sa` may clear it with `ALTER ENGINE RESUME` instead, which runs the database on before the trail is restored. | [Audit](../security.md#audit) |
| <a id="auth_audit_catalog_semantics"></a>`AUTH_AUDIT_CATALOG_SEMANTICS` | StructuralCorruption | The audit trail's rows break their sequence or hash chain, so the server stops. Restore the server's data, or start it on the volume the trail belongs to. Or the audit anchor is damaged in a way no power loss leaves it, and the message says what to do. | [Audit](../security.md#audit) |
| <a id="auth_catalog_semantics"></a>`AUTH_CATALOG_SEMANTICS` | StructuralCorruption | The server's users, roles or grants are damaged. Restore the server's identity backup. | [Restore a server](../backup-restore.md#restore-a-server-whose-volumes-are-lost) |
| <a id="automatic_index_recovery_chain_cycle"></a>`AUTOMATIC_INDEX_RECOVERY_CHAIN_CYCLE` | StructuralCorruption | Stored data is damaged and its domain is quarantined. Restore the database from a backup. | [Restore](../backup-restore.md#restore-a-database) |
| <a id="automatic_index_recovery_page_identity"></a>`AUTOMATIC_INDEX_RECOVERY_PAGE_IDENTITY` | StructuralCorruption | Stored data is damaged and its domain is quarantined. Restore the database from a backup. | [Restore](../backup-restore.md#restore-a-database) |
| <a id="automatic_index_recovery_page_range"></a>`AUTOMATIC_INDEX_RECOVERY_PAGE_RANGE` | StructuralCorruption | Stored data is damaged and its domain is quarantined. Restore the database from a backup. | [Restore](../backup-restore.md#restore-a-database) |
| <a id="background_worker_failing"></a>`BACKGROUND_WORKER_FAILING` | Internal | The last ten turns or more of a maintenance worker, expiry or the reclamation of pages, all failed, and statements go on. The row names the worker and its last failure, and goes with the first turn that succeeds. | [Health](health.md#faults-the-engine-reports) |
| <a id="background_worker_stopped"></a>`BACKGROUND_WORKER_STOPPED` | Internal | A maintenance worker, such as checkpointing or statistics, stopped on a failure, and statements go on. Reopen the database to start it again. The log row names it. | [Health](health.md#faults-the-engine-reports) |
| <a id="btree_bulkload_duplicate_payload"></a>`BTREE_BULKLOAD_DUPLICATE_PAYLOAD` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="btree_bulkload_nonempty"></a>`BTREE_BULKLOAD_NONEMPTY` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="btree_bulkload_unsorted"></a>`BTREE_BULKLOAD_UNSORTED` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="btree_duplicate_pair"></a>`BTREE_DUPLICATE_PAIR` | StructuralCorruption | An index is damaged and its domain is quarantined. Rebuild it: resume its domain, then drop and create the index in a migration. Or restore a backup. | [Resume](health.md#alter-engine-resume) |
| <a id="btree_duplicate_payload"></a>`BTREE_DUPLICATE_PAYLOAD` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="btree_height_overflow"></a>`BTREE_HEIGHT_OVERFLOW` | StructuralCorruption | An index is damaged and its domain is quarantined. Rebuild it: resume its domain, then drop and create the index in a migration. Or restore a backup. | [Resume](health.md#alter-engine-resume) |
| <a id="btree_leaf_split_decision"></a>`BTREE_LEAF_SPLIT_DECISION` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="btree_node_version_exhausted"></a>`BTREE_NODE_VERSION_EXHAUSTED` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="btree_page_graph_broken_link"></a>`BTREE_PAGE_GRAPH_BROKEN_LINK` | StructuralCorruption | An index is damaged and its domain is quarantined. Rebuild it: resume its domain, then drop and create the index in a migration. Or restore a backup. | [Resume](health.md#alter-engine-resume) |
| <a id="btree_page_graph_cycle"></a>`BTREE_PAGE_GRAPH_CYCLE` | StructuralCorruption | An index is damaged and its domain is quarantined. Rebuild it: resume its domain, then drop and create the index in a migration. Or restore a backup. | [Resume](health.md#alter-engine-resume) |
| <a id="btree_page_graph_routing"></a>`BTREE_PAGE_GRAPH_ROUTING` | StructuralCorruption | An index is damaged and its domain is quarantined. Rebuild it: resume its domain, then drop and create the index in a migration. Or restore a backup. | [Resume](health.md#alter-engine-resume) |
| <a id="btree_page_owner_mismatch"></a>`BTREE_PAGE_OWNER_MISMATCH` | StructuralCorruption | An index is damaged and its domain is quarantined. Rebuild it: resume its domain, then drop and create the index in a migration. Or restore a backup. | [Resume](health.md#alter-engine-resume) |
| <a id="btree_page_parse"></a>`BTREE_PAGE_PARSE` | StructuralCorruption | An index is damaged and its domain is quarantined. Rebuild it: resume its domain, then drop and create the index in a migration. Or restore a backup. | [Resume](health.md#alter-engine-resume) |
| <a id="btree_page_past_end"></a>`BTREE_PAGE_PAST_END` | StructuralCorruption | An index names a page the file does not have, and its domain is quarantined. Resume the domain, run [`VERIFY DATABASE`](maintenance.md#verify-database), and do what its message says: drop the index and create it again in a migration, or save the rows. | [Resume](health.md#alter-engine-resume) |
| <a id="btree_page_reference_mismatch"></a>`BTREE_PAGE_REFERENCE_MISMATCH` | StructuralCorruption | An index is damaged and its domain is quarantined. Rebuild it: resume its domain, then drop and create the index in a migration. Or restore a backup. | [Resume](health.md#alter-engine-resume) |
| <a id="btree_page_type_mismatch"></a>`BTREE_PAGE_TYPE_MISMATCH` | ContractViolation | An engine defect or a damaged file. Report it with the server log, and restore the database from a backup. | [Support](../troubleshooting.md#requesting-support) |
| <a id="btree_promote_child_order"></a>`BTREE_PROMOTE_CHILD_ORDER` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="btree_promote_left_child_lost"></a>`BTREE_PROMOTE_LEFT_CHILD_LOST` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="btree_sibling_cycle"></a>`BTREE_SIBLING_CYCLE` | StructuralCorruption | An index is damaged and its domain is quarantined. Rebuild it: resume its domain, then drop and create the index in a migration. Or restore a backup. | [Resume](health.md#alter-engine-resume) |
| <a id="btree_sibling_level_mismatch"></a>`BTREE_SIBLING_LEVEL_MISMATCH` | StructuralCorruption | An index is damaged and its domain is quarantined. Rebuild it: resume its domain, then drop and create the index in a migration. Or restore a backup. | [Resume](health.md#alter-engine-resume) |
| <a id="btree_split_empty_internal"></a>`BTREE_SPLIT_EMPTY_INTERNAL` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="btree_split_empty_leaf_shape"></a>`BTREE_SPLIT_EMPTY_LEAF_SHAPE` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="btree_split_overfull_singleton"></a>`BTREE_SPLIT_OVERFULL_SINGLETON` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="btree_split_replayed_pair"></a>`BTREE_SPLIT_REPLAYED_PAIR` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="btree_unique_duplicate"></a>`BTREE_UNIQUE_DUPLICATE` | StructuralCorruption | An index is damaged and its domain is quarantined. Rebuild it: resume its domain, then drop and create the index in a migration. Or restore a backup. | [Resume](health.md#alter-engine-resume) |
| <a id="buffer_mutation_timeout"></a>`BUFFER_MUTATION_TIMEOUT` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="catalog_ddl_overlay_missing"></a>`CATALOG_DDL_OVERLAY_MISSING` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="catalog_deferred_update_count_invalid"></a>`CATALOG_DEFERRED_UPDATE_COUNT_INVALID` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="catalog_delta_oversized"></a>`CATALOG_DELTA_OVERSIZED` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="catalog_dirty_page_truncated"></a>`CATALOG_DIRTY_PAGE_TRUNCATED` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="catalog_drop_rollback_name_collision"></a>`CATALOG_DROP_ROLLBACK_NAME_COLLISION` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="catalog_duplicate_entry"></a>`CATALOG_DUPLICATE_ENTRY` | StructuralCorruption | The catalog is damaged and the database is quarantined. Restore the database from a backup. | [Restore](../backup-restore.md#restore-a-database) |
| <a id="catalog_enrollment_overlay_mismatch"></a>`CATALOG_ENROLLMENT_OVERLAY_MISMATCH` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="catalog_enrollment_overlay_missing"></a>`CATALOG_ENROLLMENT_OVERLAY_MISSING` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="catalog_enrollment_overlay_retired"></a>`CATALOG_ENROLLMENT_OVERLAY_RETIRED` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="catalog_facade_missing"></a>`CATALOG_FACADE_MISSING` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="catalog_generation_exhausted"></a>`CATALOG_GENERATION_EXHAUSTED` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="catalog_layout_history_corrupt"></a>`CATALOG_LAYOUT_HISTORY_CORRUPT` | StructuralCorruption | The catalog is damaged and the database is quarantined. Restore the database from a backup. | [Restore](../backup-restore.md#restore-a-database) |
| <a id="catalog_layout_history_missing"></a>`CATALOG_LAYOUT_HISTORY_MISSING` | StructuralCorruption | The catalog is damaged and the database is quarantined. Restore the database from a backup. | [Restore](../backup-restore.md#restore-a-database) |
| <a id="catalog_metadata_corrupt"></a>`CATALOG_METADATA_CORRUPT` | StructuralCorruption | The catalog is damaged, and the database does not open or is quarantined. If the message says that indexes of two collections `both claim non-empty root page`, the server is an earlier release and no row is lost: [upgrade it](../troubleshooting.md#a-restored-database-does-not-open-after-a-crash-on-100-or-101). If it says `contains unknown flag bits`, a later release wrote the database, and nothing is damaged: start that release again, or [roll back](../upgrade.md#roll-back) to the backups. Otherwise restore the database from a backup. | [Restore](../backup-restore.md#restore-a-database) |
| <a id="catalog_overflow_cycle"></a>`CATALOG_OVERFLOW_CYCLE` | StructuralCorruption | The catalog is damaged and the database is quarantined. Restore the database from a backup. | [Restore](../backup-restore.md#restore-a-database) |
| <a id="catalog_page_cycle"></a>`CATALOG_PAGE_CYCLE` | ContractViolation | An engine defect or a damaged file. Report it with the server log, and restore the database from a backup. | [Support](../troubleshooting.md#requesting-support) |
| <a id="catalog_page_ownership"></a>`CATALOG_PAGE_OWNERSHIP` | StructuralCorruption | The catalog is damaged and the database is quarantined. Restore the database from a backup. | [Restore](../backup-restore.md#restore-a-database) |
| <a id="catalog_page_stale_reference"></a>`CATALOG_PAGE_STALE_REFERENCE` | StructuralCorruption | The catalog is damaged and the database is quarantined. Restore the database from a backup. | [Restore](../backup-restore.md#restore-a-database) |
| <a id="catalog_page_type_mismatch"></a>`CATALOG_PAGE_TYPE_MISMATCH` | ContractViolation | An engine defect or a damaged file. Report it with the server log, and restore the database from a backup. | [Support](../troubleshooting.md#requesting-support) |
| <a id="catalog_publication_failed_after_commit"></a>`CATALOG_PUBLICATION_FAILED_AFTER_COMMIT` | ContractViolation | A schema change committed, but its definitions were not all published. Reopen the database, whose recovery publishes them. | [Recovery](health.md#faults-that-require-recovery) |
| <a id="catalog_publication_gate_unbalanced"></a>`CATALOG_PUBLICATION_GATE_UNBALANCED` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="catalog_publication_signal_missing"></a>`CATALOG_PUBLICATION_SIGNAL_MISSING` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="catalog_publication_waiter_count_exhausted"></a>`CATALOG_PUBLICATION_WAITER_COUNT_EXHAUSTED` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="catalog_publication_waiter_count_unbalanced"></a>`CATALOG_PUBLICATION_WAITER_COUNT_UNBALANCED` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="catalog_rename_rollback_identity_mismatch"></a>`CATALOG_RENAME_ROLLBACK_IDENTITY_MISMATCH` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="catalog_rename_rollback_name_collision"></a>`CATALOG_RENAME_ROLLBACK_NAME_COLLISION` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="catalog_rename_source_mismatch"></a>`CATALOG_RENAME_SOURCE_MISMATCH` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="catalog_spill_corrupt"></a>`CATALOG_SPILL_CORRUPT` | StructuralCorruption | The catalog is damaged and the database is quarantined. Restore the database from a backup. | [Restore](../backup-restore.md#restore-a-database) |
| <a id="catalog_spill_cycle"></a>`CATALOG_SPILL_CYCLE` | StructuralCorruption | The catalog is damaged and the database is quarantined. Restore the database from a backup. | [Restore](../backup-restore.md#restore-a-database) |
| <a id="catalog_spill_header"></a>`CATALOG_SPILL_HEADER` | StructuralCorruption | The catalog is damaged and the database is quarantined. Restore the database from a backup. | [Restore](../backup-restore.md#restore-a-database) |
| <a id="catalog_spill_length"></a>`CATALOG_SPILL_LENGTH` | StructuralCorruption | The catalog is damaged and the database is quarantined. Restore the database from a backup. | [Restore](../backup-restore.md#restore-a-database) |
| <a id="catalog_spill_overlong"></a>`CATALOG_SPILL_OVERLONG` | StructuralCorruption | The catalog is damaged and the database is quarantined. Restore the database from a backup. | [Restore](../backup-restore.md#restore-a-database) |
| <a id="catalog_spill_stale_reference"></a>`CATALOG_SPILL_STALE_REFERENCE` | StructuralCorruption | The catalog is damaged and the database is quarantined. Restore the database from a backup. | [Restore](../backup-restore.md#restore-a-database) |
| <a id="catalog_spill_truncated"></a>`CATALOG_SPILL_TRUNCATED` | StructuralCorruption | The catalog is damaged and the database is quarantined. Restore the database from a backup. | [Restore](../backup-restore.md#restore-a-database) |
| <a id="catalog_transaction_overlay_mismatch"></a>`CATALOG_TRANSACTION_OVERLAY_MISMATCH` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="change_staging_failed"></a>`CHANGE_STAGING_FAILED` | PluginFault | A server plugin that takes part in each commit failed to take part of a transaction's changes without refusing them, so the statement failed and nothing was committed. The transaction cannot commit, so roll it back. Check the plugin. | [Health](health.md) |
| <a id="check_expression_invalid"></a>`CHECK_EXPRESSION_INVALID` | StructuralCorruption | A stored `CHECK` cannot be read. The engine checks every stored `CHECK` before a database's first statement, so such a `CHECK` fails that statement, even a read, and quarantines the catalog. Restore the database from a backup. | [Health](health.md#faults-the-engine-reports) |
| <a id="check_registry_drop_owner_missing"></a>`CHECK_REGISTRY_DROP_OWNER_MISSING` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="check_registry_owner_identity_unavailable"></a>`CHECK_REGISTRY_OWNER_IDENTITY_UNAVAILABLE` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="check_registry_scope_duplicate"></a>`CHECK_REGISTRY_SCOPE_DUPLICATE` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="check_registry_scope_missing"></a>`CHECK_REGISTRY_SCOPE_MISSING` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="check_registry_scope_unbalanced"></a>`CHECK_REGISTRY_SCOPE_UNBALANCED` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="check_row_binding_unbound"></a>`CHECK_ROW_BINDING_UNBOUND` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="collection_pages_damaged"></a>`COLLECTION_PAGES_DAMAGED` | StructuralCorruption | A health row, never quarantining: `VERIFY DATABASE` found pages of a collection that are each intact and do not fit together. Save the collection's rows before the server stops, since the database may not open again. | [Save the rows](../troubleshooting.md#save-the-rows-of-a-damaged-collection) |
| <a id="collection_row_count_wrong"></a>`COLLECTION_ROW_COUNT_WRONG` | StructuralCorruption | A health row, never quarantining: `VERIFY DATABASE` counted another number of rows of a collection than the database has for it, and `COUNT(*)` without a condition answers with the latter. Either that number is wrong, or a disk lost a write, and rows that were deleted are back or others are lost. A restart counts the rows again, and nothing shows it any more. So save the rows first and look at them. | [Save the rows](../troubleshooting.md#save-the-rows-of-a-damaged-collection) |
| <a id="collection_rows_unreached"></a>`COLLECTION_ROWS_UNREACHED` | StructuralCorruption | A health row, never quarantining: `VERIFY DATABASE` found rows, through an index or on a page where no read looks for them, that reading the whole collection does not reach. Create and drop no index of the collection, and save its rows. | [Unreached rows](../troubleshooting.md#verify-database-finds-rows-that-only-an-index-reaches) |
| <a id="commit_apply_failed_after_marker"></a>`COMMIT_APPLY_FAILED_AFTER_MARKER` | StructuralCorruption | Only a reopen clears it: reopen the database, whose recovery restores a consistent state. | [Recovery](health.md#faults-that-require-recovery) |
| <a id="commit_chain_hand_on_failed"></a>`COMMIT_CHAIN_HAND_ON_FAILED` | ContractViolation | A commit was recorded and could not finish in this process. Reopen the database, whose recovery finishes it. | [Recovery](health.md#faults-that-require-recovery) |
| <a id="commit_chain_role_not_held"></a>`COMMIT_CHAIN_ROLE_NOT_HELD` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="commit_collection_catalog_missing"></a>`COMMIT_COLLECTION_CATALOG_MISSING` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="commit_collection_lock_missing"></a>`COMMIT_COLLECTION_LOCK_MISSING` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="commit_group_format_not_enabled"></a>`COMMIT_GROUP_FORMAT_NOT_ENABLED` | ContractViolation | An engine defect: the commit is refused and wrote nothing. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="commit_origin_accounting_invalid"></a>`COMMIT_ORIGIN_ACCOUNTING_INVALID` | ContractViolation | An engine defect: a plugin's change set, or its install of another engine's portable state, is refused and nothing of it is applied. Report it with the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="commit_origin_format_not_enabled"></a>`COMMIT_ORIGIN_FORMAT_NOT_ENABLED` | ContractViolation | An engine defect: the commit is refused and wrote nothing. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="commit_participant_contract"></a>`COMMIT_PARTICIPANT_CONTRACT` | ContractViolation | A statement's change may not have reached the server plugin that takes part in each commit of the database, so the statement failed. A refused commit wrote nothing. A statement that succeeded after a commit of its was written also halts the database's commits: every later commit fails with [`COMMITS_HALTED`](#commits_halted) until you reopen the database with [`REOPEN DATABASE`](databases.md#reopen-database) or a server restart, `[Mnemic].[Health]` shows a `Degraded` row with this code that `ALTER ENGINE RESUME` refuses, and reads go on. When the statement is a plugin's, its plugin misused the scope that marks the commit carrying the statement: it committed twice inside the scope, opened the scope from a statement the engine does not hand to that server plugin, or committed the statement's change outside the scope. Report that to the plugin's author. Otherwise it is an engine defect: report it with the statement and the server log. A server plugin that applies changes from another database raises it too, and a reopen is not needed. The plugin that takes part in each commit must not give a commit applied from another database a position of its own. When it does, the commit writes nothing and the change fails. An operation a plugin applies from another database, such as creating a database, must not write a second commit of its own. When it does, that commit writes nothing and the operation's apply fails. Report either to the plugin's author. | [Recovery](health.md#faults-that-require-recovery) |
| <a id="commit_sequence_exhausted"></a>`COMMIT_SEQUENCE_EXHAUSTED` | ContractViolation | The database used up its commit sequence, so it takes no more commits, and reads go on. Load its data into a new database, and report it. | [Support](../troubleshooting.md#requesting-support) |
| <a id="commit_transient_after_marker"></a>`COMMIT_TRANSIENT_AFTER_MARKER` | ContractViolation | A lock timeout or contention arrived after the commit was recorded. The commit is durable: do not run it again. Reopen the database, whose recovery finishes it. | [Recovery](health.md#faults-that-require-recovery) |
| <a id="compound_key_corrupt"></a>`COMPOUND_KEY_CORRUPT` | StructuralCorruption | An index is damaged and its domain is quarantined. Rebuild it: resume its domain, then drop and create the index in a migration. Or restore a backup. | [Resume](health.md#alter-engine-resume) |
| <a id="computed_expression_invalid"></a>`COMPUTED_EXPRESSION_INVALID` | StructuralCorruption | A stored computed field's expression cannot be read. The engine checks every stored expression before a database's first statement, so such an expression fails that statement, even a read, and quarantines the catalog. Restore the database from a backup. | [Health](health.md#faults-the-engine-reports) |
| <a id="connection_terminal_failure"></a>`CONNECTION_TERMINAL_FAILURE` | Internal | A connection ended on a failure that stops the process, such as running out of memory, and the server stops. Give it more memory, and start it again. | [Server log](../configuration.md#standalone-server-log) |
| <a id="covered_blob_corrupt"></a>`COVERED_BLOB_CORRUPT` | StructuralCorruption | An index is damaged and its domain is quarantined. Rebuild it: resume its domain, then drop and create the index in a migration. Or restore a backup. | [Resume](health.md#alter-engine-resume) |
| <a id="covered_compound_key_corrupt"></a>`COVERED_COMPOUND_KEY_CORRUPT` | StructuralCorruption | An index is damaged and its domain is quarantined. Rebuild it: resume its domain, then drop and create the index in a migration. Or restore a backup. | [Resume](health.md#alter-engine-resume) |
| <a id="covered_key_corrupt"></a>`COVERED_KEY_CORRUPT` | StructuralCorruption | An index is damaged and its domain is quarantined. Rebuild it: resume its domain, then drop and create the index in a migration. Or restore a backup. | [Resume](health.md#alter-engine-resume) |
| <a id="createdby_config_schema_invalid"></a>`CREATEDBY_CONFIG_SCHEMA_INVALID` | ContractViolation | A defect of the engine's build, not of stored settings. Report it. | [Support](../troubleshooting.md#requesting-support) |
| <a id="createdby_scope_missing"></a>`CREATEDBY_SCOPE_MISSING` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="createdby_source_missing"></a>`CREATEDBY_SOURCE_MISSING` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="createdby_target_missing"></a>`CREATEDBY_TARGET_MISSING` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="database_catalog_semantics"></a>`DATABASE_CATALOG_SEMANTICS` | StructuralCorruption | A database row of the server's catalog is damaged, so the server does not open that database. Restore the server's identity backup. | [Restore a server](../backup-restore.md#restore-a-server-whose-volumes-are-lost) |
| <a id="database_drop_intent"></a>`DATABASE_DROP_INTENT` | StructuralCorruption | The record of an unfinished create or drop is damaged, so the server refuses to delete a file. Restore the server's data directory from a backup. | [Restore](../backup-restore.md#restore-a-database) |
| <a id="database_file_missing"></a>`DATABASE_FILE_MISSING` | StructuralCorruption | The server lists the database, and its file is missing. Put the file back, or restore a backup under its catalog entry, which keeps its grants, with `RESTORE DATABASE … VERIFY` and `REOPEN DATABASE`. | [Restore a database whose file is gone](../backup-restore.md#restore-a-database-whose-file-is-gone) |
| <a id="data_chain_cycle"></a>`DATA_CHAIN_CYCLE` | StructuralCorruption | Stored data is damaged and its domain is quarantined. Restore the database from a backup. | [Restore](../backup-restore.md#restore-a-database) |
| <a id="data_chain_link_range"></a>`DATA_CHAIN_LINK_RANGE` | StructuralCorruption | Stored data is damaged and its domain is quarantined. Restore the database from a backup. | [Restore](../backup-restore.md#restore-a-database) |
| <a id="data_chain_page_type"></a>`DATA_CHAIN_PAGE_TYPE` | StructuralCorruption | Stored data is damaged and its domain is quarantined. Restore the database from a backup. | [Restore](../backup-restore.md#restore-a-database) |
| <a id="data_chain_stale_reference"></a>`DATA_CHAIN_STALE_REFERENCE` | StructuralCorruption | Stored data is damaged and its domain is quarantined. Restore the database from a backup. | [Restore](../backup-restore.md#restore-a-database) |
| <a id="data_page_owner_mismatch"></a>`DATA_PAGE_OWNER_MISMATCH` | StructuralCorruption | Stored data is damaged and its domain is quarantined. Restore the database from a backup. | [Restore](../backup-restore.md#restore-a-database) |
| <a id="ddl_catalog_body_invalid"></a>`DDL_CATALOG_BODY_INVALID` | StructuralCorruption | The catalog is damaged and the database is quarantined. Restore the database from a backup. | [Restore](../backup-restore.md#restore-a-database) |
| <a id="ddl_catalog_datetime_invalid"></a>`DDL_CATALOG_DATETIME_INVALID` | StructuralCorruption | The catalog is damaged and the database is quarantined. Restore the database from a backup. | [Restore](../backup-restore.md#restore-a-database) |
| <a id="ddl_catalog_duplicate_name"></a>`DDL_CATALOG_DUPLICATE_NAME` | StructuralCorruption | The catalog is damaged and the database is quarantined. Restore the database from a backup. | [Restore](../backup-restore.md#restore-a-database) |
| <a id="ddl_catalog_id_invalid"></a>`DDL_CATALOG_ID_INVALID` | StructuralCorruption | The catalog is damaged and the database is quarantined. Restore the database from a backup. | [Restore](../backup-restore.md#restore-a-database) |
| <a id="ddl_catalog_scalar_invalid"></a>`DDL_CATALOG_SCALAR_INVALID` | StructuralCorruption | The catalog is damaged and the database is quarantined. Restore the database from a backup. | [Restore](../backup-restore.md#restore-a-database) |
| <a id="ddl_catalog_schema_invalid"></a>`DDL_CATALOG_SCHEMA_INVALID` | StructuralCorruption | The catalog is damaged and the database is quarantined. Restore the database from a backup. | [Restore](../backup-restore.md#restore-a-database) |
| <a id="ddl_catalog_string_invalid"></a>`DDL_CATALOG_STRING_INVALID` | StructuralCorruption | The catalog is damaged and the database is quarantined. Restore the database from a backup. | [Restore](../backup-restore.md#restore-a-database) |
| <a id="deadlock_hold_refcount_exhausted"></a>`DEADLOCK_HOLD_REFCOUNT_EXHAUSTED` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="deadlock_hold_refcount_invalid"></a>`DEADLOCK_HOLD_REFCOUNT_INVALID` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="deadlock_release_under_wait"></a>`DEADLOCK_RELEASE_UNDER_WAIT` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="deadlock_wait_identity_exhausted"></a>`DEADLOCK_WAIT_IDENTITY_EXHAUSTED` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="deadlock_wait_identity_reused"></a>`DEADLOCK_WAIT_IDENTITY_REUSED` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="default_expression_invalid"></a>`DEFAULT_EXPRESSION_INVALID` | StructuralCorruption | The catalog is damaged and the database is quarantined. Restore the database from a backup. | [Restore](../backup-restore.md#restore-a-database) |
| <a id="distributed_transaction_identity_conflict"></a>`DISTRIBUTED_TRANSACTION_IDENTITY_CONFLICT` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="document_layout_generation_unknown"></a>`DOCUMENT_LAYOUT_GENERATION_UNKNOWN` | StructuralCorruption | Stored data is damaged and its domain is quarantined. Restore the database from a backup. | [Restore](../backup-restore.md#restore-a-database) |
| <a id="document_layout_translation_failed"></a>`DOCUMENT_LAYOUT_TRANSLATION_FAILED` | StructuralCorruption | Stored data is damaged and its domain is quarantined. Restore the database from a backup. | [Restore](../backup-restore.md#restore-a-database) |
| <a id="document_payload_corrupt"></a>`DOCUMENT_PAYLOAD_CORRUPT` | StructuralCorruption | A stored row breaks its schema's layout. No field of it is read as NULL, and the collection is quarantined. Restore the database from a backup. | [Restore](../backup-restore.md#restore-a-database) |
| <a id="doc_spill_corrupt"></a>`DOC_SPILL_CORRUPT` | StructuralCorruption | Stored data is damaged and its domain is quarantined. Restore the database from a backup. On 1.0.0 and 1.0.1, [check first](../troubleshooting.md#a-healthy-database-stops-with-doc_spill_corrupt-on-100-or-101): a healthy database can report it. | [Restore](../backup-restore.md#restore-a-database) |
| <a id="doc_spill_length"></a>`DOC_SPILL_LENGTH` | StructuralCorruption | Stored data is damaged and its domain is quarantined. Restore the database from a backup. | [Restore](../backup-restore.md#restore-a-database) |
| <a id="engine_quarantined"></a>`ENGINE_QUARANTINED` | StructuralCorruption | The database is quarantined, and the message names each fault that refuses the statement. Read `[Mnemic].[Health]`, deal with each fault, then resume or reopen. | [Refusal message](health.md#refusal-message-shape) |
| <a id="enum_definition_missing"></a>`ENUM_DEFINITION_MISSING` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="enum_page_corrupt"></a>`ENUM_PAGE_CORRUPT` | StructuralCorruption | The catalog is damaged and the database is quarantined. Restore the database from a backup. | [Restore](../backup-restore.md#restore-a-database) |
| <a id="fk_cascade_primary_key_missing"></a>`FK_CASCADE_PRIMARY_KEY_MISSING` | StructuralCorruption | Stored data is damaged and its domain is quarantined. Restore the database from a backup. | [Restore](../backup-restore.md#restore-a-database) |
| <a id="fk_cascade_temporal_metadata_missing"></a>`FK_CASCADE_TEMPORAL_METADATA_MISSING` | StructuralCorruption | Stored data is damaged and its domain is quarantined. Restore the database from a backup. | [Restore](../backup-restore.md#restore-a-database) |
| <a id="format_level_record_damaged"></a>`FORMAT_LEVEL_RECORD_DAMAGED` | StructuralCorruption | The data directory's record of its write format ceiling is damaged, so the server refuses to start rather than raise the ceiling past a hold. Restore the server's data directory from a backup. | [Write format ceiling](../operations.md#the-write-format-ceiling) |
| <a id="fsm_deferred_free_not_stamped"></a>`FSM_DEFERRED_FREE_NOT_STAMPED` | StructuralCorruption | Stored data is damaged and its domain is quarantined. Restore the database from a backup. | [Restore](../backup-restore.md#restore-a-database) |
| <a id="fsm_page_corrupt"></a>`FSM_PAGE_CORRUPT` | StructuralCorruption | Stored data is damaged and its domain is quarantined. Restore the database from a backup. | [Restore](../backup-restore.md#restore-a-database) |
| <a id="fsm_page_not_free"></a>`FSM_PAGE_NOT_FREE` | StructuralCorruption | Stored data is damaged and its domain is quarantined. Restore the database from a backup. On 1.0.0 and 1.0.1, a crash can cause it with every row intact: upgrade instead, and do not run `SHRINK` first. | [After a crash on 1.0.0 or 1.0.1](../troubleshooting.md#every-write-fails-with-fsm_page_not_free-after-a-crash-on-100-or-101) |
| <a id="header_anchor"></a>`HEADER_ANCHOR` | StructuralCorruption | The open is refused before the database serves. Restore the database from a backup. | [Restore](../backup-restore.md#restore-a-database) |
| <a id="header_encryption"></a>`HEADER_ENCRYPTION` | StructuralCorruption | The file header's encryption fields are malformed, so the open is refused. Restore the database from a backup. | [Data at rest](../security.md#data-at-rest) |
| <a id="header_format_version"></a>`HEADER_FORMAT_VERSION` | StructuralCorruption | The file has a database format other than versions 1 and 2, which this engine reads. Create the database with this engine and load its data again. | [Troubleshooting](../troubleshooting.md#an-open-fails-with-header_format_version-or-header_storage_layout) |
| <a id="header_magic"></a>`HEADER_MAGIC` | StructuralCorruption | The file is not a Mnemic database, or both copies of its header were overwritten. Open the right file, or restore a backup. | [Troubleshooting](../troubleshooting.md#an-open-fails-with-header_magic) |
| <a id="header_page_count"></a>`HEADER_PAGE_COUNT` | StructuralCorruption | The open is refused before the database serves. Restore the database from a backup. | [Restore](../backup-restore.md#restore-a-database) |
| <a id="header_page_size"></a>`HEADER_PAGE_SIZE` | StructuralCorruption | The file was created with another page size than the engine opens it with, 8,192 bytes on a server. Open it with its own page size. | [Troubleshooting](../troubleshooting.md#an-open-fails-with-header_page_size) |
| <a id="header_semantics"></a>`HEADER_SEMANTICS` | StructuralCorruption | The open is refused before the database serves. Restore the database from a backup. | [Restore](../backup-restore.md#restore-a-database) |
| <a id="header_slot_semantics"></a>`HEADER_SLOT_SEMANTICS` | StructuralCorruption | The open is refused before the database serves. Restore the database from a backup. | [Restore](../backup-restore.md#restore-a-database) |
| <a id="header_storage_layout"></a>`HEADER_STORAGE_LAYOUT` | StructuralCorruption | The file has another storage layout than this engine writes. Create the database with this engine and load its data again. | [Troubleshooting](../troubleshooting.md#an-open-fails-with-header_format_version-or-header_storage_layout) |
| <a id="hook_aftercommit_failed"></a>`HOOK_AFTERCOMMIT_FAILED` | PluginFault | A plugin failed after a commit. The transaction committed: do not run it again. The plugin's own state may lag. | [Health](health.md) |
| <a id="hook_afterrollback_failed"></a>`HOOK_AFTERROLLBACK_FAILED` | PluginFault | A plugin failed after a rollback. The transaction stayed rolled back, and the plugin's own state may lag. | [Health](health.md) |
| <a id="hook_backgroundservicestart_failed"></a>`HOOK_BACKGROUNDSERVICESTART_FAILED` | PluginFault | A plugin's service failed to start, so the database did not open. Fix or remove the plugin. | [Health](health.md) |
| <a id="hook_backgroundservicestop_failed"></a>`HOOK_BACKGROUNDSERVICESTOP_FAILED` | PluginFault | A plugin's service failed to stop. The close went on. Check the plugin. | [Health](health.md) |
| <a id="hook_beforecommit_failed"></a>`HOOK_BEFORECOMMIT_FAILED` | PluginFault | A plugin failed before a commit, so the commit was aborted and nothing committed. Fix the plugin's cause, then run the transaction again. | [Health](health.md) |
| <a id="hook_breaker_per_invocation_domain"></a>`HOOK_BREAKER_PER_INVOCATION_DOMAIN` | ContractViolation | A plugin registered a hook policy the engine refuses, and the hook does not run. Correct the plugin. | [Health](health.md) |
| <a id="hook_breaker_registry_required"></a>`HOOK_BREAKER_REGISTRY_REQUIRED` | ContractViolation | A plugin registered a hook policy the engine refuses, and the hook does not run. Correct the plugin. | [Health](health.md) |
| <a id="hook_ddlobserver_failed"></a>`HOOK_DDLOBSERVER_FAILED` | PluginFault | A plugin failed after a schema change. The change applied, and the plugin's own copy of it may lag. Check the plugin. | [Health](health.md) |
| <a id="hook_executioninterceptor_failed"></a>`HOOK_EXECUTIONINTERCEPTOR_FAILED` | PluginFault | A plugin failed before the statement ran, or before a connect created its database, so neither happened. Check the plugin the message names. | [Health](health.md) |
| <a id="hook_mutationlogsubscriber_failed"></a>`HOOK_MUTATIONLOGSUBSCRIBER_FAILED` | PluginFault | A plugin's change observer failed. The write went on and its outcome does not depend on it. Check the plugin. | [Health](health.md) |
| <a id="hook_pluginshutdown_failed"></a>`HOOK_PLUGINSHUTDOWN_FAILED` | PluginFault | A plugin failed while shutting down. The close went on. Check the plugin. | [Health](health.md) |
| <a id="hook_policy_breaker_probes_invalid"></a>`HOOK_POLICY_BREAKER_PROBES_INVALID` | ContractViolation | A plugin registered a hook policy the engine refuses, and the hook does not run. Correct the plugin. | [Health](health.md) |
| <a id="hook_policy_breaker_probes_without_reset"></a>`HOOK_POLICY_BREAKER_PROBES_WITHOUT_RESET` | ContractViolation | A plugin registered a hook policy the engine refuses, and the hook does not run. Correct the plugin. | [Health](health.md) |
| <a id="hook_policy_breaker_reset_invalid"></a>`HOOK_POLICY_BREAKER_RESET_INVALID` | ContractViolation | A plugin registered a hook policy the engine refuses, and the hook does not run. Correct the plugin. | [Health](health.md) |
| <a id="hook_policy_breaker_reset_without_trip"></a>`HOOK_POLICY_BREAKER_RESET_WITHOUT_TRIP` | ContractViolation | A plugin registered a hook policy the engine refuses, and the hook does not run. Correct the plugin. | [Health](health.md) |
| <a id="hook_policy_breaker_trip_invalid"></a>`HOOK_POLICY_BREAKER_TRIP_INVALID` | ContractViolation | A plugin registered a hook policy the engine refuses, and the hook does not run. Correct the plugin. | [Health](health.md) |
| <a id="hook_policy_severity_invalid"></a>`HOOK_POLICY_SEVERITY_INVALID` | ContractViolation | A plugin registered a hook policy the engine refuses, and the hook does not run. Correct the plugin. | [Health](health.md) |
| <a id="hook_policy_throw_mode_invalid"></a>`HOOK_POLICY_THROW_MODE_INVALID` | ContractViolation | A plugin registered a hook policy the engine refuses, and the hook does not run. Correct the plugin. | [Health](health.md) |
| <a id="hook_policy_timeout_invalid"></a>`HOOK_POLICY_TIMEOUT_INVALID` | ContractViolation | A plugin registered a hook policy the engine refuses, and the hook does not run. Correct the plugin. | [Health](health.md) |
| <a id="hook_postcommitcallback_failed"></a>`HOOK_POSTCOMMITCALLBACK_FAILED` | ContractViolation | A health row for one post-commit callback that failed. The transaction committed: do not run it again. Check the plugin or the subscription it served. | [Health](health.md#faults-the-engine-reports) |
| <a id="hook_readgate_failed"></a>`HOOK_READGATE_FAILED` | PluginFault | A plugin's read gate failed, which counts as an objection, so the statement fails with `PLUGIN_VETO`. Check the plugin. | [`PLUGIN_VETO`](#plugin_veto) |
| <a id="hook_servergroup_failed"></a>`HOOK_SERVERGROUP_FAILED` | PluginFault | The plugin that provides the server group failed to say what became of a transaction, whose outcome is as unknown as before. Ask again, and check the plugin when it goes on failing. | [Ask what became of a transaction](transactions.md#ask-what-became-of-a-transaction) |
| <a id="hook_sessionrouter_failed"></a>`HOOK_SESSIONROUTER_FAILED` | PluginFault | The plugin that routes sessions to other servers failed, so the connect was refused and the connection holds the session it held before. Check the plugin the message names. | [Routed sessions](../Protocol/connection.md#routed-sessions) |
| <a id="hook_statementanswerannotator_failed"></a>`HOOK_STATEMENTANSWERANNOTATOR_FAILED` | PluginFault | A plugin that sets values on statement answers failed. The answer went out as it was, without that plugin's values, and nothing is refused. Check the plugin. | [Health](health.md#faults-the-engine-reports) |
| <a id="hook_writeguard_failed"></a>`HOOK_WRITEGUARD_FAILED` | PluginFault | A plugin's write guard failed, which counts as an objection, so the statement fails with `PLUGIN_VETO`. Check the plugin. | [`PLUGIN_VETO`](#plugin_veto) |
| <a id="implicit_lifecycle_duplicate"></a>`IMPLICIT_LIFECYCLE_DUPLICATE` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="implicit_rollback_cleanup_failed"></a>`IMPLICIT_ROLLBACK_CLEANUP_FAILED` | ContractViolation | A failed write could not undo all its changes in memory, and the database is quarantined. Reopen the database. | [Recovery](health.md#faults-that-require-recovery) |
| <a id="index_backfill_slot_corrupt"></a>`INDEX_BACKFILL_SLOT_CORRUPT` | StructuralCorruption | An index is damaged and its domain is quarantined. Rebuild it: resume its domain, then drop and create the index in a migration. Or restore a backup. | [Resume](health.md#alter-engine-resume) |
| <a id="index_build_gate_contract"></a>`INDEX_BUILD_GATE_CONTRACT` | ContractViolation | The server plugin that decides whether the database builds an index failed while it was asked about the statement's index, so the statement failed before it built anything. Nothing was written. Running the statement again fails the same way while the plugin does. Report it to the plugin's author with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="index_ddl_serialization_owner"></a>`INDEX_DDL_SERIALIZATION_OWNER` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="index_entries_disagree"></a>`INDEX_ENTRIES_DISAGREE` | StructuralCorruption | A health row, never quarantining: `VERIFY DATABASE` found an index that disagrees with its collection's rows. The row's message says whether to drop the index and create it again in one migration, or to save the rows, since the index can be right and the rows older or lost. | [Damaged index](../troubleshooting.md#verify-database-reports-a-damaged-index) |
| <a id="index_include_row_corrupt"></a>`INDEX_INCLUDE_ROW_CORRUPT` | StructuralCorruption | An index is damaged and its domain is quarantined. Rebuild it: resume its domain, then drop and create the index in a migration. Or restore a backup. | [Resume](health.md#alter-engine-resume) |
| <a id="index_pointer_invalid"></a>`INDEX_POINTER_INVALID` | StructuralCorruption | An index is damaged and its domain is quarantined. Rebuild it: resume its domain, then drop and create the index in a migration. Or restore a backup. | [Resume](health.md#alter-engine-resume) |
| <a id="index_redo_diverged"></a>`INDEX_REDO_DIVERGED` | ContractViolation | A health row, never quarantining: recovery could not replay an index, so the open rebuilds it from its collection's rows. Nothing to fix. `ALTER ENGINE RESUME` clears the row. | [Health](health.md#faults-the-engine-reports) |
| <a id="index_root_shared"></a>`INDEX_ROOT_SHARED` | ContractViolation | A health row, never quarantining: the catalog named a page for an index that is another index's or was given to something else since, as a crash after a restore on 1.0.0 or 1.0.1 can leave it. The open built every index again from the rows, and nothing is lost. Nothing to fix. `ALTER ENGINE RESUME` clears the row. | [After a restore](../troubleshooting.md#a-restored-database-does-not-open-after-a-crash-on-100-or-101) |
| <a id="index_removal_gate_capacity_exhausted"></a>`INDEX_REMOVAL_GATE_CAPACITY_EXHAUSTED` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="index_removal_gate_state_invalid"></a>`INDEX_REMOVAL_GATE_STATE_INVALID` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="index_removal_gate_unbalanced"></a>`INDEX_REMOVAL_GATE_UNBALANCED` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="index_removal_owner_capacity_exhausted"></a>`INDEX_REMOVAL_OWNER_CAPACITY_EXHAUSTED` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="index_replacement_previous_missing"></a>`INDEX_REPLACEMENT_PREVIOUS_MISSING` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="index_rollback_restore_collision"></a>`INDEX_ROLLBACK_RESTORE_COLLISION` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="index_rollback_restore_lost"></a>`INDEX_ROLLBACK_RESTORE_LOST` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="index_root_not_committed"></a>`INDEX_ROOT_NOT_COMMITTED` | ContractViolation | An engine defect: a commit found an index whose start no commit had stored, and was refused so that no crash can empty the index. Later writes to the collection fail the same way until you restart the server or run `REOPEN DATABASE`. Nothing committed is lost. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="index_row_predicate_mismatch"></a>`INDEX_ROW_PREDICATE_MISMATCH` | StructuralCorruption | An index is damaged and its domain is quarantined. Rebuild it: resume its domain, then drop and create the index in a migration. Or restore a backup. | [Resume](health.md#alter-engine-resume) |
| <a id="index_scalar_key_encoding_size_changed"></a>`INDEX_SCALAR_KEY_ENCODING_SIZE_CHANGED` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="internal_error"></a>`INTERNAL_ERROR` | Internal | The server could not handle a request. Report it with the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="io_error"></a>`IO_ERROR` | Internal | A disk or network operation failed, and the message names the cause, such as a full disk or a refused permission. Fix it, then run the statement again. | [Troubleshooting](../troubleshooting.md) |
| <a id="ivm_backing_missing"></a>`IVM_BACKING_MISSING` | StructuralCorruption | The catalog is damaged and the database is quarantined. Restore the database from a backup. | [Restore](../backup-restore.md#restore-a-database) |
| <a id="ivm_backing_schema_mismatch"></a>`IVM_BACKING_SCHEMA_MISMATCH` | StructuralCorruption | The catalog is damaged and the database is quarantined. Restore the database from a backup. | [Restore](../backup-restore.md#restore-a-database) |
| <a id="ivm_definition_unsafe"></a>`IVM_DEFINITION_UNSAFE` | StructuralCorruption | The catalog is damaged and the database is quarantined. Restore the database from a backup. | [Restore](../backup-restore.md#restore-a-database) |
| <a id="ivm_primary_key_mismatch"></a>`IVM_PRIMARY_KEY_MISMATCH` | StructuralCorruption | The catalog is damaged and the database is quarantined. Restore the database from a backup. | [Restore](../backup-restore.md#restore-a-database) |
| <a id="ivm_row_metadata_missing"></a>`IVM_ROW_METADATA_MISSING` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="ivm_source_missing"></a>`IVM_SOURCE_MISSING` | StructuralCorruption | The catalog is damaged and the database is quarantined. Restore the database from a backup. | [Restore](../backup-restore.md#restore-a-database) |
| <a id="join_snapshot_probe_unsupported"></a>`JOIN_SNAPSHOT_PROBE_UNSUPPORTED` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="latch_unbalanced_release"></a>`LATCH_UNBALANCED_RELEASE` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="lock_compatible_read_count_invalid"></a>`LOCK_COMPATIBLE_READ_COUNT_INVALID` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="lock_reader_count_exhausted"></a>`LOCK_READER_COUNT_EXHAUSTED` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="lock_reader_count_invalid"></a>`LOCK_READER_COUNT_INVALID` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="lock_read_release_state_invalid"></a>`LOCK_READ_RELEASE_STATE_INVALID` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="lock_waiter_queue_invalid"></a>`LOCK_WAITER_QUEUE_INVALID` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="lock_waiting_writer_count_exhausted"></a>`LOCK_WAITING_WRITER_COUNT_EXHAUSTED` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="lock_waiting_writer_count_invalid"></a>`LOCK_WAITING_WRITER_COUNT_INVALID` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="lock_write_release_state_invalid"></a>`LOCK_WRITE_RELEASE_STATE_INVALID` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="logical_write_csn_missing"></a>`LOGICAL_WRITE_CSN_MISSING` | StructuralCorruption | Stored data is damaged and its domain is quarantined. Restore the database from a backup. | [Restore](../backup-restore.md#restore-a-database) |
| <a id="log_row_unrenderable"></a>`LOG_ROW_UNRENDERABLE` | ContractViolation | A log row of the standalone server could not be written, so the server logged this row in its place. The work that logged goes on. Report it. | [Server log](../configuration.md#standalone-server-log) |
| <a id="master_database_reopen_failed"></a>`MASTER_DATABASE_REOPEN_FAILED` | Internal | A server plugin's reopen of the server's own database failed once it began, before or after the old instance closed, and the server stops, as a start that cannot open that database stops. An old instance that had not begun closing stays open until the server has stopped. Until it has stopped, a connect and an operation on its list of databases fail with this code, and a start of the server with what stopped the server. Read the log row's failure, and start the server again. A setting a plugin refused as the reopen opened the database stops the server as a refused setting stops a start, with [code 2](../troubleshooting.md#server-exits-with-configuration-code-2): fix it first. | [Server log](../configuration.md#standalone-server-log) |
| <a id="matview_refresh_mode_invalid"></a>`MATVIEW_REFRESH_MODE_INVALID` | StructuralCorruption | The catalog is damaged and the database is quarantined. Restore the database from a backup. | [Restore](../backup-restore.md#restore-a-database) |
| <a id="migration_active_count_exhausted"></a>`MIGRATION_ACTIVE_COUNT_EXHAUSTED` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="migration_active_count_unbalanced"></a>`MIGRATION_ACTIVE_COUNT_UNBALANCED` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="migration_drain_snapshot_unbalanced"></a>`MIGRATION_DRAIN_SNAPSHOT_UNBALANCED` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="migration_history_level_collision"></a>`MIGRATION_HISTORY_LEVEL_COLLISION` | StructuralCorruption | The catalog is damaged and the database is quarantined. Restore the database from a backup. | [Restore](../backup-restore.md#restore-a-database) |
| <a id="migration_statement_admission_under_read_admission"></a>`MIGRATION_STATEMENT_ADMISSION_UNDER_READ_ADMISSION` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="migration_statement_identity_exhausted"></a>`MIGRATION_STATEMENT_IDENTITY_EXHAUSTED` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="migration_statement_identity_reused"></a>`MIGRATION_STATEMENT_IDENTITY_REUSED` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="migration_statement_park_unregistered"></a>`MIGRATION_STATEMENT_PARK_UNREGISTERED` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="migration_statement_rows_outlived_read_admission_root"></a>`MIGRATION_STATEMENT_ROWS_OUTLIVED_READ_ADMISSION_ROOT` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="migration_statement_rows_outlived_statement"></a>`MIGRATION_STATEMENT_ROWS_OUTLIVED_STATEMENT` | ContractViolation | A plugin kept the rows a hook of a commit had asked for and read on after the statement that committed had ended. The read is refused. Report it to the plugin's author. | [Support](../troubleshooting.md#requesting-support) |
| <a id="mql_bound_dml_relation"></a>`MQL_BOUND_DML_RELATION` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="mql_bound_dml_suspended"></a>`MQL_BOUND_DML_SUSPENDED` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="mql_bound_dml_typing"></a>`MQL_BOUND_DML_TYPING` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="mql_bound_execution_mismatch"></a>`MQL_BOUND_EXECUTION_MISMATCH` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="mql_bound_generated_shape"></a>`MQL_BOUND_GENERATED_SHAPE` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="mql_bound_ivm_relation"></a>`MQL_BOUND_IVM_RELATION` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="mql_bound_ivm_suspended"></a>`MQL_BOUND_IVM_SUSPENDED` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="mql_bound_ivm_typing"></a>`MQL_BOUND_IVM_TYPING` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="mql_bound_lowering_mismatch"></a>`MQL_BOUND_LOWERING_MISMATCH` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="mql_bound_no_admission"></a>`MQL_BOUND_NO_ADMISSION` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="mql_bound_output_mismatch"></a>`MQL_BOUND_OUTPUT_MISMATCH` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="mql_bound_relation_missing"></a>`MQL_BOUND_RELATION_MISSING` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="mql_bound_route_mismatch"></a>`MQL_BOUND_ROUTE_MISMATCH` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="mql_bound_unadmitted"></a>`MQL_BOUND_UNADMITTED` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="mql_explain_deferred_join"></a>`MQL_EXPLAIN_DEFERRED_JOIN` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="mql_private_slot_read"></a>`MQL_PRIVATE_SLOT_READ` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="mql_recursive_frontier_unborrowed"></a>`MQL_RECURSIVE_FRONTIER_UNBORROWED` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="mql_session_child_accounting_underflow"></a>`MQL_SESSION_CHILD_ACCOUNTING_UNDERFLOW` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="mql_statement_ambient_missing"></a>`MQL_STATEMENT_AMBIENT_MISSING` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="mutation_primary_key_schema_missing"></a>`MUTATION_PRIMARY_KEY_SCHEMA_MISSING` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="namespace_page_corrupt"></a>`NAMESPACE_PAGE_CORRUPT` | StructuralCorruption | The catalog is damaged and the database is quarantined. Restore the database from a backup. | [Restore](../backup-restore.md#restore-a-database) |
| <a id="nested_result_shape"></a>`NESTED_RESULT_SHAPE` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="nonce_counter_exhausted"></a>`NONCE_COUNTER_EXHAUSTED` | ContractViolation | The storage encryption used up its counter, so pages and the WAL are not written. Report it with the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="page0_checksum"></a>`PAGE0_CHECKSUM` | StructuralCorruption | Both copies of the file's header are damaged, so the open is refused. Restore the database from a backup. | [Restore](../backup-restore.md#restore-a-database) |
| <a id="page_authentication"></a>`PAGE_AUTHENTICATION` | StructuralCorruption | An encrypted page fails authentication or needs a key the key file lacks, and the database is quarantined. Provide the key. If the key is right, the page is damaged: save the rows [before a restart](../troubleshooting.md#verify-database-reports-corruption), then restore a backup. When only `BACKUP`, `VERIFY DATABASE` or the check in the background meets the page, nothing may use it, and [`RECLAIM ORPHAN PAGES`](maintenance.md#reclaim-orphan-pages) and a reopen free it. If the damage is reported again after that, a page in use is damaged. | [Data at rest](../security.md#data-at-rest) |
| <a id="page_chain_cycle"></a>`PAGE_CHAIN_CYCLE` | ContractViolation | An engine defect or a damaged file. Report it with the server log, and restore the database from a backup. | [Support](../troubleshooting.md#requesting-support) |
| <a id="page_checksum"></a>`PAGE_CHECKSUM` | StructuralCorruption | A page failed its checksum, and the domain its owner names is quarantined. Do not restart the server before you have saved the rows, since the database may not open again. Then restore a backup. When only `BACKUP`, `VERIFY DATABASE` or the check in the background meets the page, nothing may use it, and [`RECLAIM ORPHAN PAGES`](maintenance.md#reclaim-orphan-pages) and a reopen free it. If the damage is reported again after that, a page in use is damaged. | [Corruption](../troubleshooting.md#verify-database-reports-corruption) |
| <a id="page_file_alignment"></a>`PAGE_FILE_ALIGNMENT` | StructuralCorruption | The file's length is no whole number of pages, so the open is refused. Restore the database from a backup. | [Restore](../backup-restore.md#restore-a-database) |
| <a id="page_header_invalid"></a>`PAGE_HEADER_INVALID` | StructuralCorruption | Stored data is damaged and its domain is quarantined. Restore the database from a backup. | [Restore](../backup-restore.md#restore-a-database) |
| <a id="page_item_count"></a>`PAGE_ITEM_COUNT` | StructuralCorruption | Stored data is damaged and its domain is quarantined. Restore the database from a backup. | [Restore](../backup-restore.md#restore-a-database) |
| <a id="page_read_lease_capacity"></a>`PAGE_READ_LEASE_CAPACITY` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="page_scrub_corruption"></a>`PAGE_SCRUB_CORRUPTION` | StructuralCorruption | The background scrubber or `VERIFY DATABASE` found a damaged page before a statement read it. Save the rows before a restart, then restore a backup. For a page that no collection or index uses, which `BACKUP` refuses, run `ALTER ENGINE RESUME`, then `RECLAIM ORPHAN PAGES`, then reopen the database instead of restoring. If the damage is reported again after that, a page in use is damaged. | [Corruption](../troubleshooting.md#verify-database-reports-corruption), [`RECLAIM ORPHAN PAGES`](maintenance.md#reclaim-orphan-pages) |
| <a id="partial_filter_recompile"></a>`PARTIAL_FILTER_RECOMPILE` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="partial_filter_rename_scan"></a>`PARTIAL_FILTER_RENAME_SCAN` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="plugin_recovery_required"></a>`PLUGIN_RECOVERY_REQUIRED` | StructuralCorruption | A plugin's derived state may miss a commit. For a vector index it takes the server running out of memory, or a change of the index's definition whose outcome cannot be read back. Reopen the database, which rebuilds that state from its source. | [Recovery](health.md#faults-that-require-recovery) |
| <a id="plugin_stop_requested"></a>`PLUGIN_STOP_REQUESTED` | Internal | A plugin asked the server to stop, for its configuration or on a failure it cannot serve past, and the server stops, or ends at once where the row says `Immediate`. Read the row's message, which names the plugin and what to fix, fix it and start the server again. | [Server log](../configuration.md#standalone-server-log) |
| <a id="plugin_upsert_retry_state_invalid"></a>`PLUGIN_UPSERT_RETRY_STATE_INVALID` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="portable_state_read_point_invalid"></a>`PORTABLE_STATE_READ_POINT_INVALID` | ContractViolation | An engine defect: a plugin's copy of the database's portable state is refused and nothing of it is written. Report it with the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="positioned_read_invalidated"></a>`POSITIONED_READ_INVALIDATED` | ContractViolation | A server plugin read the database as of a position in its own order of commits before every commit at or below that position was written, and a commit at or below it was written afterwards. The commit went ahead. Only the plugin's read fails, on every later call, and the plugin reads again. If it repeats, report it to the plugin's author with the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="post_commit_callback_failed"></a>`POST_COMMIT_CALLBACK_FAILED` | ContractViolation | Work after a commit, such as sending notifications, failed. The transaction committed: do not run it again. Report it with the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="primary_key_schema_missing"></a>`PRIMARY_KEY_SCHEMA_MISSING` | StructuralCorruption | Stored data is damaged and its domain is quarantined. Restore the database from a backup. | [Restore](../backup-restore.md#restore-a-database) |
| <a id="projection_plan_invalid"></a>`PROJECTION_PLAN_INVALID` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="query_metadata_alignment"></a>`QUERY_METADATA_ALIGNMENT` | StructuralCorruption | Stored data is damaged and its domain is quarantined. Restore the database from a backup. | [Restore](../backup-restore.md#restore-a-database) |
| <a id="query_metadata_missing"></a>`QUERY_METADATA_MISSING` | StructuralCorruption | Stored data is damaged and its domain is quarantined. Restore the database from a backup. | [Restore](../backup-restore.md#restore-a-database) |
| <a id="read_epoch_counter_exhausted"></a>`READ_EPOCH_COUNTER_EXHAUSTED` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="read_epoch_reclamation_stalled"></a>`READ_EPOCH_RECLAMATION_STALLED` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="rebuild_incomplete"></a>`REBUILD_INCOMPLETE` | StructuralCorruption | Replacing an index failed partway and its domain is quarantined. Reopen the database, which rebuilds the index. | [Recovery](health.md#faults-that-require-recovery) |
| <a id="rebuild_repeated_failure"></a>`REBUILD_REPEATED_FAILURE` | StructuralCorruption | Rebuilding an index failed twice in this process. Restore a backup, or drop and create the index again after a reopen. | [Recovery](health.md#faults-that-require-recovery) |
| <a id="recovery_extent_growth_invalid"></a>`RECOVERY_EXTENT_GROWTH_INVALID` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="registration_gate_ambient_capacity_exhausted"></a>`REGISTRATION_GATE_AMBIENT_CAPACITY_EXHAUSTED` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="registration_gate_ambient_state_invalid"></a>`REGISTRATION_GATE_AMBIENT_STATE_INVALID` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="registration_gate_ambient_unbalanced"></a>`REGISTRATION_GATE_AMBIENT_UNBALANCED` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="registration_gate_capacity_exhausted"></a>`REGISTRATION_GATE_CAPACITY_EXHAUSTED` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="registration_gate_state_invalid"></a>`REGISTRATION_GATE_STATE_INVALID` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="registration_gate_unbalanced"></a>`REGISTRATION_GATE_UNBALANCED` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="restored_backup_stale_wal"></a>`RESTORED_BACKUP_STALE_WAL` | StructuralCorruption | A restored backup was opened beside an older WAL file of the same database. Restore to a new path, or remove the stale WAL file. | [Restore](../backup-restore.md#restore-a-database) |
| <a id="returning_post_image_missing"></a>`RETURNING_POST_IMAGE_MISSING` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="rollback_cleanup_failed"></a>`ROLLBACK_CLEANUP_FAILED` | ContractViolation | A rollback could not undo all its changes in memory, and the database is quarantined. Reopen the database. | [Recovery](health.md#faults-that-require-recovery) |
| <a id="schema_barrier_fallback_count_invalid"></a>`SCHEMA_BARRIER_FALLBACK_COUNT_INVALID` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="schema_barrier_publication_acquisition_missing"></a>`SCHEMA_BARRIER_PUBLICATION_ACQUISITION_MISSING` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="schema_barrier_publication_lease_missing"></a>`SCHEMA_BARRIER_PUBLICATION_LEASE_MISSING` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="schema_barrier_transition_set_missing"></a>`SCHEMA_BARRIER_TRANSITION_SET_MISSING` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="seal_state_diverged"></a>`SEAL_STATE_DIVERGED` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="server_loop_stopped"></a>`SERVER_LOOP_STOPPED` | Internal | A loop of the server, accepting connections or renewing the certificate, stopped on a failure, and the server stops. Read the log row's failure, and start it again. | [Server log](../configuration.md#standalone-server-log) |
| <a id="plugin_grammar_failed"></a>`PLUGIN_GRAMMAR_FAILED` | PluginFault | The statement was not run, because the grammar a server plugin adds to MQL failed on its text. An open transaction can only be rolled back, and an open migration has rolled back. The server log names the grammar and where it failed, and quotes none of the text. Report it to the plugin's author. | [Troubleshooting](../troubleshooting.md#requesting-support) |
| <a id="session_parameter_plugin_failed"></a>`SESSION_PARAMETER_PLUGIN_FAILED` | PluginFault | A plugin failed while it checked a value given for one of its settings, so the `SET` did nothing, or the connect that gave the value was refused. No health fault is recorded: the server log names the plugin. Check the plugin. | [Plugin parameters](maintenance.md#plugin-parameters) |
| <a id="shutdown_catalog_read_gate_not_drained"></a>`SHUTDOWN_CATALOG_READ_GATE_NOT_DRAINED` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="slot_index_out_of_range"></a>`SLOT_INDEX_OUT_OF_RANGE` | StructuralCorruption | Stored data is damaged and its domain is quarantined. Restore the database from a backup. | [Restore](../backup-restore.md#restore-a-database) |
| <a id="slot_page_type_invalid"></a>`SLOT_PAGE_TYPE_INVALID` | StructuralCorruption | Stored data is damaged and its domain is quarantined. Restore the database from a backup. | [Restore](../backup-restore.md#restore-a-database) |
| <a id="slot_primary_key_bounds"></a>`SLOT_PRIMARY_KEY_BOUNDS` | StructuralCorruption | Stored data is damaged and its domain is quarantined. Restore the database from a backup. | [Restore](../backup-restore.md#restore-a-database) |
| <a id="slot_semantics"></a>`SLOT_SEMANTICS` | StructuralCorruption | Stored data is damaged and its domain is quarantined. Restore the database from a backup. | [Restore](../backup-restore.md#restore-a-database) |
| <a id="snapshot_body_missing"></a>`SNAPSHOT_BODY_MISSING` | StructuralCorruption | Stored data is damaged and its domain is quarantined. Restore the database from a backup. | [Restore](../backup-restore.md#restore-a-database) |
| <a id="snapshot_identity_exhausted"></a>`SNAPSHOT_IDENTITY_EXHAUSTED` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="snapshot_lease_already_attached"></a>`SNAPSHOT_LEASE_ALREADY_ATTACHED` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="snapshot_metadata_missing"></a>`SNAPSHOT_METADATA_MISSING` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="snapshot_seal_state_order"></a>`SNAPSHOT_SEAL_STATE_ORDER` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="snapshot_version_order"></a>`SNAPSHOT_VERSION_ORDER` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="spill_nonce_counter_exhausted"></a>`SPILL_NONCE_COUNTER_EXHAUSTED` | ContractViolation | The encryption of temporary spill files used up its counter, so the statement is refused. Restart the process. | [Support](../troubleshooting.md#requesting-support) |
| <a id="standalone_ddl_overlay_conflict"></a>`STANDALONE_DDL_OVERLAY_CONFLICT` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="standalone_ddl_overlay_missing"></a>`STANDALONE_DDL_OVERLAY_MISSING` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="statistics_catalog_corrupt"></a>`STATISTICS_CATALOG_CORRUPT` | StructuralCorruption | A stored row of planner statistics is damaged. When the database does not open because of it, keep a copy of the files, restore a backup, and run `VERIFY DATABASE` on it. When it is open, run `ANALYZE` on the collection again. | [ANALYZE](analyze.md) |
| <a id="structural_barrier_bypass_missing"></a>`STRUCTURAL_BARRIER_BYPASS_MISSING` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="structural_ddl_ownership_invalid"></a>`STRUCTURAL_DDL_OWNERSHIP_INVALID` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="structural_teardown_scope_unbalanced"></a>`STRUCTURAL_TEARDOWN_SCOPE_UNBALANCED` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="temporal_boundary_key_unresolved"></a>`TEMPORAL_BOUNDARY_KEY_UNRESOLVED` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="temporal_boundary_not_in_hand"></a>`TEMPORAL_BOUNDARY_NOT_IN_HAND` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="temporal_retry_backlog_exhausted"></a>`TEMPORAL_RETRY_BACKLOG_EXHAUSTED` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="temporal_retry_backlog_unbalanced"></a>`TEMPORAL_RETRY_BACKLOG_UNBALANCED` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="temporal_slot_kind_mismatch"></a>`TEMPORAL_SLOT_KIND_MISMATCH` | StructuralCorruption | Stored data is damaged and its domain is quarantined. Restore the database from a backup. | [Restore](../backup-restore.md#restore-a-database) |
| <a id="temporal_unique_extension_unproven"></a>`TEMPORAL_UNIQUE_EXTENSION_UNPROVEN` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="temporal_unique_owner_missing"></a>`TEMPORAL_UNIQUE_OWNER_MISSING` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="temporal_unique_owner_resolver_missing"></a>`TEMPORAL_UNIQUE_OWNER_RESOLVER_MISSING` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="temporal_valid_from_missing"></a>`TEMPORAL_VALID_FROM_MISSING` | StructuralCorruption | Stored data is damaged and its domain is quarantined. Restore the database from a backup. | [Restore](../backup-restore.md#restore-a-database) |
| <a id="temporal_version_valid_from_missing"></a>`TEMPORAL_VERSION_VALID_FROM_MISSING` | StructuralCorruption | Stored data is damaged and its domain is quarantined. Restore the database from a backup. | [Restore](../backup-restore.md#restore-a-database) |
| <a id="transaction_completion_inside_operation"></a>`TRANSACTION_COMPLETION_INSIDE_OPERATION` | ContractViolation | A trigger or plugin tried to commit, roll back or end the transaction or migration whose statement still runs it, from an ordinary statement or from that `COMMIT`, `ROLLBACK`, `COMMIT MIGRATION` or `ABORT MIGRATION` itself. Or a plugin tried to commit on the same database from code a commit waits for: a plugin that takes part in the database's commits while it decided on a commit, or a plugin's hook that runs before a commit, with a commit that writes. The attempt is refused and the running statement keeps the outcome. Complete the transaction or migration from the session, after the statement. A plugin that takes part in commits writes elsewhere, and a hook that runs before a commit writes after that commit. | [Transactions](transactions.md#details) |
| <a id="transaction_completion_owner_suspended"></a>`TRANSACTION_COMPLETION_OWNER_SUSPENDED` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="transaction_hook_context_missing"></a>`TRANSACTION_HOOK_CONTEXT_MISSING` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="transaction_lifecycle_observer_failed"></a>`TRANSACTION_LIFECYCLE_OBSERVER_FAILED` | StructuralCorruption | A plugin's observer failed after a transaction ended, and the database is quarantined. Reopen the database, and check the plugin. | [Recovery](health.md#faults-that-require-recovery) |
| <a id="transaction_mutation_stamp_exhausted"></a>`TRANSACTION_MUTATION_STAMP_EXHAUSTED` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="transaction_operation_count_underflow"></a>`TRANSACTION_OPERATION_COUNT_UNDERFLOW` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="transaction_operation_scope_unbalanced"></a>`TRANSACTION_OPERATION_SCOPE_UNBALANCED` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="trigger_event_invalid"></a>`TRIGGER_EVENT_INVALID` | StructuralCorruption | The catalog is damaged and the database is quarantined. Restore the database from a backup. | [Restore](../backup-restore.md#restore-a-database) |
| <a id="trigger_image_unresolved"></a>`TRIGGER_IMAGE_UNRESOLVED` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="trigger_target_missing"></a>`TRIGGER_TARGET_MISSING` | StructuralCorruption | The catalog is damaged and the database is quarantined. Restore the database from a backup. | [Restore](../backup-restore.md#restore-a-database) |
| <a id="trigger_timing_invalid"></a>`TRIGGER_TIMING_INVALID` | StructuralCorruption | The catalog is damaged and the database is quarantined. Restore the database from a backup. | [Restore](../backup-restore.md#restore-a-database) |
| <a id="truncate_live_pin"></a>`TRUNCATE_LIVE_PIN` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="truncate_outcome_invalid"></a>`TRUNCATE_OUTCOME_INVALID` | ContractViolation | The storage reported an impossible result after a failed truncate, from a defect or another program changing the open file. Report it with the server log, and keep the files. | [Support](../troubleshooting.md#requesting-support) |
| <a id="typed_index_record_diverged"></a>`TYPED_INDEX_RECORD_DIVERGED` | ContractViolation | A health row, never quarantining: a commit's compact record of an index change did not reproduce its page, so the page is logged whole. Nothing to fix. `ALTER ENGINE RESUME 'Wal'` clears the row. | [Health](health.md#faults-the-engine-reports) |
| <a id="type_page_corrupt"></a>`TYPE_PAGE_CORRUPT` | StructuralCorruption | The catalog is damaged and the database is quarantined. Restore the database from a backup. | [Restore](../backup-restore.md#restore-a-database) |
| <a id="unclassified"></a>`UNCLASSIFIED` | Internal | A failure no class names, which is an engine defect. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="unpublished_collection_is_committed"></a>`UNPUBLISHED_COLLECTION_IS_COMMITTED` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="unpublished_collection_not_empty"></a>`UNPUBLISHED_COLLECTION_NOT_EMPTY` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="unpublished_collection_page_not_empty"></a>`UNPUBLISHED_COLLECTION_PAGE_NOT_EMPTY` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="vamana_build_failed"></a>`VAMANA_BUILD_FAILED` | PluginFault | The vector index plugin could not build an index, so approximate searches of it read the whole collection. The message says why, and when the next attempt follows. A collection whose vectors outgrew one index needs fewer rows or a partial index. The row goes once an attempt succeeds. | [Memory and recovery](vectors.md#memory-and-recovery) |
| <a id="vamana_build_outrun"></a>`VAMANA_BUILD_OUTRUN` | PluginFault | Commits change a collection faster than the vector index plugin can follow while it builds an index, so approximate searches of it read the whole collection. The row goes once the writes let up. | [Memory and recovery](vectors.md#memory-and-recovery) |
| <a id="vamana_build_over_memory"></a>`VAMANA_BUILD_OVER_MEMORY` | PluginFault | The build of a vector index needs more memory than all builds of the server may use together, so it runs alone. The row goes when the build ends. | [Vector-index builds](../configuration.md#vector-index-builds) |
| <a id="vamana_consolidation_deferred"></a>`VAMANA_CONSOLIDATION_DEFERRED` | PluginFault | The vector index plugin could not merge recent changes into its index, which goes on answering. It tries again by itself, and the row goes once it succeeds. | [Vector search](vectors.md) |
| <a id="vamana_graph_damaged"></a>`VAMANA_GRAPH_DAMAGED` | PluginFault | A search found a vector index damaged at least three times in a row, each time within ten minutes after it was built, so what damages it lasts. Approximate searches answer exactly while it is out of service, and it is built again after a pause that grows. Check the disk, and run [`VERIFY DATABASE`](maintenance.md). The row goes once the index has served for ten minutes. | [Memory and recovery](vectors.md#memory-and-recovery) |
| <a id="vamana_publication_recovery_required"></a>`VAMANA_PUBLICATION_RECOVERY_REQUIRED` | PluginFault | The vector index plugin could not open an index it had built. Exact search answers until the next attempt, which follows by itself. Nothing to fix. | [Vector search](vectors.md) |
| <a id="vamana_reclamation_deferred"></a>`VAMANA_RECLAMATION_DEFERRED` | PluginFault | The vector index plugin could not free a replaced index's state. The next start frees it. Nothing to fix. | [Vector search](vectors.md) |
| <a id="wal_archive_authentication_failed"></a>`WAL_ARCHIVE_AUTHENTICATION_FAILED` | StructuralCorruption | A sealed backup, a plugin snapshot or a protected archive object fails authentication: a short salt or tag, a chunk that fails, or framing that is cut or runs on. It quarantines nothing: the statement that read it fails. Restore another copy. | [Encrypted backups](../backup-restore.md#encrypted-backups) |
| <a id="wal_archive_damaged"></a>`WAL_ARCHIVE_DAMAGED` | StructuralCorruption | An archive object does not parse, its digest or the segments' hash chain fails, or it contradicts the objects it is bound to, as does a progress record changed or removed under the writer that published it. It quarantines nothing: the open, the publication, such as `ARCHIVE WAL`, or the `RESTORE … USING ARCHIVE`, `VERIFY RESTORE` or retention statement that read it fails. Recover the archive from an independent copy, or take a new `REQUIRE PITR` backup. | [Point-in-time recovery](../wal-archiving-pitr.md) |
| <a id="wal_archive_metadata_authentication_failed"></a>`WAL_ARCHIVE_METADATA_AUTHENTICATION_FAILED` | StructuralCorruption | An archive timeline, progress record, recovery floor or point-in-time base manifest fails authentication. It quarantines nothing: the statement that read it fails, and a database whose own archive metadata fails does not open. Recover it from an independent copy. | [Point-in-time recovery](../wal-archiving-pitr.md) |
| <a id="wal_archive_writer_lease_invalid"></a>`WAL_ARCHIVE_WRITER_LEASE_INVALID` | ContractViolation | An archive provider returned a writer lease that is not valid, or a write used a lease for objects of another database: a defect of the engine or of the provider. Report it. | [Support](../troubleshooting.md#requesting-support) |
| <a id="wal_authentication"></a>`WAL_AUTHENTICATION` | StructuralCorruption | A WAL frame fails authentication or needs a key the key file lacks, so the WAL is not replayed. Provide the key, or restore a backup. | [Data at rest](../security.md#data-at-rest) |
| <a id="wal_database_mismatch"></a>`WAL_DATABASE_MISMATCH` | StructuralCorruption | The WAL beside the file belongs to another database, so the open is refused. Put the database's own WAL beside it, or restore a backup. | [Restore](../backup-restore.md#restore-a-database) |
| <a id="wal_flush_failed"></a>`WAL_FLUSH_FAILED` | StructuralCorruption | A flush failed, so writes are refused until a reopen, and reads go on while it stands alone. A commit the flush reached may have taken effect: with flag `0x08` the Error says whether the outcome is unknown and names the transaction ([unknown commit outcomes](../Protocol/requests.md#unknown-commit-outcomes)). Fix the disk, then reopen the database. | [Reads after a failed flush](health.md#reads-after-a-failed-wal-flush) |
| <a id="wal_header_invalid"></a>`WAL_HEADER_INVALID` | StructuralCorruption | The WAL's control block is not one the engine writes, so the open is refused. Restore the WAL, or the database from a backup. | [Restore](../backup-restore.md#restore-a-database) |
| <a id="wal_missing"></a>`WAL_MISSING` | StructuralCorruption | The database was not closed cleanly and its WAL is not beside its file, as when the file was copied while the database was open, so the open is refused and the file stays as it was. Put the WAL back beside the file, or restore the database from a backup. | [Restoring by copying files](maintenance.md#pitfall-restoring-by-copying-files) |
| <a id="wal_pagewrite_replay_invalid"></a>`WAL_PAGEWRITE_REPLAY_INVALID` | StructuralCorruption | A WAL record is invalid, so recovery writes nothing and the open is refused. Restore the database from a backup. | [Restore](../backup-restore.md#restore-a-database) |
| <a id="wal_segment_corrupt"></a>`WAL_SEGMENT_CORRUPT` | StructuralCorruption | A WAL segment the database needs is missing or damaged, so the open is refused, or the first commit that finds it. When the message names a file that is missing or cut short, put the undamaged file back into the `.wal.d` directory and open the database again. Otherwise restore the database from a backup. When a database opened without its last transaction, see [the steps to put it back](../troubleshooting.md#a-confirmed-transaction-is-missing-after-a-log-file-was-lost). | [Restore](../backup-restore.md#restore-a-database) |
| <a id="wal_write_failed"></a>`WAL_WRITE_FAILED` | StructuralCorruption | A write to the WAL failed, such as on a full disk, and the WAL takes no more writes. Free the disk, then reopen the database. | [Recovery](health.md#faults-that-require-recovery) |
| <a id="write_admission_duplicate_write_lease"></a>`WRITE_ADMISSION_DUPLICATE_WRITE_LEASE` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="write_context_depth_unbalanced"></a>`WRITE_CONTEXT_DEPTH_UNBALANCED` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="write_context_live_scope_unbalanced"></a>`WRITE_CONTEXT_LIVE_SCOPE_UNBALANCED` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="write_context_scope_unbalanced"></a>`WRITE_CONTEXT_SCOPE_UNBALANCED` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="write_lock_compatible_lease_missing"></a>`WRITE_LOCK_COMPATIBLE_LEASE_MISSING` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |
| <a id="write_snapshot_generation_changed"></a>`WRITE_SNAPSHOT_GENERATION_CHANGED` | ContractViolation | An engine defect: the operation is refused. Report it with the statement and the server log. | [Support](../troubleshooting.md#requesting-support) |

## Common mistakes

<a id="pitfall-mql-gotchas"></a>

These are the messages SQL users meet most, each a [`SYNTAX_ERROR`](#syntax_error) unless it says otherwise, and what MQL takes instead.

<a id="pitfall-expected-from-but-found-select"></a>

### `Expected FROM but found 'SELECT'`

An MQL query starts with `FROM`, and `SELECT` comes last ([clause order](queries.md)):

```sql
-- fails with SYNTAX_ERROR
SELECT [Name] FROM [Shop].[Products];
```

```sql
FROM [Shop].[Products] ORDER BY [Name] SELECT [Name];
```

Returns:

| Name |
|---|
| 'Aurora headphones' |
| 'Ceramic mug set' |
| 'Ergonomic mouse' |
| 'Mechanical keyboard' |

<a id="pitfall-expected-in-square-brackets"></a>

### `Expected … in square brackets (e.g., [Name])`

A name is written in square brackets, so `FROM Shop.Products` fails with `Expected namespace or CTE name in square brackets (e.g., [Name]) but found 'Shop' (Identifier) at position 5.`

```sql
-- fails with SYNTAX_ERROR
FROM Shop.Products;
```

```sql
FROM [Shop].[Products] WHERE [Sku] = 'ELE-2001' SELECT [Name];
```

Returns:

| Name |
|---|
| 'Aurora headphones' |

- A relation's alias is bracketed too, as `[p]` in `FROM [Shop].[Products] [p]`. A bare `p.[Stock]` fails with `Unexpected token 'p' (Identifier) at start of expression.`
- Keywords, function names and options keep their bare spelling, such as `FROM`, `UPPER` and `LIMIT`.
- A path is written `[Address].[City]`, and an array's elements `[Items][]`. The compact spellings `[Address.City]` and `[Items[]]` read the same, and a path with an empty segment, such as `[Address..City]`, or another bracket inside a name is refused ([names in brackets](syntax.md#characters-in-a-bracketed-name)).

<a id="pitfall-unexpected-token-x"></a>

### `Unexpected token 'X'`

The clauses of a query come in one order, and a clause out of it fails with `Unexpected token 'ORDER' at position 31. Expected end of query.` The order is `FROM`, `AS OF` or `IN BETWEEN`, `JOIN` or `CROSS APPLY`, `WHERE`, `NEAREST`, `LAST PER`, `GROUP BY`, `HAVING`, `ORDER BY`, `SKIP`, `LIMIT`, `SELECT`, `WINDOW` and `OPTION` ([clause order](queries.md)):

```sql
-- fails with SYNTAX_ERROR
FROM [Shop].[Products] LIMIT 2 ORDER BY [Name];
```

```sql
FROM [Shop].[Products] ORDER BY [Name] LIMIT 2 SELECT [Name];
```

Returns:

| Name |
|---|
| 'Aurora headphones' |
| 'Ceramic mug set' |

### `Expected ':' but found ','`

An `INSERT` writes a document literal of `[Field]: value` pairs, with no `VALUES` list:

```sql
-- fails with SYNTAX_ERROR
INSERT INTO [Shop].[Products] ([Sku], [Name], [Price], [Stock])
VALUES ('TOY-4001', 'Kite', 990, 5);
```

```sql
INSERT INTO [Shop].[Products] ([Sku]: 'TOY-4001', [Name]: 'Kite', [Price]: 990, [Stock]: 5);
```

### `Expected '(' but found 'Stock' (BracketedIdentifier)`

`UPDATE … SET` takes a document literal too, in parentheses, with `:` for `=`:

```sql
-- fails with SYNTAX_ERROR
UPDATE [Shop].[Products] SET [Stock] = 4 WHERE [Sku] = 'TOY-4001';
```

```sql
UPDATE [Shop].[Products] SET ([Stock]: 4) WHERE [Sku] = 'TOY-4001';
```

### `Unexpected character '"'`

Text is quoted with single quotes. Double quotes quote nothing in MQL, and a name is bracketed:

```sql
-- fails with SYNTAX_ERROR
FROM [Shop].[Products] WHERE [Name] = "Kite";
```

```sql
FROM [Shop].[Products] WHERE [Name] = 'Kite' SELECT [Sku], [Stock];
```

Returns:

| Sku | Stock |
|---|---|
| 'TOY-4001' | 4 |

### `DELETE requires either a WHERE clause or CONFIRM DELETE ALL`

A `DELETE` or an `UPDATE` without `WHERE` fails, so that a forgotten condition changes nothing. An `UPDATE` fails with `UPDATE requires either a WHERE clause or CONFIRM UPDATE ALL`. Write `CONFIRM DELETE ALL` or `CONFIRM UPDATE ALL` to change every document on purpose ([DELETE](dml.md#delete), [UPDATE](dml.md#update)):

```sql
-- fails with SYNTAX_ERROR
DELETE FROM [Shop].[Products];
```

```sql
-- fails with SYNTAX_ERROR
UPDATE [Shop].[Products] SET ([Stock]: 0);
```

Name the documents instead:

```sql
DELETE FROM [Shop].[Products] WHERE [Sku] = 'TOY-4001';
```

### `Statement timeout exceeds the runtime maximum of 4294967294ms (about 49.7 days)`

`SET STATEMENT TIMEOUT` and `OPTION (TIMEOUT …)` take a positive duration of whole milliseconds up to about 49.7 days, and fail with [`INVALID_VALUE`](#invalid_value) past it. To run without a session timeout, write `SET STATEMENT TIMEOUT NONE`, which leaves the server's own default in force ([SET STATEMENT TIMEOUT](cancellation.md#set-statement-timeout)):

```sql
-- fails with INVALID_VALUE
SET STATEMENT TIMEOUT '50d';
```

<a id="pitfall-when-a-query-returns-0-rows-but-you-expect-some"></a>

### A query returns no rows and no error

1. Run [`EXPLAIN`](explain.md) on it, and check that its plan reads the collection and index you expect.
2. Take clauses away one at a time, down to the `FROM`, to find the one that removes the rows.
3. Check the values a condition compares: text compares without regard to case, and a date with a time zone may name another day.
4. On a temporal collection, a query reads the versions valid now, and `AS OF` the versions valid at its instant ([temporal queries](temporal.md)).
5. In a join, check that the joined collection has matching rows, with a query of it alone.

<a id="pitfall-unbounded-scans"></a>

### A query reads every row

A query without a `WHERE` that an index answers, and without `LIMIT`, reads every row of its collection, which is slow on a large one. `EXPLAIN` shows the access path, and its notes suggest an index where one would help ([EXPLAIN](explain.md), [indexes](indexes.md)).

## See also

- [Engine health](health.md) — what a `StructuralCorruption` code quarantines, and how to clear it
- [Transactions](transactions.md) — what a failed statement does to a transaction, and what to run again
- [System collections](system-collections.md#mnemicerrorcatalog) — `[Mnemic].[ErrorCatalog]` lists every code with its class
- [Troubleshooting](../troubleshooting.md) — a server that does not start, a client that cannot connect, a backup that fails
- [Requests](../Protocol/requests.md#error) — the Error frame, which carries the class and the code
- [Cluster errors](../Clustering/errors.md) — **Enterprise.** The codes that cluster statements, writes and reads fail with.
