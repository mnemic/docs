# Coming from SQL

Bring your SQL habits to MQL: first the seven differences that change a result without an error, then the habits whose form changes.

Most SQL habits fail loudly in MQL, with an error such as [`SYNTAX_ERROR`](errors.md#syntax_error) that names what MQL expected. The seven differences below run and return something other than what SQL would, so learn them first. These examples run on [the sample database](sample-database.md).

## Differences that change results

### NULL equals NULL

Equality is NULL-safe: `= NULL` matches the documents whose field is NULL, where SQL's `= NULL` matches nothing. `IS NULL` reads the same:

```sql
FROM [Shop].[Customers] WHERE [Email] = NULL SELECT [Name];
```

Returns:

| Name |
|---|
| 'Chen Wei' |

NULL differs from every present value, so `!=` and `NOT IN` match a NULL, where SQL leaves the row out:

```sql
FROM [Shop].[Customers]
WHERE [Email] NOT IN ('ada@example.com')
ORDER BY [Id]
SELECT [Name];
```

Returns:

| Name |
|---|
| 'Bruno Costa' |
| 'Chen Wei' |

An ordered comparison with NULL, such as `[Email] < 'z'`, matches no NULL, as in SQL, and `NULL + 1` is NULL ([NULL semantics](queries.md#null-semantics)).

### Strings and keys compare without regard to case

Every `STRING` comparison ignores case, including `=`, `LIKE`, `IN`, `ORDER BY`, a join and an index, by Unicode's simple lowercase mapping. MQL has one comparison of text, so there is no collation to choose:

```sql
FROM [Shop].[Customers] WHERE [Country] = 'se' ORDER BY [Id] SELECT [Name];
```

Returns:

| Name |
|---|
| 'Ada Lindqvist' |
| 'Chen Wei' |

A `STRING` primary key compares the same way, so `'ele-2001'` finds `ELE-2001`, and a second product keyed `'ele-2001'` is a duplicate, [`UNIQUE_VIOLATION`](errors.md#unique_violation):

```sql
-- fails with UNIQUE_VIOLATION
INSERT INTO [Shop].[Products] ([Sku]: 'ele-2001', [Name]: 'Copy', [Price]: 1, [Stock]: 1);
```

`EXACT_EQUALS(a, b)` compares with case ([letter case](syntax.md#letter-case), [string case-sensitivity](queries.md#string-case-sensitivity)).

### A nested SELECT path returns its parent object

A path into an object in `SELECT` returns the whole object, under the object's name, where SQL would return the one value:

```sql
FROM [Shop].[Products] WHERE [Sku] = 'ELE-2001' SELECT [Sku], [Dimensions].[Width];
```

Returns:

| Sku | Dimensions |
|---|---|
| 'ELE-2001' | ([Width]: 180, [Height]: 200, [Depth]: 80) |

Name the value with `AS` to get it as a column of its own:

```sql
FROM [Shop].[Products] WHERE [Sku] = 'ELE-2001' SELECT [Sku], [Dimensions].[Width] AS [Width];
```

Returns:

| Sku | Width |
|---|---|
| 'ELE-2001' | 180 |

`[Meta].[Revision]` without `AS` returns all of `Meta` the same way ([nested field access](queries.md#nested-field-access)).

### Plain JOIN rows are nested

A join's `SELECT` without `AS` returns one object per side, named `outer` and `inner`, where SQL returns flat columns:

```sql
FROM [Shop].[Orders] [o]
JOIN [Shop].[Customers] [c] ON [o].[CustomerId] = [c].[Id]
ORDER BY [o].[PlacedAt]
LIMIT 2
SELECT [o].[PlacedAt], [c].[Name];
```

Returns:

| outer | inner |
|---|---|
| ([PlacedAt]: '2026-03-02T09:15:00Z') | ([Name]: 'Ada Lindqvist') |
| ([PlacedAt]: '2026-03-10T14:40:00Z') | ([Name]: 'Bruno Costa') |

Give each column a name with `AS` for a flat row:

```sql
FROM [Shop].[Orders] [o]
JOIN [Shop].[Customers] [c] ON [o].[CustomerId] = [c].[Id]
ORDER BY [o].[PlacedAt]
LIMIT 2
SELECT [o].[PlacedAt] AS [PlacedAt], [c].[Name] AS [Customer];
```

Returns:

| PlacedAt | Customer |
|---|---|
| '2026-03-02T09:15:00Z' | 'Ada Lindqvist' |
| '2026-03-10T14:40:00Z' | 'Bruno Costa' |

A join's condition is one equality of a field of each side ([joins](joins.md)).

### An enum field compares by its value

An enum field holds its member's value, so a comparison with a label fails with [`INVALID_VALUE`](errors.md#invalid_value), where a PostgreSQL enum compares by its label. `[Shop].[Orders].[Status]` holds `2` for an order that is `'Paid'`:

```sql
-- fails with INVALID_VALUE
FROM [Shop].[Orders] WHERE [Status] = 'Paid' SELECT [CustomerId];
```

Compare with the value, `[Status] = 2`, which an index can serve, or read each document's label with `ENUM_LABEL`:

```sql
FROM [Shop].[Orders] WHERE ENUM_LABEL([Status]) = 'Paid' SELECT [CustomerId];
```

Returns:

| CustomerId |
|---|
| 1 |

A label written to an enum field fails with [`INVALID_VALUE`](errors.md#invalid_value) too ([enums](enums.md#write-and-filter-enum-values)).

### A failed read does not abort a transaction

A query that parses but fails, such as one naming a field the collection lacks ([`UNKNOWN_FIELD`](errors.md#unknown_field)), stages no write, and the transaction goes on. PostgreSQL would abort the transaction:

```sql
BEGIN TRANSACTION;
UPDATE [Shop].[Products] SET ([Stock]: 11) WHERE [Sku] = 'ELE-2001';
```

```sql
-- fails with UNKNOWN_FIELD
FROM [Shop].[Products] WHERE [Colour] = 'red';
```

```sql
COMMIT;

FROM [Shop].[Products] WHERE [Sku] = 'ELE-2001' SELECT [Sku], [Stock];
```

Returns:

| Sku | Stock |
|---|---|
| 'ELE-2001' | 11 |

A failed write and a statement that does not parse do abort the transaction: every later statement is refused with [`TX_ABORTED`](errors.md#tx_aborted) until `ROLLBACK`, and `COMMIT` commits nothing ([a failed statement aborts the transaction](transactions.md#a-failed-statement-aborts-the-transaction)).

### A transaction reads one snapshot

A transaction reads the database as it stood at its `BEGIN`, plus its own writes, so a second read returns what the first did, even after another session commits a change. Under `READ COMMITTED`, the PostgreSQL and SQL Server default, the second read returns the change. Two sessions show it:

| Step | Session 1 | Session 2 |
|---|---|---|
| 1 | `BEGIN TRANSACTION;` | |
| 2 | `FROM [Shop].[Products] WHERE [Sku] = 'HOM-3002' SELECT [Stock];` returns `0`. | |
| 3 | | `UPDATE [Shop].[Products] SET ([Stock]: 8) WHERE [Sku] = 'HOM-3002';` commits. |
| 4 | The same read returns `0` again. | |
| 5 | `COMMIT;` | |

A read outside a transaction, or in a transaction that begins after the commit, returns `8`. MQL has no `READ COMMITTED` level: `BEGIN TRANSACTION ISOLATION READ COMMITTED` fails with [`SYNTAX_ERROR`](errors.md#syntax_error). `SNAPSHOT` is the default, and a `SERIALIZABLE` transaction also fails its `COMMIT` when another transaction wrote a collection it read ([what a server transaction gets](transactions.md#what-a-server-transaction-gets)).

## Habits whose form changes

Written the SQL way, each statement below fails with an error that names what MQL expected, so you meet it at once.

### Reading

| SQL habit | In MQL | Why | More |
|---|---|---|---|
| `SELECT [Name] FROM [Shop].[Customers]` | `FROM [Shop].[Customers] SELECT [Name]` | A query's clauses come in the order it runs them: `FROM`, `WHERE`, `ORDER BY`, `SKIP`, `LIMIT`, `SELECT`. `SELECT` first fails with `Expected FROM but found 'SELECT'`. | [clause order](queries.md#from) |
| `FROM Shop.Customers` | `FROM [Shop].[Customers]` | Every name is in square brackets, including aliases: `[c]`, never `c`. | [identifiers](syntax.md#identifiers) |
| `WHERE Name = "Ada"` | `WHERE [Name] = 'Ada Lindqvist'` | Text is in single quotes, and double quotes are no string. | [strings](syntax.md#strings) |
| `LIMIT 2 OFFSET 1`, `TOP 2` | `SKIP 1 LIMIT 2` | `SKIP` comes before `LIMIT`, and both before `SELECT`. | [SKIP and LIMIT](queries.md#skip-and-limit) |
| `FROM a, b` | `FROM [Shop].[Customers] CROSS JOIN [Shop].[Orders]` | A comma joins nothing, and a join names its kind. | [joins](joins.md) |
| `IN (SELECT CustomerId FROM Orders)` | `IN (FROM [Shop].[Orders] WHERE [Status] = 1 SELECT [CustomerId])` | A nested query is written as any query is. | [subqueries](queries.md#subqueries) |
| `ILIKE 'a%'` | `LIKE 'a%'` | `LIKE` ignores case already. | [string case-sensitivity](queries.md#string-case-sensitivity) |
| `NOW()`, `NOW() - INTERVAL '30 days'` | `NOW`, `DATEADD('DAY', -30, NOW)` | `NOW` takes no parentheses, and MQL has no date arithmetic with `+` and `-`. | [NOW](syntax.md#now), [functions](functions.md) |
| A column in `SELECT` that `GROUP BY` does not name | Group by it, or aggregate it | It fails with [`GROUPING_ERROR`](errors.md#grouping_error). | [aggregation](aggregation.md) |

### Writing

| SQL habit | In MQL | Why | More |
|---|---|---|---|
| `INSERT INTO t (Id, Name) VALUES (4, 'Dana')` | `INSERT INTO [Shop].[Customers] ([Id]: 4, [Name]: 'Dana Ruiz', [Country]: 'ES', [Since]: '2026-01-05')` | A document names each field beside its value, and several documents are a list in parentheses. | [document literals](document-literals.md) |
| `INSERT … SELECT` | Read the rows, then insert them | An `INSERT` takes documents, not a query. | [INSERT](dml.md#insert) |
| `UPDATE t SET Stock = 1` | `UPDATE [Shop].[Products] SET ([Stock]: 1) WHERE [Sku] = 'HOM-3002'` | `SET` takes a document of the fields it changes. | [UPDATE](dml.md#update) |
| `UPDATE` or `DELETE` without `WHERE` | Add `WHERE`, or `CONFIRM UPDATE ALL` and `CONFIRM DELETE ALL` | A statement that changes every document says so. | [UPDATE](dml.md#update) |
| `ON CONFLICT (Id) DO UPDATE SET Stock = excluded.Stock` | `ON CONFLICT DO UPDATE SET ([Stock]: EXCLUDED.[Stock])` | The same upsert, with a document in `SET`. A list that repeats a key updates the document once for each, in list order, where PostgreSQL refuses the statement. | [ON CONFLICT](dml.md#insert--on-conflict-upsert) |

### Schema

| SQL habit | In MQL | Why | More |
|---|---|---|---|
| `CREATE TABLE` | `CREATE COLLECTION [Shop].[Notes] WITH SCHEMA (...)`, inside a migration | A schema changes only in a numbered migration, between `BEGIN MIGRATION <level>` and `COMMIT MIGRATION`. Outside one, it fails with [`INVALID_TRANSACTION_STATE`](errors.md#invalid_transaction_state). | [migrations](migrations.md) |
| `ALTER TABLE … ADD COLUMN Phone VARCHAR(20) NULL` | `ALTER COLLECTION [Shop].[Customers] ADD FIELD [Phone] STRING`, inside a migration | `STRING` has no length, and an added field without a default is nullable. | [ADD FIELD](ddl.md#add-field) |
| `DROP TABLE IF EXISTS` | Check `[Mnemic].[Collections]` first | No statement takes `IF EXISTS` or `IF NOT EXISTS`. | [no IF EXISTS](syntax.md#there-is-no-if-exists-or-if-not-exists) |
| `SERIAL`, `IDENTITY` | `[Id] INT32 PRIMARY KEY AUTOINCREMENT`, or `[Id] GUID PRIMARY KEY SEQUENTIAL` | The server numbers an integer key, or makes a time-ordered GUID. | [primary key](ddl.md#primary-key) |
| DDL inside a transaction | A migration | A transaction and a migration never overlap: `BEGIN MIGRATION` inside a transaction fails with `INVALID_TRANSACTION_STATE`. | [migrations](migrations.md) |

### Transactions

| SQL habit | In MQL | Why | More |
|---|---|---|---|
| `BEGIN;`, `START TRANSACTION` | `BEGIN TRANSACTION;` | `BEGIN` alone fails with `Expected TRANSACTION or MIGRATION`. | [transactions](transactions.md) |
| `COMMIT TRANSACTION`, `COMMIT WORK` | `COMMIT;` and `ROLLBACK;` | Neither takes another word. | [transactions](transactions.md) |
| `SET TRANSACTION ISOLATION LEVEL SERIALIZABLE` | `BEGIN TRANSACTION ISOLATION SERIALIZABLE;` | The isolation belongs to `BEGIN`, and `SNAPSHOT` is the default. | [what a server transaction gets](transactions.md#what-a-server-transaction-gets) |
| `SAVEPOINT` | `ROLLBACK`, and run the transaction again | A failed write aborts the whole transaction. | [a failed statement aborts the transaction](transactions.md#a-failed-statement-aborts-the-transaction) |

## Habits that carry over

These habits work in MQL as you know them, and MQL adds a form of its own beside each:

| SQL habit | In MQL | Why | More |
|---|---|---|---|
| `SELECT *` | Write `SELECT *`, or leave `SELECT` out | Both return every field and `Meta`. | [SELECT](queries.md#select) |
| A version column for optimistic locking | `EXPECTED REVISION <n>` | Every document has a revision the server keeps, so it needs no column of yours. | [EXPECTED REVISION](dml.md#expected-revision) |
| Retry on a serialization failure | Retry the whole transaction on a `Conflict` error | A transaction that loses a write conflict fails with a `Conflict` error, such as [`TX_CONFLICT_FWW`](errors.md#tx_conflict_fww). | [retrying transactions](../Clients/conventions.md#retrying-transactions) |

## Next steps

- [A tour of MQL](tour.md) — a first session of statements, from an empty database.
- [Concepts](concepts.md) — collections, versions, migrations and sessions, with a glossary.
- [Queries](queries.md) — every clause of a query, with the rules of `WHERE`.
- [Common errors](errors.md) — what each error code means and how to fix it.
