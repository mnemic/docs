# A tour of MQL

Build a small bookshop database statement by statement, from its first collections to a live subscription, in about fifteen minutes.

The tour starts from an empty database, so every statement runs in the order written. Each step shows what its last statement returns.

## Before you start

- A running server, such as the container of the [quickstart](../quickstart.md).
- A session on a new database, `tour`. Start the shell in the server's container with `-d tour`, which connects as `sa` and creates the database ([run a statement in the shell](../shell.md#run-a-statement)):

  ```bash no-run
  docker exec -it mnemic mnemic-shell -d tour
  ```

  Or, in Studio, [create the database](../studio.md#create-a-database) `tour`, which Studio then selects, and run each step in a **New Query** there ([run a statement in Studio](../studio.md#run-a-statement)).
- To start over in the shell, run `\c -`, which leaves the database, then `DROP DATABASE [tour];` and `\c tour` ([databases](databases.md)). In Studio, choose **Drop Database…** on the database's context menu in the Object Explorer, then create it again.

## 1. Create the collections

A database's schema changes in a migration. The first one is `BEGIN MIGRATION 0`, and its `COMMIT MIGRATION` creates both collections together: `[Tour].[Books]`, the books for sale, and `[Tour].[Prices]`, a temporal collection that keeps every price a book ever had:

```sql
BEGIN MIGRATION 0;

CREATE COLLECTION [Tour].[Books] WITH SCHEMA (
  [Id] INT32 PRIMARY KEY,
  [Title] STRING NOT NULL,
  [Author] STRING NOT NULL,
  [Stock] INT32 NOT NULL
);

CREATE COLLECTION [Tour].[Prices] (Temporal: TRUE) WITH SCHEMA (
  [BookId] INT32 PRIMARY KEY REFERENCES [Tour].[Books],
  [Price] DECIMAL NOT NULL
);

COMMIT MIGRATION;

FROM [Mnemic].[Collections]
WHERE [Name] STARTSWITH '[Tour]'
ORDER BY [Name]
SELECT [Name], [IsTemporal];
```

Returns:

| Name | IsTemporal |
|---|---|
| '[Tour].[Books]' | FALSE |
| '[Tour].[Prices]' | TRUE |

Every name is in square brackets, `[Namespace].[Collection]` for a collection. `[Mnemic].[Collections]` is a system collection that lists the database's collections.

More: [migrations](migrations.md), [collections and fields](ddl.md). Next: [2. Insert documents](#2-insert-documents).

## 2. Insert documents

A document is written as a list of `[Field]: value` pairs in parentheses, and one `INSERT` writes several. `RETURNING` reads back what it wrote:

```sql
INSERT INTO [Tour].[Books] (
  ([Id]: 1, [Title]: 'Pride and Prejudice', [Author]: 'Jane Austen', [Stock]: 3),
  ([Id]: 2, [Title]: 'Emma', [Author]: 'Jane Austen', [Stock]: 0),
  ([Id]: 3, [Title]: 'Middlemarch', [Author]: 'George Eliot', [Stock]: 5),
  ([Id]: 4, [Title]: 'Frankenstein', [Author]: 'Mary Shelley', [Stock]: 2)
)
RETURNING [Id], [Title];
```

Returns:

| Id | Title |
|---|---|
| 1 | 'Pride and Prejudice' |
| 2 | 'Emma' |
| 3 | 'Middlemarch' |
| 4 | 'Frankenstein' |

More: [document literals](document-literals.md), [INSERT](dml.md#insert). Next: [3. Query documents](#3-query-documents).

## 3. Query documents

A query starts with `FROM` and ends with `SELECT`, and its clauses come in that order: `FROM`, `WHERE`, `ORDER BY`, then `SELECT`. This one lists the books in stock by title:

```sql
FROM [Tour].[Books]
WHERE [Stock] > 0
ORDER BY [Title]
SELECT [Title], [Author], [Stock];
```

Returns:

| Title | Author | Stock |
|---|---|---|
| 'Frankenstein' | 'Mary Shelley' | 2 |
| 'Middlemarch' | 'George Eliot' | 5 |
| 'Pride and Prejudice' | 'Jane Austen' | 3 |

Text compares without regard to case, so `WHERE [Author] = 'jane austen'` finds Jane Austen's books too.

More: [queries](queries.md). Next: [4. Join two collections](#4-join-two-collections).

## 4. Join two collections

Give each book a price, valid from an instant, and then read the books and their current prices together. One book's price changed on 1 June, so it has two versions:

```sql
INSERT INTO [Tour].[Prices] (
  ([BookId]: 1, [Price]: 12.00)
    VALID FROM '2026-01-01T00:00:00Z' TO '2026-06-01T00:00:00Z',
  ([BookId]: 1, [Price]: 9.50) VALID FROM '2026-06-01T00:00:00Z',
  ([BookId]: 2, [Price]: 8.00) VALID FROM '2026-01-01T00:00:00Z',
  ([BookId]: 3, [Price]: 14.00) VALID FROM '2026-01-01T00:00:00Z',
  ([BookId]: 4, [Price]: 7.25) VALID FROM '2026-01-01T00:00:00Z'
);

FROM [Tour].[Books] [b]
JOIN [Tour].[Prices] [p] ON [b].[Id] = [p].[BookId]
ORDER BY [b].[Title]
SELECT [b].[Title] AS [Title], [p].[Price] AS [Price];
```

Returns:

| Title | Price |
|---|---|
| 'Emma' | 8.00 |
| 'Frankenstein' | 7.25 |
| 'Middlemarch' | 14.00 |
| 'Pride and Prejudice' | 9.50 |

`[b]` and `[p]` are aliases, and `AS` names each column of the result. Without `AS`, a join returns each side's fields as one nested object per side ([coming from SQL](coming-from-sql.md#plain-join-rows-are-nested)).

More: [joins and APPLY](joins.md). Next: [5. Group and count](#5-group-and-count).

## 5. Group and count

`GROUP BY` puts the documents with the same value of a field in one group, and an aggregate such as `COUNT` or `SUM` reads each group:

```sql
FROM [Tour].[Books]
GROUP BY [Author]
ORDER BY [Author]
SELECT [Author], COUNT(*) AS [Books], SUM([Stock]) AS [InStock];
```

Returns:

| Author | Books | InStock |
|---|---|---|
| 'George Eliot' | 1 | 5 |
| 'Jane Austen' | 2 | 3 |
| 'Mary Shelley' | 1 | 2 |

More: [aggregation](aggregation.md). Next: [6. Update a document safely](#6-update-a-document-safely).

## 6. Update a document safely

Every document has a revision, which each write of it raises, in the `Meta` object the server keeps beside its fields. Read the book you are about to sell:

```sql
FROM [Tour].[Books]
WHERE [Id] = 1
SELECT [Title], [Stock], [Meta].[Revision] AS [Revision];
```

Returns:

| Title | Stock | Revision |
|---|---|---|
| 'Pride and Prejudice' | 3 | 1 |

Then sell one copy, on the condition that nobody changed the book since you read it, which `EXPECTED REVISION` checks:

```sql
UPDATE [Tour].[Books]
SET ([Stock]: [Stock] - 1)
WHERE [Id] = 1
EXPECTED REVISION 1;

FROM [Tour].[Books]
WHERE [Id] = 1
SELECT [Title], [Stock], [Meta].[Revision] AS [Revision];
```

Returns:

| Title | Stock | Revision |
|---|---|---|
| 'Pride and Prejudice' | 2 | 2 |

Had another session changed the book first, its revision would be 2, and the `UPDATE` would change nothing and fail with [`REVISION_MISMATCH`](errors.md#revision_mismatch). An `UPDATE` needs a `WHERE`, so it never changes every document by accident.

More: [UPDATE](dml.md#update), [concurrency control](dml.md#concurrency-control). Next: [7. Insert or update](#7-insert-or-update).

## 7. Insert or update

`ON CONFLICT` decides what an `INSERT` does with a document whose key is taken. Here a delivery adds to the stock of a book the shop has, and inserts the one it lacks. `EXCLUDED` reads the value the `INSERT` proposed:

```sql
INSERT INTO [Tour].[Books] (
  ([Id]: 2, [Title]: 'Emma', [Author]: 'Jane Austen', [Stock]: 4),
  ([Id]: 5, [Title]: 'Persuasion', [Author]: 'Jane Austen', [Stock]: 1)
)
ON CONFLICT DO UPDATE SET ([Stock]: [Stock] + EXCLUDED.[Stock])
RETURNING [Title], [Stock];
```

Returns:

| Title | Stock |
|---|---|
| 'Emma' | 4 |
| 'Persuasion' | 1 |

`ON CONFLICT DO NOTHING` skips a taken key instead, so a script can run twice.

More: [INSERT … ON CONFLICT](dml.md#insert--on-conflict-upsert). Next: [8. Run a transaction](#8-run-a-transaction).

## 8. Run a transaction

A transaction runs several statements as one: either all of them commit or none does. Sell a copy of *Middlemarch* and price *Persuasion* together:

```sql
BEGIN TRANSACTION;

UPDATE [Tour].[Books] SET ([Stock]: [Stock] - 1) WHERE [Id] = 3;
INSERT INTO [Tour].[Prices] ([BookId]: 5, [Price]: 6.75);

COMMIT;

FROM [Tour].[Books] [b]
JOIN [Tour].[Prices] [p] ON [b].[Id] = [p].[BookId]
WHERE [b].[Id] IN (3, 5)
ORDER BY [b].[Id]
SELECT [b].[Title] AS [Title], [b].[Stock] AS [Stock], [p].[Price] AS [Price];
```

Returns:

| Title | Stock | Price |
|---|---|---|
| 'Middlemarch' | 4 | 14.00 |
| 'Persuasion' | 1 | 6.75 |

Inside the transaction, every read sees the database as it stood at `BEGIN`, plus the transaction's own writes. A write that fails inside it makes it abort-only: every later statement is refused until `ROLLBACK`, and nothing it wrote commits.

More: [transactions](transactions.md). Next: [9. Read the past](#9-read-the-past).

## 9. Read the past

A temporal collection keeps every version, so `AS OF` reads the prices as they stood on 1 March, before *Pride and Prejudice* became cheaper and before *Persuasion* had a price:

```sql
FROM [Tour].[Prices] AS OF '2026-03-01T00:00:00Z'
ORDER BY [BookId]
SELECT [BookId], [Price];
```

Returns:

| BookId | Price |
|---|---|
| 1 | 12.00 |
| 2 | 8.00 |
| 3 | 14.00 |
| 4 | 7.25 |

`IN BETWEEN` reads every version valid over a range of instants, with each version's validity in `[Meta].[ValidFrom]` and `[Meta].[ValidTo]`.

More: [temporal queries](temporal.md). Next: [10. Change the schema](#10-change-the-schema).

## 10. Change the schema

The database is at schema level 1 after the first migration, so the next one is `BEGIN MIGRATION 1`. It adds a field, which the books that exist read as NULL, and an index that serves a filter on `[Author]`:

```sql
BEGIN MIGRATION 1;

ALTER COLLECTION [Tour].[Books] ADD FIELD [Year] INT32;
CREATE INDEX ON [Tour].[Books] ([Author]);

COMMIT MIGRATION;

UPDATE [Tour].[Books] SET ([Year]: 1813) WHERE [Id] = 1;

FROM [Tour].[Books]
WHERE [Author] = 'Jane Austen'
ORDER BY [Title]
SELECT [Title], [Year];
```

Returns:

| Title | Year |
|---|---|
| 'Emma' | NULL |
| 'Persuasion' | NULL |
| 'Pride and Prejudice' | 1813 |

A migration whose level is not the database's fails with [`SCHEMA_LEVEL_MISMATCH`](errors.md#schema_level_mismatch), so a migration never runs twice. `EXPLAIN` shows that the query now reads the index.

More: [migrations](migrations.md), [indexes](indexes.md), [EXPLAIN](explain.md). Next: [11. Subscribe to changes](#11-subscribe-to-changes).

## 11. Subscribe to changes

`SUBSCRIBE` asks the server to tell the session about each committed change that matches. Subscribe to *Pride and Prejudice*, then restock it:

```sql
SUBSCRIBE TO [Tour].[Books] WHERE [Id] = 1;

UPDATE [Tour].[Books]
SET ([Stock]: [Stock] + 10)
WHERE [Id] = 1
RETURNING [Title], [Stock];
```

Returns:

| Title | Stock |
|---|---|
| 'Pride and Prejudice' | 12 |

The server pushes the session a notification of the update, naming `[Tour].[Books]`, the book's key and the change. The shell answers `SUBSCRIBE` with `Subscription created.` and shows no notifications, and neither does a Studio query. To see them in Studio, [watch the collection's changes](../studio.md#watch-a-collections-changes) on `[Tour].[Books]` and run the `UPDATE` once more. A program receives them through its client's subscription call: [.NET](../Clients/DotNet/subscriptions.md), [TypeScript](../Clients/TypeScript/subscriptions.md), [Python](../Clients/Python/subscriptions.md), [Go](../Clients/Go/subscriptions.md), [Java](../Clients/Java/subscriptions.md), [Rust](../Clients/Rust/subscriptions.md), [PHP](../Clients/PHP/subscriptions.md).

More: [subscriptions](subscriptions.md). Next: [next steps](#next-steps).

## If something goes wrong

A statement that fails names its code and the position it fails at. [First program problems](../troubleshooting.md#first-program-problems) lists the messages a first session meets, and [common errors](errors.md) explains every code.

## Next steps

- [Concepts](concepts.md) — the ideas behind each step, ending in a glossary.
- [The sample database](sample-database.md) — the larger shop every other page's examples run on.
- [Coming from SQL](coming-from-sql.md) — the habits that change results without an error.
- [Queries](queries.md) — every clause of a query.
