# Temporal queries

Keep every version of a document in a temporal collection, and read the collection as it stood at any instant or over any period.

## What it is

A temporal collection, created with `(Temporal: TRUE)`, keeps each document as a timeline of versions, each valid from one instant up to the next. The sample database's `[Shop].[Prices]` is one: `ELE-2001` cost 2690 until 1 March 2026 and 2490 since. A read without a temporal clause returns the version valid now:

```sql
FROM [Shop].[Prices] WHERE [Sku] = 'ELE-2001' SELECT [Sku], [Price];
```

Returns:

| Sku | Price |
|---|---|
| 'ELE-2001' | 2490 |

`AS OF` reads the versions valid at an instant, and `IN BETWEEN` every version valid during a period. The examples run in order on the [sample database](sample-database.md). How a write authors versions is in [temporal writes](#temporal-mutations).

Each client's way to read and write versions: [.NET](../Clients/DotNet/temporal.md), [TypeScript](../Clients/TypeScript/temporal.md), [Python](../Clients/Python/temporal.md), [Go](../Clients/Go/temporal.md), [Java](../Clients/Java/temporal.md), [Rust](../Clients/Rust/temporal.md), [PHP](../Clients/PHP/temporal.md).

<a id="syntax-as-of--in-between-temporal-collections-only"></a>

## AS OF (point-in-time)

`AS OF` returns each document's version valid at one instant:

```
FROM <collection> AS OF <instant> [WHERE <condition>] [ORDER BY <field> [ASC | DESC] [, ...]] [SELECT <field> [, ...]]
```

```sql
FROM [Shop].[Prices] AS OF '2026-02-01T00:00:00Z'
ORDER BY [Sku]
SELECT [Sku], [Price];
```

Returns:

| Sku | Price |
|---|---|
| 'CMP-1101' | 1490 |
| 'CMP-1102' | 790 |
| 'ELE-2001' | 2690 |
| 'HOM-3002' | 290 |

The instant is a timestamp string, `NOW`, a parameter or an [instant expression](#instant-expressions):

```sql
FROM [Shop].[Prices] AS OF '2026-03-01T00:00:00Z' WHERE [Sku] = 'ELE-2001' SELECT [Price];
```

Returns:

| Price |
|---|
| 2490 |

### Rules

- The version valid at instant `t` is the one whose `[Meta].[ValidFrom]` is at or before `t` and whose `[Meta].[ValidTo]` is after `t`, or which is open-ended. So a version that starts at `t` is the one `AS OF t` reads, as above.
- A timestamp without an offset is UTC: `'2024-06-15T14:30:00'` is the instant `'2024-06-15T14:30:00Z'` whatever the server's time zone. An explicit `Z` or `+hh:mm` offset is kept. The rule holds for every instant: `IN BETWEEN`, `VALID FROM` and `TO`, `AT`, text an instant expression produces and timestamp parameters.
- `AS OF` and `IN BETWEEN` exclude each other, so a `FROM` with both fails with [`SYNTAX_ERROR`](errors.md#syntax_error).
- The temporal clause belongs to the `FROM` relation. A `JOIN` takes none of its own and fails with `SYNTAX_ERROR` (`Expected ON but found 'AS' (As) at position <n>.`). It reads a joined temporal collection at the `FROM` clause's `AS OF` ([temporal joins](joins.md#join)).
- A CTE reference or a system collection takes no temporal clause, since it keeps no versions, and fails with [`WRONG_OBJECT_TYPE`](errors.md#wrong_object_type). Put the clause inside the CTE's definition, as below.

```sql
WITH [Then] AS (
    FROM [Shop].[Prices] AS OF '2026-02-01T00:00:00Z' WHERE [Price] < 1000
)
FROM [Then] [t] JOIN [Shop].[Products] [p] ON [t].[Sku] = [p].[Sku]
ORDER BY [t].[Sku]
SELECT [t].[Sku] AS [Sku], [t].[Price] AS [Then], [p].[Price] AS [Now];
```

Returns:

| Sku | Then | Now |
|---|---|---|
| 'CMP-1102' | 790 | 690 |
| 'HOM-3002' | 290 | 290 |

### Errors

| Code | When it happens | How to fix it |
|---|---|---|
| [`WRONG_OBJECT_TYPE`](errors.md#wrong_object_type) | The collection is not temporal (`AS OF is not valid on non-temporal collection '[Shop].[Products]'. …`), or the clause names a CTE reference (`AS OF cannot be applied to a CTE reference. Place the temporal clause inside the CTE definition instead.`) or a system collection. | Read it without a temporal clause, make it temporal ([change temporal mode](ddl.md#change-temporal-mode)), or put the clause inside the CTE's definition. |
| [`SYNTAX_ERROR`](errors.md#syntax_error) | A `JOIN` names a temporal clause, or `AS OF` and `IN BETWEEN` come together. | Write one clause, after the `FROM` collection. |
| [`INVALID_VALUE`](errors.md#invalid_value) | The instant is NULL or text that names no instant. | Give an instant. |
| [`TYPE_MISMATCH`](errors.md#type_mismatch) | The instant is a value of another type, such as a number or a `DATEONLY`. | Give a `DATETIME` or a timestamp string. |

## IN BETWEEN (temporal range)

`IN BETWEEN` returns every version that overlaps a half-open period, from its start up to its end:

```
FROM <collection> IN BETWEEN <instant> AND <instant> [WHERE <condition>] [ORDER BY <field> [ASC | DESC] [, ...]] [SELECT <field> [, ...]]
```

```sql
FROM [Shop].[Prices]
IN BETWEEN '2026-01-01T00:00:00Z' AND '2026-04-01T00:00:00Z'
WHERE [Sku] = 'ELE-2001'
ORDER BY [Meta].[ValidFrom]
SELECT [Price], [Meta].[ValidFrom] AS [From], [Meta].[ValidTo] AS [To];
```

Returns:

| Price | From | To |
|---|---|---|
| 2690 | '2026-01-01T00:00:00Z' | '2026-03-01T00:00:00Z' |
| 2490 | '2026-03-01T00:00:00Z' | NULL |

An open-ended version's `[Meta].[ValidTo]` reads NULL.

### Rules

- The period must hold at least one instant. A start equal to the end fails with [`INVALID_VALUE`](errors.md#invalid_value) (`A temporal range requires start < end`) when the statement runs, in `EXPLAIN` too. A start after the end fails with `INVALID_VALUE` (`bounds are reversed`): when the statement is parsed if both bounds are literals, and when the bounds are evaluated otherwise.
- So a zero-width [`SERIES`](series.md#pitfall-series-skipped-date) step, a date a time zone skips, cannot be read with `IN BETWEEN [Start] AND [End]`.
- Under `IN BETWEEN`, with or without `LAST PER`, a joined temporal collection reads its current versions, not the version valid at each row's period.
- A join reads only the `AS OF` of the query it is written in: `FROM (FROM [A] AS OF @t) [a] JOIN [B] ON …` reads `[B]` at its current versions. [Read sources](read-sources.md) report the versions each read of a statement chose.

### Errors

| Code | When it happens | How to fix it |
|---|---|---|
| [`INVALID_VALUE`](errors.md#invalid_value) | The start equals the end (`A temporal range requires start < end, …`), the start is after the end (`IN BETWEEN range start '…' is after end '…' — bounds are reversed.`), or a bound is NULL or text that names no instant. | Give a start before the end. |
| [`TYPE_MISMATCH`](errors.md#type_mismatch) | A bound is a value of another type (`IN BETWEEN start expression of type INT64 cannot be converted to a DATETIME.`). | Give a `DATETIME` or a timestamp string. |
| [`WRONG_OBJECT_TYPE`](errors.md#wrong_object_type) | The collection is not temporal (`IN BETWEEN is not valid on non-temporal collection '[Shop].[Products]'. …`), or is a CTE reference or a system collection. | Read a temporal collection, or put the clause inside the CTE's definition. |
| [`SYNTAX_ERROR`](errors.md#syntax_error) | `IN BETWEEN` and `AS OF` come together, or a `JOIN` names the clause. | Write one clause, after the `FROM` collection. |

## Instant expressions

Every instant a statement takes can be an expression: `AS OF`, both `IN BETWEEN` bounds, and the [instants of a write](dml.md#instant-expressions-in-writes). A timestamp string, `NOW` or a parameter is an instant, and any other scalar expression is an instant expression:

```sql
FROM [Shop].[Prices] AS OF DATE_TRUNC('MONTH', CAST('2026-02-20T12:00:00Z' AS DATETIME))
WHERE [Sku] = 'CMP-1102'
SELECT [Price];
```

Returns:

| Price |
|---|
| 790 |

```sql
FROM [Shop].[Prices] AS OF DATEADD('MONTH', -1, NOW)
WHERE [Sku] = 'CMP-1102'
SELECT [Price];
```

Returns:

| Price |
|---|
| 690 |

In an APPLY body or a correlated subquery, an instant may read the enclosing row, so each outer row reads the version valid at an instant of its own. The price of `ELE-2001` five days before each order:

```sql
FROM [Shop].[Orders] [o]
CROSS APPLY (
    FROM [Shop].[Prices] AS OF DATEADD('DAY', -5, [o].[PlacedAt])
    WHERE [Sku] = 'ELE-2001'
    SELECT [Price]
) AS [p]
ORDER BY [o].[PlacedAt]
SELECT [o].[PlacedAt] AS [PlacedAt], [p].[Price] AS [Price];
```

Returns:

| PlacedAt | Price |
|---|---|
| '2026-03-02T09:15:00Z' | 2690 |
| '2026-03-10T14:40:00Z' | 2490 |
| '2026-03-18T08:05:00Z' | 2490 |
| '2026-03-20T19:30:00Z' | 2490 |

### Rules

- **What it may hold.** Literals, parameters, `NOW`, scalar functions (`DATEADD`, `DATE_TRUNC`, `CAST`, `COALESCE` and others), arithmetic, concatenation and `CASE`, and in an APPLY body or a correlated subquery, the enclosing query's columns. It reads no field of the rows its own clause selects and holds no nested query: either fails with [`INVALID_STATEMENT`](errors.md#invalid_statement). A window function is a [`SYNTAX_ERROR`](errors.md#syntax_error), since the instant grammar has no `OVER`.
- **Precedence.** An instant is read as a `BETWEEN` operand is, so `IN BETWEEN a AND b` keeps `AND` as its separator. Put a comparison or a logical expression in parentheses.
- **When it runs.** Once per execution, with the call's parameters and the statement's one `NOW`, before any row is read, and in an APPLY body or a correlated subquery once per outer row. A statement the server prepared before evaluates it again on each execution, so an instant never keeps an earlier execution's `NOW` or parameter.
- **What it must produce.** A `DATETIME`, used as given, or text read by the `DATETIME` text rule, where text without an offset is UTC. NULL and text that names no instant fail with [`INVALID_VALUE`](errors.md#invalid_value), and another type, such as a number, a `DATEONLY` or a `BOOL`, with [`TYPE_MISMATCH`](errors.md#type_mismatch). A type that can never name an instant fails before any row is read, in schema discovery and `EXPLAIN` too.
- **The outer row.** The instant reads the enclosing query's column through its alias, or the collection's name when it has none, and the column is bound as the body's parameter for each outer row. A column of a type other than `DATETIME` or text fails with `TYPE_MISMATCH` before any row is read, and an outer row whose value is NULL fails the statement with `INVALID_VALUE`. A query that is not nested has no enclosing row, so a field named in its instant is a field of its own relation, which fails with `INVALID_STATEMENT`.
- **A nested query reads at its own instant.** An `EXISTS`, `NOT EXISTS`, `IN` or scalar subquery, and an APPLY body, read their relation at their own `AS OF` or `IN BETWEEN`, or at its current versions without one, whatever instant the enclosing statement reads. Under `FROM [Shop].[Orders] [o] AS OF …`, a subquery without a clause reads the current prices. A relational `JOIN` reads at its query's `AS OF` instead ([read sources](read-sources.md#modes)).

### Errors

| Code | When it happens | How to fix it |
|---|---|---|
| [`INVALID_STATEMENT`](errors.md#invalid_statement) | The instant reads a field of the rows its own clause selects, or holds a nested query. | Compute the instant from literals, parameters, `NOW` and the enclosing row's columns. |
| [`SYNTAX_ERROR`](errors.md#syntax_error) | The instant holds a window function. | Compute the value in an enclosing query, and read it as the enclosing row's column. |
| [`INVALID_VALUE`](errors.md#invalid_value) | The instant is NULL, or text that names no instant, also for one outer row. | Give an instant, or filter out the outer rows whose value is NULL. |
| [`TYPE_MISMATCH`](errors.md#type_mismatch) | The instant has another type, such as a number, a `DATEONLY` or a `BOOL`, or reads an outer column of such a type. | Produce a `DATETIME` or a timestamp string, as `CAST(… AS DATETIME)`. |

## Per-period reads

A [`SERIES`](series.md#series) of calendar steps drives an APPLY body whose instants are expressions over each step's `[Start]` and `[End]`, so one statement reads a temporal collection once for each period:

```sql
-- ELE-2001's price at the start of each month
FROM SERIES '2026-01-01T00:00:00Z' TO '2026-05-01T00:00:00Z' EVERY 1 MONTH [m]
CROSS APPLY (
    FROM [Shop].[Prices] AS OF [m].[Start]
    WHERE [Sku] = 'ELE-2001'
    SELECT [Price]
) AS [p]
SELECT [m].[Start] AS [Month], [p].[Price] AS [Price];
```

Returns:

| Month | Price |
|---|---|
| '2026-01-01T00:00:00Z' | 2690 |
| '2026-02-01T00:00:00Z' | 2690 |
| '2026-03-01T00:00:00Z' | 2490 |
| '2026-04-01T00:00:00Z' | 2490 |

Each meaning of "per month" is one instant:

| Read | Instant | What it reads |
|---|---|---|
| Start of the period | `AS OF [m].[Start]` | The state at its first instant, including a change at 00:00 on the 1st. |
| Last day | `AS OF DATEADD('DAY', -1, [m].[End])` | The state at 00:00 on the period's last day. |
| Closing state | `AS OF DATEADD('SECOND', -1, [m].[End])` | The state one second before the next period. |
| Anyone during it | `IN BETWEEN [m].[Start] AND [m].[End]` | Every version that overlaps the half-open period. |

- `AS OF [m].[End]` reads the next period's first instant, so the closing state reads one second earlier. `DATEADD`'s smallest unit is the second, so a version that starts inside a period's final second belongs to the next period in the closing-state read.
- With `IN TIMEZONE`, write the series start in the zone's offset to step from local midnight. The start is an instant, so a UTC start in a zone ahead of UTC starts each period at that instant's local time.
- More examples, including ties, are in the [recipes](examples.md#highest-salary-per-month).

<a id="syntax-temporal-bucketing--last-per"></a>

## LAST PER (temporal downsampling)

`LAST PER` turns the versions of a period into one row for each span during which the same version was the last one valid in its bucket, such as one row per stretch of unchanged end-of-day state:

```
FROM <collection>
IN BETWEEN <instant> AND <instant>
[WHERE <condition>]
LAST PER { MINUTE | HOUR | DAY | WEEK [STARTING <weekday>] | MONTH | YEAR } [IN TIMEZONE '<zone>']
```

```sql
FROM [Shop].[Prices]
IN BETWEEN '2026-01-01T00:00:00Z' AND '2026-05-01T00:00:00Z'
WHERE [Sku] = 'CMP-1102'
LAST PER MONTH
ORDER BY [Meta].[ValidFrom]
SELECT [Price], [Meta].[ValidFrom] AS [From], [Meta].[ValidTo] AS [To];
```

Returns:

| Price | From | To |
|---|---|---|
| 790 | '2026-01-01T00:00:00Z' | '2026-02-01T00:00:00Z' |
| 690 | '2026-02-01T00:00:00Z' | '2026-05-01T00:00:00Z' |

The 690 price began on 15 February, so it is the version February ends with, and its span starts with February.

### Clauses

| Clause | Meaning | Default |
|---|---|---|
| `IN BETWEEN` | The period to bucket. `LAST PER` needs it. | None. |
| `MINUTE`, `HOUR`, `DAY`, `WEEK`, `MONTH`, `YEAR` | The bucket. | None. |
| `STARTING <weekday>` | The first day of a `WEEK`: `MONDAY` to `SUNDAY`. Only `WEEK` takes it. | `MONDAY`, as ISO 8601. |
| `IN TIMEZONE '<zone>'` | The zone whose calendar places the bucket boundaries: `'Z'`, a fixed offset from `'-14:00'` to `'+14:00'` with two-digit hours and minutes, or an IANA zone such as `'Europe/Stockholm'`. | UTC. |

### Semantics

- For each bucket of the period, the server samples each document one tick before the bucket's end, so a version that starts exactly at a boundary belongs to the next bucket.
- Consecutive buckets that sampled the same version form one row, whose `[Meta].[ValidFrom]` and `[Meta].[ValidTo]` are the span's bounds. A version replaced within its bucket, such as one created in the morning and replaced before the end of the day, never appears.
- A version that started before the period and is still valid at its start fills the first buckets. Buckets before the first sample where the document existed stay empty, so a gap in the output is a period when the document did not exist or did not match the `WHERE`.
- A polymorphic collection's documents are grouped by the declared primary key in their base fields, whatever their subtype.
- `JOIN`, `GROUP BY`, aggregates, `HAVING`, ordering, paging and the projection work on the span rows. An aggregate summarizes spans, not raw versions or calendar buckets, and `COUNT(*)` counts span rows. A total row count reports the rows after filtering and grouping, before `SKIP` and `LIMIT`.

### The WHERE and the validity

Each `AND` term of the `WHERE` that reads the `FROM` collection's `[Meta].[ValidFrom]` or `[Meta].[ValidTo]` is evaluated on the sampled version, before the row receives its span bounds, and only the other terms filter the spans:

```sql
-- The sampled version's start, beside a join and a function
FROM [Shop].[Prices] [pr]
IN BETWEEN '2026-01-01T00:00:00Z' AND '2026-05-01T00:00:00Z'
JOIN [Shop].[Products] [p] ON [pr].[Sku] = [p].[Sku]
WHERE [pr].[Meta].[ValidFrom] >= '2026-02-01T00:00:00Z' AND UPPER([p].[Name]) <> 'CERAMIC MUG SET'
LAST PER MONTH
ORDER BY [pr].[Sku]
SELECT [pr].[Sku] AS [Sku], [pr].[Price] AS [Price], [pr].[Meta].[ValidFrom] AS [From], [pr].[Meta].[ValidTo] AS [To];
```

Returns:

| Sku | Price | From | To |
|---|---|---|---|
| 'CMP-1102' | 690 | '2026-02-01T00:00:00Z' | '2026-05-01T00:00:00Z' |
| 'ELE-2001' | 2490 | '2026-03-01T00:00:00Z' | '2026-05-01T00:00:00Z' |

The `WHERE` kept the 690 price, whose own version starts on 15 February, and its row then carries its span, which starts with February.

A term that reads the validity names the `FROM` collection's column before the value, as `[Meta].[ValidFrom] >= @from`, and combines such predicates with `AND` and `OR`:

- Over the `FROM` collection alone, it compares (`=`, `<`, `LIKE` and the others), tests membership (`IN`) or `MATCH`es its stored columns, including a `STORED` computed column, and its metadata. It compares them with values: literals, parameters, `NOW`, or a nested query that reads no outer row, which runs once before any row is read.
- Under a join, it only compares or tests membership of the `FROM` collection's metadata, top-level scalar columns and the elements of a top-level scalar array (`[Tags][]`), with values.
- A quantified comparison of an array's elements may write the value first (`'x' = [Tags][] ANY`). In a correlated body, an enclosing row's column is a value too, except as an unquantified `IN` list member or a `CONTAINS` or `STARTSWITH` operand.

A term that reads the validity in any other form fails with [`INVALID_STATEMENT`](errors.md#invalid_statement), because the spans carry bounds of their own:

```sql
-- fails with INVALID_STATEMENT
FROM [Shop].[Prices] [pr]
IN BETWEEN '2026-01-01T00:00:00Z' AND '2026-05-01T00:00:00Z'
JOIN [Shop].[Products] [p] ON [pr].[Sku] = [p].[Sku]
WHERE [pr].[Meta].[ValidFrom] >= '2026-02-01T00:00:00Z' OR [p].[Name] = 'Ceramic mug set'
LAST PER MONTH;
```

The forms it refuses:

- an expression or a function, a comparison of two columns, and one that writes the value first (`@from <= [Meta].[ValidFrom]`);
- an unquantified `IN` list or a `CONTAINS` or `STARTSWITH` operand that names an enclosing row's column, although the same body run by hand with a parameter there runs;
- `NOT`, `EXISTS`, and a nested query that reads the `FROM` row;
- a virtual computed column, and another joined relation's column;
- under a join, any other column form, such as a computed, nested, whole array or vector column, a `MATCH` or a nested query, and a polymorphic `FROM` collection whatever the term's form.

A term that names a column or metadata member its relation does not declare fails with [`UNKNOWN_FIELD`](errors.md#unknown_field) before any of these, whether or not it reads the validity ([JOIN](joins.md#join)).

### Time zones

The period's bounds stay as written, with their offsets, and `IN TIMEZONE` moves only the bucket boundaries:

```sql
-- One row per stretch of unchanged end-of-day price, by Stockholm's calendar
FROM [Shop].[Prices]
IN BETWEEN '2026-02-10T00:00:00+01:00' AND '2026-02-20T00:00:00+01:00'
WHERE [Sku] = 'CMP-1102'
LAST PER DAY IN TIMEZONE 'Europe/Stockholm'
ORDER BY [Meta].[ValidFrom]
SELECT [Price], [Meta].[ValidFrom] AS [From], [Meta].[ValidTo] AS [To];
```

Returns:

| Price | From | To |
|---|---|---|
| 790 | '2026-02-09T23:00:00Z' | '2026-02-14T23:00:00Z' |
| 690 | '2026-02-14T23:00:00Z' | '2026-02-19T23:00:00Z' |

The 690 price began at 00:00 UTC on 15 February, 01:00 in Stockholm, so its span starts at Stockholm's midnight, 23:00 UTC the day before.

- `DAY`, `WEEK`, `MONTH` and `YEAR` step by the zone's calendar dates, so a daylight-saving change makes one bucket 23 or 25 hours long.
- `MINUTE` and `HOUR` step by fixed 60 and 3,600 seconds once the first boundary aligns with the zone's clock, so an hour bucket across a daylight-saving change stays one hour of UTC. A start in a repeated hour keeps that occurrence's offset.
- A calendar boundary that falls in local time the zone skips moves to the first valid instant after the gap, also for a skip of several hours or a whole date. Later boundaries keep their calendar alignment, and the calendar always advances.
- An IANA zone's rules come from the host's time-zone database. Linux and macOS read the IANA database, while Windows maps the zone to its own, whose history differs for some transitions, such as Pacific/Apia's skipped day in December 2011. A Windows zone name, such as `'W. Europe Standard Time'`, works too.

### Errors

| Code | When it happens | How to fix it |
|---|---|---|
| [`WRONG_OBJECT_TYPE`](errors.md#wrong_object_type) | The collection is not temporal, or is a CTE reference or a system collection. | Use a temporal collection. |
| [`INVALID_STATEMENT`](errors.md#invalid_statement) | `IN BETWEEN` is missing, or a `WHERE` term reads the validity in a form the rules above refuse. | Add the period, or write the term in a form above. |
| [`SYNTAX_ERROR`](errors.md#syntax_error) | `STARTING` follows a bucket other than `WEEK`. | Drop `STARTING`, or bucket by `WEEK`. |
| [`INVALID_VALUE`](errors.md#invalid_value) | The zone is unknown, or an offset is not whole minutes with two-digit hours and minutes. | Name an IANA zone, `'Z'` or an offset such as `'+01:00'`. |
| [`LIMIT_EXCEEDED`](errors.md#limit_exceeded) | The `WHERE` needs more than 1,024 groups of `OR` terms, or more than 8,192 predicates over more than one group, as repeated mixed disjunctions joined by `AND` can. | Simplify the `WHERE`. |

The checks of a missing `IN BETWEEN` and of a collection that is not temporal come before any other clause's mistake, in validation, `EXPLAIN` and execution.

<a id="temporal-mutations"></a>

## Temporal writes

`INSERT`, `UPDATE`, `DELETE` and `CANCEL VERSION` author versions on a temporal collection ([insert, update and delete](dml.md)). A statement that targets a version has one target instant, and its `WHERE` matches each document by its version valid at that instant: `UPDATE`'s `VALID FROM`, or its `NOW` without one, an upsert's proposed `VALID FROM`, `SEAL`'s `AS OF`, `CANCEL VERSION`'s `AT` and `REPLACE`'s `NOW`. So `UPDATE … VALID FROM` changes one version and keeps the history before and after it ([UPDATE](dml.md#update)), while `DELETE` ends a document at its `AT` and cancels the versions scheduled after it ([DELETE](dml.md#delete)):

```sql
UPDATE [Shop].[Prices] SET ([Price]: 2390)
WHERE [Sku] = 'ELE-2001'
VALID FROM '2026-06-01T00:00:00Z';

FROM [Shop].[Prices] AS OF '2026-05-01T00:00:00Z' WHERE [Sku] = 'ELE-2001' SELECT [Price];
```

Returns:

| Price |
|---|
| 2490 |

- In a transaction, an `UPDATE`, `REPLACE`, `DELETE` or `ON CONFLICT DO UPDATE` of a version that another transaction changed or removed and committed after `BEGIN` fails with [`TX_CONFLICT_FWW`](errors.md#tx_conflict_fww), as for a standard collection ([what a server transaction gets](transactions.md#what-a-server-transaction-gets)).
- A transaction's snapshot holds the timeline too: a concurrent change of a version's body or interval, and a cancelled version, stay invisible to it until it ends ([what a server transaction gets](transactions.md#what-a-server-transaction-gets)).
- `ALTER COLLECTION … SET TEMPORAL TRUE` in a migration starts each document's history with an open version from the statement's time, and `SET TEMPORAL FALSE` keeps each current version and removes the history ([change temporal mode](ddl.md#change-temporal-mode)).
- A seal applies to every version of a document at once, and `SEAL … AS OF` only chooses the version its `WHERE` matches ([SEAL and UNSEAL](dml.md#seal-and-unseal)).
- A `UNIQUE` index holds at every instant of valid time, as SQL:2011's `UNIQUE (…, period WITHOUT OVERLAPS)` does. Versions of one document share their keys, a second document's key in an overlapping interval fails with [`UNIQUE_VIOLATION`](errors.md#unique_violation), and a key is free again from the end of its holder's last version ([UNIQUE on a temporal collection](indexes.md#unique-on-a-temporal-collection)).
- A bounded `INSERT … VALID FROM … TO …` keeps the tail of the version it overlays, so a `Restrict` reference never vetoes it: the referenced document stays valid. `DELETE` and `CANCEL VERSION` apply referential actions for an actual gap in validity, and an expiry by the clock cannot be refused by `Restrict`, so use `Cascade` or `SetNull` where references need cleaning up when a document expires.

## Details

### The database's time never goes backwards

`NOW`, and the instant a read without `AS OF` reads at, never go backwards while the database is open, and never fall before the last commit the database recovered when it opened:

- A query (`FROM`, `WITH`, a set operation) reads at the present: the host's clock, or the last instant the database handed out while the clock is behind it.
- Every other statement, such as `EXPLAIN`, `LIST` and DDL, and every commit takes an instant later than every instant taken before it. That is the host's clock, or one 100 ns tick past the last instant taken while the clock has not passed it, as when it stands still or stepped back.
- So after the host's clock steps back, as an NTP correction or a Docker Desktop virtual machine's clock does by hundreds of milliseconds, the version a commit wrote stays current for the next read. An `UPDATE` dated to `NOW` authors a version that starts after it.
- A write dated to its statement's `NOW` stores that instant as its `[Meta].[ValidFrom]` and `[Meta].[CreatedAt]`, so the stamps of successive statements increase. The exception is an `UPDATE` outside a transaction whose version a concurrent update that committed first superseded: it supersedes that version at its start ([UPDATE](dml.md#update)). An `INSERT` of a key that other sessions wrote or removed since its statement began starts its version there, or where the removed row ended.
- A database reopened with a clock behind its stored commits keeps current the versions current at its last commit, and dates its next write after that commit. Its time follows the host's clock again once the clock passes it.
- An instant a statement writes out, such as `AS OF '…'`, `VALID FROM '…'`, `CREATEDAT '…'` or a parameter, is used as given.

### Versions and revisions

- `[Meta].[CreatedAt]` is the UTC instant the version was written, apart from its validity. A backdated or scheduled version records the time it was written, and `CREATEDAT` on an `INSERT` keeps an imported one ([creation timestamps](dml.md#createdat-creation-timestamps)).
- An overlay that splits a version leaves fragments that share its revision and its creation time. Each retained revision stays addressable by `PIN(id, revision)`, including a tail left when an overlay replaced the version's start.
- A new version and a `REPLACE` correction take a revision above every revision of the document's timeline. Removing a revision's last fragment applies its pinned references' `ON REMOVE` action in the same statement ([pinned references](ddl.md#pinned-references-pinned-references)), and a new body that pins a revision the same write removes fails with [`FK_VIOLATION`](errors.md#fk_violation).

### Reading history

- With equality on the declared primary key, `IN BETWEEN` reads the key's overlapping versions through the temporal index, which `EXPLAIN` shows as the `TemporalRange` access ([EXPLAIN](explain.md)). Other conditions then filter each version. Without that equality, the read scans every version. So does a read inside a transaction with pending changes, or one whose snapshot needs earlier bodies ([what a server transaction gets](transactions.md#what-a-server-transaction-gets)).
- An unordered read streams the history. Sorting, aggregation and an exact total count buffer it as they buffer any read.
- `ANALYZE` counts every retained version, past and future, so a temporal collection's statistics describe versions, not current documents ([ANALYZE](analyze.md)).
- The `LAST PER` calendar is generated as the read advances, so a long period holds no list of its buckets in memory, and a cancelled statement stops between two boundaries.

## Common mistakes

<a id="pitfall-temporal-clauses-only-apply-to-real-temporal-collections"></a>
<a id="pitfall-as-of--in-between-on-non-temporal-collections"></a>

### A temporal clause on a collection that keeps no versions

`AS OF`, `IN BETWEEN` and `LAST PER` need a temporal collection. On a standard collection, a CTE reference or a system collection they fail with `WRONG_OBJECT_TYPE`. A `WITH` around the query changes nothing while its `FROM` still names a temporal collection, so put the clause inside the CTE's definition.

<a id="pitfall-there-is-no-automatic-temporal-history-retention-policy"></a>
<a id="there-is-no-automatic-temporal-history-retention-policy"></a>

### Expecting old versions to go away

A temporal collection keeps its past and current versions. `DELETE` closes a document's validity and removes only the versions scheduled after its end, and `CANCEL VERSION` removes one future version. Only `ALTER COLLECTION … SET TEMPORAL FALSE` removes history, all of it, leaving the collection standard. There is no retention option.

<a id="pitfall-a-bounded-versions-end-is-not-necessarily-parent-expiry"></a>

### Taking a bounded version's end for the document's end

A bounded `INSERT` overlays its interval and keeps the version's tail after it, so a referenced document can stay valid after the new version ends, and `Restrict` does not refuse the overlay. `UPDATE` keeps the end of the version it supersedes, or clears it. To end a document's validity, use `DELETE`, with its referential checks.

<a id="pitfall-cancel-version--update-previous-cannot-create-an-invalid-timeline"></a>

### Restoring a predecessor past its successor

`CANCEL VERSION … UPDATE PREVIOUS VALID TO` must end the restored version after its `ValidFrom`, and no later than a version that follows the cancelled one. `VALID TO NULL` fails there with [`INVALID_VALUE`](errors.md#invalid_value), since the restored version would overlap that successor, and the whole cancellation is undone ([CANCEL VERSION](dml.md#cancel-version)).

<a id="pitfall-a-unique-key-is-held-over-valid-time-not-only-now"></a>

### Reusing a unique key that a past or scheduled version holds

A version that ended, or one scheduled for the future, holds its unique keys over its own interval. Reusing an ended document's key from its end succeeds, but from an earlier start, or a key another document's scheduled version will hold, fails with [`UNIQUE_VIOLATION`](errors.md#unique_violation). An `ON CONFLICT` on a unique index probes the versions valid at the proposed `VALID FROM`, or at `NOW` without one, so a holder whose version starts later is no conflict target, and the insert can still fail with `UNIQUE_VIOLATION` ([upsert](dml.md#insert--on-conflict-upsert)).

<a id="pitfall-expiry-is-eventual-and-uses-ordinary-delete"></a>

### Expecting an expiry index to delete on the second

`WITH TTL '7 DAYS'` gives each row a lifetime, and `WITH EXPIRY` makes an indexed `DATETIME` its deadline, where NULL means none ([expiry indexes](indexes.md#expiry-indexes)). A worker deletes expired rows later, as `DELETE` does, so a row can outlive its deadline for a while. On a temporal collection it ends the document as `DELETE` does and keeps its history. A `BEFORE` trigger, a seal or a `Restrict` reference can keep a row, which the worker tries again later without holding up the others.

<a id="pitfall-temporal-history-estimates-describe-retained-versions"></a>

### Reading temporal statistics as document counts

`ANALYZE` and the `TemporalRange` estimate count retained versions, past and future, so they are not the number of current documents. A narrower period or another condition returns fewer rows than the estimate.

## See also

- [Insert, update and delete](dml.md) — `INSERT … VALID FROM`, `UPDATE … VALID FROM`, `DELETE … AT`, `SEAL` and `CANCEL VERSION`
- [Generated series](series.md) — the calendar steps a per-period read walks
- [Recipes](examples.md#temporal-audit-trail) — a document's history, scheduled and corrected prices, and one answer per month
- [Transactions](transactions.md#what-a-server-transaction-gets) — what a transaction's reads and writes of versions see
