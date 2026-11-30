# EXPLAIN

See how the planner runs a statement with `EXPLAIN`, and measure what each stage did with `EXPLAIN ANALYZE`.

Put `EXPLAIN` before a statement to see how the server would run it, without running it. On the [sample database](sample-database.md), a read of the orders placed since 10 March uses the index on `[PlacedAt]`:

```sql
EXPLAIN FROM [Shop].[Orders]
WHERE [PlacedAt] >= '2026-03-10T00:00:00Z'
SELECT [Id];
```

Returns:

| Operation | Strategy | Index | Direction | EarlyExit | FilterCount | Notes | EstimatedRows | Collection |
|---|---|---|---|---|---|---|---|---|
| 'Select' | 'SecondaryRange' | 'PlacedAt' | 'None' | FALSE | 1 | NULL | NULL | '[Shop].[Orders]' |

`SecondaryRange` is a range read of a secondary index, `Index` names the index's field, and `EstimatedRows` is NULL because no [`ANALYZE`](analyze.md) has given the planner statistics to estimate the range with.

## EXPLAIN

<a id="explain--query-plan-introspection"></a>
<a id="syntax-explain--explain-analyze"></a>
<a id="explain--explain-analyze"></a>

`EXPLAIN` returns the plan of the statement it prefixes, one row per plan node, without running the statement. The first row is the statement's root, and a nested plan, such as a join's tree or a lateral body, follows it as child rows.

```
EXPLAIN [ANALYZE] <statement>
EXPLAIN (<option> [, ...]) <statement>
```

An `<option>` is `ANALYZE` ([EXPLAIN ANALYZE](#explain-analyze)) or `FORMAT { TEXT | JSON }` ([FORMAT JSON](#format-json)). It explains a query, a `WITH` statement, a set operation and a write. A read of one document by its primary key is a point read, which stops at its document:

```sql
EXPLAIN FROM [Shop].[Products] WHERE [Sku] = 'CMP-1101';
```

Returns:

| Operation | Strategy | Index | Direction | EarlyExit | FilterCount | Notes | EstimatedRows | Collection |
|---|---|---|---|---|---|---|---|---|
| 'Select' | 'PkEquality' | 'Sku' | 'None' | TRUE | 1 | NULL | 1 | '[Shop].[Products]' |

A filter on a field no index covers reads the whole collection, and `Notes` suggests the index that would serve it:

```sql
EXPLAIN FROM [Shop].[Customers] WHERE [Country] = 'SE';
```

Returns:

| Operation | Strategy | Index | Direction | EarlyExit | FilterCount | Notes | EstimatedRows | Collection |
|---|---|---|---|---|---|---|---|---|
| 'Select' | 'FullScan' | NULL | 'None' | FALSE | 1 | 'WHERE [Country] has no index; CREATE INDEX ON [...] ([Country]) to enable SecondaryEquality.' | NULL | '[Shop].[Customers]' |

A join adds a row per node of the join tree the planner chose, below the statement's row:

```sql
EXPLAIN FROM [Shop].[Orders] [o]
JOIN [Shop].[Customers] [c] ON [o].[CustomerId] = [c].[Id]
SELECT [o].[Id] AS [Id], [c].[Name] AS [Name];
```

Returns:

| Operation | Strategy | Index | Direction | EarlyExit | FilterCount | Notes | EstimatedRows | Collection |
|---|---|---|---|---|---|---|---|---|
| 'Select' | 'FullScan' | NULL | 'None' | FALSE | 0 | 'Physical join tree: StreamingLeftDeep.' | 4 | '[Shop].[Orders]' |
| '  └─ JoinPlan:join:c+o' | 'StreamingLeftDeep' | NULL | '' | FALSE | 0 | 'NodeId=join:c+o; Aliases=o,c; Equality=o.CustomerId = c.Id' | NULL | NULL |
| '  └─   JoinPlan:join:o' | 'Scan' | NULL | '' | FALSE | 0 | 'NodeId=join:o; Aliases=o' | 4 | NULL |

The planner chose a left-deep tree: the `StreamingLeftDeep` node `JoinPlan:join:c+o` reads the orders as they come and joins the customers to them. A left-deep node lists only its outer input below it, here the `Scan` of `[o]`. The relation it joins, `[c]`, has no row of its own: the node's `Aliases` and `Equality` name it ([join plans](#join-plans)).

### Columns

| Column | Meaning |
|---|---|
| `Operation` | The root's label (`Select`, `Insert`, `Update`, `UnionAll`, `Intersect`, `Except`, `WithCte`, …), or `└─ <child>` on a child row, indented one level per depth. A join node is `JoinPlan:join:<sorted-aliases>`, and its sorted alias set names the node in a static and a measured plan. |
| `Strategy` | How the row reads or produces its rows ([strategies](#strategies)). |
| `Index` | The fields of the index the row reads, in the index's order, `Temporal` for `TemporalIndex` and `TemporalRange`, or NULL. |
| `Direction` | `Ascending` or `Descending` when the index order serves the `ORDER BY`, `None` otherwise, `Distance` on a `VectorTopK` ranking, and empty on a `JoinPlan:` node. |
| `EarlyExit` | `TRUE` when the read is bounded before it starts: a point seek, or an ordered scan that a `LIMIT` caps ([early exit](#early-exit)). |
| `FilterCount` | How many native `AND` conjuncts the `WHERE` has. An `OR` group is not a conjunct, so a `WHERE` of `OR` alone reports `0`. |
| `Notes` | Annotations, joined with `; ` ([notes](#notes)). |
| `EstimatedRows` | The rows the row is expected to produce, or NULL where no estimate holds ([estimates](#estimates)). |
| `Collection` | The stored collection the row's own access path reads, as `[Namespace].[Collection]` in the catalog's spelling, or NULL ([rules](#rules)). |

### Strategies

| Strategy | When |
|---|---|
| `PkEquality` | A primary-key point read. |
| `PkRange` | A primary-key range scan. |
| `TemporalIndex` | A declared-primary-key read at an instant of a temporal collection. |
| `TemporalRange` | A bounded scan of the overlapping retained versions of one declared primary key. |
| `SecondaryEquality` | A secondary-index seek of one key. |
| `SecondaryRange` | A secondary-index range scan. |
| `SecondaryInList` | One seek of a single-column secondary index per distinct member of an `IN` list, or of a same-field equality `OR`, read in page order with every row checked again. `Notes` names the seek count, and with fresh statistics `EstimatedRows` is the sum of the members' estimates. |
| `CompoundEquality` | A compound-index seek of a full key prefix. |
| `CompoundRange` | A compound-index scan of a prefix, or of a prefix and a trailing range. |
| `CompoundSkipScan` | Repeated compound-index searches across missing leading equality fields, priced from fresh statistics ([analysis](analyze.md)). |
| `CompoundArrayMembership` / `CompoundArrayIntersection` | One, or the intersection of several, typed component probes of a compound array index. Every predicate is checked again on the row. |
| `ArrayMembership` | An array-index equality, `IN`-list union or element-range scan, considered before scalar compound and equality candidates. |
| `BitmapAnd` | The cost-selected intersection of scalar equality, range or compound-prefix index reads. It may fall back to reading the collection before it returns a row. |
| `BitmapOr` | The union of indexed equality branches on different fields, followed by one fetch of the rows in page order. |
| `IndexOrderScan` | An ordered index scan that serves the `ORDER BY`. |
| `FullScan` | A read of the whole collection: no index applies, or the cost model prices the scan below every index path. |
| `HashAggregation` | `GROUP BY` or an aggregate over unordered input. |
| `StreamAggregation` | `GROUP BY` over an ordered scan or range that proves the whole grouping key. |
| `Concatenation` | `UNION ALL`, which streams the left branch and then the right. |
| `HashSetOperation` | `UNION`, `INTERSECT` or `EXCEPT`, which combine rows in sets or multisets that spill to disk when they grow. |
| `VirtualScan` | A read of a CTE's, plain view's or derived table's produced rows, or of a system collection's current state. A source read is its child. |
| `Series` | The rows of a `SERIES` source. `Notes` gives its form and text, and `EstimatedRows` its exact row count, or NULL when its bounds read an outer row. |
| `Filter` | `WHERE` or `HAVING` over produced rows. The surviving row count is unknown. |
| `Projection` | The `SELECT` aliases and expressions, with hidden sort keys, over produced rows before ordering and paging. Its input is its child. |
| `AggregateExpressions` | The grouping keys and aggregate arguments that are expressions, before aggregation and the final projection. Its input is an `Aggregate input` child. |
| `VectorTopK` | A `NEAREST` ranking by distance, which keeps at most `TOP n` rows. Its source is a `Vector input` child. |
| `Sort` | Ordering of produced rows before the final paging. |
| `Window` | Window functions over whole partitions of produced rows, before paging. |
| `Scan` | A leaf relation of the chosen join tree: each leaf of a bushy tree, and the `FROM` relation of a left-deep tree. |
| `StreamingLeftDeep` | A left-deep join node that reads its outer rows as they come and joins one more relation, the last of its `Aliases`, which has no row of its own. Its one child is its outer input. `EXPLAIN ANALYZE` adds the algorithm that ran ([join plans](#join-plans)). |
| `MaterializingBushyHashJoin` | A bushy join node that reads both child row sets and hash-joins them. |
| `DeferredJoin` | A join over a CTE, view, derived table, system collection or series, whose access and order are chosen when those inputs are read. Its inputs are its children. |
| `RelationInput` | A stored relation of a `DeferredJoin`, before the join filters it. It claims no scan or index. |
| `Materialized` | An `EXPLAIN ANALYZE` stage row `JoinInput:<alias>`, for an input that a deferred join read and kept, listed under the statement root when execution chose no single tree for its join. It carries the rows the input held. |
| `CrossApply` | A lateral join with inner semantics ([CROSS APPLY](joins.md#cross-apply)). |
| `OuterApply` | A lateral join with left-outer semantics ([CROSS APPLY](joins.md#cross-apply)). |
| `RecursiveExpansion` | The whole result of a recursive CTE. Its seed's estimate is no estimate of the whole result. |
| `RecursiveStep` | The recursive member, run against the rows each level adds. |
| `DeferredPredicate` | A write whose target rows depend on values or keys it must first resolve, so the plan names no index, row count or early exit ([writes](#writes)). |
| `Append` | An `INSERT` of a single row. |

A grouped aggregation's strategy follows the order its input proves. An `IndexOrderScan`, or an ordered `PkRange` or `SecondaryRange` over the whole grouping key, reports `StreamAggregation`, and every other input reports `HashAggregation`. The aggregation's row never reports `EarlyExit` as `TRUE`, since every filtered row counts before the groups are paged.

### Early exit

`EarlyExit` is `TRUE` for a primary-key or temporal point seek, and for an ordered scan that a positive `LIMIT` caps:

- A secondary range scan, or a scan that serves only the `ORDER BY`, is capped only on a `UNIQUE` index. A non-unique index reads the whole run of an equal key, which the final primary-key tie-break needs.
- A filter the scan does not consume, aggregation, an exact total count, also over an unfiltered scan, temporal visibility and a `SKIP + LIMIT` above 2,147,483,647 rule the cap out.
- A filter on the ordered key is work after the scan unless the scan consumes it or the index proves it. A range scan consumes its bounds, and an index proves `IS NOT NULL` for the keys it holds, but `!=` and `IN` remain filters before the final paging.
- Without the cap, an ordered scan with a positive `LIMIT`, outside aggregation and exact counts, still stops once `SKIP + LIMIT` of its rows pass every filter and it has read the run of equal keys that holds the last of them. Where that is depends on the data, so `EarlyExit` stays `FALSE`. A compound-index scan whose key extends past a non-unique `ORDER BY` reads its whole range.

### Estimates

`EstimatedRows` is the planner's estimate of the rows a row produces, and NULL where the evidence defends none:

- A primary-key or temporal point seek reports `1`, and `PK IS NULL` reports `0`, since a primary key is never NULL.
- A full or ordered scan without a `WHERE` reports a standard collection's document count. With a `WHERE` it reports the estimate of the surviving rows that fresh statistics give, and NULL without them, as an equality, range or compound index read does.
- A temporal collection's count includes every retained version, so its scans report NULL, and so does an `IN BETWEEN` full scan. Primary-key history uses `TemporalRange`, estimated from fresh statistics of the retained versions before the interval and other filters.
- A read at a transaction's snapshot, which every engine takes by default ([What a server transaction gets](transactions.md#what-a-server-transaction-gets)), reports NULL when a later commit changed the collection, because the current count is not the snapshot's. An auto-commit statement's own snapshot reads the current rows and keeps the count.
- A temporal collection's read inside an explicit transaction, which reads at the snapshot of its `BEGIN` by default on every engine ([What a server transaction gets](transactions.md#what-a-server-transaction-gets)), reads the whole collection to find each row's version at that snapshot, and reports NULL: the snapshot can hide later inserts and bring back rows and versions that later commits removed.
- When the cost model prefers a `FullScan` to an equality, range, compound or bitmap-union index path, the scan keeps the rejected path's estimate of the filtered rows.
- `BitmapAnd` multiplies the selectivities of its inputs as if they were independent and caps the estimate at its smallest input, so correlated fields can produce more or fewer rows. Its inputs read disjoint fields, a partial index's filter must follow from the query, and its child rows name each index. The rows it returns are checked again, and their page order does not serve an `ORDER BY`.
- `BitmapOr` sums the estimates of its branches, discounts repeated probes of one cached value, and caps the union at the collection's document count.
- `LIMIT N` caps a known estimate at N and leaves an unknown one NULL, as a `NEAREST` ranking's `TOP N` does, and `SKIP M` subtracts M, also after a set operation's branches are combined.
- An aggregation reports its distinct-group count: the compound distinct count of a matching compound index, or else the product of the columns' distinct counts. `SKIP` and `LIMIT` page groups as they page rows.
- A set operation combines its branches' estimates: `UNION ALL` sums them, `INTERSECT` takes the smaller and `EXCEPT` keeps the left.
- Range estimates read their bounds by the field's type, in the index's key order, before combining them. A compound prefix's estimate reads the leading equality's most common values, and a nonzero leading estimate narrowed by a nonzero trailing range rounds up to at least one row.

A join tree over stored relations estimates each node where the evidence defends it:

- A `Scan` reports its relation's document count, and NULL when its scan applies a `WHERE` predicate, when the relation is temporal, or when a commit after the statement's snapshot, which every engine reads at by default ([What a server transaction gets](transactions.md#what-a-server-transaction-gets)), changed the relation.
- A cross join multiplies its known inputs.
- An inner equality join scales its inputs by the selectivity that fresh `ANALYZE` statistics on the join keys give: the inner key's distinct count for a `StreamingLeftDeep` node, and both keys' for a `MaterializingBushyHashJoin` node.
- A `LEFT JOIN` whose `ON` reads the joined relation's primary key returns one row per outer row, matched or not, so it reports its outer estimate without statistics, also over a temporal relation, of which a join reads one version per key.
- An equality join without those statistics, any other outer join, a semi or anti join and every node above an unknown input report NULL. A known-empty input still empties an inner or cross join. Foreign keys do not inform the estimates.
- A key is estimated by its own path, so a nested key such as `Detail.Id` is never taken as unique because a root `Id` is the primary key.

[`ANALYZE`](analyze.md) counts every retained version of a temporal collection, past, current and future: its document count counts versions, and its primary key's distinct count counts documents.

### Notes

`Notes` carries these annotations, its numbers written with `.` as the decimal separator on every server:

- On a static join node, `NodeId`, the node's alias set and its equality edges. A measured node gives only the alias set and the edges, and its `Operation` names it.
- On a `FullScan`, the index that would serve the filter: `WHERE [X] has no index; CREATE INDEX ...`. It names only fields no index can seek on, so a field that leads a compound index, or an element path an array index covers, is not suggested.
- A `GROUP BY` label, and a grouped projection's expressions.
- Each set-operation branch's row count.
- A partial index the query matches: `PartialIndex: WHERE ...`.
- How the planner chose among index candidates: `Cost-ranked N candidates; picked chooser-selected path.` or `... picked most-selective path.`, or `Kept N candidates in written order; a candidate has no usable estimate.` when one has no estimate.
- A lateral body run per outer row: `Lateral apply; inner subquery on '[B]' re-evaluated per outer row`.
- How each correlated subquery runs ([correlated subqueries](queries.md#correlated-subqueries)): set-wise, as the `SEMI`, `ANTI` or count-comparison join it names, or once per outer row, with the reason the set-wise form was refused. A reason is a correlation key or membership column that is an OBJECT or ARRAY, an array element path or of an unrelated scalar type, or a scalar aggregate whose compared values cannot be shown to join. A key over either relation's metadata forms no set-wise join, so the note names only the per-row run.
- A correlated predicate that stays a filter after the set-wise rewrite.
- The extra work of reading a computed field.
- On a write's row, the triggers it fires.
- Under `EXPLAIN ANALYZE`, what the measured reads did ([measured notes](#measured-notes)).

### Rules

- `EXPLAIN` checks the statement as execution does, before it plans: a statement that execution refuses while binding it, `EXPLAIN` refuses with the same code, the first failing clause first ([how mistakes are reported](queries.md#how-mistakes-are-reported)).
- The plan is the plan of the statement as validated. `Index` names the index the statement runs with, never another that the predicates' order or the order the indexes were created in would suggest.
- Every engine reads a statement at a snapshot by default ([What a server transaction gets](transactions.md#what-a-server-transaction-gets)), and a plan is the same with or without one: a standard collection's read keeps its index access and resolves its candidates at the snapshot. A temporal collection's read inside an explicit transaction reports the `FullScan` that execution takes there to find each row's version at the transaction's snapshot, and its `Notes` say so. Outside a transaction, a temporal read keeps its point or index strategy.
- Field names match without regard to case, and a leading `Body.` is shorthand when the relation declares no `Body` field. The temporal point strategy matches only the declared primary key: with a key `[Key]`, `[Key]`, `[kEy]` and `Body.Key` give one plan, and a field named `[Id]` or `[DocumentId]` is never read as the key.
- A numeric operand whose conversion to the index's key would change its value is compared by a scan: the plan reports `FullScan`, a NULL `Index` and `EarlyExit` `FALSE`, on every index kind. A parameter's own type counts. A stored `FLOAT64` `0.1` equals a `FLOAT64` parameter `0.1` but not a `DECIMAL` `0.1`, so two parameters that print the same can match different rows and take different plans.
- A row names the stored collection its own access path reads in `Collection`: the root's, a CTE's, view's or derived table's own plan below its input, a set operation's branch and an index-intersection input. An index that `Index` names, or that `Notes` suggests, belongs to that collection.
- `Collection` is NULL on a row with no access path of its own: a reader of produced rows (`VirtualScan`, `Filter`, `Sort`, `Window`, `Projection`, `VectorTopK`, `AggregateExpressions`), a `JoinPlan:` node, a `DeferredJoin` and its `RelationInput`, a system or series input, a set operation's combination, a lateral apply and every measured stage row.
- A plan may leave out a join's or a lateral body's annotations where it cannot refine them, but never turns a corruption or an out-of-memory failure into a partial plan. A corruption fails the statement with its own code, as it would fail execution ([engine faults](errors.md#engine-faults)).

### Errors

| Code | When | Fix |
|---|---|---|
| [`AMBIGUOUS_FIELD`](errors.md#ambiguous_field) | A bare field name that more than one joined relation declares. | Qualify the field with its relation's alias. |
| [`UNKNOWN_FIELD`](errors.md#unknown_field) | A field the relation does not declare, in any clause, including a join's `ON` and an aggregate's argument, also when the inputs are empty. | Name a field the relation declares. |
| [`DUPLICATE_NAME`](errors.md#duplicate_name) | A `SELECT` that publishes one output name twice. | Give each item its own name with `AS`. |
| [`WRONG_OBJECT_TYPE`](errors.md#wrong_object_type) | `AS OF` or `IN BETWEEN` on a collection that is not temporal. | Read a temporal collection, or drop the clause. |
| [`INVALID_VALUE`](errors.md#invalid_value) | A `SKIP` or `LIMIT` value outside its domain. | Use the domains of [SKIP and LIMIT](queries.md#skip-and-limit). |
| [`GROUPING_ERROR`](errors.md#grouping_error) | `HAVING` without `GROUP BY` or an aggregate. | Group the rows, or filter them with `WHERE`. |
| [`SYNTAX_ERROR`](errors.md#syntax_error) | `FORMAT` names neither `TEXT` nor `JSON`. | Write `FORMAT TEXT` or `FORMAT JSON`. |

A join's `ON` keys are checked when the inputs are empty too:

```sql
-- fails with UNKNOWN_FIELD
EXPLAIN FROM [Shop].[Orders] [o]
JOIN [Shop].[Customers] [c] ON [o].[Nope] = [c].[Id];
```

### Details

#### Join plans

- A join tree over stored relations is the tree the planner chose, never the written `JOIN` order. Its `Scan` leaves, `StreamingLeftDeep` nodes and `MaterializingBushyHashJoin` nodes carry their aliases, their equality edges and an estimate where one holds ([estimates](#estimates)).
- The tree is listed from its root, each node's inputs one level below it. A `MaterializingBushyHashJoin` node lists both its inputs. A `StreamingLeftDeep` node lists only its outer input, so a left-deep tree's `FROM` scan is deepest and the relation each node joins has no row of its own: the node's `Aliases` and `Equality` name it.
- `EXPLAIN ANALYZE` lists the same tree, each node's measurement where its static row stands, naming the algorithm that ran: `StreamingLeftDeepHashJoin`, `StreamingLeftDeepIndexJoin` for a primary-key join that read the joined collection by key throughout, or `StreamingLeftDeepIndexJoinThenHashJoin` for one that switched part-way.
- The statement's row describes its `FROM` relation's access path over the `WHERE` conjuncts that read that relation alone, however they spell it: its alias, its collection name, its namespace-qualified name or no qualifier. A leaf under the relation's declared `Body` field reads that field's child, and an `OR` group counts only when none of its leaves reads a joined relation.
- A predicate the join evaluates over joined rows selects no access path and enters neither `Notes` nor `EstimatedRows`. `FilterCount` still counts every native `AND` conjunct of the `WHERE`.
- A join's `ON` keys are checked against the relations' declarations, with numeric keys of different types allowed, before any row is read and without running any function. An `APPLY`'s `ON` binds the joined pair's fields, parameters, functions and nested queries in the same way ([joins and APPLY](joins.md#keys)).

#### Joins over produced rows

- A join that reads a CTE, plain view, system collection or `SERIES` on either side, including its `FROM` relation, is a `DeferredJoin`: the engine chooses access and order once those inputs are read. Its children are its inputs in written order, each named by its alias: `Relation input:` for a stored relation, `CTE input:` for a CTE or plain view, `Derived input:` for a derived table, `System input:` for a system collection, `Series input:` for a series and `Dependent input` for an APPLY body.
- Each produced input's whole plan nests under it. A system input is a `VirtualScan` with an unknown row count, and a series input a `Series` with its exact row count.
- A `RelationInput` reports its relation's document count, or NULL when the relation is temporal or a commit after the statement's snapshot, which every engine reads at by default ([What a server transaction gets](transactions.md#what-a-server-transaction-gets)), changed it. Equality and dependent joins have unknown estimates, except that a known-empty input empties an inner or cross join, a `LEFT JOIN` on a stored relation's primary key keeps the estimate before it, and an all-`CROSS` join multiplies its inputs' estimates, saturating on overflow.
- `EXPLAIN ANALYZE` nests the tree execution chose under the `DeferredJoin`, as an ordinary join's tree nests under its root. Each input execution read and kept stands under the deepest node whose aliases include its own, with the rows it held and the time reading it took. A stored relation has no input row there: the node that reads it measures that read.
- `EXPLAIN ANALYZE` nests a tree only where execution chose exactly one tree over the join's aliases, since a node is named by its aliases. It can choose several, as for a join in a body run once per outer row, or for joins over the same aliases in both branches of a set operation. Such a join keeps its static inputs, unmeasured, and the measurements stay stage rows under the statement root: each measured `JoinPlan:` node, and each input it read as a `JoinInput:<alias>` row of strategy `Materialized`.

#### Joins composed in written order

- A join over a derived or series `FROM` relation, or one that a window or another consumer reads row by row, composes its relations one edge at a time in written order. It runs the left-deep tree of that order, and `EXPLAIN ANALYZE` lists it so: each edge's tree stands in place of the next edge's scan of the rows joined so far, and every node names the relations it holds and the keys its `ON` wrote.
- Under `EXPLAIN ANALYZE`, the tree's row of the `FROM` relation measures its read. A stored relation is read through the `WHERE` conjuncts that compare only its declared top-level scalar columns with literals, parameters or lists of them, under `AND` or `OR`, however the columns are spelled. A polymorphic relation, and one read `IN BETWEEN`, is read through none. Its `Scan` reports the relation's row count as `RowsIn`, the rows read as `RowsProduced`, and the time the read took.
- A produced `FROM` relation is measured on its input, with the rows it held and the time reading it took.
- The `Scan` of a stored relation estimates NULL when those conjuncts restrict it, and otherwise reports what a join tree's unrestricted `Scan` reports ([estimates](#estimates)). Each join estimates over the node below it.
- Any other conjunct that reads only the `FROM` relation, such as one over a nested path, a computed column, row metadata or an array `MATCH`, filters the joined rows and restricts no read. A composition that only such a conjunct restricts estimates its `Scan` over the whole relation, where an ordinary join's `FROM` scan that reads the conjunct estimates NULL.
- An ordinary join's `FROM` scan reads an `OR` other than equalities of one column only as a whole, and evaluates it after joining when a leaf of it reads a joined relation, so the scan reads the whole relation. A composition reads those comparisons, so its `Scan` estimates NULL.
- `LAST PER` reads its `FROM` relation through the conjuncts its bucket walk samples ([temporal downsampling](temporal.md#last-per-temporal-downsampling)).

#### Produced rows

- A CTE, plain view or derived table is a plan boundary. The plan of the query that produces its rows stays a child row, so an index that query reads never shows as an index on the rows it produces.
- `VirtualScan`, `Filter`, `Sort` and `Window` describe work on produced rows, an aggregation of them is `HashAggregation`, and a join of them is a `DeferredJoin`. Their rows report a NULL `Index`, `Direction` `None` and `EarlyExit` `FALSE`, and a seek or early stop that the producing query proves stays on that query's row.
- A `Filter` row counts its predicate's leaves. Filtering, grouping, `DISTINCT`, `HAVING` and joins leave the row count unknown without evidence. A scalar aggregation returns one row before `HAVING`, also over no rows. Sorting and windows keep the count, and `SKIP` and `LIMIT` adjust a known estimate with the current parameter values.
- A system collection is a `VirtualScan` with an unknown row count. Static `EXPLAIN` reads its schema without reading its rows, and `EXPLAIN ANALYZE` reads it as execution does. Both refuse `AS OF` and `IN BETWEEN` on it with [`WRONG_OBJECT_TYPE`](errors.md#wrong_object_type), and both explain an `APPLY` over it.
- A view in a read expands as execution expands it, through views it reads, with the definitions the statement sees, including a migration's own changes. A view's full name never matches a CTE of the same name.
- A recursive CTE is a `RecursiveExpansion` with a seed child and a `RecursiveStep` for the member. A `Recursive member level` child describes one level: its reference to the CTE is a `VirtualScan` of the rows the previous level added, and a member that reads only their keys reads them through an `IN` over that reference, noted as the key membership each level adds. Static `EXPLAIN` never runs the seed or the member to count rows.
- `ORDER BY` of a computed `SELECT` alias is a `Projection` followed by a `Sort` over the unpaged source plan. Other sort keys are kept in hidden columns that the result leaves out.
- A grouped `SELECT DISTINCT` is a `Distinct` row of strategy `HashAggregation` with a `Projection input` child that holds the aggregate plan. Its estimate is unknown, since different groups can project the same values.
- A grouped projection's expressions are a note on the aggregate's row, and a scalar or correlated `HAVING` is a stage after the aggregation and before paging.

#### Computed fields and subqueries

- A plan over computed fields reports the storage read before the computed values are added, including the index seeks that filters on stored fields push down. A predicate on a virtual computed field stays above that read, and estimates after it are unknown. A stored computed field takes the access paths of any stored field.
- Static `EXPLAIN` runs no nested query. A comparison with an uncorrelated scalar subquery's value, or with an uncorrelated `IN` query's members, shows in the filter alone, and a `WHERE` that holds only such comparisons reads with no native filter. Execution runs those queries first, so it can filter and seek by them.
- An `IN` query over an array element keeps its `ArrayMembership` access.
- An outer reference in a correlated subquery or a lateral body binds by its declared type, so an outer key of another numeric type, or text, against a numeric inner field binds as it runs, at every depth. A failure that the rows decide, such as a scalar subquery that returns two rows ([`CARDINALITY_VIOLATION`](errors.md#cardinality_violation)), happens only when the statement runs.

#### Writes

- `EXPLAIN` of an `UPDATE`, `REPLACE`, `DELETE`, `SEAL`, `UNSEAL` or `CANCEL VERSION` binds a scalar, negated or subquery predicate, one that reads a virtual computed field, and the plain views and outer fields it reads, without evaluating it.
- Such a write's target rows depend on values or keys it resolves first, so its root reports `DeferredPredicate`, a NULL `Index` and `EstimatedRows`, `Direction` `None`, `EarlyExit` `FALSE` and `FilterCount` `0`. It does not mean the write matches no row. A write with only native predicates keeps its access plan.
- `EXPLAIN ANALYZE` of a write makes the write, reports the rows it changed, and keeps the static root.

## EXPLAIN ANALYZE

`EXPLAIN ANALYZE` runs the statement, reads its whole result, and adds what each stage measured to the plan. It works on queries, writes, `WITH` statements and set operations, and it makes the write it explains.

```sql
EXPLAIN ANALYZE FROM [Shop].[Customers] WHERE [Country] = 'SE';
```

Returns:

| Operation | Strategy | Index | Direction | EarlyExit | FilterCount | Notes | EstimatedRows | Collection | Measured | RowsProduced | RowsIn | ElapsedMicros | StreamingMode | SpilledBytes | AdmissionDecisions | RadixDepth | PartitionCount |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| 'Select' | 'FullScan' | NULL | 'None' | FALSE | 1 | 'WHERE [Country] has no index; CREATE INDEX ON [...] ([Country]) to enable SecondaryEquality.' | NULL | '[Shop].[Customers]' | TRUE | 2 | 0 | <n> | 'Buffered' | 0 | 'reserved=<n>/max=<n> warn=<n>%/spill=<n>%/reject=<n>% crossings=<n>' | 0 | 0 |

### Measured columns

`EXPLAIN ANALYZE` adds `Measured` and eight measured columns to the plan's columns:

| Column | Meaning |
|---|---|
| `Measured` | `TRUE` on the statement's summary row, every stage row, every node of a join tree that ran and every input it read. `FALSE` on a row that ran no stage of its own, which keeps its place with zeros in the other eight: a produced relation's plan below its measured input (a CTE's, view's or derived table's `Virtual input`), a set operation's branches and a lateral body's plan. Read `Measured`, never a zero, to tell a measurement from a placeholder. |
| `RowsProduced` | The rows the stage produced. |
| `RowsIn` | The input rows the stage read, and `0` on the summary row and where `Measured` is `FALSE`. |
| `ElapsedMicros` | The time the stage took, in microseconds. |
| `StreamingMode` | How the root result is delivered: `Streaming` or `Buffered`, and `n/a` on child rows. |
| `SpilledBytes` | The bytes written to disk, across every operator of the statement, once its state passed the 64 MiB a statement keeps in memory ([limits](../configuration.md#limits-and-background-work)). `0` means everything fit in memory. |
| `AdmissionDecisions` | The state of the server's query-admission budget during the statement ([`MNEMIC_ADMISSION_MAX_BYTES`](../configuration.md#memory-settings)), as `reserved=<n>/max=<n> warn=<n>%/spill=<n>%/reject=<n>% crossings=<n>`. NULL on an embedded engine without admission control, and on stage rows. |
| `RadixDepth` | The deepest level of radix partitioning a stage used, and `0` when none did. The summary row takes the deepest. |
| `PartitionCount` | How many top-level spill partitions held rows. The summary row sums its stages' counts. |

- `ElapsedMicros` and the row counters are non-negative `INT64` values that stop at the `INT64` maximum.
- `SpilledBytes` counts every byte written, including those of spill files already released, such as the membership sets of `IN (<query>)`.
- `crossings` counts the times the reserved bytes rose past the warn, spill or reject threshold during the statement, so statements that run at the same time add to it. An embedded host's own admission control reports `reserved=<n>/max=<n> crossings=<n>`.
- The stage rows are the analyzed statement's own: no other statement adds to them, also one that runs at the same time.
- When a stage ran in parallel, the summary row's `Notes` include `Parallel: N workers, rows/worker total=T min=L max=H [c0,c1,...].`, counting the workers that ran. Allowing parallelism with `OPTION (MAXDOP n)` adds no note to a plan that stays serial ([statement options](cancellation.md#option---per-statement-options)).
- A join's tree is listed as it ran ([join plans](#join-plans)). A left-deep tree's `FROM` scan is measured as a bushy leaf is, and each node is estimated by the static rule over the inputs it read, where an input it read and kept, such as a CTE, has an exact count.

### Measured notes

- `Notes` count the work of the index reads' internal filters and caches, such as `BloomPositives` and `EytzCacheHits`.
- When a commit after the statement's snapshot, which every engine reads at by default ([What a server transaction gets](transactions.md#what-a-server-transaction-gets)), changed what the read found, `EXPLAIN ANALYZE` adds a note such as `Snapshot reconciled 2 retained index entries.`, which counts the older index entries the read also took so that it returned the rows as they stood at its snapshot.

## FORMAT JSON

<a id="format-json--structured-plan-output"></a>

`FORMAT JSON` returns the plan as one `Plan` column that holds a JSON document, for tools that draw or compare plans:

```sql
EXPLAIN (FORMAT JSON) FROM [Shop].[Orders]
WHERE [PlacedAt] >= '2026-03-10T00:00:00Z'
SELECT [Id];
```

It returns one row, whose `Plan` holds:

```json
[
  {
    "Operation": "Select",
    "Strategy": "SecondaryRange",
    "Index": "PlacedAt",
    "Direction": "None",
    "EarlyExit": false,
    "FilterCount": 1,
    "Notes": null,
    "EstimatedRows": null,
    "Collection": "[Shop].[Orders]"
  }
]
```

The options combine in one list, and `FORMAT TEXT` is the default:

```sql
EXPLAIN (ANALYZE, FORMAT JSON) FROM [Shop].[Orders];
EXPLAIN (FORMAT TEXT) FROM [Shop].[Orders];
```

### Rules

- The document is a one-element array whose object is the root row, with the columns as fields, and under `ANALYZE` the measured columns too.
- Every row nests in the `Plans` array of the row it feeds: the root's stages and inner plans, a consumer's input, a producing query's plan under its input, a set operation's branches and a join tree's nodes. The table indents each child row two spaces per level after its `└─ `, so both forms describe one tree, and a JSON `Operation` carries neither the prefix nor the indent.
- Typed columns keep their JSON types: `EarlyExit` and `Measured` are booleans, `EstimatedRows` a number, and a row without a `Collection` carries `null`.
- `EXPLAIN`, `EXPLAIN ANALYZE` and `FORMAT TEXT` return the table, and only `FORMAT JSON` returns the document. Any other `FORMAT` fails with [`SYNTAX_ERROR`](errors.md#syntax_error).

## Common mistakes

<a id="detailed-syntax-and-execution"></a>
<a id="usage-pitfalls"></a>

<a id="pitfall-explain-does-not-execute-a-write-predicate-to-predict-its-result"></a>

### EXPLAIN does not execute a write predicate to predict its result

`DeferredPredicate` on a write's plan does not mean the write matches no row: `EXPLAIN` binds the predicate without running it, and `EXPLAIN ANALYZE` makes the write ([writes](#writes)).

<a id="pitfall-explain-checks-join-predicates-even-when-inputs-are-empty"></a>

### EXPLAIN checks join predicates even when inputs are empty

An unknown `ON` key fails `EXPLAIN` with [`UNKNOWN_FIELD`](errors.md#unknown_field), and an incompatible one with [`TYPE_MISMATCH`](errors.md#type_mismatch), over empty collections too, whatever the `SELECT` list names ([join plans](#join-plans)).

## See also

- [Planner statistics](analyze.md) — `ANALYZE` and the estimates a plan shows
- [Indexes](indexes.md) — the access paths a plan chooses between
- [Joins and APPLY](joins.md) — the joins a join plan orders
- [Queries](queries.md) — the statements a plan describes
