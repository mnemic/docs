# Read sources

Ask a read to report where its columns came from: which collection, how it chose its versions, and where each row's validity lies.

Read sources are a request option, so a client asks for them beside the statement's text, which stays as you wrote it. They describe a read's whole result once, before its first row, and change none of its rows. These examples run on the [sample database](sample-database.md).

This read asks for the price `ELE-2001` had on 1 February 2026, and since when it held:

```sql
FROM [Shop].[Prices] AS OF '2026-02-01T00:00:00Z'
WHERE [Sku] = 'ELE-2001'
SELECT [Sku], [Price], [Meta].[ValidFrom] AS [Since];
```

Returns:

| Sku | Price | Since |
|---|---|---|
| 'ELE-2001' | 2690 | '2026-01-01T00:00:00Z' |

Asked for its read sources, the result also carries one read, and an entry for each column that names it:

| Read | `Mode` | `At` | `CollectionId` | `ValidFrom` | `ValidTo` |
|---|---|---|---|---|---|
| 0 | `AsOf` | 2026-02-01T00:00:00Z | The id `[Mnemic].[Collections]` lists for `[Shop].[Prices]` | `[2]` | None |

| Entry | `Kind` | Reads |
|---|---|---|
| `[0]`, the column `Sku` | `Row` | 0 |
| `[1]`, the column `Price` | `Row` | 0 |
| `[2]`, the column `Since` | `Row` | 0 |

The read is `AsOf` the instant the statement names, and its `ValidFrom` path, `[2]`, says that the column `Since` holds each row's `Meta.ValidFrom`. Every column's values pass unchanged from that read's rows, so each entry is `Row`.

## Asking for them

A request asks for read sources as it asks for the total count and a [page](queries.md#paging-a-statements-result) ([request options](connecting.md#request-options)), and a subquery, a `WITH` query's body or a derived table asks for nothing of its own. Each client asks for them and hands them over in its own way: [.NET](../Clients/DotNet/queries.md#read-sources), [TypeScript](../Clients/TypeScript/queries.md#read-sources), [Python](../Clients/Python/queries.md#read-sources), [Go](../Clients/Go/queries.md#read-sources), [Java](../Clients/Java/queries.md#read-sources), [Rust](../Clients/Rust/queries.md#read-sources) and [PHP](../Clients/PHP/queries.md#read-sources).

On the wire the option is a flag of the `ExecuteMql` frame, and the sources travel in its result schema frame ([flags](../Protocol/requests.md#flags), [read sources](../Protocol/result-schema.md#read-sources)).

## Where it applies

Only a statement that reads rows takes them: a query (`FROM …`), a `WITH` statement or a set operation (`UNION`, `INTERSECT`, `EXCEPT`), with or without a trailing [`OPTION (…)` list](cancellation.md#option---per-statement-options).

- Around any other statement the request fails with [`FEATURE_NOT_SUPPORTED`](errors.md#feature_not_supported) before the statement runs: `Read sources apply only to a statement that reads rows: FROM, WITH or a set operation.` That holds for `EXPLAIN` and `EXPLAIN ANALYZE`, every write with or without `RETURNING`, DDL, `LIST`, `SUBSCRIBE`, transaction control and a plugin's statement.
- A read asked for its sources runs as the same read without them: its rows stream and are cancelled as the bare read's are, and its `OPTION` list's `TIMEOUT` and `MAXDOP` hold for every row it returns ([cancellation](cancellation.md#option---per-statement-options)).

## What it reports

The result carries the reads its columns came from, once for the whole statement and never as a column, and an entry for each place in its rows that says which reads that place's values came from. A place whose values have no traceable read has no entry.

- Asking for them changes no row, no column and no plan decision of a read, and never makes a read fail.
- The sources are built after the statement's rows are set up and before any row is sent, so a streamed result carries them too.
- A result whose request did not ask for them carries none. A page of the result reports the statement's sources, since a page changes no column they describe.

### Reads

A read is one path from the result down to a relation that yields rows: a stored collection, including a materialized view, a system collection or a [`SERIES`](series.md#series).

| Field | Meaning |
|---|---|
| `Mode` | How the read chose its versions ([modes](#modes)). |
| `At` | `AsOf` only: the resolved instant, in UTC. |
| `From`, `To` | `Range` and `LastPer` only: the resolved `IN BETWEEN` bounds, in UTC, `From` before `To`. |
| `CollectionId` | The catalog identity of the stored collection read, a materialized view's own for a view, as `[Mnemic].[Collections]` lists it. `0` for a system collection or a series. |
| `ValidFrom`, `ValidTo` | Where this read's `Meta.ValidFrom` and `Meta.ValidTo` lie in each row, as ordinal paths ([version paths](#version-paths)), absent when the row does not carry them. |

- A read is found by how the result reaches its relation, never by the relation's name, so a `WITH` query read twice and a self-join are two reads.
- Reads whose reported values are all equal are reported once, since nothing reported could tell them apart: a self-join that selects no `Meta` reports one read.
- Only reads that a reported place traces to are listed, so a subquery that only filters rows, in `WHERE`, is not.

### Modes

| Construct | Mode | Reported with it |
|---|---|---|
| A collection that keeps no history, whatever clause the statement carries, a system collection, or a `SERIES` | `Current` | Nothing |
| A temporal `FROM` without a temporal clause | `Current` | Nothing |
| A temporal `FROM` `AS OF` a literal, a parameter (a `DATETIME` or ISO text), `NOW`, `CURRENT_TIMESTAMP()` or an [instant expression](temporal.md#instant-expressions) | `AsOf` | `At` |
| A temporal `FROM` `IN BETWEEN a AND b` | `Range` | `From`, `To` |
| A temporal `FROM` `IN BETWEEN a AND b … LAST PER g` | `LastPer` | `From`, `To` |
| A temporal `JOIN` relation | The `AsOf` of the query it is joined in when that query reads `AS OF`, and `Current` otherwise | As the mode says |
| A nested query, such as a scalar subquery or an APPLY body, whose instant names no column of the enclosing row | Its own clause, as for a `FROM` above | As above |
| A nested query or APPLY body whose `AS OF` or `IN BETWEEN` names a column of the enclosing row | `PerRow` | Nothing |
| A read whose instant could not be resolved when the sources were built | `Unknown` | Nothing |

- **A read without a temporal clause is `Current`, never the statement's `NOW`.** It reads the clock at each scan or lookup and records no instant, so none is reported. `AS OF NOW` reports the statement's `NOW`, the instant every `NOW` of the statement resolves to.
- **A join reads at its own query's `AS OF` only.** Under `IN BETWEEN` or `LAST PER`, a joined temporal collection reads its current versions, not each range row's version, and a derived `FROM`'s clause is not the join's: `FROM (FROM [Shop].[Prices] AS OF @t) [old] JOIN [Shop].[Prices] [now] ON [now].[Sku] = [old].[Sku]` reads `[now]` current ([joins](joins.md#join)).
- **A nested query reads at its own clause** ([instant expressions](temporal.md#instant-expressions)): a scalar subquery or APPLY body without a clause of its own reads current versions, whatever instant its enclosing query reads at.
- An instant is resolved from the statement's own parameters and its `NOW`, the values its read was resolved from.

### Entries

An entry is a place in the rows, its kind and its reads. A place is an ordinal path through the `OBJECT` fields of the result schema:

- a top-level column;
- under a raw or plain nested join's `outer` and `inner` envelope, the placement of one relation, `[0]` for `outer`, `[0, 1]` for `outer.inner`, and so on;
- for a derived table, `WITH` query or APPLY body placed in an envelope, each of its columns.

No entry's path is a prefix of another's, and a value deeper than an entry, such as a nested field, an array element or a subtype field inside an envelope column, takes the entry whose path leads to it.

| Kind | Means |
|---|---|
| `Row` | Each value passed unchanged from one row of the one read. |
| `Computed` | Each value was computed from rows of its reads, and no single row stands behind it. |
| No entry | The value has no traceable read. |

- **`Row`** values pass through projection, renaming, a wildcard slot, `ORDER BY`, `SKIP` and `LIMIT`, `NEAREST`, joins, a `WITH` query, a derived table or a view, and a scalar subquery whose one column is itself `Row`.
- An enclosing row's column that a nested query or APPLY body selects as it is stays `Row` of the read that column came from, and a `UNION ALL` column is `Row` when every branch's column is `Row` of reads that report equal values. That read's version paths in the same row give the version the value came from.
- **`Computed`** values come from `GROUP BY` and `DISTINCT` keys, aggregates (including `MIN` and `MAX` of a key, and `COLLECT_ARRAY`), window functions, expressions (`CASE`, `COALESCE`, functions, `REPLACE` slots, literals), `UNION`, `INTERSECT`, `EXCEPT`, a `UNION ALL` whose branches read differently, and a recursive `WITH` query's output.
- A `Computed` entry's reads are exact where the statement names them, as a grouping key's column or an aggregate's arguments, and otherwise every read the value's query reaches, which can only make a definite answer one that cannot tell.
- A nested query or APPLY body also reaches the enclosing row it reads, so an expression or aggregate it computes, and the output of a recursive `WITH` query it reads, names that row's read beside its own, while a grouping or `DISTINCT` key it computes names only the reads its column came from.
- **No entry** also marks a raw or plain nested join of two or more edges returned as it is: its envelope follows the join tree the planner chose ([join order](joins.md#join)), so none of its places has an entry. Read it through a derived table, `FROM (…) [d]`, which keeps the written order, to get an entry at each relation's placement. A page of the join keeps the envelope the plan publishes, as the join run unpaged does.

### Version paths

A read's `ValidFrom` and `ValidTo` paths are where its `Meta.ValidFrom` and `Meta.ValidTo` lie in each row: the leaves of a `Meta` object the row carries for that read, or a projected `[Meta].[ValidFrom]` or `[Meta].[ValidTo]` under any alias, the first such place in column order.

- A place is found by how each column reaches the read, never by its name.
- The paths are reported only where values pass unchanged from that read's rows, so a grouped or deduplicated value, or a scalar subquery's, carries none.
- They are reported only at a place that holds them in every row. A set operation reports an enclosing row's bounds that a branch carries only where every branch carries them at that place, since that row's other values reach the rows of every branch.
- A `LEFT JOIN`'s or `OUTER APPLY`'s relation reports none of the enclosing row's bounds it carries, since an unmatched row reads NULL there.
- Under `LAST PER`, the row's `Meta` holds its span's bounds, so the paths give the span. A span shows the version that was valid one tick before the span's end, the instant its last bucket was sampled at ([LAST PER](temporal.md#semantics)), so a version that starts exactly at the span's end belongs to the next span.

### Examples

Over the sample database, each statement below reports these reads and entries. `Prices` is the temporal `[Shop].[Prices]`, and `Products`, `Lines` and `Orders` keep no history:

| Statement | Reads | Entries |
|---|---|---|
| `FROM [Shop].[Prices]` | 0: Prices `Current`, `ValidFrom` [2, 0], `ValidTo` [2, 1] | Every column `Row` 0 |
| `FROM [Shop].[Prices] AS OF '2026-02-01T00:00:00Z' SELECT [Sku], [Price]` | 0: Prices `AsOf` 2026-02-01 | [0], [1] `Row` 0 |
| `FROM [Shop].[Prices] AS OF NOW SELECT [Sku], [Price]` | 0: Prices `AsOf` the statement's `NOW` | [0], [1] `Row` 0 |
| `FROM [Shop].[Prices] IN BETWEEN '2026-01-01T00:00:00Z' AND '2026-04-01T00:00:00Z' SELECT [Sku], [Price]` | 0: Prices `Range` 2026-01-01 to 2026-04-01 | [0], [1] `Row` 0 |
| `FROM [Shop].[Prices] IN BETWEEN '2026-01-01T00:00:00Z' AND '2026-04-01T00:00:00Z' WHERE [Sku] = 'ELE-2001' LAST PER MONTH` | 0: Prices `LastPer` 2026-01-01 to 2026-04-01, `ValidFrom` [2, 0], `ValidTo` [2, 1] | Every column `Row` 0 |
| `FROM [Shop].[Prices] [p] AS OF '2026-02-01T00:00:00Z' JOIN [Shop].[Products] [s] ON [s].[Sku] = [p].[Sku] SELECT [s].[Name] AS [Name], [p].[Price] AS [Price]` | 0: Products `Current`<br>1: Prices `AsOf` 2026-02-01 | [0] `Row` 0, [1] `Row` 1 |
| The same under `IN BETWEEN '2026-01-01T00:00:00Z' AND '2026-04-01T00:00:00Z'`, adding `[p].[Meta].[ValidFrom] AS [From]` | 0: Products `Current`<br>1: Prices `Range` 2026-01-01 to 2026-04-01, `ValidFrom` [2] | [0] `Row` 0, [1] `Row` 1, [2] `Row` 1 |
| `FROM [Shop].[Prices] [a] AS OF '2026-02-01T00:00:00Z' JOIN [Shop].[Prices] [b] ON [a].[Sku] = [b].[Sku] SELECT [a].[Meta].[ValidFrom] AS [AFrom], [b].[Price] AS [BPrice]` | 0: Prices `AsOf` 2026-02-01, `ValidFrom` [0]<br>1: Prices `AsOf` 2026-02-01 | [0] `Row` 0, [1] `Row` 1 |
| The same selecting `[a].[Price] AS [A], [b].[Price] AS [B]` | 0: Prices `AsOf` 2026-02-01 | [0], [1] `Row` 0 |
| `FROM [Shop].[Prices] AS OF '2026-02-01T00:00:00Z' SELECT [Price] UNION ALL FROM [Shop].[Prices] AS OF '2026-02-01T00:00:00Z' SELECT [Price]` | 0: Prices `AsOf` 2026-02-01 | [0] `Row` 0 |
| The same with the second branch `AS OF '2026-04-01T00:00:00Z'` | 0: Prices `AsOf` 2026-02-01<br>1: Prices `AsOf` 2026-04-01 | [0] `Computed` 0, 1 |
| `FROM [Shop].[Prices] IN BETWEEN '2026-01-01T00:00:00Z' AND '2026-04-01T00:00:00Z' GROUP BY [Sku] SELECT [Sku], COUNT(*) AS [Versions]` | 0: Prices `Range` 2026-01-01 to 2026-04-01 | [0], [1] `Computed` 0 |
| `FROM [Shop].[Prices] [p] SELECT [Sku], [Price], (FROM [Shop].[Prices] AS OF '2026-02-01T00:00:00Z' WHERE [Sku] = [p].[Sku] SELECT [Price]) AS [Then]` | 0: Prices `Current`<br>1: Prices `AsOf` 2026-02-01 | [0], [1] `Row` 0, [2] `Row` 1 |
| `FROM [Shop].[Prices] [p] AS OF '2026-02-01T00:00:00Z' CROSS APPLY (FROM [Shop].[Products] [s] WHERE [s].[Sku] = [p].[Sku] SELECT [s].[Name] AS [Name], [p].[Price] AS [Price]) AS [x] SELECT [p].[Sku], [x].[Name], [x].[Price]` | 0: Prices `AsOf` 2026-02-01<br>1: Products `Current` | [0] `Row` 0, [1] `Row` 1, [2] `Row` 0 |
| `FROM SERIES '2026-01-01T00:00:00Z' TO '2026-04-01T00:00:00Z' EVERY 1 MONTH [d] CROSS APPLY (FROM [Shop].[Prices] AS OF [d].[Start] WHERE [Sku] = 'ELE-2001' SELECT [Price]) AS [p] SELECT [d].[Start], [p].[Price]` | 0: the series `Current`, collection 0<br>1: Prices `PerRow` | [0] `Row` 0, [1] `Row` 1 |
| `FROM [Shop].[Products] WHERE [Sku] IN (FROM [Shop].[Lines] SELECT [Sku]) SELECT [Sku]` | 0: Products `Current` | [0] `Row` 0 |
| `FROM [Shop].[Lines] [l] JOIN [Shop].[Orders] [o] ON [o].[Id] = [l].[OrderId] JOIN [Shop].[Products] [p] ON [p].[Sku] = [l].[Sku]` | None | None |
| The same join read through a derived table, `FROM (…) [d]` | 0: Lines `Current`<br>1: Orders `Current`<br>2: Products `Current` | [0, 0] `Row` 0, [0, 1] `Row` 1, [1] `Row` 2 |

## Reading them

The sources travel in the result schema frame, once per result and before the first row, behind a collection flag only a result carries ([result schema](../Protocol/result-schema.md#read-sources)). A result without them sends the schema frame it sends when they are not asked for. A client hands them to the application with the result's schema, before its first row, in process and over TCP.

They say where values were read, which is not the named type or enum identity a result column keeps for a composite or enum field ([composite types](composite-types.md)).

## Common mistakes

### A read without a temporal clause reports no instant

A plain `FROM` of a temporal collection is `Current`, which records no instant, since its scans read the clock as they run. Read `AS OF NOW` where the result must name the instant it read at.

### A raw join reports no entries

A join of two or more edges returned as it is, with its `outer` and `inner` envelope, has no entry at any place, since its shape follows the plan. Read it through a derived table, `FROM (…) [d]`, to get an entry at each relation's placement.

## See also

- [Request options](connecting.md#request-options) — the options a request carries beside its statement
- [Temporal queries](temporal.md) — `AS OF`, `IN BETWEEN` and `LAST PER`
- [Result schema](../Protocol/result-schema.md#read-sources) — the sources' bytes on the wire
