# Concepts

Model your data as documents in typed collections that keep their versions, change it through migrations, and read and write it in MQL.

## What it is

A Mnemic server holds databases. A database holds collections, each of which declares the fields of its documents, and every operation on them, from a query to a backup, is an MQL statement ([syntax](syntax.md)). These examples run on [the sample database](sample-database.md), the online shop `shop`:

```sql
FROM [Shop].[Customers]
WHERE [Country] = 'SE'
ORDER BY [Name]
SELECT [Name], [Email];
```

Returns:

| Name | Email |
|---|---|
| 'Ada Lindqvist' | 'ada@example.com' |
| 'Chen Wei' | NULL |

Each client sends these same statements from its language: [.NET](../Clients/DotNet/README.md), [TypeScript](../Clients/TypeScript/README.md), [Python](../Clients/Python/README.md), [Go](../Clients/Go/README.md), [Java](../Clients/Java/README.md), [Rust](../Clients/Rust/README.md), [PHP](../Clients/PHP/README.md). The [shell](../shell.md#run-a-statement) and [Studio](../studio.md#run-a-statement) run them by hand.

## Databases

A database is a set of collections in files of its own, with its own schema level and backups, and the grants scoped to it. A session works in the one database its connection named when it signed in. To work in another, open a new session, as the shell's `\c` does ([sessions](connecting.md#the-sessions-database)). `LIST DATABASE` names the databases the server holds:

```sql
LIST DATABASE;
```

Returns:

| Name |
|---|
| 'shop' |

`CREATE DATABASE` and `DROP DATABASE` make and remove one, and connecting as `sa` to a name the server does not hold creates it ([databases](databases.md)).

## Collections and namespaces

A collection holds documents of one shape and is named `[Namespace].[Collection]`, such as `[Shop].[Orders]`. A namespace groups collections and needs no statement of its own: `CREATE COLLECTION` makes it by naming it. `[Mnemic]` is the server's own namespace, whose system collections describe the database:

```sql
FROM [Mnemic].[Collections]
WHERE [Name] STARTSWITH '[Shop]'
ORDER BY [Name]
SELECT [Name], [IsTemporal], [DocumentCount];
```

Returns:

| Name | IsTemporal | DocumentCount |
|---|---|---|
| '[Shop].[Customers]' | FALSE | 3 |
| '[Shop].[Lines]' | FALSE | 6 |
| '[Shop].[Orders]' | FALSE | 4 |
| '[Shop].[Payments]' | FALSE | 3 |
| '[Shop].[Prices]' | TRUE | 6 |
| '[Shop].[Products]' | FALSE | 4 |
| '[Shop].[Reviews]' | FALSE | 3 |

A temporal collection counts each version of a document, so `[Shop].[Prices]` counts six versions of four products ([system collections](system-collections.md)).

## Documents and fields

A document is one value for each field its collection declares, and every value has the field's type. A field may hold an object of fields of its own or an array, and it may hold NULL unless it is declared `NOT NULL` ([nullability](ddl.md#nullability)):

```sql
FROM [Shop].[Products]
WHERE [Sku] = 'ELE-2001'
SELECT [Sku], [Price], [Tags], [Dimensions];
```

Returns:

| Sku | Price | Tags | Dimensions |
|---|---|---|---|
| 'ELE-2001' | 2490 | ['wireless'] | ([Width]: 180, [Height]: 200, [Depth]: 80) |

The types are `STRING`, `BOOL`, the integers `INT8` to `INT64`, `FLOAT32`, `FLOAT64`, `DECIMAL`, `GUID`, `DATETIME`, `DATEONLY`, `TIMEONLY`, `BYTES` and `VECTOR(n)`, with `OBJECT` and `ARRAY` to nest them, and the [enums](enums.md) and [composite types](composite-types.md) a database declares ([field types](ddl.md#field-types)). A statement writes a document as a [document literal](document-literals.md).

## Primary keys

Each collection names one field its primary key, whose value is unique among its documents and finds one document. A `STRING` key compares without regard to case, as every `STRING` does, so `'ele-2001'` finds `ELE-2001`:

```sql
FROM [Shop].[Products] WHERE [Sku] = 'ele-2001' SELECT [Sku], [Name];
```

Returns:

| Sku | Name |
|---|---|
| 'ELE-2001' | 'Aurora headphones' |

A `GUID` key declared `SEQUENTIAL` and an integer key declared `AUTOINCREMENT` are made by the server when an insert leaves them out ([primary key](ddl.md#primary-key)). A second document with a key that is taken fails with [`UNIQUE_VIOLATION`](errors.md#unique_violation).

## References

A field declared `REFERENCES` holds the primary key of a document of another collection, and every write checks that the document exists, failing with [`FK_VIOLATION`](errors.md#fk_violation) when it does not ([references](ddl.md#references)). A join reads the two together:

```sql
FROM [Shop].[Orders] [o]
JOIN [Shop].[Customers] [c] ON [o].[CustomerId] = [c].[Id]
WHERE [o].[Status] = 3
SELECT [c].[Name] AS [Customer], [o].[PlacedAt] AS [PlacedAt];
```

Returns:

| Customer | PlacedAt |
|---|---|
| 'Bruno Costa' | '2026-03-10T14:40:00Z' |

## Subtypes

A collection can have subtypes: each document is of one subtype, which adds fields to the collection's own. The document's subtype is in its discriminator field, `_type`, and `SUBTYPE IS` tests it:

```sql
FROM [Shop].[Payments]
WHERE SUBTYPE IS [card]
ORDER BY [Amount]
SELECT [Amount], [Last4];
```

Returns:

| Amount | Last4 |
|---|---|
| 690 | '1881' |
| 3870 | '4242' |

An object field can have subtypes of its own too ([subtypes](polymorphism.md)).

## Standard and temporal collections

A standard collection keeps each document's current version. A temporal collection keeps every version of a document, each valid from one instant to the next, so a query reads the version valid at any instant with `AS OF`:

```sql
FROM [Shop].[Prices] AS OF '2026-02-01T00:00:00Z'
WHERE [Sku] = 'ELE-2001'
SELECT [Sku], [Price];
```

Returns:

| Sku | Price |
|---|---|
| 'ELE-2001' | 2690 |

A query without `AS OF` reads the versions valid now ([temporal queries](temporal.md)).

## Versions and revisions

Every write of a document makes a new revision of it, and `[Meta].[Revision]` counts them. A temporal collection also keeps each version's validity period, which `IN BETWEEN` reads over a range of instants:

```sql
FROM [Shop].[Prices] IN BETWEEN '2026-01-01T00:00:00Z' AND '2026-12-31T00:00:00Z'
WHERE [Sku] = 'ELE-2001'
ORDER BY [Meta].[ValidFrom]
SELECT [Price], [Meta].[ValidFrom] AS [From], [Meta].[ValidTo] AS [To];
```

Returns:

| Price | From | To |
|---|---|---|
| 2690 | '2026-01-01T00:00:00Z' | '2026-03-01T00:00:00Z' |
| 2490 | '2026-03-01T00:00:00Z' | NULL |

A write that names `EXPECTED REVISION` succeeds only while the document is still at that revision, so two writers cannot overwrite each other unseen ([EXPECTED REVISION](dml.md#expected-revision)).

## Meta

Every row a query reads from a collection carries `Meta`, an object the server keeps beside the document's fields: `ValidFrom`, `ValidTo`, `Revision`, `CreatedBy`, `Sealed`, `CreatedAt` and `SchemaVersion` ([Meta fields](system-collections.md#meta-fields)). A query without `SELECT` returns it after the fields, and an alias reads one of its fields as a column:

```sql
FROM [Shop].[Customers]
WHERE [Id] = 1
SELECT [Name], [Meta].[Revision] AS [Revision], [Meta].[Sealed] AS [Sealed];
```

Returns:

| Name | Revision | Sealed |
|---|---|---|
| 'Ada Lindqvist' | 1 | FALSE |

A path into an object without an alias returns the whole object, so `SELECT [Meta].[Revision]` returns all of `Meta` as one column ([nested field access](queries.md#nested-field-access)).

## The Body shorthand

`[Body]` names the document itself, so `[Body].[Name]` is the field `[Name]`. The prefix is optional wherever the collection declares no field named `Body`, and a result names the field without it:

```sql
FROM [Shop].[Customers] WHERE [Body].[Id] = 2 SELECT [Body].[Name];
```

Returns:

| Name |
|---|
| 'Bruno Costa' |

A collection that declares a `Body` field reads `[Body].[Name]` inside that field instead ([nested field access](queries.md#nested-field-access)).

## Schema levels and migrations

A database's schema changes only in a migration: the statements between `BEGIN MIGRATION <level>` and `COMMIT MIGRATION` commit together or not at all. The level a migration names must be the database's schema level, and its commit raises the level by one, so two programs never apply the same change twice. `[Mnemic].[Migrations]` keeps each migration:

```sql
FROM [Mnemic].[Migrations] SELECT [Level];
```

Returns:

| Level |
|---|
| 1 |

The sample database's setup is migration 0, which raised `shop` to level 1. A client reads the level when it connects and when a migration commits, so a program can check that it runs against the schema it was built for ([migrations](migrations.md)).

## Sessions and transactions

A session runs its statements one at a time ([sessions](connecting.md)). Each statement runs as a transaction of its own, and `BEGIN TRANSACTION` groups statements into one that commits or rolls back as a whole:

```sql
BEGIN TRANSACTION;
UPDATE [Shop].[Products] SET ([Stock]: [Stock] - 1) WHERE [Sku] = 'ELE-2001';
INSERT INTO [Shop].[Reviews] ([Sku]: 'ELE-2001', [Stars]: 4);
COMMIT;

FROM [Shop].[Products] WHERE [Sku] = 'ELE-2001' SELECT [Sku], [Stock];
```

Returns:

| Sku | Stock |
|---|---|
| 'ELE-2001' | 11 |

A transaction reads a snapshot by default, `SNAPSHOT` isolation: every read sees the database as it stood at `BEGIN`, with every commit that answered success before it, plus the transaction's own writes. What a transaction's reads and writes see, and when it fails with a conflict, is in [what a server transaction gets](transactions.md#what-a-server-transaction-gets).

## Subscriptions

A session can ask the server to tell it about changes. `SUBSCRIBE` names a collection and an optional filter, and the server then pushes a notification for each committed change that matches, naming the document and the kind of change:

```sql
SUBSCRIBE TO [Shop].[Reviews] WHERE [Sku] = 'ELE-2001';
```

A subscription lives as long as its session, and a client hands its notifications to the program ([subscriptions](subscriptions.md)). Each client's subscriptions: [.NET](../Clients/DotNet/subscriptions.md), [TypeScript](../Clients/TypeScript/subscriptions.md), [Python](../Clients/Python/subscriptions.md), [Go](../Clients/Go/subscriptions.md), [Java](../Clients/Java/subscriptions.md), [Rust](../Clients/Rust/subscriptions.md), [PHP](../Clients/PHP/subscriptions.md).

## Glossary

| Term | Meaning |
|---|---|
| Abort-only | A transaction that a failed write, a statement that does not parse or a request the session did not run has marked. It refuses every statement with [`TX_ABORTED`](errors.md#tx_aborted) until `ROLLBACK`, and its `COMMIT` commits nothing ([a failed statement aborts the transaction](transactions.md#a-failed-statement-aborts-the-transaction)). |
| `Body` | The prefix that names the document itself, so `[Body].[Name]` is `[Name]`, wherever the collection declares no `Body` field ([the Body shorthand](#the-body-shorthand)). |
| Discriminator | The field `_type` that holds a document's subtype in a collection with subtypes, and an object's subtype in an object field with subtypes ([subtypes](polymorphism.md)). |
| Lease | A pooled connection a client lends to one holder at a time. Giving it back resets its session for the next holder ([connection pools](../Clients/conventions.md#connection-pools)). |
| `Meta` | The object every row a query reads carries beside the document's fields: its validity, revision, attribution, seal, creation time and schema version ([Meta fields](system-collections.md#meta-fields)). |
| Migration | The statements between `BEGIN MIGRATION` and `COMMIT MIGRATION`, which change a database's schema together and raise its schema level by one ([migrations](migrations.md)). |
| Namespace | The first part of a collection's name, `[Shop]` in `[Shop].[Orders]`, which groups collections, types, enums and views. |
| Revision | A document's version number, `[Meta].[Revision]`, which every write of it raises and `EXPECTED REVISION` checks ([concurrency control](dml.md#concurrency-control)). |
| Schema level | How many migrations a database has committed. `BEGIN MIGRATION` names it, and a client reads it when it connects ([migrations](migrations.md)). |
| Session | What one connection holds on the server: its database, a transaction or migration, settings and subscriptions ([sessions](connecting.md)). |
| Session state | What a session holds between statements, which every answer reports: a transaction it began or joined, a migration, settings `SET` changed, or subscriptions ([session state](../Protocol/requests.md#session-state)). |
| Snapshot | The state of the database a read sees: a transaction's reads see the database as it stood at `BEGIN`, with every commit that answered before it, plus its own writes ([what a server transaction gets](transactions.md#what-a-server-transaction-gets)). |
| Spill | Temporary files a statement writes when a sort, a hash join, an index build or a large result outgrows its memory, in the server's spill directory ([configuration](../configuration.md#standalone-server-arguments)). |
| Temporal collection | A collection that keeps every version of a document, each valid from one instant to the next, read with `AS OF` and `IN BETWEEN` ([temporal queries](temporal.md)). |
| Version | One state of a document over a period of valid time in a temporal collection, with its own revision, `ValidFrom` and `ValidTo` ([temporal queries](temporal.md)). |

## See also

- [A tour of MQL](tour.md) — a first session of statements, from an empty database
- [Coming from SQL](coming-from-sql.md) — where MQL differs from the SQL you know
- [The sample database](sample-database.md) — the `shop` database these examples run on
- [Syntax](syntax.md) — how a statement is written
