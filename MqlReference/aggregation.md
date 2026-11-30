# Aggregation

Summarize rows into groups with `GROUP BY`, compute one value per group with an aggregate, and keep the groups you want with `HAVING`.

`GROUP BY` returns one row per distinct value of its keys, and each aggregate in the `SELECT` list computes its value over the group's rows. The examples on this page run on the [sample database](sample-database.md):

```sql
FROM [Shop].[Lines]
GROUP BY [Sku]
ORDER BY [Sku]
SELECT [Sku], COUNT(*) AS [Lines], SUM([Quantity]) AS [Units],
       SUM([Quantity] * [UnitPrice]) AS [Revenue];
```

Returns:

| Sku | Lines | Units | Revenue |
|---|---|---|---|
| 'CMP-1101' | 2 | 2 | 2980 |
| 'CMP-1102' | 2 | 3 | 2070 |
| 'ELE-2001' | 2 | 2 | 4980 |

<a id="syntax-group-by--having--aggregates"></a>

## GROUP BY

`GROUP BY` groups the rows that `WHERE` keeps by the values of one or more keys.

```
FROM <source> [WHERE <condition>]
GROUP BY <key> [, <key> ...]
[HAVING <condition>]
[ORDER BY <column> [ASC | DESC] [, ...]] [SKIP <n>] [LIMIT <n>]
[SELECT [DISTINCT] <key or aggregate> [AS <name>] [, ...]]
```

A key may be a field, a nested path or an expression, and `SELECT` repeats an expression key as it is written:

```sql
FROM [Shop].[Customers]
GROUP BY EXTRACT('year', [Since])
ORDER BY [Year]
SELECT EXTRACT('year', [Since]) AS [Year], COUNT(*) AS [Customers];
```

Returns:

| Year | Customers |
|---|---|
| 2024 | 1 |
| 2025 | 2 |

Without `GROUP BY`, aggregates compute one row over the whole input, also when it is empty:

```sql
FROM [Shop].[Products]
SELECT COUNT(*) AS [Products], SUM([Stock]) AS [Units];
```

Returns:

| Products | Units |
|---|---|
| 4 | 87 |

`GROUP BY SUBTYPE` groups a polymorphic collection by subtype, and the key's column is `_type` ([querying by subtype](polymorphism.md#querying-by-subtype)):

```sql
FROM [Shop].[Payments]
GROUP BY SUBTYPE
ORDER BY [_type]
SELECT [_type] AS [Kind], COUNT(*) AS [Payments], SUM([Amount]) AS [Total];
```

Returns:

| Kind | Payments | Total |
|---|---|---|
| 'card' | 2 | 4560 |
| 'invoice' | 1 | 1490 |

<a id="group-by-rule"></a>

### Rules

- Every `SELECT` item that is not an aggregate must be a grouping key, as in SQL. `GROUP BY [Country] SELECT [Country], [Name]` fails with [`GROUPING_ERROR`](errors.md#grouping_error): add `[Name]` to the keys, or aggregate it.
- Without `SELECT`, a grouped query returns its keys alone, and so does a lone wildcard without modifiers, qualified or not (`SELECT *`, `SELECT [l].*`).
- A nested or qualified key's column is named by the key's last part, so `GROUP BY [Dimensions].[Width]` returns the column `Width`. Give two keys with one last part distinct names with `AS`, as in `GROUP BY [o].[Id], [c].[Id] SELECT [o].[Id] AS [Order], [c].[Id] AS [Customer]` over orders joined to their customers.
- A key that is an expression, which an omitted `SELECT` or a lone wildcard returns, is named `Group<n>` by its position, so `GROUP BY [OrderId], [Quantity] % 2` returns `OrderId` and `Group2`.
- Only the columns a query returns must have names that differ, without regard to case, so `GROUP BY [Amount] SELECT SUM([Amount]) AS [Amount]` is valid.
- `SUBTYPE AS [Kind]` fails with [`SYNTAX_ERROR`](errors.md#syntax_error): rename the key with `[_type] AS [Kind]`.
- A key reads one value per row, so an array element path is no key: `GROUP BY [Tags][]` fails with [`FEATURE_NOT_SUPPORTED`](errors.md#feature_not_supported). Group by the whole array, or count matching elements with a compared `LENGTH([Tags][] = 'x') > 0` ([element paths read no single value](queries.md#array-element-paths-read-no-single-value)).
- A query has at most 64 aggregates, and a `GROUP BY` at most 64 keys.

<a id="grouping-equality-and-string-case-insensitivity"></a>

### Which rows share a group

Groups, `DISTINCT` and `COUNT(DISTINCT …)` compare values by the equality of set operations, joins and window partitions:

- Text compares without regard to case, so `'Cafe'`, `'CAFE'` and `'cafe'` form one group, which `WHERE`'s `=`, `ORDER BY` and indexes also read as one value.
- Numbers compare by their exact values, so the `DECIMAL`s `1.0` and `1.00` form one group. A `DATETIME` compares by its UTC instant.
- All NaNs form one group, and `-0` and `+0` are one value, also inside a `VECTOR`'s components.
- NULL forms a group of its own, apart from a present empty value. An empty `OBJECT` `()` stays apart from NULL, also when grouping spills to disk, and a NULL parent or a missing subtype field joins the NULL group.
- A whole `ARRAY` compares by its complete value, so a pinned array's element revisions take part. An empty array is a value. A grouped array keeps its element and reference schema, also for an empty or all-NULL input.
- `COUNT(DISTINCT …)` of a scalar pinned reference counts identifiers, so revisions of one identifier count once. A present empty `STRING` or `BYTES` identifier is a value, and NULL is left out.

A group returns one of its own values as its key, such as the first `'Cafe'` the scan reads. Since an unordered aggregate reads its input in no fixed order, which spelling a group returns may differ between plans, while it is always a value of the input.

### Errors

| Code | When | Fix |
|---|---|---|
| [`GROUPING_ERROR`](errors.md#grouping_error) | A `SELECT` item, `HAVING` field or ordering key is a field the source declares that is neither a key nor an aggregate. | Add it to `GROUP BY`, or aggregate it. |
| [`UNKNOWN_FIELD`](errors.md#unknown_field) | A name the source does not declare. | Name a field of the source, or an aggregate's alias. |
| [`FEATURE_NOT_SUPPORTED`](errors.md#feature_not_supported) | A key, an aggregate's argument or an aggregate's `ORDER BY` key is an array element path. | Use the whole array, a compared `LENGTH(...)` or a `FILTER`. |
| [`DUPLICATE_NAME`](errors.md#duplicate_name) | Two returned columns have one name. | Name them apart with `AS`. |
| [`LIMIT_EXCEEDED`](errors.md#limit_exceeded) | More than 64 aggregates, or more than 64 keys. | Split the query. |

```sql
-- fails with GROUPING_ERROR
FROM [Shop].[Customers]
GROUP BY [Country]
SELECT [Country], [Name];
```

<a id="projecting-grouped-results"></a>

## Grouped SELECT items

A grouped `SELECT` returns the columns it selects, and its expressions read the keys and the aggregates' aliases after `HAVING`. Declare an aggregate as an item of its own to use its value:

```sql
FROM [Shop].[Lines]
GROUP BY [OrderId]
HAVING [Total] > 2000
ORDER BY [Total] DESC
SELECT [OrderId], SUM([Quantity] * [UnitPrice]) AS [Total], [Total] * 2 AS [Doubled];
```

Returns:

| OrderId | Total | Doubled |
|---|---|---|
| '10000000-0000-4000-8000-000000000004' | 3980 | 7960 |
| '10000000-0000-4000-8000-000000000001' | 3870 | 7740 |

### Rules

- Expressions read keys and aggregate aliases, including through scalar subqueries and window functions, and never an ungrouped field. Sibling computed items run in the order their dependencies need.
- A key stays readable by expressions and the ordering when the `SELECT` does not return it. Without `DISTINCT`, `ORDER BY` may also sort by an unselected key or aggregate.
- An aggregate's alias takes precedence over a field of the same name. Qualify the source key to read it, as in `FROM [Shop].[Payments] [p] GROUP BY [p].[Amount] SELECT [p].[Amount] AS [Key], SUM([p].[Amount]) AS [Amount]`.
- An aggregate's argument, its `FILTER` and `WHERE` read the source rows, and an unqualified name two sources declare is ambiguous there.
- A scalar aggregate's `SELECT` may also hold constant expressions and expressions over aggregates, also over an empty input.
- A key's value keeps the children its declaration declares, read through the key's path or its column (`[Geo].[Lat]` after `GROUP BY [Address].[Geo]`), and an aggregate's `OBJECT` result keeps its children: after `MIN([r].[Detail]) AS [Body]`, `[Body].[Code]` reads the result's child.
- A computed alias is an output name, which `HAVING` does not read.
- Which name each clause reads, over a join and beside a wildcard, is in [Names in grouped clauses](#names-in-grouped-clauses).

## HAVING

`HAVING` keeps the groups its condition holds for, after the aggregates are computed. It names a key or an aggregate's alias, never an aggregate call.

```
FROM <source> [WHERE <condition>] [GROUP BY <key> [, ...]]
HAVING <condition>
[ORDER BY <column> [ASC | DESC] [, ...]] [SKIP <n>] [LIMIT <n>]
SELECT <key or aggregate> [AS <name>] [, ...]
```

```sql
FROM [Shop].[Lines]
GROUP BY [Sku]
HAVING [Units] > 2
SELECT [Sku], SUM([Quantity]) AS [Units];
```

Returns:

| Sku | Units |
|---|---|
| 'CMP-1102' | 3 |

A condition may compare with a subquery, which runs once for each group. These SKUs earned more than the dearest product costs:

```sql
FROM [Shop].[Lines]
GROUP BY [Sku]
HAVING [Revenue] > (FROM [Shop].[Products] SELECT MAX([Price]) AS [Top])
ORDER BY [Sku]
SELECT [Sku], SUM([Quantity] * [UnitPrice]) AS [Revenue];
```

Returns:

| Sku | Revenue |
|---|---|
| 'CMP-1101' | 2980 |
| 'ELE-2001' | 4980 |

### Rules

- `HAVING` takes every operator of `WHERE`, including `LIKE`, `IN`, `BETWEEN`, `AND` and `OR` across keys and aggregates ([WHERE operators](queries.md#where-operators)).
- `EXISTS`, `IN (<query>)` and scalar subqueries work too, evaluated per group, as in the second example.
- `HAVING` without `GROUP BY` needs an aggregate in the `SELECT`, over a collection, a `WITH` query, a computed result or a `[Mnemic]` system collection.
- A bound parameter is checked against the type of the column `HAVING` reads: `HAVING [Min_Price] = @price` checks `@price` against `MIN([Price]) AS [Min_Price]`, even where the source declares another `Min_Price`, also on a cached plan.
- An undeclared field fails with [`UNKNOWN_FIELD`](errors.md#unknown_field), and a field `GROUP BY` leaves out with [`GROUPING_ERROR`](errors.md#grouping_error), also over an empty input and when the condition compares with NULL, as in `EXPLAIN`.

### Errors

| Code | When | Fix |
|---|---|---|
| [`SYNTAX_ERROR`](errors.md#syntax_error) | `HAVING` calls an aggregate, as in `HAVING SUM([Quantity]) > 2`. | Name the aggregate's alias: `SELECT SUM([Quantity]) AS [Units]` and `HAVING [Units] > 2`. |
| [`GROUPING_ERROR`](errors.md#grouping_error) | `HAVING` names a field that is no key, or the query has neither `GROUP BY` nor an aggregate: `HAVING requires a GROUP BY clause or at least one aggregate in SELECT.` | Add the field to `GROUP BY`, or aggregate it in the `SELECT`. |

<a id="supported-aggregates"></a>

## Aggregate functions

| Aggregate | Computes | Returns |
|---|---|---|
| `COUNT(*)` | The group's rows. | `INT64` |
| `COUNT(<value>)` | The rows whose value is not NULL. | `INT64` |
| `COUNT(DISTINCT <value>)` | The distinct values that are not NULL. | `INT64` |
| `SUM(<number>)` | The sum. | `INT64` for integers, `FLOAT64` for `FLOAT32` and `FLOAT64`, `DECIMAL` for `DECIMAL` |
| `AVG(<number>)` | The mean. | `FLOAT64`, or `DECIMAL` for `DECIMAL` |
| `MIN(<value>)`, `MAX(<value>)` | The least or greatest value. | The value's type |
| `COLLECT_ARRAY(<value> [ORDER BY ...])` | The values, as an array. | An `ARRAY` of the value's type |
| `JOIN_STRING(<value>, <separator> [ORDER BY ...])` | The values as text, joined by the separator. | `STRING` |

```sql
FROM [Shop].[Customers]
GROUP BY [Country]
ORDER BY [Country]
SELECT [Country], COUNT(*) AS [Customers], COUNT([Email]) AS [WithEmail],
       MIN([Since]) AS [First], JOIN_STRING([Name], ', ' ORDER BY [Name]) AS [Names];
```

Returns:

| Country | Customers | WithEmail | First | Names |
|---|---|---|---|---|
| 'PT' | 1 | 1 | '2025-01-09' | 'Bruno Costa' |
| 'SE' | 2 | 1 | '2024-03-14' | 'Ada Lindqvist, Chen Wei' |

[Functions and operators](functions.md#aggregate-functions) shows an example of each.

### Rules

- `COUNT(*)` counts every row, and every other aggregate skips NULL inputs. `SUM`, `AVG`, `MIN`, `MAX`, `COLLECT_ARRAY` and `JOIN_STRING` return NULL for a group with no input that is not NULL.
- An aggregate's argument is any scalar expression over the source, such as `SUM([Quantity] * [UnitPrice])` or `COUNT(DISTINCT LOWER([Name]))`. It reads the source's fields, never a `SELECT` alias, and holds no aggregate and no window function.
- `SUM` and `AVG` take a number. A known non-numeric input fails with [`TYPE_MISMATCH`](errors.md#type_mismatch), also over an empty input, when every value is NULL, when `FILTER` excludes every row and in `EXPLAIN`. `CAST` the input where a conversion is meant.
- A NULL literal or NULL parameter alone is a `STRING` input, so `SUM(NULL)` fails with [`TYPE_MISMATCH`](errors.md#type_mismatch): write `SUM(CAST(NULL AS INT64))` for a NULL numeric sum. A bound numeric parameter keeps its type.
- `JOIN_STRING`'s separator is a `STRING` literal or parameter, read once per statement, never a field.

<a id="default-aliases"></a>

### Default names

An aggregate without `AS` is named by its function and its field:

```sql
FROM [Shop].[Lines]
SELECT COUNT(*), SUM([Quantity]), MAX([UnitPrice]), COUNT(DISTINCT [Sku]), SUM([Quantity] * 2);
```

Returns:

| Count | Sum_Quantity | Max_UnitPrice | CountDistinct_Sku | Sum_ |
|---|---|---|---|---|
| 6 | 7 | 2490 | 3 | 14 |

- `COUNT(*)` and `COUNT(<field>)` are named `Count`, and `COUNT(DISTINCT [Sku])` `CountDistinct_Sku`. Every other aggregate is named `<Function>_<field>`, such as `Sum_Quantity`.
- A nested or qualified field contributes its last part, so `MAX([p].[Dimensions].[Width])` is named `Max_Width`.
- An expression argument contributes nothing, so `SUM([Quantity] * 2)` is named `Sum_`, and two such aggregates of one function share a name and fail with [`DUPLICATE_NAME`](errors.md#duplicate_name): name them with `AS`.

<a id="output-types"></a>

### Result types

| Aggregate | Input | Result |
|---|---|---|
| `COUNT` | Any | `INT64` |
| `SUM` | An integer | `INT64` |
| `SUM` | `FLOAT32` or `FLOAT64` | `FLOAT64` |
| `SUM` | `DECIMAL` | `DECIMAL` |
| `AVG` | A number | `FLOAT64`, or `DECIMAL` for a `DECIMAL` input |
| `MIN`, `MAX` | Any | The input's type, with an `OBJECT`'s, `ARRAY`'s or `VECTOR`'s whole schema |
| `COLLECT_ARRAY` | Any | An `ARRAY` whose element schema is the input's |
| `JOIN_STRING` | Any | `STRING` |

<a id="numerical-precision"></a>

### Precision

- `SUM` and `AVG` over integers compute exactly in `INT64`. An overflow fails with [`INVALID_VALUE`](errors.md#invalid_value), whether the result is buffered or streams, and `AVG` sums in `DECIMAL`, so an average that fits a `FLOAT64` never overflows while it sums.
- `SUM` and `AVG` over `DECIMAL` compute exactly within its 28 to 29 significant digits, and an overflow fails with [`INVALID_VALUE`](errors.md#invalid_value).
- `SUM` and `AVG` over `FLOAT32` and `FLOAT64` add in no fixed order, so the last bits of a result can differ from a sum in row order, as in every parallel SQL engine. Round the result, or sum a `DECIMAL` or an integer, where a total must be the same to the bit.
- They compensate rounding as they add (Kahan-Babuška-Neumaier summation), so `1e16 + 1.0` keeps its `1.0`, and the error of a sum is bounded by the size of its inputs, not their number. A true overflow gives an infinity, never an error.
- A sum that a reordering makes infinite or NaN, where the sum in row order is finite, is computed again in row order, so the result is the finite one.

<a id="aggregate-local-ordering-tuples"></a>

### Ordering inside an aggregate

`COLLECT_ARRAY` and `JOIN_STRING` take an `ORDER BY` of up to 64 keys, each with its own `ASC` or `DESC`:

```sql
FROM [Shop].[Customers]
SELECT JOIN_STRING([Name], ', ' ORDER BY [Country] DESC, [Name] ASC) AS [Names],
       COLLECT_ARRAY([Id] ORDER BY [Since] DESC) AS [Newest];
```

Returns:

| Names | Newest |
|---|---|
| 'Ada Lindqvist, Chen Wei, Bruno Costa' | [3, 2, 1] |

- The keys compare in order by their types' own ordering. NULL sorts first ascending and last descending, and an empty `BYTES` value is a value apart from NULL.
- Without `ORDER BY`, the values come in the order the scan reads them. Rows whose keys are equal keep that order, so add a unique last key where the result must not depend on the plan.
- A pinned reference key compares by its identifier. Its revision takes part only when the ordering names it, as `[Ref].[Revision]`.
- A key may read a computed field, a joined alias and a `WITH` query's columns, and the aggregate's `FILTER` still chooses which rows contribute.
- The values and their keys spill to disk with the aggregate. One row's keys hold at most 64 MiB together.

<a id="collect_array-and-join_string"></a>

### COLLECT_ARRAY and JOIN_STRING

- `COLLECT_ARRAY` returns a new `ARRAY` of the group's values that are not NULL, whose element, named `Element`, has the whole schema of the input: nested objects and arrays, enum identity, references and the nullability of its nested fields. The element itself is never NULL.
- Collecting pinned references keeps every identifier and revision, so two revisions of one identifier are two elements, and collecting pinned arrays gives an array of those arrays.
- An empty `OBJECT` `()` is a value: `COUNT` counts it, `COUNT(DISTINCT …)` counts it once, `COLLECT_ARRAY` keeps it and an aggregate's `ORDER BY` sorts it apart from NULL.
- A NULL parent, or a field the row's subtype lacks, gives NULL. A path must exist in the row's own layout, so `[Box].[Payload].[Value]` is NULL where that subtype's `Payload` is a scalar or an empty `OBJECT`.
- `JOIN_STRING` writes each value that is not NULL as `TO_STRING` does and puts the separator between two values. A number is its canonical text, a `BOOL` `true` or `false`, a time round-trip text and a `STRING` itself.
- A NaN or an infinity, which has no text, fails with [`INVALID_VALUE`](errors.md#invalid_value). `BYTES`, `OBJECT` and `ARRAY` values are Base64 of the whole value, and a `VECTOR` its component text.
- A pinned scalar reference gives its identifier without the revision, and a pinned array its whole value. An empty text, `BYTES` value or `OBJECT` still takes a place between separators.
- A function a plugin or host registers as `TO_STRING` does not change how `JOIN_STRING` writes a value.

### Details

- On a polymorphic collection, a path that `GROUP BY`, an aggregate or an aggregate's `ORDER BY` reads must have one identical schema in every subtype that declares it, since a group has one type and one order. A path whose subtypes disagree fails with [`TYPE_MISMATCH`](errors.md#type_mismatch), also for `COUNT([F])`, over an empty input, when `FILTER` excludes every row and in `EXPLAIN`.
- Subtypes that declare no such path give NULL keys and values, and a leaf of one type keeps its values beneath parent `OBJECT`s whose shapes differ by subtype, beside expression aggregates and in keys that mix fields and expressions.
- A subtype field of a polymorphic relation in a join groups as a column of its declared type, whichever relation declares it. Base fields keep their values and NULLs across every subtype, and a `Meta` aggregate beside them changes none of their totals.
- Computed and window projections, wildcard `REPLACE` and `RENAME`, `ORDER BY` and `JOIN` also need identical schemas for a subtype path they flatten or compare. A projection reads at most 1,024 distinct subtype fields, besides its own columns.
- A row's `Meta` fields may be keys and arguments, including a join's outer side. An aggregate row has no `Meta` of its own, so select the value as a named column where you need it.
- A correlated scalar subquery with one aggregate returns what its evaluation per outer row returns when the engine runs it set-wise ([correlated subqueries](queries.md#correlated-subqueries)). A group the subquery finds no row for counts `0`, a real count of `0` stays a group, and NULL keys match NULL keys.
- An unfiltered `COUNT(*)` over a collection that keeps no history reads the collection's row counter instead of its rows ([`COUNT(*)` reads a counter](#pitfall-count-shortcut-is-conservative)).
- Every collection a statement names, including those in aggregate arguments, filters and keys, takes part in read admission and view dependency checks before the statement runs.

<a id="filter-where-"></a>

## FILTER

`FILTER (WHERE <condition>)` after an aggregate limits the rows that aggregate reads, so one query computes several counts in one pass.

```
<aggregate>(<argument>) FILTER (WHERE <condition>) [OVER (<window>)] [AS <name>]
```

```sql
FROM [Shop].[Orders]
GROUP BY [CustomerId]
ORDER BY [CustomerId]
SELECT [CustomerId], COUNT(*) AS [Orders],
       COUNT(*) FILTER (WHERE [Status] >= 3) AS [Shipped], MAX([PlacedAt]) AS [Latest];
```

Returns:

| CustomerId | Orders | Shipped | Latest |
|---|---|---|---|
| 1 | 2 | 1 | '2026-03-18T08:05:00Z' |
| 2 | 1 | 1 | '2026-03-10T14:40:00Z' |
| 3 | 1 | 0 | '2026-03-20T19:30:00Z' |

### Rules

- `FILTER` stands between the aggregate's closing `)` and its `AS`, and other aggregates of the `SELECT` read every row.
- The condition takes every form of `WHERE`, with its NULL rules ([NULL semantics](queries.md#null-semantics)): comparisons, `AND`, `OR`, `IN`, `MATCH`, `IS NULL`, `EXISTS`, `IN (<query>)` and scalar subqueries, correlated or not, evaluated per row. An `OR` across fields works on a collection, a join, a derived table, a `WITH` query and a window aggregate.
- Only `TRUE` lets a row in, and `FALSE` and NULL keep it out. `COUNT(*)` of a group no row passes is `0`, and `SUM`, `AVG`, `MIN` and `MAX` are NULL.
- The condition runs before the argument, so a row it keeps out never evaluates the argument: `SUM(8 / [Stock]) FILTER (WHERE [Stock] > 0)` never divides by zero.
- The condition names the source's fields, as `WHERE` does, never an output alias. A source's alias names that source first, also an alias `[Body]`, and the `Body` shorthand applies only to a source that declares no `Body`.
- An unknown field fails with [`UNKNOWN_FIELD`](errors.md#unknown_field): `Query aggregate FILTER field 'Nope' does not exist in the collection schema.` Keys and the arguments of every aggregate but `COUNT` are checked before any `FILTER`, so a statement with mistakes in both reports the argument's.

### Details

- A field and its parameters are checked when the statement is bound, also on each later run with new values and in `EXPLAIN`. Over a join, `FILTER (WHERE [i].[Price] > @min)` checks `@min` against `[i].[Price]`, also on a cached plan.
- Over a polymorphic collection, a condition reads each row's subtype layout, beneath parent `OBJECT`s of different shapes and for subtypes that lack the field, which read NULL. An expression needs compatible declarations of each subtype leaf it reads, and an unknown one fails with [`UNKNOWN_FIELD`](errors.md#unknown_field) and an incompatible one with [`TYPE_MISMATCH`](errors.md#type_mismatch) before rows are read, including in `EXPLAIN`, which calls no function.
- `NOT` reads a subtype's leaf the same way: for a subtype without `[Component].[Reading]`, `NOT ([Component].[Reading] = 1)` is `TRUE` and `NOT ([Component].[Reading] > 1)` is unknown, so it does not count.
- With a `FILTER` that needs per-row evaluation, its `EXISTS`, `IN` and scalar subqueries read the whole source row before aggregation, including joined fields the result leaves out.
- `EXPLAIN` shows the source access, the `WHERE`, each `FILTER` and the aggregation in the order they run, for plain-field aggregates over one collection without `LAST PER`.

<a id="distinct-over-aggregate-results"></a>

## DISTINCT with aggregates

`SELECT DISTINCT` removes repeated result rows after the groups are computed and `HAVING` keeps them. Every SKU has two lines, so three groups give one row:

```sql
FROM [Shop].[Lines]
GROUP BY [Sku]
ORDER BY [Lines]
SELECT DISTINCT COUNT(*) AS [Lines];
```

Returns:

| Lines |
|---|
| 2 |

### Rules

- Only the selected columns take part, so a key the `SELECT` leaves out never keeps two rows apart. Aliased keys, scalar subqueries and expanded wildcards follow the same rule.
- `ORDER BY` reads the selected columns: a key a wildcard's `RENAME` renames is sorted by its new name, and `ORDER BY [i].[Flag]` names the source column `Flag`, which must be a selected key.
- Paging and the total count read the distinct rows.
- `DISTINCT` keeps the grouping rule: a field beside aggregates still needs `GROUP BY`.
- A scalar aggregate stays one row, so `COUNT(*)` over an empty input with `DISTINCT` is one row of `0`.
- A nested modifier of a wildcard, such as `EXCLUDE ([Dimensions].[Height])`, rewrites the key before the comparison, so groups that become equal return once.

### Details

- `DISTINCT` compares the whole selected row by the equality of [groups](#grouping-equality-and-string-case-insensitivity), also when a correlated `WHERE` runs per outer row, and returns the first spelling its input reads.
- A plain `DISTINCT` compares the last parts of its keys, whatever the `WHERE` (`SELECT DISTINCT [Dimensions].[Width]` compares `Width`, never the `Dimensions` object), so a correlated condition changes which rows are compared, not the result's columns.
- `DISTINCT` runs after `WHERE`, grouping, `HAVING` and projection, and before `ORDER BY`, `SKIP` and `LIMIT`. A polymorphic collection's subtype field is read from each row's subtype before the comparison.

<a id="skip--limit-on-aggregate-queries"></a>

## SKIP and LIMIT on grouped results

`SKIP` and `LIMIT` page the grouped result, never the rows the aggregates read. A scalar aggregate is one row, so `LIMIT 3` keeps its full count:

```sql
FROM [Shop].[Products]
LIMIT 3
SELECT COUNT(*) AS [Products];
```

Returns:

| Products |
|---|
| 4 |

- Every row `WHERE` keeps feeds the aggregates first, and the groups, sorted by `ORDER BY` when it is there, are then cut by `SKIP` and `LIMIT`. Adding or removing `ORDER BY` never changes an aggregate's value, on any plan.
- `SKIP 1`, or any `SKIP` from 1 up, pages past a scalar aggregate's one row and returns no row.
- A request's total count is the number of result rows after `HAVING` and `DISTINCT` and before `SKIP` and `LIMIT`: one per group, or one for a scalar aggregate, never the number of input rows or join pairs ([total count](queries.md#total-count)).
- To read less input, narrow it with `WHERE`.

<a id="aggregating-joined-and-cte-results"></a>

## Over joins and WITH queries

`GROUP BY`, aggregates, `HAVING` and `DISTINCT` work over a join, a `WITH` query and a `[Mnemic]` system collection as over a collection. Name a joined field by its alias:

```sql
FROM [Shop].[Orders] [o]
JOIN [Shop].[Lines] [l] ON [l].[OrderId] = [o].[Id]
GROUP BY [o].[CustomerId]
ORDER BY [CustomerId]
SELECT [o].[CustomerId] AS [CustomerId], COUNT(*) AS [Lines],
       SUM([l].[Quantity] * [l].[UnitPrice]) AS [Spent];
```

Returns:

| CustomerId | Lines | Spent |
|---|---|---|
| 1 | 3 | 4560 |
| 2 | 1 | 1490 |
| 3 | 2 | 3980 |

```sql
WITH [Large] AS (
  FROM [Shop].[Lines]
  WHERE [Quantity] * [UnitPrice] >= 1000
  SELECT [Sku], [Quantity]
)
FROM [Large]
GROUP BY [Sku]
ORDER BY [Sku]
SELECT [Sku], SUM([Quantity]) AS [Units];
```

Returns:

| Sku | Units |
|---|---|
| 'CMP-1101' | 2 |
| 'CMP-1102' | 2 |
| 'ELE-2001' | 2 |

- The joined rows, or the `WITH` query's rows, are grouped after `WHERE` and before `ORDER BY`, `SKIP` and `LIMIT`, and a key's column is named by its last part.
- A qualified key stays apart from another relation's field of the same name, and a joined subquery keeps its qualifiers through `WHERE`, grouping, `HAVING`, projection and windows.
- After a join, `HAVING` and grouped expressions read the keys and aggregate aliases of the completed groups. A key's name belongs to the groups even where another relation has an ungrouped field of that name.
- A correlated condition, including `EXISTS`, works over a collection, a derived table, a `WITH` query and a system collection, and filters the input before grouping and paging.
- `HAVING` and `ORDER BY` name a `Meta` key by its path or its column, such as `[Meta].[Revision]` or `[Revision]`, as for any nested key, also without a `SELECT`. An ungrouped `Meta` field fails with [`GROUPING_ERROR`](errors.md#grouping_error), also over an empty input.

<a id="names-in-grouped-clauses"></a>

## Names in grouped clauses

`HAVING`, `ORDER BY`, the grouped `SELECT` and a window's keys read the names the completed groups publish, the keys and the aggregates. A key is named by its path, with or without its source's name, or by its last part:

```sql
FROM [Shop].[Products]
GROUP BY [Dimensions].[Width]
HAVING [Width] > 100
ORDER BY [Products].[Dimensions].[Width]
SELECT [Width], COUNT(*) AS [Products];
```

Returns:

| Width | Products |
|---|---|
| 180 | 1 |

### Naming a key

- Over a single source, `HAVING` and `ORDER BY` name a key by its path, or with the source's alias, its collection name or its full name: after `GROUP BY [Dimensions].[Width]` over `[Shop].[Products]`, `[Dimensions].[Width]` and `[Products].[Dimensions].[Width]` name the one key.
- A plain key is also read by its column, its last part: `[Width]` after `GROUP BY [Dimensions].[Width]`, `[Revision]` after `GROUP BY [Meta].[Revision]` and `[Country]` after `GROUP BY [c].[Country]`, also where another joined relation declares that name.
- A declared `OBJECT` named `Body` is part of the path. The `Body` shorthand applies only to a source that declares no `Body`, so over one that does, `ORDER BY [Body].[Code]` and `HAVING [Body].[N] > 0` name paths under `Body`, never the `Code` key or the `N` aggregate.
- In the grouped `SELECT`, an expression is matched with a key as it is written, including its qualifiers: with `GROUP BY [l].[Quantity] + 0` and `SUM([l].[UnitPrice]) AS [Quantity]`, `[l].[Quantity] + 0` is the key, while `[Quantity] + 0` reads the aggregate.
- A source alias and an `OBJECT` of the same name stay apart: `[r].[r].[Code]` reads `Code` inside the `OBJECT` `r` of the source `r`, while `[r].[Code]` in `HAVING` and `ORDER BY` names the source's field `Code`, never a grouped `OBJECT`'s child. A relation aliased `[outer]` or `[inner]` names its own fields.
- A named window's `PARTITION BY` and `ORDER BY` read keys and expressions as an inline window's do, and a named window no `OVER` uses is never read.

### Names that fail

- A name the groups do not publish fails in `HAVING`, in an `ORDER BY` without `DISTINCT`, in a `SELECT` item and in a window's keys, qualified or not. A name the source declares, such as an ungrouped field, a path under a declared `Body`, a subtype's field or a wildcard slot no key groups, fails with [`GROUPING_ERROR`](errors.md#grouping_error).
- Any other name fails with [`UNKNOWN_FIELD`](errors.md#unknown_field), including a `SELECT` alias that `HAVING` reads and a path under a grouped `OBJECT` key that its declaration lacks (`[Dimensions].[Nope]` after `GROUP BY [Dimensions]`).
- The refusal holds whatever the `SELECT` selects, beside expression keys, aggregate arguments and `JOIN_STRING` separator parameters, for a scalar aggregate, over a derived table, a `WITH` query and a join, and in `EXPLAIN`, also over an empty input.
- The message names the clause and the name as written, never the place a joined row keeps it: over lines joined to products as `[p]`, `HAVING [p].[Stock] = 1` reports `HAVING field 'p.Stock' is neither a GROUP BY key nor an aggregate output.`, and `ORDER BY [p].[Nope]` reports `ORDER BY field 'p.Nope' does not exist in the source schema.`
- A name fails while its clause binds, before a key written earlier is admitted: `ORDER BY [A], [Nope]` reports `Nope` with [`UNKNOWN_FIELD`](errors.md#unknown_field) before the `ARRAY` aggregate `A`, which no ordering sorts by.

### With DISTINCT, a wildcard or an item list

- With `DISTINCT`, `ORDER BY` reads the selected values only, and another name fails with [`UNKNOWN_FIELD`](errors.md#unknown_field): `Cannot sort by 'i.Nope': field does not exist in the SELECT DISTINCT result schema.` A key selected through an alias keeps its source name, and a selected `OBJECT` keeps its children.
- Under `DISTINCT`, an omitted qualified key never reads an aggregate or an output child of the same name, and a path under a declared `Body` never names a selected key: `GROUP BY [Id] ORDER BY [Body].[Id] SELECT DISTINCT [Id], COUNT(*) AS [N]` fails with [`UNKNOWN_FIELD`](errors.md#unknown_field).
- Beside a wildcard, outside `HAVING`, `ORDER BY` and a `SELECT` expression read a column the projection names itself, a `RENAME` or `REPLACE` output or a computed alias, also over a join that declares a field of that name. A window's keys read no `SELECT` alias, which fails with [`UNKNOWN_FIELD`](errors.md#unknown_field).
- Over a single source a qualified name reads what the unqualified name reads: beside a wildcard over `[i]`, `ORDER BY [i].[Qty]` sorts by the column `Qty` that `RENAME ([Flag] AS [Qty])` names. Over a join the qualifier names the relation's own field first, so the rename applies only where the relation declares no such field.
- Beside an item list, a qualified name never names a computed alias or an aliased key, and `HAVING`, which reads the groups before the projection names its columns, refuses them with [`UNKNOWN_FIELD`](errors.md#unknown_field).

## Common mistakes

<a id="pitfall-skiplimit-on-aggregates-page-the-output-sql-semantics"></a>

### `SKIP` and `LIMIT` page the result, not the input

`FROM [Shop].[Products] LIMIT 3 SELECT COUNT(*)` counts every product, and `SKIP 1` returns no row. Neither bounds the rows the aggregate reads, so narrow the input with `WHERE` ([SKIP and LIMIT on grouped results](#skip--limit-on-aggregate-queries)).

<a id="pitfall-count-shortcut-is-conservative"></a>

### `COUNT(*)` reads a counter only without conditions

A plain `SELECT COUNT(*)` over a collection that keeps no history, with no `WHERE`, `GROUP BY`, `HAVING` or `FILTER`, reads the collection's row counter at once. Any of them makes the aggregate read the rows. The counter counts committed rows without reading them, so it is no integrity check.

<a id="pitfall-aggregate-local-ordering-is-a-list"></a>

### An aggregate's `ORDER BY` is a list

Write `JOIN_STRING([Name], ', ' ORDER BY [Country] DESC, [Name] ASC, [Id] ASC)`, with a direction per key and a unique last key for a result that does not depend on the scan. The query's own `ORDER BY` sorts the result rows, never the values inside an array or a joined text.

### `HAVING` names aliases, not aggregates

`HAVING SUM([Quantity]) > 2` fails with [`SYNTAX_ERROR`](errors.md#syntax_error). Select the aggregate with a name, `SUM([Quantity]) AS [Units]`, and write `HAVING [Units] > 2`.

## See also

- [Queries](queries.md) — `WHERE`, `ORDER BY` and `SELECT`
- [Functions and operators](functions.md) — every aggregate with an example
- [Window functions](windows.md) — the same aggregates over a window of rows
- [WITH queries](cte.md) — aggregating in stages
