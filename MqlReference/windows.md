# Window functions

Compute a value for each row from the rows around it, such as a rank, a running total or the row before, with `OVER`.

A window function is a `SELECT` item, named with `AS`, that reads the rows of its window and returns one value for every row, where an aggregate returns one row per group. The examples on this page run on the [sample database](sample-database.md):

```sql
FROM [Shop].[Orders]
ORDER BY [CustomerId], [PlacedAt]
SELECT [CustomerId], [PlacedAt],
       ROW_NUMBER() OVER (PARTITION BY [CustomerId] ORDER BY [PlacedAt]) AS [Sequence];
```

Returns:

| CustomerId | PlacedAt | Sequence |
|---|---|---|
| 1 | '2026-03-02T09:15:00Z' | 1 |
| 1 | '2026-03-18T08:05:00Z' | 2 |
| 2 | '2026-03-10T14:40:00Z' | 1 |
| 3 | '2026-03-20T19:30:00Z' | 1 |

<a id="syntax-window-functions"></a>

## OVER

`OVER` defines a function's window: which rows form a partition, their order, and the frame of rows an aggregate reads.

```
<function> OVER ([PARTITION BY <expression> [, ...]]
                 [ORDER BY <expression> [ASC | DESC] [, ...]]
                 [<frame>]) AS <name>
<function> OVER <window name> AS <name>
```

- **`PARTITION BY`** splits the rows into partitions, and the function starts again in each. Without it, every row is in one partition.
- **`ORDER BY`** orders a partition's rows. Ranking and distribution functions need it to mean anything, since without it every row ties with every other. `ROW_NUMBER` numbers the rows in the order they arrive without it.
- **`<frame>`** chooses the rows an aggregate reads around the current row ([frames](#frames)). Ranking, offset and percentile functions read no frame.

### Rules

- A window function needs `AS`, and its name is the column's.
- `WHERE` filters the rows before any window is computed, so a partition holds only the rows `WHERE` keeps.
- The query's `ORDER BY` is independent of a window's and runs after the windows.
- `SKIP` and `LIMIT` run after the windows, over every row `WHERE` keeps, so `ROW_NUMBER()` counts on across pages and `COUNT(*) OVER ()` is the whole result's size ([one query for a page and its total](#single-pass-page-total)).
- Rows whose window order ties keep the order they arrive in, so add a key to `ORDER BY` where a tie needs another order.
- Every field `PARTITION BY` or `ORDER BY` names must exist in the source, and an unknown one fails with [`UNKNOWN_FIELD`](errors.md#unknown_field), never reading as one partition or one tie.
- A key reads one value per row, so an array element path is no key and no argument: `PARTITION BY [Tags][]` and `COUNT([Tags][]) OVER (...)` fail with [`FEATURE_NOT_SUPPORTED`](errors.md#feature_not_supported), inline and in a `WINDOW` definition ([element paths read no single value](queries.md#array-element-paths-read-no-single-value)).
- `PARTITION BY` takes at most 64 expressions, a window's `ORDER BY` at most 64 keys, and a `SELECT` at most 64 window functions.

### Details

- A partition key compares by the equality of `GROUP BY`: numbers of different types that are equal, such as a `CASE` giving `1` or `1.0`, share a partition, and values of unrelated types do not ([which rows share a group](aggregation.md#grouping-equality-and-string-case-insensitivity)).
- `PARTITION BY` takes `ARRAY` and `VECTOR` values. An array partitions by its whole value and a vector by equal components, with `-0` equal to `+0`. NULL forms a partition apart from every value, including an empty array.
- An `ARRAY` or `VECTOR` has no order, so a window's `ORDER BY` refuses one with [`TYPE_MISMATCH`](errors.md#type_mismatch), also over an empty or all-NULL input and in `EXPLAIN`. Order by a scalar computed in an enclosing query, such as a distance.
- Windows run over joins and `APPLY` results, whose keys read the joined relations, and a `WITH` query can name the intermediate result. A `WHERE` with `EXISTS`, `IN` or scalar subqueries filters the input first.

### Errors

| Code | When | Fix |
|---|---|---|
| [`SYNTAX_ERROR`](errors.md#syntax_error) | A window function has no `AS`. | Name it: `... OVER (...) AS [Rank]`. |
| [`UNKNOWN_FIELD`](errors.md#unknown_field) | A key names a field the source does not declare. | Name a field of the source. |
| [`FEATURE_NOT_SUPPORTED`](errors.md#feature_not_supported) | A key or an argument is an array element path. | Use the whole array, or a compared `LENGTH(...)`. |
| [`TYPE_MISMATCH`](errors.md#type_mismatch) | A window's `ORDER BY` key is an `ARRAY` or `VECTOR`. | Order by a scalar. |
| [`LIMIT_EXCEEDED`](errors.md#limit_exceeded) | More keys or window functions than the limits above. | Split the query. |

## Functions

Each window function takes a fixed number of arguments, checked before the statement runs:

| Function | Arguments |
|---|---|
| `ROW_NUMBER`, `RANK`, `DENSE_RANK`, `PERCENT_RANK`, `CUME_DIST` | None |
| `NTILE`, `PERCENTILE_CONT`, `PERCENTILE_DISC`, `SUM`, `AVG`, `MIN`, `MAX` | One |
| `LAG`, `LEAD` | One to three |
| `COUNT` | `*` or one |

A wrong number fails with [`ARITY_MISMATCH`](errors.md#arity_mismatch), naming the number the function takes, and `COUNT()` is no `COUNT(*)`. `OVER` after any other function, such as `FIRST_VALUE`, `LAST_VALUE`, `NTH_VALUE` or `COLLECT_ARRAY`, fails with [`UNKNOWN_FUNCTION`](errors.md#unknown_function), whose message lists the functions above. [Functions and operators](functions.md#window-functions) shows an example of each.

### Ranking

| Function | Returns | Gives |
|---|---|---|
| `ROW_NUMBER()` | `INT64` | 1, 2, 3, … in order, never a tie. |
| `RANK()` | `INT64` | A rank that skips after ties: `1, 2, 2, 4`. |
| `DENSE_RANK()` | `INT64` | A rank without gaps: `1, 2, 2, 3`. |
| `NTILE(n)` | `INT64` | The partition split into `n` buckets of near-equal size, numbered `1` to `n`. |
| `PERCENT_RANK()` | `FLOAT64` | `(rank - 1) / (rows - 1)`, from 0 to 1. |
| `CUME_DIST()` | `FLOAT64` | The share of rows that sort before the row or tie with it, above 0 and up to 1. |

```sql
FROM [Shop].[Lines]
ORDER BY [OrderId], [UnitPrice] DESC
SELECT [OrderId], [Sku],
       RANK() OVER (PARTITION BY [OrderId] ORDER BY [UnitPrice] DESC) AS [Rank];
```

Returns:

| OrderId | Sku | Rank |
|---|---|---|
| '10000000-0000-4000-8000-000000000001' | 'ELE-2001' | 1 |
| '10000000-0000-4000-8000-000000000001' | 'CMP-1102' | 2 |
| '10000000-0000-4000-8000-000000000002' | 'CMP-1101' | 1 |
| '10000000-0000-4000-8000-000000000003' | 'CMP-1102' | 1 |
| '10000000-0000-4000-8000-000000000004' | 'ELE-2001' | 1 |
| '10000000-0000-4000-8000-000000000004' | 'CMP-1101' | 2 |

### Offset

| Function | Gives |
|---|---|
| `LAG(<value> [, <offset> [, <default>]])` | The value `<offset>` rows before, `1` by default, or `<default>`, NULL by default, where the partition has no such row. |
| `LEAD(<value> [, <offset> [, <default>]])` | The value `<offset>` rows after, by the same rules. |

```sql
FROM [Shop].[Orders]
ORDER BY [CustomerId], [PlacedAt]
SELECT [CustomerId], [PlacedAt],
       LAG([PlacedAt]) OVER (PARTITION BY [CustomerId] ORDER BY [PlacedAt]) AS [Previous];
```

Returns:

| CustomerId | PlacedAt | Previous |
|---|---|---|
| 1 | '2026-03-02T09:15:00Z' | NULL |
| 1 | '2026-03-18T08:05:00Z' | '2026-03-02T09:15:00Z' |
| 2 | '2026-03-10T14:40:00Z' | NULL |
| 3 | '2026-03-20T19:30:00Z' | NULL |

- `NTILE`'s bucket count and `LAG`'s and `LEAD`'s offset are literals, never a field or an expression, on every plan. Each is an exact integer, so `2` and `2.0` are accepted and `2.9`, `TRUE` and `'2'` fail with [`INVALID_VALUE`](errors.md#invalid_value) ([integer arguments never truncate](functions.md#pitfall-integer-valued-function-arguments-never-truncate-implicitly)).
- An offset lies in the `INT32` range and is not negative, and a bucket count lies in the `INT32` range above zero. A count larger than the partition puts each row in one of the first buckets, so the last bucket numbers do not appear, on every plan and up to `2147483647`.
- `<default>` may be any expression, evaluated against the current row.
- Without a default, the result has the value's type. With one, numbers of two types promote, and other pairs of types give a `STRING`, which keeps both whole. A NULL default takes no type, so `LAG([OrderId], 1, NULL)` stays a `GUID`, and `CAST(NULL AS STRING)` makes it a `STRING`.
- An `OBJECT` or `ARRAY` result keeps its whole schema when the value and the default have compatible layouts and references, including through `CASE`, `COALESCE`, `IFNULL`, `NULLIF` and `TRY` arms, and is Base64 text otherwise.
- A `VECTOR` result keeps `VECTOR(n)` when every arm has the same dimension, and is component text, such as `[1.25, -2.5]`, otherwise. A pinned scalar reference gives its identifier, and a whole pinned array keeps its revisions.

<a id="aggregate-over-window"></a>

### Aggregates over a window

`SUM`, `AVG`, `MIN`, `MAX`, `COUNT(*)` and `COUNT(<value>)` compute over the window's frame, with the result types they have over a group ([aggregation](aggregation.md#output-types)):

```sql
FROM [Shop].[Products]
ORDER BY [Price]
SELECT [Sku], [Price], SUM([Price]) OVER (ORDER BY [Price]) AS [Running],
       AVG([Price]) OVER () AS [Mean],
       COUNT(*) FILTER (WHERE [Stock] > 0) OVER (ORDER BY [Price]) AS [InStock];
```

Returns:

| Sku | Price | Running | Mean | InStock |
|---|---|---|---|---|
| 'HOM-3002' | 290 | 290 | 1240 | 0 |
| 'CMP-1102' | 690 | 980 | 1240 | 1 |
| 'CMP-1101' | 1490 | 2470 | 1240 | 2 |
| 'ELE-2001' | 2490 | 4960 | 1240 | 3 |

- `SUM` and `AVG` take a number, as over a group. A known non-numeric argument, including a numeric-looking `STRING`, a `CAST` to another type, a function with a text result such as `UPPER` and a concatenation, fails with [`TYPE_MISMATCH`](errors.md#type_mismatch), also over an empty input and in `EXPLAIN`.
- An argument whose type only its values show, such as a `CASE` whose arms differ or a function a host registers, is checked as its values contribute, with the same code.
- `MIN` and `MAX` keep an `OBJECT`'s, `ARRAY`'s or `VECTOR`'s whole schema when every arm's layout agrees, also over an empty or all-NULL input and in `EXPLAIN`, and give a `STRING` otherwise. A `VECTOR` literal or parameter alone gives a `STRING`.
- An `ARRAY`'s extremes compare its stored bytes, and a `VECTOR`'s compare its components, as over a group. NULL values take no part, and an empty or all-NULL frame gives NULL.
- `FILTER (WHERE <condition>)` before `OVER` limits the rows that contribute, and other functions of the `SELECT` read every row. A row it keeps out stays in its partition and its frame, and never evaluates the argument, on every plan.
- `FILTER` checks its fields, parameters, functions and argument counts before any row is returned, also over an empty input and in `EXPLAIN`, which calls no function. A stored view checks its fields and functions and reads each run's parameter values.
- `FILTER` compares as `WHERE` does: equality is NULL-safe, so `NOT ([DeliverOn] = '2026-03-05')` lets a NULL `[DeliverOn]` in, while an ordered or text comparison with NULL stays unknown under `NOT`.
- A field compared with a literal keeps its declared width, so `200` matches an `INT8` `-56` under `=` and `IN`, as in `WHERE`, while ordered comparisons and parameters must fit the field's range. An explicit expression, such as `CAST([Value] AS INT64)`, keeps its mathematical value.
- A condition through a polymorphic `OBJECT` or `ARRAY OBJECT` reads each row's or element's own subtype for the value and its type.
- `FILTER` works on these aggregates and on the [percentiles](#ordered-set-aggregates-inverse-distribution). On a ranking or offset function, such as `ROW_NUMBER`, `RANK` or `LAG`, it fails with [`SYNTAX_ERROR`](errors.md#syntax_error), since those read no row's contribution.

<a id="ordered-set-aggregates-inverse-distribution"></a>

### Percentiles

| Function | Returns | Gives |
|---|---|---|
| `PERCENTILE_CONT(p)` | `FLOAT64` | The value at rank `p × (rows - 1)`, interpolated between the two values beside it, over a numeric key. |
| `PERCENTILE_DISC(p)` | The key's type | The ranked value at index `ceil(p × rows) - 1`, over any key that sorts. |

```sql
FROM [Shop].[Products]
ORDER BY [Stock]
SELECT [Stock], PERCENTILE_CONT(0.5) OVER (ORDER BY [Stock]) AS [Median],
       PERCENTILE_DISC(0.5) OVER (ORDER BY [Stock]) AS [MedianValue],
       PERCENTILE_DISC(0.5) FILTER (WHERE [Stock] > 0) OVER (ORDER BY [Stock]) AS [InStock];
```

Returns:

| Stock | Median | MedianValue | InStock |
|---|---|---|---|
| 0 | 21 | 12 | 30 |
| 12 | 21 | 12 | 30 |
| 30 | 21 | 12 | 30 |
| 45 | 21 | 12 | 30 |

- The window's `ORDER BY` holds exactly one key, the ranked value, and its `ASC` or `DESC` sets the ranking's direction, as SQL's `WITHIN GROUP` does. NULL keys take no part in the ranking.
- `PERCENTILE_CONT` needs a numeric key: a `BOOL`, or a `STRING` such as `'12.5'`, never converts. `PERCENTILE_DISC` returns a ranked value as it is, so any key that sorts works, and an `OBJECT`, `ARRAY` or `VECTOR` key fails with [`TYPE_MISMATCH`](errors.md#type_mismatch), also over an empty input and in `EXPLAIN`.
- `p` is a finite number from 0 to 1 that no row changes: a literal or a parameter, or an expression over them. A `BOOL` or `STRING` never converts and fails with [`TYPE_MISMATCH`](errors.md#type_mismatch), so `CAST` it or use `TO_DOUBLE`. A NaN, an infinity, NULL and a value outside the range fail with [`INVALID_VALUE`](errors.md#invalid_value), and an expression over a field with [`INVALID_STATEMENT`](errors.md#invalid_statement), before any row is returned.
- `PERCENTILE_CONT` stays inside its two finite values even where their difference overflows a `FLOAT64`. Two equal infinities give that infinity, a point between a finite value and an infinity gives the infinity, and two opposite infinities or a NaN give NaN.
- `p = 0` and `p = 1` keep only the first or last ranked value per partition, while any other `p` keeps the partition's ranked values.
- `FILTER (WHERE <condition>)` before `OVER` ranks only the rows it keeps, as it limits an aggregate's rows, and a row it keeps out still gets its partition's value: `InStock` ranks the three products in stock, so the product with none gets 30 too.

### Errors

| Code | When | Fix |
|---|---|---|
| [`ARITY_MISMATCH`](errors.md#arity_mismatch) | A function takes another number of arguments. | Pass the number the table above gives. |
| [`UNKNOWN_FUNCTION`](errors.md#unknown_function) | `OVER` follows a function that is no window function, such as `FIRST_VALUE`. | Use one of the functions above, or an `ORDER BY ... LIMIT 1` subquery. |
| [`INVALID_VALUE`](errors.md#invalid_value) | A bucket count or an offset that is no literal, as in `NTILE bucket count must be a constant literal exact integer numeric value.`, or out of its range, and a percentile `p` outside 0 to 1. | Write a literal in its range. |
| [`TYPE_MISMATCH`](errors.md#type_mismatch) | `SUM` or `AVG` of a non-numeric argument, `PERCENTILE_CONT` over a non-numeric key, or `PERCENTILE_DISC` over a key that does not sort. | `CAST` the argument, or rank a numeric key. |
| [`SYNTAX_ERROR`](errors.md#syntax_error) | `FILTER` on a ranking or offset function. | Filter the rows with `WHERE`, or compute the window in a `WITH` query. |

## Frames

A frame chooses the rows an aggregate reads around the current row of its partition:

```
{ROWS | RANGE | GROUPS} BETWEEN <bound> AND <bound> [EXCLUDE <mode>]
{ROWS | RANGE | GROUPS} <bound> [EXCLUDE <mode>]
```

`<bound>` is `UNBOUNDED PRECEDING`, `<n> PRECEDING`, `CURRENT ROW`, `<n> FOLLOWING` or `UNBOUNDED FOLLOWING`, with `<n>` an integer literal. The one-bound form ends at `CURRENT ROW`, so `ROWS 2 PRECEDING` is `ROWS BETWEEN 2 PRECEDING AND CURRENT ROW`.

```sql
FROM [Shop].[Products]
ORDER BY [Price]
SELECT [Sku], [Price],
       SUM([Price]) OVER (ORDER BY [Price] ROWS BETWEEN 1 PRECEDING AND 1 FOLLOWING) AS [Neighbours],
       SUM([Price]) OVER (ORDER BY [Price] RANGE BETWEEN 800 PRECEDING AND CURRENT ROW) AS [Within800],
       SUM([Price]) OVER (ORDER BY [Price] ROWS BETWEEN UNBOUNDED PRECEDING AND UNBOUNDED FOLLOWING
                          EXCLUDE CURRENT ROW) AS [Others];
```

Returns:

| Sku | Price | Neighbours | Within800 | Others |
|---|---|---|---|---|
| 'HOM-3002' | 290 | 980 | 290 | 4670 |
| 'CMP-1102' | 690 | 2470 | 980 | 4270 |
| 'CMP-1101' | 1490 | 4670 | 2180 | 3470 |
| 'ELE-2001' | 2490 | 3980 | 2490 | 2470 |

| Mode | Counts |
|---|---|
| `ROWS` | Rows, by their position in the partition. |
| `RANGE` | The `ORDER BY` value: `800 PRECEDING` reads the rows whose key lies at most 800 below the current one, and rows that tie on the key always share a frame. |
| `GROUPS` | Groups of rows that tie on `ORDER BY`: `1 PRECEDING` starts at the first row of the group before the current row's. |

### Rules

- `RANGE` with an offset needs exactly one `ORDER BY` key of a numeric type, `INT8` to `INT64`, `FLOAT32`, `FLOAT64` or `DECIMAL`, also for an offset of 0. A date or time has no unit an offset counts in, and there is no `INTERVAL` bound.
- Under `RANGE`, a row whose key is NULL frames the other rows whose key is NULL, which form one group, as in PostgreSQL.
- `GROUPS` needs `ORDER BY`.
- An offset is an integer from `0` to `2147483647`. A bound past the partition's edge stops at the edge and never wraps to the other side, on every plan.
- The frame matters only to aggregates: ranking, offset and percentile functions read the whole partition by their own rules.

<a id="default-frames"></a>

### The default frame

| Window | Frame |
|---|---|
| An aggregate with `ORDER BY` | `RANGE BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW`, the SQL:2003 default, as in PostgreSQL, SQL Server and DuckDB: rows that tie on `ORDER BY` share one running value. |
| An aggregate without `ORDER BY` | The whole partition. |
| A ranking, offset or percentile function | None. |

Write `ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW` for a running total that moves on at every row. A tie then gets the value of its position, so order by a unique key too:

```sql
FROM [Shop].[Lines]
ORDER BY [UnitPrice], [Id]
SELECT [UnitPrice], [Quantity],
       SUM([Quantity]) OVER (ORDER BY [UnitPrice]) AS [Default],
       SUM([Quantity]) OVER (ORDER BY [UnitPrice], [Id]
                             ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) AS [ByRow],
       COUNT(*) OVER (ORDER BY [UnitPrice] GROUPS BETWEEN 1 PRECEDING AND CURRENT ROW) AS [TwoPrices];
```

Returns:

| UnitPrice | Quantity | Default | ByRow | TwoPrices |
|---|---|---|---|---|
| 690 | 2 | 3 | 2 | 2 |
| 690 | 1 | 3 | 3 | 2 |
| 1490 | 1 | 5 | 4 | 4 |
| 1490 | 1 | 5 | 5 | 4 |
| 2490 | 1 | 7 | 6 | 4 |
| 2490 | 1 | 7 | 7 | 4 |

<a id="exclude"></a>

### EXCLUDE

`EXCLUDE` removes rows from a frame:

| Mode | Removes |
|---|---|
| `EXCLUDE NO OTHERS` | Nothing, the default. |
| `EXCLUDE CURRENT ROW` | The current row. |
| `EXCLUDE GROUP` | The current row and every row that ties with it on `ORDER BY`. |
| `EXCLUDE TIES` | Every row that ties with the current row, keeping the row itself. |

An aggregate over a frame that `EXCLUDE` empties is NULL, and `COUNT` is `0`.

### Details

- A `RANGE` target beyond an `INT64` or `DECIMAL` key's range stays beyond it, never wrapping, and a `DECIMAL` bound keeps its exact fraction, so rounding never takes a row into or out of the frame.
- A `FLOAT32` or `FLOAT64` key plus an offset keeps its exact binary value, so rounding never collapses a bound onto the current key or widens a frame onto a neighbouring key. NaN and the infinities keep the total order.
- A sliding `FLOAT64` `SUM` or `AVG` compensates rounding as it moves, and a frame whose running state the departing rows would make unstable, or an `INT64` or `DECIMAL` sum whose step would overflow, is summed again from the frame's rows, so every plan returns the value of a fresh sum. An overflow of that fresh sum fails with [`INVALID_VALUE`](errors.md#invalid_value).

<a id="named-windows--window-clause"></a>

## Named windows

`WINDOW` names a window that several functions share, at the end of the query:

```
FROM <source> [WHERE <condition>] [GROUP BY <expression> [, ...]] [HAVING <condition>]
[ORDER BY <key> [ASC | DESC] [, ...]] [SKIP <n>] [LIMIT <n>]
SELECT <function> OVER <window name> AS <name> [, ...]
WINDOW <window name> AS (<window>) [, ...]
```

`<window>` is what an inline `OVER (...)` holds: its `PARTITION BY`, its `ORDER BY` and its frame.

```sql
FROM [Shop].[Products]
ORDER BY [Price]
SELECT [Sku], ROW_NUMBER() OVER [w] AS [Position], SUM([Price]) OVER [w] AS [Running]
WINDOW [w] AS (ORDER BY [Price]);
```

Returns:

| Sku | Position | Running |
|---|---|---|
| 'HOM-3002' | 1 | 290 |
| 'CMP-1102' | 2 | 980 |
| 'CMP-1101' | 3 | 2470 |
| 'ELE-2001' | 4 | 4960 |

- A window's name compares without regard to case and is unique in its query. Its definition is a whole `OVER` body, including a frame.
- `OVER [w]` reads the definition as an inline `OVER` body would be read. A definition no `OVER` names is never read, so the fields its keys name are not resolved, also beside `GROUP BY`, while an array element path there still fails with [`FEATURE_NOT_SUPPORTED`](errors.md#feature_not_supported).
- A query holds at most 13,106 named windows, each with the limits of an inline window.

<a id="composability"></a>

## Windows and paging

<a id="single-pass-page-total"></a>

`COUNT(*) OVER ()` counts every row `WHERE` keeps, since windows run before `SKIP` and `LIMIT`, so one query returns a page and the total:

```sql
FROM [Shop].[Orders]
ORDER BY [PlacedAt] DESC
SKIP 1
LIMIT 2
SELECT [CustomerId], [PlacedAt], COUNT(*) OVER () AS [Total],
       ROW_NUMBER() OVER (ORDER BY [PlacedAt] DESC) AS [Position];
```

Returns:

| CustomerId | PlacedAt | Total | Position |
|---|---|---|---|
| 1 | '2026-03-18T08:05:00Z' | 4 | 2 |
| 2 | '2026-03-10T14:40:00Z' | 4 | 3 |

A request can also ask for the total count beside a page of a statement's result, and the engine counts it in the pass that keeps the page ([request options](connecting.md#request-options)).

<a id="streaming-vs-buffered-evaluation"></a>

## Memory and plans

A window streams its rows when the query's `ORDER BY` already orders them by its `PARTITION BY` and `ORDER BY`, and holds rows in memory otherwise. Add such an `ORDER BY` to a large query to avoid sorting its whole input.

| How a window runs | When | Stage in `EXPLAIN ANALYZE` |
|---|---|---|
| Streaming | The rows arrive in the window's order and each row's value is known when it arrives. | `WindowStreaming` |
| Lookahead | A `LEAD` or a frame that ends `n FOLLOWING` waits for later rows. | `WindowLookahead` |
| One partition at a time | The value needs the whole partition, as for `UNBOUNDED FOLLOWING`, `NTILE`, `PERCENT_RANK` and `CUME_DIST`. | `WindowBufferedPartition` |
| The whole input | The window's order differs from the query's, so the whole input is sorted first. | None |

- `EXPLAIN ANALYZE`'s `StreamingMode` says only whether the result streams to the client, never how a window runs ([EXPLAIN](explain.md)).
- A statement's window state counts against the engine's in-memory query state limit, 64 MiB by default ([limits](../configuration.md#limits-and-background-work)), which the standalone server keeps at its default. State past it fails with [`RESOURCE_PRESSURE`](errors.md#resource_pressure), before any row is returned or while the rows stream.
- A window that holds one partition at a time spills the partition's rows to disk, while the values it computes from them stay in memory and count against the limit. A function whose state does not grow per row, such as `NTILE`, runs over a partition of any size.
- A window over the whole input keeps the input in memory and fails with [`RESOURCE_PRESSURE`](errors.md#resource_pressure) before any row is returned when it passes the limit, also when the rows fit but the values computed from them do not. A polymorphic source counts its rows rebuilt with every subtype's fields.
- `LAG` with offset `n` keeps the `n` rows before, and `LEAD` with offset `n`, or a frame that ends `n FOLLOWING`, keeps the `n + 1` rows ahead, also when the rows arrive in order. Memory grows with the offset, so prefer a join to a huge offset.
- A frame from `n PRECEDING` to `m FOLLOWING` keeps at most `n + m + 1` values. Moving frames reuse their work as they move, except where `EXCLUDE` or a bound that moves back needs each frame read again.
- A window over a derived table, a `WITH` query or a view runs as its `ORDER BY` and windows decide, whether its input arrives row by row or at once.
- Cancellation stops a window while it sorts and compares, also over a short input, and the statement fails with [`CANCELLED`](errors.md#cancelled) ([statement cancellation](cancellation.md)).
- `EXPLAIN` and a nested query's schema check the window's shape, keys, range keys, literal arguments and ranked types without running it, and a percentile's `p` when the statement runs, before any row is returned.

## Common mistakes

<a id="pitfall-window-default-frame-is-range--tied-rows-share-the-running-value"></a>

### The default frame is RANGE, so ties share a running value

Over the order lines, `SUM([Quantity]) OVER (ORDER BY [Sku])` reads `RANGE BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW`, so every line that ties on `[Sku]` gets the sum that includes all of them. Write `ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW` for a value per row, and order by a unique key so that ties take a fixed order ([the default frame](#default-frames)).

<a id="pitfall-large-forward-windows-retain-rows-until-their-value-is-knowable"></a>

### A large forward window keeps rows until their value is known

`LEAD([Price], n)` and a `ROWS` frame that ends `n FOLLOWING` hold up to `n + 1` rows before they return one, also when the input arrives in order. Memory grows with `n`, so a huge offset is no substitute for a join.

<a id="pitfall-window-frame-offsets-clamp-they-never-wrap"></a>

### Frame offsets stop at the edge

An offset from `0` to `2147483647` that reaches past the partition stops at its edge, so a huge `FOLLOWING` never turns into a `PRECEDING`, and a `RANGE` target past an `INT64` or `DECIMAL` key's range stays beyond it, on every plan.

<a id="pitfall-percentile-probability-is-constant-numeric-and-finite"></a>

### A percentile's `p` is a constant, finite number

`PERCENTILE_CONT(p)` and `PERCENTILE_DISC(p)` take a `p` from 0 to 1 that no row changes. NaN fails the range check with [`INVALID_VALUE`](errors.md#invalid_value), and a `BOOL` or `STRING` never converts and fails with [`TYPE_MISMATCH`](errors.md#type_mismatch): bind a number, or write `CAST(... AS FLOAT64)` or `TO_DOUBLE(...)`. An invalid `p` fails before any row is returned, on every plan.

<a id="pitfall-continuous-percentile-ranks-numeric-fields-only"></a>

### `PERCENTILE_CONT` ranks numbers only

A `STRING` such as `'12.5'` and a `BOOL` never become numbers for `PERCENTILE_CONT`, so compute a numeric field in an enclosing query where you mean that conversion. `PERCENTILE_DISC` picks a value as it is, so any key that sorts works and keeps its type.

<a id="pitfall-explain-validates-ordering-having-and-windows-before-reading-rows"></a>

### `EXPLAIN` checks windows before it reads rows

`EXPLAIN` binds each clause against its own input: `ORDER BY` against the source's and computed columns, `HAVING` against the aggregates and a window against its keys. A missing sort key ([`UNKNOWN_FIELD`](errors.md#unknown_field)), an unbound `HAVING` parameter ([`UNKNOWN_PARAMETER`](errors.md#unknown_parameter)), an unknown function in any clause ([`UNKNOWN_FUNCTION`](errors.md#unknown_function)) and an invalid window fail even over an empty input, while `EXPLAIN` calls no `HAVING` function and evaluates no percentile's `p`, which the run checks.

<a id="pitfall-streamingmode-describes-only-root-result-delivery"></a>

### `StreamingMode` describes the result, not each stage

`EXPLAIN ANALYZE`'s `StreamingMode` is `Streaming`, `Buffered` or `n/a` for the result the client receives, and promises nothing about a window inside it ([memory and plans](#streaming-vs-buffered-evaluation)). A window over one partition at a time can still fail with [`RESOURCE_PRESSURE`](errors.md#resource_pressure) on a large partition: order the query by the window's keys, use a smaller partition or a bounded frame, or raise the limit.

## See also

- [Aggregation](aggregation.md) — `GROUP BY`, `HAVING` and the aggregates outside `OVER`
- [Functions and operators](functions.md) — every window function with an example
- [Queries](queries.md) — `WHERE`, `ORDER BY` and `SELECT`
- [EXPLAIN](explain.md) — the stages a window shows
