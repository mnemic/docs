# Generated series

Generate rows of calendar steps or integers with `SERIES`, a row source that reads no collection.

A series stands where a collection does, so a query can return one row per day of a period, or join each day to the rows that fall in it. This one returns the first three days of March:

```sql
FROM SERIES '2026-03-01T00:00:00Z' TO '2026-03-04T00:00:00Z' EVERY 1 DAY [d]
ORDER BY [Start];
```

Returns:

| Start | End |
|---|---|
| '2026-03-01T00:00:00Z' | '2026-03-02T00:00:00Z' |
| '2026-03-02T00:00:00Z' | '2026-03-03T00:00:00Z' |
| '2026-03-03T00:00:00Z' | '2026-03-04T00:00:00Z' |

## SERIES

`SERIES` generates rows, one per step, with no collection behind them. It is a relation wherever one is: the `FROM` of a query, CTE, derived source, set-operation branch, view or APPLY body, the outer source of an APPLY, and the input of `JOIN`, `LEFT JOIN` or `CROSS JOIN`.

```
SERIES <instant> TO <instant> EVERY <n> { MINUTE | HOUR | DAY | WEEK | MONTH | YEAR } [IN TIMEZONE '<zone>'] [<alias>]
SERIES <integer> TO <integer> [EVERY <n>] [<alias>]
```

A unit after `EVERY <n>` makes the series temporal, and its absence makes it an integer series ([columns](#columns)).

The examples below run on the [sample database](sample-database.md). An `OUTER APPLY` counts the orders placed in each week:

```sql
FROM SERIES '2026-03-01T00:00:00Z' TO '2026-03-22T00:00:00Z' EVERY 7 DAY [w]
OUTER APPLY (
    FROM [Shop].[Orders]
    WHERE [PlacedAt] >= [w].[Start] AND [PlacedAt] < [w].[End]
    SELECT COUNT(*) AS [Orders]
) AS [n]
ORDER BY [w].[Start]
SELECT [w].[Start] AS [Week], [n].[Orders] AS [Orders];
```

Returns:

| Week | Orders |
|---|---|
| '2026-03-01T00:00:00Z' | 1 |
| '2026-03-08T00:00:00Z' | 1 |
| '2026-03-15T00:00:00Z' | 2 |

An integer series has no unit, and its `TO` is exclusive, so `SERIES 1 TO 4` yields three values:

```sql
FROM SERIES 1 TO 4 [s]
ORDER BY [Value];
```

Returns:

| Value |
|---|
| 1 |
| 2 |
| 3 |

In an APPLY body the bounds may read the outer row. This query lists the days the first order spent between its placing and its delivery:

```sql
FROM [Shop].[Orders] [o]
CROSS APPLY (
    FROM SERIES DATE_TRUNC('DAY', [o].[PlacedAt]) TO CAST([o].[DeliverOn] AS DATETIME) EVERY 1 DAY [d]
    SELECT [Start]
) AS [n]
WHERE [o].[Id] = '10000000-0000-4000-8000-000000000001'
ORDER BY [n].[Start]
SELECT CAST([n].[Start] AS DATEONLY) AS [Day];
```

Returns:

| Day |
|---|
| '2026-03-02' |
| '2026-03-03' |
| '2026-03-04' |

As the outer relation of a `LEFT JOIN`, a series finds the days without orders:

```sql
WITH [days] AS (FROM [Shop].[Orders] SELECT DATE_TRUNC('DAY', [PlacedAt]) AS [Day])
FROM SERIES '2026-03-01T00:00:00Z' TO '2026-03-08T00:00:00Z' EVERY 1 DAY [d]
LEFT JOIN [days] [o] ON [d].[Start] = [o].[Day]
WHERE [o].[Day] IS NULL
ORDER BY [d].[Start]
SELECT [d].[Start];
```

Returns:

| Start |
|---|
| '2026-03-01T00:00:00Z' |
| '2026-03-03T00:00:00Z' |
| '2026-03-04T00:00:00Z' |
| '2026-03-05T00:00:00Z' |
| '2026-03-06T00:00:00Z' |
| '2026-03-07T00:00:00Z' |

`IN TIMEZONE` steps a zone's wall clock, so every month starts at local midnight, and each value carries the zone's offset at its own instant:

```sql
FROM SERIES '2026-01-01T00:00:00+01:00' TO '2026-04-01T00:00:00+02:00' EVERY 1 MONTH IN TIMEZONE 'Europe/Stockholm' [m]
ORDER BY [Start]
SELECT [Start], [End], CAST(DATEADD('DAY', -1, [End]) AS DATEONLY) AS [LastDay];
```

Returns:

| Start | End | LastDay |
|---|---|---|
| '2026-01-01T00:00:00+01:00' | '2026-02-01T00:00:00+01:00' | '2026-01-31' |
| '2026-02-01T00:00:00+01:00' | '2026-03-01T00:00:00+01:00' | '2026-02-28' |
| '2026-03-01T00:00:00+01:00' | '2026-04-01T00:00:00+02:00' | '2026-03-31' |

### Columns

| Form | Columns | Row |
|---|---|---|
| Temporal (a unit follows `EVERY <n>`) | `[Start]` DATETIME, `[End]` DATETIME, both non-null | the half-open step `[Start, End)` |
| Integer (no unit) | `[Value]` INT64, non-null | one value, and the step defaults to 1 |

### Rules

- A row exists for every step whose start is before `TO`, so `TO` is exclusive, as in `VALID FROM ... TO`, and a start at or after `TO` yields no rows. The last step keeps its whole `[End]`, which may lie past `TO`.
- An integer series stops before its next value would overflow `INT64`.
- Step `k` is the start bound advanced by `k · n` units, each computed from the start, never from the previous step: a series anchored on January 31 steps to February 28 and March 31. A quarter is `EVERY 3 MONTH`.
- Without `IN TIMEZONE`, a temporal series steps with `DATEADD` arithmetic in the start bound's own offset.
- `IN TIMEZONE` takes a fixed offset such as `'+01:00'` or `'Z'`, or an IANA zone id such as `'Europe/Stockholm'`, as [`LAST PER`](temporal.md#last-per-temporal-downsampling) does. In a zone, `DAY`, `WEEK`, `MONTH` and `YEAR` step the zone's wall clock, and `MINUTE` and `HOUR` step elapsed time.
- In a zone, a step boundary inside a skipped interval moves to the first valid instant after it, and every `[Start]` and `[End]` carries the zone's offset at its own instant, so `EXTRACT`, `DATE_TRUNC` and `CAST(... AS DATEONLY)` read local dates.
- A step falls on every date, also on a whole local date the zone skips, as at a dateline change. That step's `[Start]` and `[End]` are the same instant, and an instant read at it reads the next valid instant's state. Which dates a zone skips comes from the host's time-zone database, so a historical transition can fall on another date on a Windows server.
- The bounds and the step are constant expressions: literals, `@parameters`, `NOW`, scalar functions such as `DATEADD`, `DATE_TRUNC` and `CAST`, arithmetic, concatenation and `CASE`. In an APPLY body or a correlated subquery they may also read the enclosing row's columns, as `SERIES [o].[PlacedAt] TO CAST([o].[DeliverOn] AS DATETIME) EVERY 1 DAY` does.
- The operands are read at the precedence of a `BETWEEN` operand, so parenthesize a comparison. They are evaluated once per statement, or once per outer row, with the statement's `NOW`.
- A temporal bound is read as an [instant](temporal.md#instant-expressions) is: a DATETIME as given, and text by the DATETIME text rule.
- An integer bound and the step are read as a `LIMIT` value is: an integer, an integer-valued number or integer text. The step is positive.
- A series has no version history, so `AS OF`, `IN BETWEEN` and `LAST PER` on it fail with [`WRONG_OBJECT_TYPE`](errors.md#wrong_object_type), as on a system collection. Put a per-period read's instant inside an APPLY body instead ([per-period reads](temporal.md#per-period-reads)).

### Errors

| Code | When | Fix |
|---|---|---|
| [`INVALID_VALUE`](errors.md#invalid_value) | A step that is not positive, an integer bound or step that is a fraction, NULL or not a number, a temporal bound that is NULL or unreadable text, an unknown zone, or a step whose `[End]` leaves the DATETIME range when the series reaches it. | Pass a positive whole step, and bounds of the series' kind. |
| [`TYPE_MISMATCH`](errors.md#type_mismatch) | A temporal bound of another type, such as a DATEONLY column. | `CAST` the bound to `DATETIME`. |
| [`INVALID_STATEMENT`](errors.md#invalid_statement) | An operand that holds a nested query, or reads a field of the series' own query. | Run the query first and pass its value as a parameter. |
| [`SYNTAX_ERROR`](errors.md#syntax_error) | An operand that holds a window function. | Compute the value outside the series. |
| [`WRONG_OBJECT_TYPE`](errors.md#wrong_object_type) | `AS OF`, `IN BETWEEN` or `LAST PER` on a series. | Read at the instant inside an APPLY body. |

A refusal names an operand that reads the enclosing row as written, and so do `EXPLAIN`'s notes on the series. A DATEONLY column is no instant, so this bound fails with [`TYPE_MISMATCH`](errors.md#type_mismatch) and the message `Lateral apply inner subquery failed: SERIES start value '[o].[DeliverOn]' of type DATEONLY cannot be converted to a DATETIME.`:

```sql
-- fails with TYPE_MISMATCH
FROM [Shop].[Orders] [o]
CROSS APPLY (
    FROM SERIES [o].[DeliverOn] TO '2026-04-01T00:00:00Z' EVERY 1 DAY [d]
) AS [n];
```

An unknown zone fails with [`INVALID_VALUE`](errors.md#invalid_value) and `Unknown IN TIMEZONE spec 'Mars/Base'. Accepts a fixed offset like '+01:00' or an IANA zone id like 'Europe/Stockholm'.`, the text `LAST PER` gives.

### Details

- Rows are generated as they are read, in constant memory, and the series observes cancellation, so a `LIMIT` ends a long series after its first rows.
- As a `JOIN` input, a series is generated once for the join, as a CTE input is read once.
- `EXPLAIN` shows a `Series` row, whose `EstimatedRows` is the exact row count when the bounds are known, and NULL when they read an outer row ([EXPLAIN](explain.md#explain--query-plan-introspection)).

## Common mistakes

<a id="usage-pitfalls"></a>

<a id="pitfall-series-anchor-is-an-instant"></a>

### A SERIES start is an instant, also in a zone

`IN TIMEZONE` decides how a temporal series steps and which offset its values carry, not where it starts: `SERIES '2026-01-01T00:00:00Z' TO ... EVERY 1 MONTH IN TIMEZONE 'Europe/Stockholm'` starts at 01:00 Stockholm time and every month starts at 01:00 local. Write the start in the zone's offset, `'2026-01-01T00:00:00+01:00'`, to step from local midnight ([rules](#rules)).

<a id="pitfall-series-month-end-anchor"></a>

### Month steps anchored on the 31st keep the 31st

Steps are computed from the start bound, so a series anchored on January 31 yields February 28, March 31 and April 30. For per-month rows, anchor on the 1st and read the last day as `DATEADD('DAY', -1, [End])` ([rules](#rules)).

<a id="pitfall-series-skipped-date"></a>

### A date a zone skips is an empty step

A step on a whole local date the zone skips has the same `[Start]` and `[End]`, so `IN BETWEEN [Start] AND [End]` over it fails with [`INVALID_VALUE`](errors.md#invalid_value) as an [empty range](temporal.md#in-between-temporal-range) ([rules](#rules)).

## See also

- [Queries](queries.md) — the `FROM` a series stands in
- [Temporal queries](temporal.md) — per-period reads over a series
- [Joins and APPLY](joins.md) — a series as a joined relation or an applied body
