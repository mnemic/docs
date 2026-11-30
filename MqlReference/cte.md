# WITH queries

Name a query with `WITH` and read it as a relation, or walk a hierarchy with `WITH RECURSIVE`.

A `WITH` query, a common table expression (CTE), is a named query that the main query reads as it reads a collection, so a long query reads in steps. The examples on this page run on the [sample database](sample-database.md):

```sql
WITH [Paid] AS (
  FROM [Shop].[Orders]
  WHERE [Status] >= 2
)
FROM [Paid] [p]
JOIN [Shop].[Customers] [c] ON [p].[CustomerId] = [c].[Id]
ORDER BY [p].[PlacedAt]
SELECT [c].[Name] AS [Name], [p].[PlacedAt] AS [PlacedAt];
```

Returns:

| Name | PlacedAt |
|---|---|
| 'Ada Lindqvist' | '2026-03-02T09:15:00Z' |
| 'Bruno Costa' | '2026-03-10T14:40:00Z' |
| 'Ada Lindqvist' | '2026-03-18T08:05:00Z' |

The recursive examples walk a tree of categories. This page's examples also need:

```sql
BEGIN MIGRATION 1;
CREATE COLLECTION [Shop].[Categories] WITH SCHEMA (
  [Id] INT32 PRIMARY KEY,
  [Name] STRING NOT NULL,
  [ParentId] INT32 NULLABLE REFERENCES [Shop].[Categories]
);
COMMIT MIGRATION;

INSERT INTO [Shop].[Categories] (
  ([Id]: 1, [Name]: 'All'),
  ([Id]: 2, [Name]: 'Electronics', [ParentId]: 1),
  ([Id]: 3, [Name]: 'Computer accessories', [ParentId]: 2),
  ([Id]: 4, [Name]: 'Audio', [ParentId]: 2),
  ([Id]: 5, [Name]: 'Home', [ParentId]: 1)
);
```

<a id="syntax-ctes"></a>
<a id="non-recursive-cte"></a>
<a id="multiple-ctes"></a>
<a id="cascading-ctes"></a>

## WITH

`WITH` defines one or more named queries before the main query.

```
WITH <name> AS (<query>) [, <name> AS (<query>) ...]
<query>
```

A definition may read the definitions before it, and the main query may join them with collections:

```sql
WITH [Paid] AS (FROM [Shop].[Orders] WHERE [Status] >= 2),
     [PaidLines] AS (
       FROM [Shop].[Lines] [l]
       JOIN [Paid] [p] ON [l].[OrderId] = [p].[Id]
       SELECT [l].[Sku] AS [Sku], [l].[Quantity] AS [Quantity]
     )
FROM [PaidLines]
GROUP BY [Sku]
ORDER BY [Sku]
SELECT [Sku], SUM([Quantity]) AS [Units];
```

Returns:

| Sku | Units |
|---|---|
| 'CMP-1101' | 1 |
| 'CMP-1102' | 3 |
| 'ELE-2001' | 1 |

<a id="aliases-in-the-main-query"></a>

Without an alias, the definition's name qualifies its fields, as an alias would:

```sql
WITH [Recent] AS (FROM [Shop].[Orders] WHERE [PlacedAt] > '2026-03-15T00:00:00Z')
FROM [Recent]
WHERE [Recent].[CustomerId] = 1
SELECT [Recent].[PlacedAt];
```

Returns:

| PlacedAt |
|---|
| '2026-03-18T08:05:00Z' |

### Rules

- A name is written in brackets, as `[Paid]`, and may not itself begin with `[`, which the `[Namespace].[Collection]` form keeps for collections.
- One `WITH` holds at most 9,362 definitions, the most the statement's 65,536 tokens hold. The views a statement reads, which expand into definitions beside the written ones, do not count, however long a chain of views is.
- The name qualifies fields in joins too, in `ON`, `WHERE`, `SELECT`, `ORDER BY`, `GROUP BY` and aggregates, whatever join order the planner chooses. It takes precedence over another relation's collection name, and an `OBJECT` field of the same name never captures it.
- With an alias, outside `ON` the definition's name still works as a collection's name does, naming its latest reference in the statement. Inside `ON` only the alias qualifies the reference, so `JOIN [D] [d2] ON [o].[Id] = [D].[Id]` fails with [`UNKNOWN_FIELD`](errors.md#unknown_field): write `[d2].[Id]` ([relation qualifiers](joins.md#join)).
- A definition no reference reads is never checked, so `WITH [c] AS (FROM [Shop].[Products] SELECT [Nope]) FROM [Shop].[Customers]` runs.
- A `WITH` result keeps no versions, so `AS OF`, `IN BETWEEN` and `LAST PER` on a reference to it fail with [`WRONG_OBJECT_TYPE`](errors.md#wrong_object_type), also in `EXPLAIN`: put the clause inside the definition. A main query that reads a temporal collection keeps its temporal clauses beside a `WITH`.

### Errors

| Code | When | Fix |
|---|---|---|
| [`UNKNOWN_FIELD`](errors.md#unknown_field) | A field the definition does not return, or a definition's name inside `ON` where the reference has an alias. | Return the field from the definition, or qualify with the alias. |
| [`WRONG_OBJECT_TYPE`](errors.md#wrong_object_type) | A temporal clause on a reference to a definition: `AS OF cannot be applied to a CTE reference. Place the temporal clause inside the CTE definition instead.` | Put the clause inside the definition. |
| [`LIMIT_EXCEEDED`](errors.md#limit_exceeded) | More than 9,362 definitions. | Split the statement. |

### Details

- A name has lexical scope. A nested `WITH` may hide a name for its own query, while a definition's body keeps reading the definitions visible where it was written.
- A `WITH` inside a definition's body sees the definitions around it, including that definition, so a recursive member's nested query reads its own definition through a nested `WITH`. Hiding a recursive definition never reuses its rows for the new one.
- The same scopes hold in joins, scalar subqueries, `APPLY` and `EXPLAIN`, and for a result read after its statement returns.
- Mistakes are reported in one order: each recursive definition's, in the order the `WITH` runs them, before the main query's, including a repeated output name in its `SELECT`, and a non-recursive definition's where a reference reads it, after the reading query's repeated output names. Execution, schema discovery and `EXPLAIN` report the same first mistake.
- So `WITH [c] AS (FROM [Shop].[Products] SELECT [Nope2]) FROM [Shop].[Categories] WHERE EXISTS (FROM [c]) AND [Nope1] = 1` reports `Nope2`, from every path.

<a id="recursive-cte"></a>

## WITH RECURSIVE

`WITH RECURSIVE` builds a result from a seed query and a member that joins back to the result, level by level, until a level finds no new row.

```
WITH RECURSIVE <name> AS (
  <seed query>
  UNION ALL
  <member query that joins <name>>
)
<query>
```

```sql
WITH RECURSIVE [Tree] AS (
  FROM [Shop].[Categories] WHERE [ParentId] = NULL
  UNION ALL
  FROM [Shop].[Categories] [c]
  JOIN [Tree] [t] ON [c].[ParentId] = [t].[Id]
)
FROM [Tree]
ORDER BY [Id]
SELECT [Id], [Name], [ParentId];
```

Returns:

| Id | Name | ParentId |
|---|---|---|
| 1 | 'All' | NULL |
| 2 | 'Electronics' | 1 |
| 3 | 'Computer accessories' | 2 |
| 4 | 'Audio' | 2 |
| 5 | 'Home' | 1 |

<a id="recursive-cte-with-a-depth-guard"></a>

The seed may compute a level, which the member counts on, and a `WHERE` on it bounds the walk:

```sql
WITH RECURSIVE [Tree] AS (
  FROM [Shop].[Categories] WHERE [ParentId] = NULL
  SELECT [Id], [Name], 0 AS [Depth]
  UNION ALL
  FROM [Shop].[Categories] [c]
  JOIN [Tree] [t] ON [c].[ParentId] = [t].[Id]
  WHERE [t].[Depth] < 1
  SELECT [c].[Id] AS [Id], [c].[Name] AS [Name], [t].[Depth] + 1 AS [Depth]
)
FROM [Tree]
ORDER BY [Depth], [Id]
SELECT [Id], [Name], [Depth];
```

Returns:

| Id | Name | Depth |
|---|---|---|
| 1 | 'All' | 0 |
| 2 | 'Electronics' | 1 |
| 5 | 'Home' | 1 |

To generate rows rather than walk stored ones, such as a calendar of days or a range of integers, use a [`SERIES`](series.md#series) source, which needs no recursion, no join and no depth limit.

### Rules

- The member must join the result's name, and may join other collections and definitions. A member without that join fails with [`INVALID_STATEMENT`](errors.md#invalid_statement), and a seed whose `SELECT` leaves out the field the join reads fails with [`UNKNOWN_FIELD`](errors.md#unknown_field), also in `EXPLAIN` and schema discovery.
- The member is a whole query at every level. Its `WHERE`, `SELECT`, computed and window items, `GROUP BY`, `HAVING`, `ORDER BY`, `SKIP` and `LIMIT` apply per level, so an `ORDER BY … LIMIT …` in the member picks that many rows at each level, not once over the result.
- The walk stops at 100 levels. A hierarchy that still has new rows past them fails with [`LIMIT_EXCEEDED`](errors.md#limit_exceeded), never returning part of the result: `Recursive CTE 'Tree' exceeded the maximum depth of 100 levels; at least 1 additional row(s) exist, so returning the accumulated prefix would be incomplete. Add a terminating predicate or shorten the hierarchy.`
- A row the walk has already reached ends its branch, compared by the join key with MQL's equality: text without regard to case, a `DECIMAL` without its scale, floating point by the total order and a `DATETIME` by its UTC instant. An empty `BYTES` key is a value, and only NULL ends a branch.
- The join keys meet the rules of any join: one equality domain, compatible numeric types, or a `STRING` and a number joined on the number's text, never an `OBJECT` or `ARRAY` key. They are checked before the walk, also over an empty seed and in `EXPLAIN`.
- Where the seed has a `SELECT`, every level's rows take the seed's columns, so the member must produce each of them. The member's plain items are columns named by their last part, as with `AS`: `SELECT [c].[Id], [c].[Name], [t].[Depth]` gives `Id`, `Name` and `Depth`, and two items with one last part fail with [`DUPLICATE_NAME`](errors.md#duplicate_name).

### Errors

| Code | When | Fix |
|---|---|---|
| [`INVALID_STATEMENT`](errors.md#invalid_statement) | The member does not join the result's name. | Join the member to the result, as `JOIN [Tree] [t] ON ...`. |
| [`UNKNOWN_FIELD`](errors.md#unknown_field) | The seed does not return the field the member's join reads. | Return the field from the seed. |
| [`TYPE_MISMATCH`](errors.md#type_mismatch) | A member's column has another type or layout than the seed's. | `CAST` the column, or return a field of the seed's type. |
| [`LIMIT_EXCEEDED`](errors.md#limit_exceeded) | The walk has new rows past 100 levels. | Bound the walk with a `WHERE` in the member, such as a depth the seed computes. |

```sql
-- fails with INVALID_STATEMENT
WITH RECURSIVE [Tree] AS (
  FROM [Shop].[Categories] WHERE [ParentId] = NULL
  UNION ALL
  FROM [Shop].[Categories] WHERE [ParentId] = 1
)
FROM [Tree]
SELECT [Id];
```

### Details

- A member's column must have the seed's whole layout, since every row is read through the seed's columns: scalar widths, vector dimensions, nested `OBJECT` and `ARRAY` shapes, enum and named-type identities, reference targets and pinned-reference layouts. Matching names are not enough, numeric widths never convert, so return a value of one layout on both sides.
- Nullability goes one way: a nullable seed column takes a member's non-null value. A member that reads the walk's rows returns its computed values and every joined relation's columns as nullable, and each value is checked against a non-null seed column, so an actual NULL fails the statement with [`TYPE_MISMATCH`](errors.md#type_mismatch) before any row is returned.
- A member's `AS` reference to a field gives that field's declaration ([direct references](queries.md#select-projection)), so it meets a seed that selects the field plainly, as the plain item does.
- A seed is an ordinary query. A seed that joins with only plain fields in its `SELECT`, or without one, returns the nested `outer` and `inner` columns ([joins](joins.md#join)), as does a member with an unqualified `SELECT *` over the walk's rows. Such a seed lacks the join key and fails with [`UNKNOWN_FIELD`](errors.md#unknown_field), such a member fails with [`TYPE_MISMATCH`](errors.md#type_mismatch), and both messages name the nested shape: name the columns with `AS`.
- A seed that keeps a polymorphic relation's subtypes, such as one without a `SELECT` over a polymorphic collection, gives the whole result that shape, and the member must share it: the discriminator, the subtype names and each subtype's fields, or the statement fails with [`TYPE_MISMATCH`](errors.md#type_mismatch).
- Only a member that reads the walk's keys alone keeps its rows' subtypes: one without a `SELECT`, or with `SELECT *`. A member that reads the walk's rows returns flat rows, the seed's columns when it has no `SELECT`.
- Such a seed keeps its subtype fields inside the rows' subtype data, not as columns, so the member's join cannot read one from the walk ([`UNKNOWN_FIELD`](errors.md#unknown_field)): select it in the seed instead.
- A seed `SELECT` that keeps no subtypes gives none. A member without a `SELECT` over a polymorphic collection then returns the seed's columns from its rows at every level, including a subtype's fields, NULL for a subtype without one, while a member with its own `SELECT` returns that projection's columns.
- These checks hold also over an empty seed or one whose join keys are all NULL, without running the member, and they are the checks every level's rows meet.
- A number in the walk keeps its stored type and exact value at every level, also when the walk spills to disk, so a `FLOAT32` `0.1` matches the `FLOAT64` `0.10000000149011612` that holds its exact value and not the `FLOAT64` `0.1`.

<a id="materialization"></a>

## How a WITH query runs

- A definition that is not recursive runs again at each reference, as a derived table would. A recursive definition runs once per statement, before the main query, and every reference reads that one result: the main `FROM`, a join from a collection, and a join of the result with itself.
- The main query's `WHERE`, `ORDER BY`, `SKIP`, `LIMIT` and `SELECT` apply to a definition's rows as to any source's.
- A recursive definition runs after every recursive definition its seed or member reads, directly or through others, and otherwise in the order written, so each reference sees a whole result.
- Recursive definitions that read each other run in the order written, and a reference to one written later reads only its seed's rows, so their result depends on that order.
- A statement reads one snapshot, which every engine takes by default ([What a server transaction gets](transactions.md#what-a-server-transaction-gets)), so the seed, every level and the main query read the same committed state. A commit after the seed starts cannot appear in a later level, and temporal versions resolve at that snapshot before valid-time filtering.
- A definition's columns and subtypes are fixed before the main query reads them, and a level's columns before the next level runs, also for a result read row by row. A definition that reads itself outside a recursive member's join, directly or through another definition, fails with [`INVALID_STATEMENT`](errors.md#invalid_statement), and a member whose columns differ from the seed's with [`TYPE_MISMATCH`](errors.md#type_mismatch), before any row is returned.
- A recursive walk's rows, the keys it has reached and its two latest levels share the statement's in-memory query state limit, 64 MiB by default ([limits](../configuration.md#limits-and-background-work)), and spill to disk past their shares. A spilled result is still read by every reference, reports its spilled bytes, and frees its disk space when the statement ends, fails, is cancelled or its result is closed.
- `EXPLAIN` shows the main query's operators apart from a definition's plan, and estimates the main query's rows through its paging and aggregation, never from a seed's estimate. A recursive walk's rows are unknown, and its seed and member show as children ([EXPLAIN](explain.md)).

<a id="correlated-predicates"></a>

## Correlated conditions

A definition may be either side of a correlated `EXISTS` or `NOT EXISTS`:

```sql
WITH [customers] AS (FROM [Shop].[Customers]),
     [orders] AS (FROM [Shop].[Orders])
FROM [customers] [c]
WHERE EXISTS (FROM [orders] WHERE [CustomerId] = [c].[Id] AND [Status] = 1)
SELECT [Name];
```

Returns:

| Name |
|---|
| 'Chen Wei' |

A result read row by row keeps its definitions and its recursive walk until it is read to the end or closed, and reading another result with the same definitions' names does not change them.

<a id="explaining-joins"></a>

## EXPLAIN over joins of WITH queries

A collection may join definitions that are derived, grouped, paged or recursive. `EXPLAIN` shows each definition's whole plan under its `CTE input:` row of a `DeferredJoin`, without running any definition to choose a join tree, and a recursive seed's count is never the definition's estimate ([EXPLAIN](explain.md)).

`EXPLAIN ANALYZE` shows the join tree the run chose under that row, each definition under the node that reads it with the rows it held. Where a run chose more than one tree over the same aliases, as in both branches of a set operation, the inputs stay unmeasured and their measurements, including each input's `JoinInput:` row, show as stage rows under the statement.

## Common mistakes

<a id="pitfall-set-op-equality-follows-the-engine-doctrine"></a>
<a id="pitfall-set-expressions-preserve-scope-and-precedence"></a>
<a id="pitfall-set-op-trailing-clauses-are-global-not-right-branch-local"></a>

### A set operation in a WITH query keeps its own rules

A definition or a main query that is a `UNION`, `INTERSECT` or `EXCEPT` follows [set operations](queries.md#set-operations): rows compare with the equality of `GROUP BY`, so `'Cafe'` and `'cafe'` are one row, `INTERSECT` binds more tightly than `UNION` and `EXCEPT`, and a trailing `ORDER BY`, `SKIP` and `LIMIT` apply to the combined rows, never to the last branch. Both branches, like a recursive walk's levels, read one snapshot, as every engine reads a statement by default ([what a server transaction gets](transactions.md#what-a-server-transaction-gets)).

<a id="pitfall-recursive-cte-member-frontier-joins-and-the-seed-schema"></a>

### A recursive member must return the seed's columns

Every level's rows take the seed's columns, so where the seed has a `SELECT`, the member returns each of its columns with the seed's layout, and its other clauses run per level ([WITH RECURSIVE](#recursive-cte)). The walk's join key compares values, not spellings: case variants, `DECIMAL` scale variants and `DATETIME` offsets that name one instant close the same branch, and an empty `BYTES` key is a key, never a NULL, also in an ordinary join on every plan.

<a id="pitfall-a-producers-plan-does-not-describe-its-cte-or-derived-consumer"></a>

### A definition's plan does not describe the query that reads it

`EXPLAIN` shows a definition as a child and the reading query's operators apart. A primary-key seek in the definition is no index on its result, and filtering, grouping, `HAVING`, `DISTINCT` and joins can make the reading query's estimate unknown, while a scalar aggregate still returns one row. A recursive walk's rows are not bounded by its seed's count.

<a id="pitfall-a-cte-join-plan-cannot-substitute-its-seed-collection-for-its-complete-input"></a>

### A join over a WITH query chooses its order after the definitions run

For a query that joins definitions or plain views, on either side, `EXPLAIN` keeps each one's whole plan under its input of a `DeferredJoin`, and a `RelationInput` row describes a collection without claiming how it is read. An equality join's estimate is unknown unless an input known to be empty empties it, and a `LEFT JOIN` on a collection's primary key keeps the estimate before it. The run may reorder the joins once the definitions' rows are known, and never forces the written order.

## See also

- [Queries](queries.md) — `FROM`, `JOIN` and set operations
- [Aggregation](aggregation.md) — grouping a definition's rows
- [Generated series](series.md) — generated rows without recursion
- [Recipes](examples.md#walk-a-tree) — walking a tree of categories
