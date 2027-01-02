# Vector search

Store embeddings in `VECTOR` fields, measure the distance between two vectors, and find the rows nearest to a vector with `NEAREST`.

`NEAREST` ranks a query's rows by their distance from a vector and keeps the `TOP` nearest. The examples on this page run on the [sample database](sample-database.md), whose products carry a three-component `[Embedding]`:

```sql
FROM [Shop].[Products]
NEAREST [Embedding] TO VECTOR[0.2, 0.8, 0.3] USING COSINE TOP 2
SELECT [Sku], ROUND(COSINE_DISTANCE([Embedding], VECTOR[0.2, 0.8, 0.3]), 3) AS [Distance];
```

Returns:

| Sku | Distance |
|---|---|
| 'CMP-1102' | 0 |
| 'CMP-1101' | 0.017 |

<a id="vector-fields-and-values"></a>

## VECTOR fields and values

A `VECTOR(<n>)` field holds `<n>` `FLOAT32` components, as the sample database's `[Embedding] VECTOR(3) NULLABLE` does. Write a value as a `VECTOR[...]` literal, or bind an array of floats as a parameter:

```sql
FROM [Shop].[Products]
WHERE [Embedding] IS NOT NULL
ORDER BY [Sku]
SELECT [Sku], [Embedding], TO_STRING([Embedding]) AS [Text];
```

Returns:

| Sku | Embedding | Text |
|---|---|---|
| 'CMP-1101' | VECTOR[0.1, 0.9, 0.2] | '[0.1, 0.9, 0.2]' |
| 'CMP-1102' | VECTOR[0.2, 0.8, 0.3] | '[0.2, 0.8, 0.3]' |
| 'ELE-2001' | VECTOR[0.9, 0.1, 0] | '[0.9, 0.1, 0]' |

### Rules

- The dimension is part of the schema, from 1 to 32,768. A present value has exactly that many components, each finite: NaN and the infinities fail with [`INVALID_VALUE`](errors.md#invalid_value), unlike a scalar `FLOAT32` or `FLOAT64`. A field may be nullable.
- `ALTER FIELD ... SET TYPE VECTOR(<m>)` changes the dimension only while every retained version holds NULL, since a vector is never cut or padded ([change a field's type](ddl.md#change-a-field-type)).
- A literal's components and the commas between them are tokens of its statement, which holds at most [65,536 tokens](syntax.md#strings). A literal alone, such as a default, holds at most 32,767 components, so bind a wider value, such as a `VECTOR(32768)` field's, as a parameter, which is one token whatever its width. Such a field takes no literal default.
- `TO_STRING(<vector>)` and `CAST(<vector> AS STRING)` give the components' round-trip text in brackets, such as `[1.25, -2.5]`, and NULL stays NULL. A computed result that falls back to `STRING`, such as a `LAG` over vectors of different dimensions, writes the same text.
- A `VECTOR` has no order, so a query's or a window's `ORDER BY` refuses one with [`TYPE_MISMATCH`](errors.md#type_mismatch), also over an empty input and in `EXPLAIN`. Order by a distance, or by `TO_STRING`, where that order is what you mean.
- A literal may start a computed item, as `SELECT VECTOR[1.25, -2.5] AS [Value]`, with or without parentheses, and keeps its components across rows and runs.

The bytes of a vector, in a row and as a parameter, are on [the wire's values page](../Protocol/values.md#vector). Each client's values page shows the type its language binds a vector from: [.NET](../Clients/DotNet/values.md), [TypeScript](../Clients/TypeScript/values.md), [Python](../Clients/Python/values.md), [Go](../Clients/Go/values.md), [Java](../Clients/Java/values.md), [Rust](../Clients/Rust/values.md) and [PHP](../Clients/PHP/values.md).

<a id="exact-distance-functions"></a>

## Distance functions

| Function | Returns |
|---|---|
| `COSINE_DISTANCE(<a>, <b>)` | The cosine distance, a `FLOAT64`: smaller is nearer. |
| `L2_DISTANCE(<a>, <b>)` | The Euclidean distance, a `FLOAT64`: smaller is nearer. |
| `DOT_PRODUCT(<a>, <b>)` | The dot product, a `FLOAT64`: larger is more similar. |

```sql
FROM [Shop].[Products]
WHERE L2_DISTANCE([Embedding], VECTOR[0.9, 0.1, 0.0]) < 0.5
SELECT [Sku];
```

Returns:

| Sku |
|---|
| 'ELE-2001' |

- Both vectors need the same dimension, and different dimensions fail with [`TYPE_MISMATCH`](errors.md#type_mismatch). The statement fails when it is bound wherever both dimensions are known, a `VECTOR(<n>)` field or a literal, in projections, `WHERE`, `HAVING`, `FILTER`, `CASE`, writes, computed fields, `CHECK`, views and `EXPLAIN`, even over an empty collection, and otherwise as the values are read.
- `COSINE_DISTANCE([Embedding], VECTOR[1, 2])` over the `VECTOR(3)` field fails with [`TYPE_MISMATCH`](errors.md#type_mismatch) before any row is read, with one message on every path.
- A NULL operand gives NULL. `COSINE_DISTANCE` refuses a vector whose components are all zero with [`INVALID_VALUE`](errors.md#invalid_value).
- The functions are exact and work in `WHERE` and computed items without any index. A distance has the same value to the bit on every processor, and `NEAREST` ranks by the value these functions return.
- A stored computed `VECTOR` field follows the same dimension and finite-component rules, and these functions give a `FLOAT64` in a computed field's expression.

<a id="top-k-nearest"></a>
<a id="syntax-vector-top-k-search"></a>

## NEAREST

`NEAREST` keeps the `TOP <k>` rows whose vector is nearest to a query vector, after `WHERE` and before the clauses that follow it.

```
FROM <source> [WHERE <condition>]
NEAREST [APPROXIMATE] <vector field> TO <vector> USING { COSINE | L2 | DOT } TOP <k>
[WITH (SEARCH_LIST = <n>)]
[GROUP BY <expression> [, ...]] [HAVING <condition>]
[ORDER BY <key> [ASC | DESC] [, ...]] [SKIP <n>] [LIMIT <n>]
[SELECT [DISTINCT] <item> [, ...]]
```

`ORDER BY`, `SKIP` and `LIMIT` work over the `TOP` nearest rows, and change which of them the query returns, never which rows are nearest:

```sql
FROM [Shop].[Products]
WHERE [Stock] > 0
NEAREST [Embedding] TO VECTOR[1, 0, 0] USING L2 TOP 3
ORDER BY [Sku]
SKIP 1
LIMIT 1
SELECT [Sku];
```

Returns:

| Sku |
|---|
| 'CMP-1102' |

### Rules

- `TOP <k>` or `TOP @k` is required and is a positive `INT32`. `SKIP` and `LIMIT` are optional, take parameters, and their sum is a positive `INT32`.
- The query vector is a `VECTOR[...]` literal or a vector parameter. A parameter of another type fails with [`TYPE_MISMATCH`](errors.md#type_mismatch), and a vector of another dimension than the field's with [`INVALID_VALUE`](errors.md#invalid_value).
- The metric is `COSINE`, `L2` or `DOT`. A cosine search refuses a query vector whose components are all zero with [`INVALID_VALUE`](errors.md#invalid_value), and a stored vector whose components are all zero is never a candidate.
- The search is exact by default. `APPROXIMATE` lets a [vector index](#optional-vamana-index) find the candidates, and the result is still checked and ranked exactly.
- `SEARCH_LIST`, from 1 to 1,000,000 and 100 by default, sets how widely an index searches, and goes only with `APPROXIMATE`. A larger value usually finds more of the true neighbours and takes longer. It is no row count.
- Grouping, `HAVING`, windows, projection, `DISTINCT`, `ORDER BY` and paging read only the `TOP` rows, so an aggregate summarizes them and `DISTINCT` can return fewer than `LIMIT` rows. The `TOP` rows arrive in distance order.
- `NULL` vectors, including those a join pads with NULL, are skipped.

### Errors

| Code | When | Fix |
|---|---|---|
| [`SYNTAX_ERROR`](errors.md#syntax_error) | `NEAREST` without `TOP`, or `SEARCH_LIST` without `APPROXIMATE`. | Write `TOP <k>`, and `APPROXIMATE` before a `SEARCH_LIST`. |
| [`INVALID_VALUE`](errors.md#invalid_value) | A query vector of another dimension, with a component that is not finite or, for `COSINE`, all zero, and a `TOP` or `SEARCH_LIST` out of its range. | Pass a vector of the field's dimension, and values in range. |
| [`TYPE_MISMATCH`](errors.md#type_mismatch) | The query vector is a parameter of another type, or the field's declarations differ between subtypes. | Bind a vector, or declare one vector type in every subtype. |
| [`RESOURCE_PRESSURE`](errors.md#resource_pressure) | The `TOP` rows do not fit the statement's in-memory query state limit. | Reduce `TOP`, or project fewer fields in a derived source. |

```sql
-- fails with INVALID_VALUE
FROM [Shop].[Products]
NEAREST [Embedding] TO VECTOR[1, 2] USING L2 TOP 1
SELECT [Sku];
```

### Details

- `NEAREST` reads collections, derived queries and `WITH` queries, joins and lateral joins, and temporal `AS OF`, `IN BETWEEN` and `LAST PER` sources. The source, the joins and the whole `WHERE` run before the ranking, which a temporal clause still needs a source with history for.
- A derived source may leave the primary key out and keep the vector. A derived query or a `WITH` query must keep the vector, or its polymorphic envelope, since projecting it away leaves nothing to search.
- `WHERE`, including scalar expressions and `NOT`, filters the source before ranking, and the source scan pages nothing of its own, so a row the filter removes never keeps the next qualifying vector out of `TOP`. A native condition can still use the source's ordinary indexes.
- Equal distances rank by the primary key's identity, a `STRING` key's case fold, so `'a'` ranks before `'B'`, and every other key type's stored bytes. Versions that share an identity, and derived or joined rows, which need no unique key, rank by their encoded rows, and identical rows stay separate.
- A subtype's vector field works, including a leaf of one type beneath parent `OBJECT`s whose shapes differ by subtype. Repeated declarations need one schema, including the dimension, and a missing or NULL leaf is skipped, while incompatible declarations fail with [`TYPE_MISMATCH`](errors.md#type_mismatch), also over an empty input and in `EXPLAIN`.
- A vector path reads the source's ordinary field scope: `[r].[Body].[Embedding]` names a child of a declared `Body` even when that child is missing, the `Body` shorthand applies only to a source without a `Body` field, and an alias takes precedence over another source's collection name.
- `DISTINCT` after a correlated `WHERE` compares the columns it has without that `WHERE`: a plain `DISTINCT` its keys' last parts, such as `Width` for `[Dimensions].[Width]`, and a computed, aggregate or grouped one its whole projection. Its count and page describe those distinct values among the `TOP` rows.
- The exact ranking keeps at most `TOP` rows in memory, within the statement's in-memory query state limit, 64 MiB ([limits](../configuration.md#limits-and-background-work)). `EXPLAIN` shows a `Nearest` row with the strategy `VectorTopK` above the source's access ([EXPLAIN](explain.md)).
- With `AS OF`, a physical inner relation of a join reads at the inherited instant while the composed relation is ranked.

<a id="optional-vamana-index"></a>

## Vector indexes

A vector index finds approximate nearest neighbours fast, for `NEAREST APPROXIMATE`. The Vamana vector-index plugin provides one, which the standalone server loads.

```
CREATE VECTOR INDEX <name> ON <collection> (<vector field>) USING VAMANA
  [WHERE <condition>]
  [WITH (<option> = <value> [, ...])]
DROP VECTOR INDEX <name> ON <collection>
LIST VECTOR INDEXES [ON <collection>] [WITH (IN_SERVICE = ON | OFF)]
```

Create an index on the products' embeddings, list it, search through it and drop it:

```sql
CREATE VECTOR INDEX [products_embedding]
ON [Shop].[Products] ([Embedding]) USING VAMANA
WITH (METRIC = COSINE, MAX_DEGREE = 64, BUILD_LIST = 100, ALPHA = 1.2);
```

```sql
LIST VECTOR INDEXES ON [Shop].[Products];
```

Returns:

| Name | CollectionName | FieldPath | Metric | Dimensions | MaxDegree | BuildList | Alpha | FilterFields | FilterText |
|---|---|---|---|---|---|---|---|---|---|
| 'products_embedding' | '[Shop].[Products]' | 'Embedding' | 'COSINE' | 3 | 64 | 100 | 1.2 | NULL | NULL |

```sql
FROM [Shop].[Products]
NEAREST APPROXIMATE [Embedding] TO VECTOR[0.2, 0.8, 0.3] USING COSINE TOP 2
WITH (SEARCH_LIST = 50)
SELECT [Sku];
```

Returns:

| Sku |
|---|
| 'CMP-1102' |
| 'CMP-1101' |

```sql
DROP VECTOR INDEX [products_embedding] ON [Shop].[Products];
```

The options of `WITH`:

| Option | Default | Values | Effect |
|---|---|---|---|
| `METRIC` | `COSINE` | `COSINE`, `L2`, `DOT` | The metric a query must use to read the index. |
| `MAX_DEGREE` | `64` | 2 to 512 | The most edges a point keeps. More use more memory and build work. |
| `BUILD_LIST` | `100` | `MAX_DEGREE` to 1,000,000 | How widely the build searches. Wider usually builds a better graph. |
| `ALPHA` | `1.2` | 1 to 4 | How much the build prunes edges. |
| `FILTER_FIELDS` | None | 1 to 4 stored scalar paths | Labels points for equality filters on those fields. |

### Rules

- `CREATE VECTOR INDEX` and `DROP VECTOR INDEX` commit on their own, so they fail inside a transaction or a migration with [`INVALID_TRANSACTION_STATE`](errors.md#invalid_transaction_state): commit or roll back first. A collection the database does not hold fails with [`COLLECTION_NOT_FOUND`](errors.md#collection_not_found), as `LIST VECTOR INDEXES ON` does.
- Each option appears at most once, and a value outside its range, a non-finite `ALPHA` or a `FILTER_FIELDS` that repeats a path, without regard to case, fails with [`INVALID_VALUE`](errors.md#invalid_value).
- A partial index, one with `WHERE`, serves only a query whose `WHERE` is the same condition, written in canonical form. An index without `WHERE` may serve a filtered query, since every candidate is checked.
- `FILTER_FIELDS` lets a query use the index when its top-level `AND`ed `WHERE` compares every listed field with a literal or parameter by `=`, as for tenants or categories that vary. It is independent of the index's `WHERE`, which fixes the members to one condition.
- An index's vectors, labels and the fields its `WHERE` reads come from stored fields: a virtual computed field, or a field inside one, must be declared `STORED` first. Its `WHERE` calls no function that a plugin can replace, so filter on a stored computed field instead.
- An index follows a field that a migration renames, whether it is the index's vector, a filter field or read by its `WHERE`. It keeps its points, but is built again in the background after the rename of a filter field, whose name is part of what the index stores. Approximate searches answer exactly until then. `DROP FIELD` of the vector or of a filter field drops the index with it, and of a field its `WHERE` reads fails with [`DEPENDENT_OBJECTS_EXIST`](errors.md#dependent_objects_exist), as for any other index. A migration that is rolled back leaves the index as it was.
- An index follows its collection through a rename. A new collection that takes the old name may take the index's name too, without touching the renamed collection's index, and their pending changes stay apart.
- While a server plugin takes part in the database's commits, `CREATE VECTOR INDEX` and `DROP VECTOR INDEX` still run. Each is handed to that plugin as its canonical text, including its `WHERE` and `FILTER_FIELDS`, with the commit that writes or removes the index's definition. The index's points are built from the collection's rows wherever the text runs again. A database that applies the changes of another commits the definition at once and builds the index in the background, and `NEAREST APPROXIMATE` answers exactly there until it is built. An index whose `WHERE` reads a parameter has no such text, so it fails with [`STRUCTURAL_STATEMENT_NOT_REPRODUCIBLE`](errors.md#structural_statement_not_reproducible) before it runs. Without such a plugin it fails with [`UNKNOWN_PARAMETER`](errors.md#unknown_parameter), since the index is built without the statement's parameters. Write the value into the condition.
- `LIST VECTOR INDEXES` needs read permission only, changes nothing, runs inside a transaction or migration, and returns one row per index of the database, or of one collection, ordered by collection and name. The definitions live in the plugin's own catalog, which `FROM` cannot read.

| Column | Type | Meaning |
|---|---|---|
| `Name` | `STRING` | The index's name. |
| `CollectionName` | `STRING` | The collection, by its current name. |
| `FieldPath` | `STRING` | The vector field, as a dotted path. |
| `Metric` | `STRING` | `COSINE`, `L2` or `DOT`. |
| `Dimensions` | `INT32` | The field's dimension. |
| `MaxDegree` | `INT32` | `MAX_DEGREE`. |
| `BuildList` | `INT32` | `BUILD_LIST`. |
| `Alpha` | `FLOAT64` | `ALPHA`, as written. |
| `FilterFields` | `STRING`, nullable | `FILTER_FIELDS` as comma-joined dotted paths, NULL for none. |
| `FilterText` | `STRING`, nullable | The partial index's `WHERE`, NULL for a full index. |
| `InService` | `BOOL` | Only with `WITH (IN_SERVICE = ON)`. `FALSE` while the index is brought up to date in the background and `NEAREST APPROXIMATE` answers exactly ([memory and recovery](#memory-and-recovery)). |

### Errors

| Code | When | Fix |
|---|---|---|
| [`INVALID_TRANSACTION_STATE`](errors.md#invalid_transaction_state) | `CREATE` or `DROP VECTOR INDEX` inside a transaction or migration. | Commit or roll back first. |
| [`INVALID_VALUE`](errors.md#invalid_value) | An option out of its range, repeated or not finite. | Pass each option once, in range. |
| [`DEPENDENT_OBJECTS_EXIST`](errors.md#dependent_objects_exist) | A schema change converts a field the index reads, or a view's replacement stops giving the index its rows. | Drop the index, change the schema, and create it again. |
| [`MIGRATION_CONFLICT`](errors.md#migration_conflict) | `CREATE` or `DROP VECTOR INDEX` on a materialized view that another session's migration is replacing. | Retry once that migration commits or rolls back. |
| [`DUPLICATE_NAME`](errors.md#duplicate_name) | `CREATE VECTOR INDEX` with the name of an index of the collection. | Use another name, or drop the index first. |
| [`INDEX_BUILD_IN_PROGRESS`](errors.md#index_build_in_progress) | `CREATE VECTOR INDEX` with the name of an index that another statement is creating, or `DROP VECTOR INDEX` of an index that is [built in steps](#building-in-steps). | Wait for the build, or end it with `CANCEL INDEX BUILD`. |
| [`OBJECT_NOT_IN_PREREQUISITE_STATE`](errors.md#object_not_in_prerequisite_state) | `CREATE VECTOR INDEX` after the plugin lost track of the database's changes. | Reopen the database. |
| [`OBJECT_NOT_IN_PREREQUISITE_STATE`](errors.md#object_not_in_prerequisite_state) | `DROP VECTOR INDEX` of an index that another statement is creating. | Cancel that statement, which leaves nothing of the index. |
| [`STRUCTURAL_STATEMENT_NOT_REPRODUCIBLE`](errors.md#structural_statement_not_reproducible) | `CREATE VECTOR INDEX` whose `WHERE` reads a parameter, while a server plugin takes part in the database's commits. | Write the value into the condition. |

```sql
-- fails with INVALID_TRANSACTION_STATE
BEGIN MIGRATION 1;
CREATE VECTOR INDEX [in_migration] ON [Shop].[Products] ([Embedding]) USING VAMANA;
```

### How ANN results stay exact

- An index returns candidate identities only. The engine reads the current documents again, applies visibility and `WHERE`, computes exact distances and ranks them, so an index affects recall and speed and never returns a stale, invisible or filtered-out row.
- A read at a snapshot ([what a server transaction gets](transactions.md#what-a-server-transaction-gets)) skips the index when its collection changed after the snapshot was taken, since an index describes only the latest committed state. A collection unchanged since then is read through it.
- An approximate read checks the index's candidates against the collection incarnation and the changes the index searched. The exact path runs instead where no compatible index exists, that check loses a race, the candidates are malformed or too many, the plugin fails or returns stale identities, or too few candidates are left after filtering.
- Candidates are deduplicated by the primary key's equality, including a `STRING` key's case-insensitive identity, so too few unique candidates turn to the exact path before any candidate row is read.
- A search never changes the query vector, the exact ranking or a bound vector parameter, and filter labels copied from parameters never change the `WHERE`. Their copies count against the statement's in-memory limit, and labels that do not fit are left out, so an index that needs them yields to the exact path.
- An index yields to the exact path where `SEARCH_LIST` is above 65,536, where the pages a search would read exceed the plugin's page cache, where its bounded candidate set cannot cover `TOP`, and where `TOP` is larger than `SEARCH_LIST`. MQL accepts `SEARCH_LIST` values up to 1,000,000 for exact search and other plugins.
- Memory exhaustion and the end of the process are never turned into the exact path, and failed reads of the index's pages stay visible together, also for reads that outlive a cancelled caller.

### Details

- A search measures every point of the index that can match when there are no more than twice `SEARCH_LIST` times `MAX_DEGREE` of them, 12,800 with the default options, and reads no page then. Among more points it walks the index's graph, from the points nearest to the query. Vectors spread evenly over hundreds of dimensions may need a larger `SEARCH_LIST` than the default. Compare with an exact search, which leaves out `APPROXIMATE`, to see what your data needs.
- `FILTER_FIELDS` accepts one to four stored scalar paths, and traversal admits only matching labels while the engine still checks the whole `WHERE`. A `PINNED REFERENCES` filter field labels the referenced identifier, so equality on the identifier uses the index whatever the revision.
- A `STRING` label is the canonical text of a parameter: round-trip dates and times, Base64 for bytes, and invariant number text, compared without regard to case. An empty byte array is present empty text, apart from NULL.
- A numeric label applies only when the value has an exact key at the field's width. Integer text such as `'1.0'` and `'100e-2'` works, floating-point and `DECIMAL` text keep the numeric comparison, and a conversion that would lose digits leaves the condition to exact execution.
- A `BOOL` label takes exactly `'true'`, `'false'`, `'1'` and `'0'`, in any case, and a number only when it is exactly 0 or 1. A `BYTES` label takes Base64 text and byte-array parameters, and an empty value is apart from NULL.
- A time label follows the ordinary conversions: an offset-less timestamp is UTC for a `DATETIME`, an offset compares by its UTC instant, and a `DATEONLY` or `TIMEONLY` reads the timestamp's written date or clock. A date-only or time-only parameter keeps its own type.
- A schema change that converts a field an index reads, its vectors, labels or the fields its `WHERE` reads, including `ALTER FIELD ... SET TYPE` of the vector's dimension, making it virtual computed and `SET PRIMARY KEY` while an index labels points by their key, fails with [`DEPENDENT_OBJECTS_EXIST`](errors.md#dependent_objects_exist), naming the index.
- A vector index on a materialized view follows the view. A `REFRESH MATERIALIZED VIEW`, an `ALTER MATERIALIZED VIEW` or a source change that rebuilds the view takes each of its vector indexes with it, and `LIST VECTOR INDEXES` names the view before and after. The migration does not wait for the index: its points are built in the background once the migration has committed, and `NEAREST APPROXIMATE` on the view answers exactly until they are.
- A replacement whose rows do not meet an index, such as an `ALTER` that stops selecting its vector, fails with [`DEPENDENT_OBJECTS_EXIST`](errors.md#dependent_objects_exist): drop the index first and create it again afterwards.
- Once `DROP VECTOR INDEX` removes the definition, a failure to reclaim its pages shows as degraded health, never as an unfinished `DROP`, and the cleanup runs again at the next open or at a `CREATE` of the same name on the same collection ([health](health.md)).

### Building beside writes

- `CREATE VECTOR INDEX` returns once the index answers. Until then other sessions read and write every collection as always, and `NEAREST APPROXIMATE` answers exactly. The index holds every change committed meanwhile.
- The statement first waits for the transactions that had written the collection before it began, and it waits for as long as they stay open. An idle transaction can hold it up, so commit or roll back such a transaction, or cancel the statement.
- Until the index exists, `LIST VECTOR INDEXES` does not show it, a second `CREATE VECTOR INDEX` of its name fails with [`INDEX_BUILD_IN_PROGRESS`](errors.md#index_build_in_progress), and `DROP VECTOR INDEX` fails with [`OBJECT_NOT_IN_PREREQUISITE_STATE`](errors.md#object_not_in_prerequisite_state). A schema change that converts a field the index reads fails as it does for a finished index.
- [`[Mnemic].[IndexBuildStates]`](system-collections.md) shows the build with the rows it has read, and [`CANCEL INDEX BUILD`](cancellation.md) with its id ends it.
- A statement that is cancelled, fails or loses its connection or its server leaves nothing of the index. Run it again.
- A migration that begins or commits ends the statement, as it ends other statements, with [`STATEMENT_DRAINED`](errors.md#statement_drained) or [`CATALOG_PUBLICATION_RETRY`](errors.md#catalog_publication_retry). A refresh of a materialized view is a migration too. Run the statement again, at a time without one for a large collection. A rebuild in the background goes on.
- A schema change of the collection waits for one part of a background rebuild's read, at most 4,096 rows. Where the primary key is a `GUID` or `BYTES`, it waits for the whole read.
- A single transaction that changes more than 65,536 rows of the collection makes the statement start over, and so do commits that go on changing rows faster than the build takes them over. After the eighth time it fails with [`LIMIT_EXCEEDED`](errors.md#limit_exceeded).

### Building in steps

A server plugin can have indexes built in steps ([indexes](indexes.md)). `CREATE VECTOR INDEX` then commits twice, once as the build begins and once as the index takes effect, and the build goes on without the statement:

- Until the second commit `NEAREST APPROXIMATE` answers exactly, `LIST VECTOR INDEXES` does not show the index, and `[Mnemic].[IndexBuildStates]` shows its build, also once the graph is ready and waits for the plugin.
- A statement that is cancelled or loses its connection ends its wait alone. The build goes on, also after the server starts again. The same statement run again joins the build and waits for its end. Another definition under the same name fails with [`INDEX_BUILD_IN_PROGRESS`](errors.md#index_build_in_progress).
- `CANCEL INDEX BUILD` ends the build and leaves nothing of the index. `DROP VECTOR INDEX` does not end it, and fails with `INDEX_BUILD_IN_PROGRESS`.
- Migrations go on beside the build. The index follows a renamed field. A drop of the collection, or of a field the index reads, fails with `INDEX_BUILD_IN_PROGRESS`. While a migration that renamed such a field is open, the index does not take effect, and `CANCEL INDEX BUILD` waits. `WaitsFor` in [`[Mnemic].[IndexBuildStates]`](system-collections.md#mnemicindexbuildstates) names that migration, whose session ends the wait with `COMMIT MIGRATION` or `ABORT MIGRATION`. The server rolls back a migration that ran no statement for [five minutes by default](../configuration.md#idle-transactions). An application that embeds the engine has no such limit and ends its migrations itself.
- Commits that change rows faster than the build takes them over make it start over for as long as that lasts. The view then shows `WRITE_CONTENTION`. Any other failure ends the build at the third time, such as `LIMIT_EXCEEDED` for more than 512 MiB of vectors.

### Memory and recovery

- The index's compact directory of points stays in memory, and its graph's checksummed pages are read through a page cache that every vector index of the database shares, by default an eighth of the buffer pool's capacity and at least 4 MiB, or 32 MiB with an automatic pool. The standalone server takes the budget from `MNEMIC_VAMANA_PAGE_CACHE_BYTES` ([vector-index cache](../configuration.md#vector-index-cache)).
- A commit appends durable changes and updates an overlay in memory, which searches read beside the index's base. The plugin rebuilds the base in the background once the overlay holds a sixteenth of the base's points, at most half of what the index's 64 MiB overlay budget holds and at least 1,024 changes.
- No commit, search, start or stop waits for a rebuild. An index that misses rows is out of service until the background rebuild has caught up with the commits made meanwhile, and `NEAREST APPROXIMATE` answers exactly until then, which reads the whole collection.
- Three things take an index out of service: a commit that would grow the overlay to twice the size that starts a rebuild, a transaction that changes more than 65,536 rows, and a change that could not be carried over to the index. After the last two the server first compares the index with the rows, as after a crash.
- A clean reopen loads the directory, replays the overlay's changes, and starts a rebuild already due. After an unclean shutdown the server compares each index with the stored rows as it starts, without waiting for a query. That reads the collection once and takes the last changes into the overlay. A rebuild follows only when more rows differ than the overlay holds, or the index cannot be read. The server does the same after a restore, to a point in time as well, and after an open that rebuilds the derived indexes because the server's case mappings belong to another Unicode version than the database's ([string case-sensitivity](queries.md#string-case-sensitivity)).
- The index measures its candidates by compact codes, which it takes about points it chooses from the rows as it is built. When rows have moved away from those points, the rebuild their changes start chooses new ones, so rows in groups far apart are found as well as any others, also after they move.
- An index that a 1.0 release stored has one such point and may miss near rows where rows lie in narrow groups very far apart. The server builds it again in the background, once, at the first open, which costs what the table below shows. The index answers from what it has until then. While the [write format ceiling](../operations.md#the-write-format-ceiling) is held at level `1`, the server writes the older form and builds the index again once the ceiling rises.
- One index holds up to 512 MiB of vectors, counting 96 bytes and the key for each. A collection that outgrows that loses the index's service and nothing else: the fault [`VAMANA_BUILD_FAILED`](errors.md#vamana_build_failed) says so, and the rebuild succeeds again once enough rows are gone.
- A build runs on one core. The table below shows what the default options took on an Apple M5: the processor time, and the memory on top of what the server held before. Wider vectors, a larger `MAX_DEGREE` and a larger `BUILD_LIST` take more of both.
- A rebuild that fails is tried again after a second, and after twice as long each further time, up to an hour. Until it succeeds, [`[Mnemic].[Health]`](health.md) shows the database as `Degraded`, with [`VAMANA_CONSOLIDATION_DEFERRED`](errors.md#vamana_consolidation_deferred) while the index still answers and `VAMANA_BUILD_FAILED` while it does not.
- A rebuild takes over the rows that change beside it, some 100 a second at 768 dimensions and 500 at 64 on the computer of the table below. When commits go on changing more, and more rows than the overlay holds, the rebuild ends, lets other rebuilds go first, and starts again after a pause of at most the time it ran. A migration left open after it changed the collection holds a rebuild too, which then gives way to others as well. The index stays out of service until the commits let up, and the fault [`VAMANA_BUILD_OUTRUN`](errors.md#vamana_build_outrun) says so from the second time on. The commits are never slowed down.
- A damaged or incomplete directory or page is rebuilt from the stored rows, and a damaged change log is made again from a comparison with them. When a rebuilt index is damaged again within ten minutes, the next rebuild waits for a second, and each further one for twice as long, up to an hour. From the third time in a row the fault [`VAMANA_GRAPH_DAMAGED`](errors.md#vamana_graph_damaged) says so. The database is quarantined with [`PLUGIN_RECOVERY_REQUIRED`](errors.md#engine-faults) in two cases only: the server ran out of memory while it carried a commit over to the index, or the outcome of a change of the index's definition could not be read back. The reopen rebuilds the index. Damage to a page of the database that a rebuild or a commit's upkeep of the index meets quarantines the database under its own code, as damage a statement meets does.

| Vectors | Dimensions | Processor time | Memory |
|---|---|---|---|
| 10,000 | 64 | 4 s | 33 MiB |
| 10,000 | 768 | 27 s | 122 MiB |
| 100,000 | 64 | 53 s | 219 MiB |
| 100,000 | 768 | 390 s | 739 MiB |

<a id="syntax-vector-defaults"></a>

## VECTOR defaults

A `VECTOR` field may have a literal default of its dimension. `ADD FIELD` with a default fills the existing rows:

```sql
BEGIN MIGRATION 1;
ALTER COLLECTION [Shop].[Products] ADD FIELD [Style] VECTOR(2) DEFAULT VECTOR[0, 1];
COMMIT MIGRATION;

FROM [Shop].[Products]
WHERE [Sku] = 'HOM-3002'
SELECT [Style];
```

Returns:

| Style |
|---|
| VECTOR[0, 1] |

- `ALTER FIELD [Embedding] SET DEFAULT VECTOR[...]` sets the value for the field a later insert, or an object a later write builds, leaves out, without rewriting rows, and `DROP DEFAULT` removes it. The same forms work through `ALTER TYPE`.
- A default has exactly the declared number of finite `FLOAT32` components, and a mismatch fails with [`INVALID_VALUE`](errors.md#invalid_value) before the schema changes. A database checks its stored defaults again when it opens.
- Filling existing rows and the schema change roll back with the migration.

## Common mistakes

<a id="pitfall-vector-dimensions-and-finite-values-are-strict"></a>

### A vector's dimension and components are strict

A `VECTOR[...]` literal or a bound array written to a `VECTOR(<n>)` field, by `INSERT`, `UPDATE` or an upsert, has exactly `<n>` finite components, or the write fails with [`INVALID_VALUE`](errors.md#invalid_value), as a default or a `NEAREST` query vector of the wrong shape does. A distance function's two vectors need the same dimension, or it fails with [`TYPE_MISMATCH`](errors.md#type_mismatch), and `COSINE_DISTANCE` refuses a vector whose components are all zero with [`INVALID_VALUE`](errors.md#invalid_value).

<a id="pitfall-nearest-needs-top-ann-is-never-authoritative"></a>
<a id="pitfall-nearest-needs-limit-ann-is-never-authoritative"></a>

### `NEAREST` needs `TOP`, and an index never decides a result

`TOP <k>` sets how many neighbours a query ranks, and `SKIP` and `LIMIT` page those rows. `SEARCH_LIST` is how widely an index searches, never a row count, and an index's candidates are always checked and ranked exactly, so a missing or failing index only makes a query slower ([how ANN results stay exact](#how-ann-results-stay-exact)). A partial index serves only its own `WHERE`, so use an unfiltered index, or `FILTER_FIELDS`, when queries filter on values that vary.

<a id="pitfall-vector-defaults-retain-the-declared-dimension"></a>

### A vector default keeps the declared dimension

A `VECTOR(<n>)` default is a `VECTOR[...]` literal of `<n>` components, and a scalar or a vector of another width fails with [`INVALID_VALUE`](errors.md#invalid_value). `ADD FIELD` with a default fills existing rows, while `SET DEFAULT` applies only to the fields later writes leave out of the documents and objects they build ([defaults](dml.md#defaults)).

## See also

- [Functions and operators](functions.md#vector-functions) — the distance functions among the others
- [Collections and fields](ddl.md) — declaring `VECTOR` fields
- [EXPLAIN](explain.md) — the `VectorTopK` stage
- [Configuration](../configuration.md#vector-index-cache) — the vector-index page cache
