# Planner statistics

Collect statistics about a collection's values, so the planner can tell when an index helps and when a full scan is cheaper.

```sql
ANALYZE [Shop].[Orders];
FROM [Mnemic].[Statistics]
WHERE [CollectionName] = '[Shop].[Orders]'
ORDER BY [FieldPath]
SELECT [FieldPath], [TotalCount], [DistinctCount];
```

Returns:

| FieldPath | TotalCount | DistinctCount |
|---|---|---|
| 'Id' | 4 | 4 |
| 'PlacedAt' | 4 | 4 |

Without statistics the planner uses an index whenever one fits the query. With them it compares what each eligible index and a full scan would cost, counted in the pages each reads, and picks the cheapest. A query's result is the same either way: statistics change only how the engine finds the rows.

## ANALYZE

`ANALYZE` scans one collection and writes its statistics to `[Mnemic].[Statistics]`.

```
ANALYZE <collection>
```

```sql
ANALYZE [Shop].[Products];
```

It answers `ANALYZE '[Shop].[Products]' complete: <n> rows scanned, <n> column(s) analyzed.`, or says that the collection has nothing to analyze.

### Rules

- Name the collection: `ANALYZE` has no form for every collection.
- It always scans the whole collection and replaces every estimate. Background refresh may refresh in part ([auto-analyze](#auto-analyze)), so run `ANALYZE` when you need statistics of one fresh scan, such as before you read a plan with `EXPLAIN`.
- It writes a row for each population the planner estimates: the primary key, each secondary index, each [declared field group](#create-statistics), and each field of a compound index or group on its own.
- It needs `Ddl`, as `BACKUP` and `DEFRAGMENT` do, and runs outside a transaction or migration.
- Two analyses of one collection, by hand or in the background, run one after the other, so an older scan never overwrites a newer one. Analyses of different collections run side by side.
- An analysis that waited while its collection was dropped, renamed or replaced fails rather than write statistics under the old name.
- While another session's migration that dropped the collection is open, `ANALYZE` fails with the transient [`STRUCTURAL_WRITE_UNAVAILABLE`](errors.md#structural_write_unavailable). Run it again once the migration has ended.
- A commit to the collection waits while the scan reads the rows of its commit point, so the statistics describe one state of the collection.

### What a row holds

Each row describes one population of values:

- the count of values, of `NULL`s and of distinct values, exact until a bounded count of distinct keys fills up and estimated after;
- the smallest and largest value;
- the collection's document count at the time, which tells when the row has gone stale;
- a histogram of 100 buckets of equal row counts, for ranges;
- the 20 most common values with their counts, for equality on a value that many rows share;
- a HyperLogLog sketch, which estimates distinct values and lets a background refresh add to them.

A compound index or a declared group also gets a row for its fields together: their joint distinct count and a `CompoundCorrelationRatio`, the product of each field's distinct count divided by the joint count. A ratio above 1 means the fields go together. A partial index gets rows of the rows its filter selects, tagged with the filter's text.

### Errors

| Code | When it happens |
|---|---|
| [`COLLECTION_NOT_FOUND`](errors.md#collection_not_found) | The database holds no such collection. |
| [`RESERVED_NAMESPACE`](errors.md#reserved_namespace) | The collection is in the `[Mnemic]` namespace. |
| [`INVALID_TRANSACTION_STATE`](errors.md#invalid_transaction_state) | The statement runs in a transaction or migration. |
| [`LOCK_TIMEOUT`](errors.md#lock_timeout) | Another analysis of the collection ran longer than the lock wait allows. Nothing changed. |
| [`STRUCTURAL_WRITE_UNAVAILABLE`](errors.md#structural_write_unavailable) | A migration that dropped the collection is still open in another session. Transient, and nothing changed. |
| [`STATISTICS_CATALOG_CORRUPT`](errors.md#statistics_catalog_corrupt) | A stored row breaks the statistics' rules, such as a correlation ratio below 1. |

### Details

- A temporal collection's statistics count every retained version, as its `DocumentCount` does. The primary key's distinct count counts documents, and its common values count versions per document.
- An array index gets a row for each of its paths, with `IsArrayComponent` set. It counts each distinct value once per row, plus a posting for an empty or `NULL` array, so its `TotalCount` can exceed the document count and its `NullCount` is 0. Such rows never claim that two paths' values go together.
- A `PINNED REFERENCES` field is counted by the id it names, so pins of different revisions of one document are one value.
- In a collection with subtypes, scalar statistics read the base fields, array statistics read the subtype's whole row, and a partial filter reads the whole row too.

## What the planner does with statistics

<a id="what-the-planner-does-with-stats"></a>

The planner estimates how many rows each eligible index path would return, and costs it in pages: the index pages it reads and the data pages its rows sit on. A full scan reads every data page once, in order. An index that would match most of a collection's rows costs more than that scan, so the planner scans instead, while a selective index stays cheap.

- **Equality.** It looks the value up among the common values first, then in the histogram, and falls back to the row count divided by the distinct count. A sole `!=` subtracts the value's estimated count from the rows that are not `NULL`.
- **Ranges.** It reads the histogram over the range's bounds, encoded as the index encodes keys, so `[Score] > 25 AND [Score] < 75` estimates that numeric interval.
- **Several predicates.** `BitmapAnd` intersects selective indexes before one pass over the data pages in page order. Its estimate multiplies the inputs' selectivities, capped by the smallest input. The fields of a [declared group](#create-statistics) are estimated together instead.
- **`OR` across fields.** `BitmapOr` unions the indexes. When every input has fresh statistics and the union would touch most pages, a full scan runs instead.
- **Compound indexes.** A full key uses the statistics of the requested combination of values, and a skip scan prices its repeated searches on the leading field ([compound skip scans](indexes.md#compound-skip-scans)).
- **Partial indexes.** Their statistics apply only when the query implies the index's filter, and are used before the collection's own.

Missing or stale statistics leave a path's cost unknown. Such a path is never ruled out: the planner keeps it, and keeps the paths of its rules for a query it cannot fully cost. The full scan's cost-based choice holds only when every path has a fresh estimate. A primary-key point read, a primary-key range and a temporal point read keep their own paths.

The engine also skips an index for a single equality that would match more than 30% of the rows, its selectivity threshold. When that threshold, rather than the page cost, rejects an index, `EXPLAIN`'s note names the estimate, the total, the threshold and `index bypassed`.

## EXPLAIN and EstimatedRows

`EXPLAIN` reports the strategy the planner chose and the rows it estimates the plan returns, in its `EstimatedRows` column.

```sql
EXPLAIN FROM [Shop].[Orders] WHERE [PlacedAt] > '2026-03-15T00:00:00Z';
```

Returns:

| Operation | Strategy | Index | Direction | EarlyExit | FilterCount | Notes | EstimatedRows | Collection |
|---|---|---|---|---|---|---|---|---|
| 'Select' | 'FullScan' | NULL | 'None' | FALSE | 1 | 'Cost-based: sequential scan is cheaper than every modeled index path.' | 2 | '[Shop].[Orders]' |

Scanning four orders costs less than reading the index on `[PlacedAt]` first, so the planner scans them. `EstimatedRows` still counts the 2 orders the query returns, not the 4 it reads: a `FullScan` chosen over an index keeps the index's estimate. The estimate is the one the planner acted on.

Some strategies give an estimate without statistics: a primary-key equality is `1` (`IS NULL` on the key is `0`), a temporal point read is `1`, an `IN` list on the primary key is its number of distinct members, an `INSERT` is `1`, an aggregation reports its distinct groups, and `LIMIT <n>` caps a known estimate at `<n>`. A `FullScan` or ordered index scan without a `WHERE` reports a standard collection's document count, and `NULL` over a temporal collection, whose count holds every version. These strategies need statistics, and report `NULL` without fresh ones:

- `SecondaryEquality`, `SecondaryRange` and `SecondaryInList`;
- `PkRange` and `TemporalRange`;
- `CompoundEquality` and `CompoundRange`;
- `BitmapOr`, when an input lacks fresh statistics;
- an inner equality join, which uses the join keys' distinct counts ([EXPLAIN](explain.md)).

When a row exists but is stale, the note says `Stats stale; re-ANALYZE for tighter EstimatedRows.`, so you can tell statistics that are missing from statistics that are out of date. When several indexes fit, `Index` names the one that runs. Its note says `Kept N candidates in written order; a candidate has no usable estimate.` when one of them lacks statistics, such as an index created after the last `ANALYZE`.

## [Mnemic].[Statistics]

`[Mnemic].[Statistics]` holds the rows `ANALYZE` and the background refresh write, so you can see what the planner sees.

```sql
FROM [Mnemic].[Statistics]
WHERE [CollectionName] = '[Shop].[Products]'
ORDER BY [FieldPath]
SELECT [FieldPath], [NullCount], [IsCompound], [IsIncremental];
```

Returns:

| FieldPath | NullCount | IsCompound | IsIncremental |
|---|---|---|---|
| 'Sku' | 0 | FALSE | FALSE |

| Column | Type | Meaning |
|---|---|---|
| `Id` | `GUID` | The row's id, derived from its population. |
| `CollectionId` | `INT32` | The collection's identity, which a rename keeps. |
| `CollectionName` | `STRING` | The collection's current name. |
| `FieldPath` | `STRING` | The field, or the fields of a compound row. |
| `TotalCount`, `NullCount`, `DistinctCount` | `INT64` | The values, the `NULL`s and the distinct values counted. |
| `MinValue`, `MaxValue` | `BYTES` (nullable) | The smallest and largest value, encoded as the index encodes keys. |
| `LastAnalyzedAt` | `DATETIME` | When the row was written. |
| `CollectionDocCountAtAnalyze` | `INT64` | The collection's document count then. |
| `IsCompound` | `BOOL` | Whether the row is of several fields together. |
| `IsArrayComponent` | `BOOL` | Whether the row is of one path of an array index. |
| `CompoundCorrelationRatio` | `FLOAT64` | How much the fields go together, at least 1, and exactly `1.0` on a row of one field. |
| `IsIncremental` | `BOOL` | Whether a background refresh added to the row, rather than a full scan writing it. |
| `HllSketch`, `Histogram`, `Mcv` | `BYTES` (nullable) | The estimators, encoded. |
| `PartialFilterText` | `STRING` (nullable) | The filter of a partial index's row. |
| `LastAnalyzedWriteCsn` | `INT64` (nullable) | The commit sequence number up to which the row covers every write. |
| `AvgRowWidthBytes`, `AvgKeyWidthBytes` | `FLOAT64` (nullable) | The average document width, and the average width of an index key, which price the pages a path reads. |

The collection is read-only: only `ANALYZE` and the background refresh write it, and a schema change of a `[Mnemic]` collection is refused. The planner reads only rows of the shape this release writes, and a row of another shape is refused ([compatibility](../compatibility.md)).

## Stale statistics

A row is stale once the collection's document count has moved more than 50% from the `CollectionDocCountAtAnalyze` it records. The planner ignores a stale row, uses its rules instead, and says so in `EXPLAIN`'s note. A stale row of a partial index leaves the estimate unknown, even when the collection's own row is fresh.

## Auto-analyze

The engine refreshes statistics that exist in the background, every 15 minutes, and sooner for a collection that many writes changed.

- A refresh runs when a row's covered writes trail the collection, or its document count drifted. Updates that keep the count the same count too.
- A collection that had `50 + 0.1 × its size` rows written since its last analysis, rounded up to at least one, wakes the refresh early. Inserts, updates, deletes and temporal writes count once committed. A rollback, and a row moved by `DEFRAGMENT`, do not.
- A refresh may add the rows written since the last cut to a standard collection's single-field rows, rather than scan the whole collection, which sets `IsIncremental`. Deleted rows are not in what it adds, so their values stay counted until drift forces a full scan. Compound, partial, temporal and array rows are always refreshed by a full scan.
- Only statistics that exist are refreshed. A collection never analyzed stays so until you run `ANALYZE`.
- The counts of writes start again when the database reopens. The statistics themselves, and the 15-minute refresh, carry on.

## CREATE STATISTICS

<a id="declaring-column-group-statistics"></a>

`CREATE STATISTICS` declares a group of fields whose values go together, so `ANALYZE` estimates them together without an index.

```
CREATE STATISTICS <name> ON (<field> [, ...]) FROM <collection>
DROP STATISTICS <name>
```

```sql
BEGIN MIGRATION 1;
CREATE STATISTICS [Shop].[CustomerPlace] ON ([Country], [Since]) FROM [Shop].[Customers];
COMMIT MIGRATION;
ANALYZE [Shop].[Customers];
FROM [Mnemic].[StatisticsDefinitions];
```

Returns:

| Name | CollectionName | FieldPaths |
|---|---|---|
| '[Shop].[CustomerPlace]' | '[Shop].[Customers]' | ['Country', 'Since'] |

### Rules

- Both statements run in a migration and need `Ddl`. A declaration records the group, and an `ANALYZE` after the commit collects its statistics.
- A group holds 2 to 1024 different stored scalar fields, in order. A nested field of an object and a stored computed field may be in it. An array element, a composite value, a virtual computed field and a field only a subtype has may not, since they form no stored scalar population. Fewer than two fields fails with [`INVALID_STATEMENT`](errors.md#invalid_statement), and more than 1024 with [`LIMIT_EXCEEDED`](errors.md#limit_exceeded).
- A collection takes up to 1024 declarations. A name is qualified, unique in the database without regard to case, and outside the `[Mnemic]` namespace.
- `ANALYZE` counts each field on its own over the whole collection, and the fields together over the rows where none is `NULL`. A full compound index on the same fields in the same order shares that population.
- A fresh group corrects the estimate of a bitmap intersection of the group's fields, and of a full scan's conjunction of equalities on them. Groups that overlap are tried by field count, largest first, then by name, and each predicate counts once.
- `[Mnemic].[StatisticsDefinitions]` lists each group's `Name`, `CollectionName` and `FieldPaths`. A migration sees its own declarations before it commits.

### Details

- Renaming a field, or the object it is in, updates the groups that name it, and dropping a field drops them.
- `ALTER COLLECTION` and a change of a type the collection extends clear the collection's statistics when the migration commits. Run `ANALYZE` again then.
- Renaming the collection keeps its groups, and renaming a namespace also renames the groups declared in it. An aborted migration restores the groups and statistics it changed.
- Dropping the last group of some fields drops their joint statistics, unless a full compound index still holds them. Dropping the collection drops its groups.
- A group on a [materialized view](materialized-views.md) moves to each generation a `REFRESH`, `ALTER MATERIALIZED VIEW` or rebuild of a source publishes, unless one of its fields is no stored scalar in that generation.

## Lifecycle

- Statistics are keyed by the collection's identity. Renaming a collection or its namespace keeps its rows, their ids and the planner's cache of them, and only `CollectionName` shows the new name.
- Dropping a collection deletes its rows when the migration commits, and an abort keeps them. A collection created again under the name starts with none, so it never inherits estimates of other data.
- A materialized view's replaced generation keeps its rows until its drop deletes them, and `[Mnemic].[Statistics]` never lists them. The generation that replaced it starts with none.

## Common mistakes

<a id="pitfall-explicit-analyze-fully-rescans-auto-analyze-may-be-incremental"></a>

**Waiting for the background refresh before reading a plan.** The refresh may only add recent writes to a row. Run `ANALYZE` for statistics of one full scan.

<a id="pitfall-drop--rename-collection-purge-or-move-the-collections-statistics"></a>

**Expecting a re-created collection to keep its statistics.** `DROP COLLECTION` deletes them, and a collection created again under the name starts with none. A rename keeps them.

<a id="pitfall-statistics-declarations-need-analysis-after-commit"></a>

**Expecting `CREATE STATISTICS` to change plans at once.** It records the group and collects nothing. Commit the migration, then run `ANALYZE`.

## See also

- [EXPLAIN](explain.md) — the plans that statistics change
- [Indexes](indexes.md) — the paths the planner chooses among
- [System collections](system-collections.md) — `[Mnemic].[Statistics]` and `[Mnemic].[CollectionStats]`
- [Backup and maintenance](maintenance.md) — the other maintenance statements
