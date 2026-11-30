# Recipes

Adapt a worked answer to a common task, from paging a list to scheduling a price change.

Each recipe runs on the [sample database](sample-database.md), and the recipes run in page order, so a later one sees what an earlier one wrote. Each links the page that owns its rules. The sample database holds no categories, which one recipe walks as a tree and others refer to, and no unique index of e-mail addresses, which one recipe needs, so the page adds both in one migration. Its schema level is 2 afterwards, and each migration on the page names the level the one before it reached. This page's examples also need:

```sql
BEGIN MIGRATION 1;
CREATE COLLECTION [Shop].[Categories] WITH SCHEMA (
  [Id] INT32 PRIMARY KEY,
  [Name] STRING NOT NULL,
  [ParentId] INT32 NULLABLE REFERENCES [Shop].[Categories]
);
CREATE UNIQUE INDEX ON [Shop].[Customers] ([Email]);
COMMIT MIGRATION;

INSERT INTO [Shop].[Categories] (
  ([Id]: 1, [Name]: 'All'),
  ([Id]: 2, [Name]: 'Electronics', [ParentId]: 1),
  ([Id]: 3, [Name]: 'Computer accessories', [ParentId]: 2),
  ([Id]: 4, [Name]: 'Audio', [ParentId]: 2),
  ([Id]: 5, [Name]: 'Home', [ParentId]: 1)
);
```

## Read

<a id="paginated-product-listing"></a>
<a id="practical-query-patterns"></a>
<a id="example-1-paginated-list-with-stable-sort"></a>
<a id="example-2-count--page-in-one-round-trip"></a>

### Page through a list

Order by the fields the reader sorts by, then by the key, so that two rows that tie keep their places from page to page. `SKIP` passes the earlier pages and `LIMIT` takes one:

```sql
FROM [Shop].[Products]
WHERE [Stock] > 0
ORDER BY [Price] DESC, [Sku]
SKIP 0 LIMIT 2
SELECT [Sku], [Name], [Price];
```

Returns:

| Sku | Name | Price |
|---|---|---|
| 'ELE-2001' | 'Aurora headphones' | 2490 |
| 'CMP-1101' | 'Mechanical keyboard' | 1490 |

The next page is `SKIP 2 LIMIT 2`. A program binds both as parameters, such as `SKIP @offset LIMIT @pageSize` ([parameters](parameters.md)). To show how many pages there are, count the rows the filter keeps:

```sql
FROM [Shop].[Products] WHERE [Stock] > 0 SELECT COUNT(*) AS [Total];
```

Returns:

| Total |
|---|
| 3 |

A client can ask for the count beside the first page in one request ([total count](queries.md#total-count)), or page a statement's result without `SKIP` ([paging a statement's result](queries.md#paging-a-statements-result)).

<a id="example-3-joined-query-with-aggregate"></a>
<a id="example-3a-cyclic-join-fieldfield-where-edge--flat-as-output"></a>
<a id="example-24-aggregate-filter--variable-width-aggregates"></a>
<a id="example-distinct-aggregate-values"></a>

### Total each customer's orders

Join the orders to their customers and lines, and group by the customer:

```sql
FROM [Shop].[Orders] [o]
JOIN [Shop].[Customers] [c] ON [o].[CustomerId] = [c].[Id]
JOIN [Shop].[Lines] [l] ON [l].[OrderId] = [o].[Id]
GROUP BY [c].[Id], [c].[Name]
ORDER BY [Revenue] DESC
SELECT [c].[Name], COUNT(DISTINCT [o].[Id]) AS [Orders],
  SUM([l].[Quantity] * [l].[UnitPrice]) AS [Revenue];
```

Returns:

| Name | Orders | Revenue |
|---|---|---|
| 'Ada Lindqvist' | 2 | 4560 |
| 'Chen Wei' | 1 | 3980 |
| 'Bruno Costa' | 1 | 1490 |

Write the joins in any order: the planner orders them by cost, which `ANALYZE` informs. A `WHERE` equality between fields of two joined collections, such as `[l].[UnitPrice] = [p].[Amount]` over orders joined to their lines and their payments, is one more join condition, which can close a triangle of three ([extra equalities in WHERE](joins.md#extra-equalities-in-where)). An `AS` item makes every column of the result flat, one per item, whatever order the planner joins in ([flat and nested results](joins.md#flat-and-nested-results)).

`FILTER` limits one aggregate to some of the group's rows, while the others read them all:

```sql
FROM [Shop].[Orders]
GROUP BY [CustomerId]
ORDER BY [CustomerId]
SELECT [CustomerId], COUNT(*) AS [Orders],
  COUNT(*) FILTER (WHERE [Status] = 4) AS [Delivered];
```

Returns:

| CustomerId | Orders | Delivered |
|---|---|---|
| 1 | 2 | 1 |
| 2 | 1 | 0 |
| 3 | 1 | 0 |

`SELECT DISTINCT` over aggregates returns each total once, after `HAVING` has kept the groups it wants ([DISTINCT with aggregates](aggregation.md#distinct-with-aggregates), [FILTER](aggregation.md#filter)).

<a id="example-order-collected-values-with-deterministic-ties"></a>

### Collect a group's values into a list

`COLLECT_ARRAY` gathers a group's values into an array, and `JOIN_STRING` into text. Their `ORDER BY` sets the order, and a last key that is unique keeps ties in one order on every run:

```sql
FROM [Shop].[Lines]
GROUP BY [OrderId]
ORDER BY [OrderId]
SELECT [OrderId], COLLECT_ARRAY([Sku] ORDER BY [Quantity] DESC, [Sku]) AS [Skus],
  JOIN_STRING([Sku], ', ' ORDER BY [Sku]) AS [List];
```

Returns:

| OrderId | Skus | List |
|---|---|---|
| '10000000-0000-4000-8000-000000000001' | ['CMP-1102', 'ELE-2001'] | 'CMP-1102, ELE-2001' |
| '10000000-0000-4000-8000-000000000002' | ['CMP-1101'] | 'CMP-1101' |
| '10000000-0000-4000-8000-000000000003' | ['CMP-1102'] | 'CMP-1102' |
| '10000000-0000-4000-8000-000000000004' | ['CMP-1101', 'ELE-2001'] | 'CMP-1101, ELE-2001' |

See [COLLECT_ARRAY and JOIN_STRING](aggregation.md#collect_array-and-join_string).

<a id="join-without-the-duplicate-inner-key"></a>
<a id="example-3b-omit-a-duplicate-joined-key-from-output"></a>

### Join without repeating the key

`OMIT INNER KEY` leaves the joined collection's key out of its wildcard, since the outer row's foreign key already holds it:

```sql
FROM [Shop].[Orders] [o]
JOIN [Shop].[Customers] [c] ON [o].[CustomerId] = [c].[Id] OMIT INNER KEY
WHERE [o].[Status] = 4
SELECT [c].* RENAME ([Name] AS [Customer]);
```

Returns:

| Customer | Email | Country | Since |
|---|---|---|---|
| 'Ada Lindqvist' | 'ada@example.com' | 'SE' | '2024-03-14' |

The key stays readable by name, as `[c].[Id]`, in the statement's other clauses ([OMIT INNER KEY](joins.md#omit-inner-key)).

<a id="example-27-wildcard-exclude-replace-and-rename"></a>
<a id="example-collection-qualified-wildcards-and-plain-view-plans"></a>
<a id="example-composed-projection-and-lateral-matching"></a>

### Reshape the columns of SELECT *

`EXCLUDE` drops columns from a wildcard, `REPLACE` changes a column's value in its place and `RENAME` gives it another name. They run in that order, whatever order they are written in:

```sql
FROM [Shop].[Customers]
WHERE [Country] = 'SE'
ORDER BY [Id]
SELECT * EXCLUDE ([Since]) REPLACE (UPPER([Name]) AS [Name]) RENAME ([Email] AS [Contact]);
```

Returns:

| Id | Name | Contact | Country | Meta |
|---|---|---|---|---|
| 1 | 'ADA LINDQVIST' | 'ada@example.com' | 'SE' | ([Revision]: 1, [Sealed]: FALSE, [CreatedAt]: <instant>, [SchemaVersion]: 1) |
| 3 | 'CHEN WEI' | NULL | 'SE' | ([Revision]: 1, [Sealed]: FALSE, [CreatedAt]: <instant>, [SchemaVersion]: 1) |

`SELECT *` returns `Meta` too, the document's revision and timestamps ([Meta fields](system-collections.md#meta-fields)). A relation's name qualifies its wildcard without an alias, and a nested field is a target too:

```sql
FROM [Shop].[Products]
WHERE [Dimensions] IS NOT NULL
SELECT [Products].* EXCLUDE ([Embedding], [Tags], [Dimensions].[Depth]);
```

Returns:

| Sku | Name | Price | Stock | Dimensions | Meta |
|---|---|---|---|---|---|
| 'ELE-2001' | 'Aurora headphones' | 2490 | 12 | ([Width]: 180, [Height]: 200) | ([Revision]: 1, [Sealed]: FALSE, [CreatedAt]: <instant>, [SchemaVersion]: 1) |

Each of several joined relations' wildcards renames or excludes the names they share, as `[o].* RENAME ([Id] AS [OrderId])`. See [wildcards](queries.md#select).

<a id="top-n-per-group-via-cte--sort"></a>
<a id="example-3c-cross-apply--top-n-rows-per-outer"></a>

### Keep the top rows of each group

`CROSS APPLY` runs a query for each outer row, so its `ORDER BY` and `LIMIT` pick the top rows of that row's group. Each customer's latest order:

```sql
FROM [Shop].[Customers] [c]
CROSS APPLY (
  FROM [Shop].[Orders]
  WHERE [CustomerId] = [c].[Id]
  ORDER BY [PlacedAt] DESC
  LIMIT 1
  SELECT [PlacedAt]
) AS [latest]
ORDER BY [c].[Id]
SELECT [c].[Name], [latest].[PlacedAt];
```

Returns:

| Name | PlacedAt |
|---|---|
| 'Ada Lindqvist' | '2026-03-18T08:05:00Z' |
| 'Bruno Costa' | '2026-03-10T14:40:00Z' |
| 'Chen Wei' | '2026-03-20T19:30:00Z' |

`CROSS APPLY` drops an outer row whose query returns nothing, and `OUTER APPLY` keeps it with NULLs. A window function ranks inside a `WITH` query, which keeps every row of the top rank, including ties:

```sql
WITH [Ranked] AS (
  FROM [Shop].[Lines]
  SELECT [OrderId], [Sku],
    RANK() OVER (PARTITION BY [OrderId] ORDER BY [UnitPrice] DESC) AS [Rank]
)
FROM [Ranked] WHERE [Rank] = 1 ORDER BY [OrderId] SELECT [OrderId], [Sku];
```

Returns:

| OrderId | Sku |
|---|---|
| '10000000-0000-4000-8000-000000000001' | 'ELE-2001' |
| '10000000-0000-4000-8000-000000000002' | 'CMP-1101' |
| '10000000-0000-4000-8000-000000000003' | 'CMP-1102' |
| '10000000-0000-4000-8000-000000000004' | 'ELE-2001' |

See [CROSS APPLY](joins.md#cross-apply) and [window functions](windows.md).

<a id="example-13-window-function--running-total-per-group"></a>
<a id="example-aggregate-over-window-with-filter-where-"></a>
<a id="example-groups-frame--count-distinct-peer-groups"></a>
<a id="example-percentile-aggregates"></a>
<a id="example-composable-relations"></a>

### Number rows and keep running totals

A window function reads the rows around each row without grouping them. With an `ORDER BY`, an aggregate's frame runs from the partition's first row to the current one, which gives a running total:

```sql
FROM [Shop].[Lines]
ORDER BY [OrderId], [Id]
SELECT [OrderId], [Sku],
  ROW_NUMBER() OVER (PARTITION BY [OrderId] ORDER BY [Id]) AS [Line],
  SUM([Quantity] * [UnitPrice]) OVER (PARTITION BY [OrderId] ORDER BY [Id]) AS [RunningTotal];
```

Returns:

| OrderId | Sku | Line | RunningTotal |
|---|---|---|---|
| '10000000-0000-4000-8000-000000000001' | 'ELE-2001' | 1 | 2490 |
| '10000000-0000-4000-8000-000000000001' | 'CMP-1102' | 2 | 3870 |
| '10000000-0000-4000-8000-000000000002' | 'CMP-1101' | 1 | 1490 |
| '10000000-0000-4000-8000-000000000003' | 'CMP-1102' | 1 | 690 |
| '10000000-0000-4000-8000-000000000004' | 'ELE-2001' | 1 | 2490 |
| '10000000-0000-4000-8000-000000000004' | 'CMP-1101' | 2 | 3980 |

A window aggregate takes a `FILTER` too. `PERCENTILE_CONT` and `PERCENTILE_DISC` give a median or another percentile, and read no frame: their `ORDER BY` names the value they rank, so each row gets the median of its whole partition, here every product's price ([percentiles](windows.md#percentiles)):

```sql
FROM [Shop].[Products]
ORDER BY [Sku]
SELECT [Sku], [Price],
  PERCENTILE_CONT(0.5) OVER (ORDER BY [Price]) AS [Median],
  COUNT(*) FILTER (WHERE [Stock] > 0) OVER () AS [InStock];
```

Returns:

| Sku | Price | Median | InStock |
|---|---|---|---|
| 'CMP-1101' | 1490 | 1090 | 3 |
| 'CMP-1102' | 690 | 1090 | 3 |
| 'ELE-2001' | 2490 | 1090 | 3 |
| 'HOM-3002' | 290 | 1090 | 3 |

A `GROUPS` frame counts peer groups, rows that tie on the `ORDER BY`, rather than rows ([window functions](windows.md)).

<a id="example-correlated-scalar-projection"></a>
<a id="example-22-correlated-subqueries--scalar--exists"></a>

### Find rows that have, or lack, a related row

`NOT EXISTS` with a subquery that reads the outer row keeps the products no order line names:

```sql
FROM [Shop].[Products] [p]
WHERE NOT EXISTS (FROM [Shop].[Lines] WHERE [Sku] = [p].[Sku])
SELECT [Sku], [Name];
```

Returns:

| Sku | Name |
|---|---|
| 'HOM-3002' | 'Ceramic mug set' |

A scalar subquery in `SELECT` gives one value for each row, such as a count. An empty result is NULL, and `COUNT` gives 0:

```sql
FROM [Shop].[Products] [p]
ORDER BY [Sku]
SELECT [Sku], (FROM [Shop].[Reviews] WHERE [Sku] = [p].[Sku] SELECT COUNT(*)) AS [Reviews];
```

Returns:

| Sku | Reviews |
|---|---|
| 'CMP-1101' | 1 |
| 'CMP-1102' | 1 |
| 'ELE-2001' | 1 |
| 'HOM-3002' | 0 |

See [correlated subqueries](queries.md#correlated-subqueries).

<a id="hierarchical-query-org-chart"></a>
<a id="example-6-hierarchy-traversal-recursive-cte"></a>

### Walk a tree

A recursive `WITH` starts from its seed rows and joins the rows it found to find the next level, until a level finds none. The subtree under Electronics:

```sql
WITH RECURSIVE [Tree] AS (
  FROM [Shop].[Categories] WHERE [Id] = 2
  UNION ALL
  FROM [Shop].[Categories] [c]
  JOIN [Tree] [t] ON [c].[ParentId] = [t].[Id]
)
FROM [Tree]
ORDER BY [Id]
SELECT [Id], [Name];
```

Returns:

| Id | Name |
|---|---|
| 2 | 'Electronics' |
| 3 | 'Computer accessories' |
| 4 | 'Audio' |

A tree deeper than the recursion limit fails with [`LIMIT_EXCEEDED`](errors.md#limit_exceeded) ([recursive queries](cte.md)).

<a id="polymorphic-query-with-subtype-fan-out"></a>
<a id="polymorphic-sub-document-filtering"></a>
<a id="polymorphic-array-object-with-correlated-match"></a>

### Read the rows of one subtype

`SUBTYPE IS` keeps the rows of a subtype, whose own fields the query can then read. A field another subtype has reads NULL:

```sql
FROM [Shop].[Payments]
WHERE SUBTYPE IS [invoice] OR [Amount] > 1000
ORDER BY [Amount] DESC
SELECT SUBTYPE, [Amount], [Last4], [DueDays];
```

Returns:

| _type | Amount | Last4 | DueDays |
|---|---|---|---|
| 'card' | 3870 | '4242' | NULL |
| 'invoice' | 1490 | NULL | 30 |

`SUBTYPE IN ([card], [invoice])` and `SUBTYPE IS NOT [card]` work the same way. An object field or an array of objects with subtypes is filtered the same way, and `MATCH` tests one element for several conditions ([subtypes](polymorphism.md), [array queries](arrays.md)).

<a id="example-125-nested-array-element-predicate--countpredicate-shapes"></a>
<a id="example-count-correlated-children-inside-a-matching-group"></a>

### Filter on an array's elements

`[Tags][]` reads each element of the array, and a condition on it holds when any element meets it:

```sql
FROM [Shop].[Products]
WHERE [Tags][] = 'wireless'
ORDER BY [Sku]
SELECT [Sku], [Tags];
```

Returns:

| Sku | Tags |
|---|---|
| 'CMP-1102' | ['wireless', 'usb-c'] |
| 'ELE-2001' | ['wireless'] |

`LENGTH` of the array counts its elements, and `LENGTH` of a condition on its elements, compared with a count, counts the elements that meet it:

```sql
FROM [Shop].[Products]
WHERE LENGTH([Tags]) = 0 OR LENGTH([Tags][] = 'usb-c') > 0
ORDER BY [Sku]
SELECT [Sku], LENGTH([Tags]) AS [TagCount];
```

Returns:

| Sku | TagCount |
|---|---|
| 'CMP-1101' | 1 |
| 'CMP-1102' | 2 |
| 'HOM-3002' | 0 |

In an array of objects, `[Items][] MATCH (<condition>)` requires one element to meet the whole condition, which independent conditions on `[Items][]` do not ([array queries](arrays.md)).

<a id="example-vector-similarity-search"></a>
<a id="example-page-a-nearest-neighborhood-from-a-derived-source"></a>

### Find the most similar products

`NEAREST` ranks the rows by the distance of a vector field to a vector, and `TOP` keeps the closest:

```sql
FROM [Shop].[Products]
NEAREST [Embedding] TO VECTOR[0.1, 0.9, 0.2] USING COSINE TOP 2
SELECT [Sku], [Name];
```

Returns:

| Sku | Name |
|---|---|
| 'CMP-1101' | 'Mechanical keyboard' |
| 'CMP-1102' | 'Ergonomic mouse' |

The search compares every row until a vector index answers it. A Vamana index answers `NEAREST APPROXIMATE` from a graph, trading some recall for speed:

```sql
CREATE VECTOR INDEX [products_embedding]
ON [Shop].[Products] ([Embedding]) USING VAMANA
WITH (METRIC = COSINE);
```

```sql
FROM [Shop].[Products]
NEAREST APPROXIMATE [Embedding] TO VECTOR[0.1, 0.9, 0.2] USING COSINE TOP 2
SELECT [Sku], [Name];
```

Returns:

| Sku | Name |
|---|---|
| 'CMP-1101' | 'Mechanical keyboard' |
| 'CMP-1102' | 'Ergonomic mouse' |

`SKIP` and `LIMIT` after `NEAREST` page the nearest rows in their distance order ([vector search](vectors.md)).

<a id="example-unicode-like-wildcards"></a>
<a id="example-text-matching-inside-case-when"></a>
<a id="example-0-natural-string-and-bytes-identities"></a>

### Match text

`LIKE`, `CONTAINS` and `STARTSWITH` match text without regard to case, and work inside `CASE`:

```sql
FROM [Shop].[Products]
WHERE [Name] LIKE '%mouse%' OR [Name] STARTSWITH 'MECHANICAL'
ORDER BY [Sku]
SELECT [Sku], CASE WHEN [Name] CONTAINS 'keyboard' THEN 'Typing' ELSE 'Pointing' END AS [Kind];
```

Returns:

| Sku | Kind |
|---|---|
| 'CMP-1101' | 'Typing' |
| 'CMP-1102' | 'Pointing' |

A text key compares without regard to case too, and keeps the spelling it was written with:

```sql
FROM [Shop].[Products] WHERE [Sku] = 'ele-2001' SELECT [Sku], [Name];
```

Returns:

| Sku | Name |
|---|---|
| 'ELE-2001' | 'Aurora headphones' |

`_` in a `LIKE` pattern stands for one character, and an emoji is one character. A `BYTES` key compares byte for byte instead ([string case-sensitivity](queries.md#string-case-sensitivity), [LIKE](queries.md#like)).

<a id="example-28-enum_value--label-string--underlying-value"></a>

### Filter by an enum's label

An enum field holds its member's value, so a filter names the value, or `ENUM_VALUE` turns a label into it. `ENUM_LABEL` turns the value back into its label:

```sql
FROM [Shop].[Orders]
WHERE [Status] = ENUM_VALUE('Shipped', '[Shop].[OrderStatus]')
SELECT [CustomerId], ENUM_LABEL([Status]) AS [StatusLabel];
```

Returns:

| CustomerId | StatusLabel |
|---|---|
| 2 | 'Shipped' |

A label compared with the field fails with [`INVALID_VALUE`](errors.md#invalid_value), since the field holds the member's value ([enums](enums.md#pitfall-filter-an-enum-field-by-its-label)).

<a id="example-17-explain-analyze-workflow"></a>
<a id="example-inspect-one-identitys-retained-history"></a>
<a id="example-measure-correlated-fields-without-a-compound-index"></a>

### See how a query runs

`EXPLAIN` shows the plan without running the query, and `EXPLAIN ANALYZE` runs it and adds what each step read and how long it took:

```sql
EXPLAIN FROM [Shop].[Orders] WHERE [PlacedAt] >= '2026-03-15T00:00:00Z' SELECT [Id];
```

Returns:

| Operation | Strategy | Index | Direction | EarlyExit | FilterCount | Notes | EstimatedRows | Collection |
|---|---|---|---|---|---|---|---|---|
| 'Select' | 'SecondaryRange' | 'PlacedAt' | 'None' | FALSE | 1 | NULL | NULL | '[Shop].[Orders]' |

`Strategy` names how the query reaches its rows, here through the index on `[PlacedAt]`. Its notes name an index a query would use, and `EstimatedRows` is NULL where no statistics give a number ([EXPLAIN](explain.md)). `ANALYZE` collects the statistics, and `CREATE STATISTICS` measures fields that occur together ([statistics](analyze.md)).

## Write

<a id="example-7-upsert--update-on-conflict"></a>
<a id="example-23-upsert-on-a-secondary-unique-index"></a>

### Insert or update in one statement

`ON CONFLICT` turns an insert that meets an existing key into an update of that document, and `EXCLUDED` reads the values the insert proposed:

```sql
INSERT INTO [Shop].[Products] ([Sku]: 'HOM-3002', [Name]: 'Ceramic mug set', [Price]: 290, [Stock]: 24)
ON CONFLICT ([Sku]) DO UPDATE SET ([Stock]: EXCLUDED.[Stock])
RETURNING [Sku], [Stock];
```

Returns:

| Sku | Stock |
|---|---|
| 'HOM-3002' | 24 |

The conflict can be on a unique index instead of the key, here the page's index of e-mail addresses. A customer who signs up a second time, under another key with the same address, updates the document of her first sign-up, which keeps its key:

```sql
INSERT INTO [Shop].[Customers] ([Id]: 4, [Name]: 'Dana Moreau', [Email]: 'dana@example.com',
  [Country]: 'FR', [Since]: '2026-03-01');
INSERT INTO [Shop].[Customers] ([Id]: 5, [Name]: 'Dana Moreau-Petit', [Email]: 'dana@example.com',
  [Country]: 'FR', [Since]: '2026-03-20')
ON CONFLICT ([Email]) DO UPDATE SET ([Name]: EXCLUDED.[Name])
RETURNING [Id], [Name];
```

Returns:

| Id | Name |
|---|---|
| 4 | 'Dana Moreau-Petit' |

`ON CONFLICT DO NOTHING` skips the document instead ([INSERT … ON CONFLICT](dml.md#insert--on-conflict-upsert)).

<a id="transaction-with-fk-cascade"></a>

### Write several documents in one transaction

The statements between `BEGIN TRANSACTION` and `COMMIT` commit together or not at all. An order and its line:

```sql
BEGIN TRANSACTION;
INSERT INTO [Shop].[Orders] ([Id]: '10000000-0000-4000-8000-000000000005', [CustomerId]: 4,
  [PlacedAt]: '2026-03-25T10:00:00Z');
INSERT INTO [Shop].[Lines] ([OrderId]: '10000000-0000-4000-8000-000000000005', [Sku]: 'HOM-3002',
  [Quantity]: 2, [UnitPrice]: 290);
COMMIT;
```

```sql
FROM [Shop].[Lines] WHERE [OrderId] = '10000000-0000-4000-8000-000000000005'
SELECT [Sku], [Quantity];
```

Returns:

| Sku | Quantity |
|---|---|
| 'HOM-3002' | 2 |

A statement that fails leaves the transaction to `ROLLBACK` ([transactions](transactions.md)).

<a id="example-9-bulk-update-with-a-confirmed-sweep"></a>

### Change every document on purpose

An `UPDATE` or `DELETE` without `WHERE` fails, so that a forgotten condition changes nothing. `CONFIRM UPDATE ALL` changes every document:

```sql
UPDATE [Shop].[Products] SET ([Stock]: [Stock] + 10) CONFIRM UPDATE ALL;
```

```sql
FROM [Shop].[Products] ORDER BY [Sku] SELECT [Sku], [Stock];
```

Returns:

| Sku | Stock |
|---|---|
| 'CMP-1101' | 40 |
| 'CMP-1102' | 55 |
| 'ELE-2001' | 22 |
| 'HOM-3002' | 34 |

See [UPDATE](dml.md#update).

<a id="example-10-delete-with-a-cascade-aware-cleanup"></a>

### Delete a document others refer to

A reference with the `Restrict` action, the default, refuses the removal of the document it names:

```sql
-- fails with FK_VIOLATION
DELETE FROM [Shop].[Customers] WHERE [Id] = 4;
```

Delete the documents that refer to it first, in one transaction:

```sql
BEGIN TRANSACTION;
DELETE FROM [Shop].[Lines] WHERE [OrderId] = '10000000-0000-4000-8000-000000000005';
DELETE FROM [Shop].[Orders] WHERE [CustomerId] = 4;
DELETE FROM [Shop].[Customers] WHERE [Id] = 4;
COMMIT;
```

A reference declared `ON REMOVE Cascade` removes its documents with the one it names, and `ON REMOVE SetNull` clears it ([ON REMOVE actions](ddl.md#on-remove-actions)).

<a id="example-11-polymorphic-insert"></a>

### Insert a document of a subtype

An insert into a collection with subtypes names its subtype, whose fields it then writes:

```sql
INSERT INTO [Shop].[Payments] SUBTYPE [card] (
  [OrderId]: '10000000-0000-4000-8000-000000000004', [Amount]: 3980, [Last4]: '0005'
)
RETURNING [Amount], [Last4];
```

Returns:

| Amount | Last4 |
|---|---|
| 3980 | '0005' |

See [subtypes](polymorphism.md).

<a id="finalize-and-later-reopen-a-historical-record"></a>
<a id="example-8a-finalize-and-later-reopen-a-historical-record"></a>

### Finalize a document, and reopen it

`SEAL` freezes a document, so that every write to it fails until `UNSEAL`. `EXPECTED REVISION` makes the seal fail if someone changed the document since you read it, and `RETURNING [Meta].[Sealed]` returns the document's `Meta` with its seal state:

```sql
SEAL [Shop].[Orders]
WHERE [Id] = '10000000-0000-4000-8000-000000000001'
EXPECTED REVISION 1
RETURNING [Meta].[Sealed];
```

Returns:

| Meta |
|---|
| ([Revision]: 1, [Sealed]: TRUE, [CreatedAt]: <instant>, [SchemaVersion]: 1) |

```sql
-- fails with DOCUMENT_SEALED
UPDATE [Shop].[Orders] SET ([DeliverOn]: '2026-03-06')
WHERE [Id] = '10000000-0000-4000-8000-000000000001';
```

To correct it, reopen it on purpose, then write:

```sql
UNSEAL [Shop].[Orders] WHERE [Id] = '10000000-0000-4000-8000-000000000001';
UPDATE [Shop].[Orders] SET ([DeliverOn]: '2026-03-06')
WHERE [Id] = '10000000-0000-4000-8000-000000000001';
```

A seal protects a workflow and is no write-once storage: whoever may write the collection may `UNSEAL` it. `CONFIRM SEAL ALL` seals every document of a collection ([SEAL and UNSEAL](dml.md#seal-and-unseal)).

<a id="example-explicit-attribution"></a>

### Record who wrote each document

A collection with `CreatedBy` records the author each write names. The database first chooses what an author is, here up to 64 bytes of text:

```sql
BEGIN MIGRATION 2;
SET CREATEDBY EXTERNAL 64;
CREATE COLLECTION [Shop].[Notes] (CreatedBy: TRUE) WITH SCHEMA (
  [Id] INT32 PRIMARY KEY,
  [Text] STRING NOT NULL
);
COMMIT MIGRATION;
```

```sql
INSERT INTO [Shop].[Notes] ([Id]: 1, [Text]: 'Count the mugs') CREATEDBY 'ada';
UPDATE [Shop].[Notes] SET ([Text]: 'Count the mugs on Friday') WHERE [Id] = 1 CREATEDBY COPY;
FROM [Shop].[Notes] SELECT [Text], CAST([Meta].[CreatedBy] AS STRING) AS [Author];
```

Returns:

| Text | Author |
|---|---|
| 'Count the mugs on Friday' | 'YWRh' |

`[Meta].[CreatedBy]` holds the author as bytes, which a cast to text writes in Base64: `'YWRh'` is `ada`. `CREATEDBY COPY` keeps the author the document has, and a write that names none fails with [`CREATEDBY_REQUIRED`](errors.md#createdby_required) ([CREATEDBY attribution](dml.md#createdby-attribution)).

## Schema

<a id="migration-with-multiple-ddl-steps"></a>
<a id="example-16-migration-block--the-canonical-shape"></a>
<a id="example-add-backfill-and-index-in-one-migration"></a>

### Change the schema in one migration

A migration's statements commit together, so readers see the schema before it or after it. Add a field, fill it, and index it:

```sql
BEGIN MIGRATION 3;
ALTER COLLECTION [Shop].[Customers] ADD FIELD [Tier] STRING;
UPDATE [Shop].[Customers] SET ([Tier]: 'Gold') WHERE [Id] = 1;
CREATE INDEX ON [Shop].[Customers] ([Tier]);
COMMIT MIGRATION;
```

```sql
FROM [Shop].[Customers] WHERE [Tier] = 'Gold' SELECT [Name], [Tier];
```

Returns:

| Name | Tier |
|---|---|
| 'Ada Lindqvist' | 'Gold' |

An index on a large collection that writers use builds outside a migration with `WITH (ONLINE = ON)`, while writes go on:

```sql
CREATE INDEX ON [Shop].[Orders] ([CustomerId]) WITH (ONLINE = ON);
```

See [multi-step migration](migrations.md#multi-step-migration) and [online builds](indexes.md#online-builds).

<a id="schema-level-sync-with-begin-migration-fromlevel"></a>

### Check the schema level your code expects

`BEGIN MIGRATION` names the level the application expects, and fails if the database is at another, so a migration never runs over a schema it was not written for:

```sql
-- fails with SCHEMA_LEVEL_MISMATCH
BEGIN MIGRATION 1;
```

The database's level is its latest migration's:

```sql
FROM [Mnemic].[Migrations] ORDER BY [Level] DESC LIMIT 1 SELECT [Level];
```

Returns:

| Level |
|---|
| 4 |

See [BEGIN MIGRATION](migrations.md#begin-migration).

<a id="example-19-check-constraint-at-create-time"></a>

### Refuse bad values with a CHECK

A `CHECK` refuses every write whose document makes its condition false:

```sql
BEGIN MIGRATION 4;
ALTER COLLECTION [Shop].[Lines] ADD CHECK [PositiveQuantity] ([Quantity] > 0);
COMMIT MIGRATION;
```

```sql
-- fails with CHECK_VIOLATION
INSERT INTO [Shop].[Lines] ([OrderId]: '10000000-0000-4000-8000-000000000002', [Sku]: 'CMP-1102',
  [Quantity]: 0, [UnitPrice]: 690);
```

`CREATE COLLECTION` declares them as `WITH CHECK [<name>] (<condition>)` after its fields ([CHECK constraints](ddl.md#check-constraints)).

<a id="example-21-pin-a-column-level-default-on-an-existing-field"></a>
<a id="example-change-a-named-type-insertion-default"></a>
<a id="example-backfill-and-change-a-vector-insertion-default"></a>
<a id="example-default-an-object-or-array-on-insertion"></a>

### Give a field a default

A default fills a field that an insert leaves out. Setting one changes no stored document:

```sql
BEGIN MIGRATION 5;
ALTER COLLECTION [Shop].[Reviews] ALTER FIELD [Text] SET DEFAULT 'No comment';
COMMIT MIGRATION;
```

```sql
INSERT INTO [Shop].[Reviews] ([Sku]: 'HOM-3002', [Stars]: 4) RETURNING [Stars], [Text];
```

Returns:

| Stars | Text |
|---|---|
| 4 | 'No comment' |

A default can be an object, an array, a vector or `NOW`. `ADD FIELD … DEFAULT` gives the stored documents the value too, and `DROP DEFAULT` removes it ([defaults](dml.md#defaults), [SET DEFAULT](ddl.md#set-default-and-drop-default)).

<a id="example-21b-virtual-computed-columns"></a>
<a id="example-index-a-derived-value"></a>
<a id="example-structured-computed-results"></a>
<a id="example-base-computed-values-from-subtype-fields"></a>

### Derive a field from others

A computed field holds an expression of the document's other fields. `STORED` writes its value with the document, so an index can hold it:

```sql
BEGIN MIGRATION 6;
ALTER COLLECTION [Shop].[Lines] ADD FIELD [Total] DECIMAL AS ([Quantity] * [UnitPrice]) STORED;
CREATE INDEX ON [Shop].[Lines] ([Total]);
COMMIT MIGRATION;
```

```sql
FROM [Shop].[Lines] WHERE [Total] >= 1490 ORDER BY [Total] DESC, [Sku] SELECT [Sku], [Total];
```

Returns:

| Sku | Total |
|---|---|
| 'ELE-2001' | 2490 |
| 'ELE-2001' | 2490 |
| 'CMP-1101' | 1490 |
| 'CMP-1101' | 1490 |

A write never names a computed field. Without `STORED`, the value is computed at each read ([computed columns](ddl.md#computed-columns)).

<a id="types-inheritance-and-subtypes"></a>
<a id="declare-the-types-and-the-subtypes"></a>
<a id="write-and-query-the-subtypes"></a>
<a id="example-29-create-type--reuse-a-field-set-as-a-field-of-type-or-a-collection-base"></a>
<a id="example-multiple-inheritance-and-an-explicit-row-lifetime"></a>
<a id="example-change-reusable-type-nullability"></a>
<a id="example-evolve-an-owned-nested-field-in-a-named-type"></a>

### Reuse a set of fields

A named type is a set of fields you declare once. A field of the type holds them as an object, and a collection that `EXTENDS` it holds them as its own fields:

```sql
BEGIN MIGRATION 7;
CREATE TYPE [Shop].[Address] AS (
  [Street] STRING NOT NULL,
  [City] STRING NOT NULL,
  [Country] STRING NOT NULL
);
ALTER COLLECTION [Shop].[Orders] ADD FIELD [ShipTo] [Shop].[Address];
COMMIT MIGRATION;
```

```sql
UPDATE [Shop].[Orders]
SET ([ShipTo]: ([Street]: 'Storgatan 12', [City]: 'Uppsala', [Country]: 'SE'))
WHERE [Id] = '10000000-0000-4000-8000-000000000003';
FROM [Shop].[Orders] WHERE [ShipTo].[City] = 'Uppsala' SELECT [CustomerId], [ShipTo].[Street] AS [Street];
```

Returns:

| CustomerId | Street |
|---|---|
| 1 | 'Storgatan 12' |

`ALTER TYPE` changes every field and collection of the type in one migration. A type can `EXTENDS` other types, and a `CHECK` of the type applies wherever it is used ([named types](composite-types.md)).

<a id="example-25-add-a-subtype-to-an-existing-polymorphic-collection"></a>
<a id="example-26-modeling-partition-vs-overlap--subtype-or-separate-collection"></a>
<a id="example-worked-example--partition-subtype"></a>
<a id="example-worked-example--overlap-separate-facet-collections"></a>
<a id="example-subtlety-a-parent-can-have-both-axes"></a>

### Add a subtype

`ADD SUBTYPE` adds a variant to a collection with subtypes, and the stored documents keep theirs:

```sql
BEGIN MIGRATION 8;
ALTER COLLECTION [Shop].[Payments] ADD SUBTYPE [voucher] ([Code] STRING NOT NULL);
COMMIT MIGRATION;
```

```sql
INSERT INTO [Shop].[Payments] SUBTYPE [voucher] (
  [OrderId]: '10000000-0000-4000-8000-000000000002', [Amount]: 100, [Code]: 'SPRING-26'
);
FROM [Shop].[Payments] GROUP BY SUBTYPE ORDER BY [_type] SELECT [_type] AS [Kind], COUNT(*) AS [Payments];
```

Returns:

| Kind | Payments |
|---|---|
| 'card' | 3 |
| 'invoice' | 1 |
| 'voucher' | 1 |

Make the variants subtypes when each document is exactly one of them, as each payment is a card, an invoice or a voucher. When a document can be in several at once, keep each in a collection of its own that refers to it ([subtypes](polymorphism.md), [ADD SUBTYPE](ddl.md#add-subtype)).

<a id="example-independent-relationships-at-a-shared-subtype-path"></a>

### Let each subtype refer to its own collection

Fields of one name in different subtypes are different fields, so each can refer to another collection:

```sql
BEGIN MIGRATION 9;
CREATE COLLECTION [Shop].[Tasks] WITH SCHEMA ([Id] INT32 PRIMARY KEY)
WITH SUBTYPE [call] ([Ref] INT32 NOT NULL REFERENCES [Shop].[Customers])
WITH SUBTYPE [review] ([Ref] INT32 NOT NULL REFERENCES [Shop].[Categories])
WITH SUBTYPE [note] ([Ref] INT32 NULLABLE);
COMMIT MIGRATION;
```

```sql
INSERT INTO [Shop].[Tasks] SUBTYPE [call] ([Id]: 1, [Ref]: 2);
INSERT INTO [Shop].[Tasks] SUBTYPE [review] ([Id]: 2, [Ref]: 4);
INSERT INTO [Shop].[Tasks] SUBTYPE [note] ([Id]: 3, [Ref]: 99);
FROM [Shop].[Tasks] ORDER BY [Id] SELECT SUBTYPE, [Id];
```

Returns:

| _type | Id |
|---|---|
| 'call' | 1 |
| 'review' | 2 |
| 'note' | 3 |

A `[call]` names a customer and a `[review]` a category, each checked against its own collection, and a `[note]`'s `[Ref]` names nothing. A `[review]` of a category that does not exist is refused:

```sql
-- fails with FK_VIOLATION
INSERT INTO [Shop].[Tasks] SUBTYPE [review] ([Id]: 4, [Ref]: 99);
```

The three `[Ref]` fields have different schemas, so a query that reads `[Ref]` across them fails with [`TYPE_MISMATCH`](errors.md#type_mismatch). Give such fields distinct names when one column must hold them ([subtypes](polymorphism.md)):

```sql
-- fails with TYPE_MISMATCH
FROM [Shop].[Tasks] SELECT [Id], [Ref];
```

<a id="example-21b-add-a-foreign-key-or-array-to-an-existing-collection"></a>
<a id="example-add-an-all-or-none-array-object-foreign-key"></a>

### Add a reference to an existing collection

A field added with `REFERENCES` holds the key of a document of the collection it names, which every write checks:

```sql
BEGIN MIGRATION 10;
ALTER COLLECTION [Shop].[Products] ADD FIELD [CategoryId] INT32
  REFERENCES [Shop].[Categories] ON REMOVE SetNull;
COMMIT MIGRATION;
```

```sql
UPDATE [Shop].[Products] SET ([CategoryId]: 4) WHERE [Sku] = 'ELE-2001';
FROM [Shop].[Products] [p]
JOIN [Shop].[Categories] [c] ON [p].[CategoryId] = [c].[Id]
SELECT [p].[Sku] AS [Sku], [c].[Name] AS [Category];
```

Returns:

| Sku | Category |
|---|---|
| 'ELE-2001' | 'Audio' |

The stored documents read NULL, or the field's `DEFAULT`. A reference inside an array of objects with `MATCH FULL` is set in every element or in none ([references](ddl.md#references)).

<a id="example-pinned-string-references"></a>
<a id="example-12-pinned-fk--bind-to-a-specific-version"></a>
<a id="example-pinned-array-fk--multiple-bound-versions-per-row"></a>
<a id="example-pinned-fk-in-a-polymorphic-extension-subtype"></a>
<a id="example-index-a-pinned-reference-inside-array-objects"></a>

### Refer to one version of a document

A pinned reference names a document of a temporal collection and one of its revisions, so it keeps naming that version when a later one replaces it:

```sql
BEGIN MIGRATION 11;
ALTER COLLECTION [Shop].[Lines] ADD FIELD [PriceRef] STRING
  PINNED REFERENCES [Shop].[Prices];
COMMIT MIGRATION;
```

```sql
UPDATE [Shop].[Lines] SET ([PriceRef]: PIN('CMP-1102', 2))
WHERE [Id] = '20000000-0000-4000-8000-000000000004';
FROM [Shop].[Lines] WHERE [PriceRef].[Revision] = 2 SELECT [Sku], [PriceRef];
```

Returns:

| Sku | PriceRef |
|---|---|
| 'CMP-1102' | PIN('CMP-1102', 2) |

An array can hold pinned references, each with its own revision, and an index can hold them ([pinned references](ddl.md#pinned-references-pinned-references)).

<a id="example-124b-array-element-gin-index-for-membership-queries"></a>
<a id="example-124c-arrays-owned-by-collection-subtypes"></a>
<a id="example-124d-indexing-through-repeated-array-boundaries"></a>
<a id="example-index-a-scalar-shared-by-array-element-subtypes"></a>
<a id="example-index-an-array-inside-a-polymorphic-object"></a>
<a id="example-cover-row-fields-for-array-membership"></a>
<a id="example-compound-array-payloads-and-posting-statistics"></a>

### Index an array's elements

An index of `[Tags][]` holds each element, so a query for an element seeks it rather than reading every document. `INCLUDE` copies fields into the index, which then answers the query alone:

```sql
BEGIN MIGRATION 12;
CREATE INDEX ON [Shop].[Products] ([Tags][]) INCLUDE ([Name]);
COMMIT MIGRATION;
```

```sql
FROM [Shop].[Products] WHERE [Tags][] IN ('usb-c') ORDER BY [Sku] SELECT [Sku], [Name];
```

Returns:

| Sku | Name |
|---|---|
| 'CMP-1101' | 'Mechanical keyboard' |
| 'CMP-1102' | 'Ergonomic mouse' |

The index serves equality, `IN` and ranges on any element. An element of an array of objects, a nested array and an array that only some subtypes have are indexed the same way ([array-element indexes](indexes.md#array-element-indexes)).

<a id="example-partial-index-excluding-listed-values"></a>
<a id="example-partial-index-for-a-string-subset"></a>
<a id="example-boolean-partial-index"></a>
<a id="example-partial-index-for-a-like-pattern"></a>

### Index only some documents

A partial index holds the documents its `WHERE` keeps, and serves a query whose condition implies it. A `UNIQUE` partial index makes a value unique among those documents only:

```sql
BEGIN MIGRATION 13;
CREATE UNIQUE INDEX ON [Shop].[Reviews] ([Sku]) WHERE [Stars] = 5;
COMMIT MIGRATION;
```

```sql
-- fails with UNIQUE_VIOLATION
INSERT INTO [Shop].[Reviews] ([Sku]: 'ELE-2001', [Stars]: 5);
```

A second review of 4 stars is no conflict. The filter takes comparisons, `IN` and `NOT IN`, `LIKE`, `STARTSWITH`, `CONTAINS`, `AND`, `OR` and `NOT` ([partial indexes](indexes.md#partial-indexes)).

<a id="example-30-transactional-audit-trigger-with-old-and-new-row-images"></a>
<a id="example-validate-before-a-row-changes"></a>
<a id="example-multiple-trigger-statements-and-events"></a>
<a id="example-conditional-trigger-using-both-row-images"></a>

### Keep a log of changes with a trigger

A trigger runs its statements in the transaction of the write that sets it off, with the document before the write as `OLD` and after it as `NEW`. Log each change of an order's status:

```sql
BEGIN MIGRATION 14;
CREATE COLLECTION [Shop].[StatusLog] WITH SCHEMA (
  [Id] GUID PRIMARY KEY SEQUENTIAL,
  [OrderId] GUID NOT NULL,
  [From] [Shop].[OrderStatus] NOT NULL,
  [To] [Shop].[OrderStatus] NOT NULL
);
CREATE TRIGGER [log_status] ON [Shop].[Orders] AFTER UPDATE
WHEN (NEW.[Status] != OLD.[Status]) AS BEGIN
  INSERT INTO [Shop].[StatusLog] ([OrderId]: NEW.[Id], [From]: OLD.[Status], [To]: NEW.[Status])
END;
COMMIT MIGRATION;
```

```sql
UPDATE [Shop].[Orders] SET ([Status]: 3) WHERE [Id] = '10000000-0000-4000-8000-000000000003';
FROM [Shop].[StatusLog] SELECT ENUM_LABEL([From]) AS [Before], ENUM_LABEL([To]) AS [After];
```

Returns:

| Before | After |
|---|---|
| 'Paid' | 'Shipped' |

The log and the order commit or roll back together. A trigger can run on `INSERT OR UPDATE`, hold several statements, and run `BEFORE` the write ([triggers](triggers.md)).

<a id="example-evolve-a-source-used-by-an-incremental-materialized-view"></a>
<a id="example-materialized-view-recipes"></a>
<a id="example-rename-materialized-sources-and-backings-in-one-migration"></a>
<a id="example-incremental-wildcard-and-array-element-projection"></a>

### Keep a summary up to date

An incremental materialized view stores a query's result and updates it with each write of its source:

```sql
BEGIN MIGRATION 15;
CREATE MATERIALIZED VIEW [Shop].[ProductSales]
WITH (REFRESH = INCREMENTAL, PRIMARY KEY = [Sku]) AS
FROM [Shop].[Lines] GROUP BY [Sku]
SELECT [Sku], COUNT(*) AS [Lines], SUM([Quantity]) AS [Units];
COMMIT MIGRATION;
```

```sql
FROM [Shop].[ProductSales] ORDER BY [Sku] SELECT [Sku], [Lines], [Units];
```

Returns:

| Sku | Lines | Units |
|---|---|---|
| 'CMP-1101' | 2 | 2 |
| 'CMP-1102' | 2 | 3 |
| 'ELE-2001' | 2 | 2 |

A change to the source's schema reaches the view in the same migration, and a rename keeps its rows. The [materialized views](materialized-views.md) page has worked migrations of chains, refreshes, replacements and renames.

## Time

<a id="temporal-audit-trail"></a>
<a id="example-4-as-of-temporal-snapshot"></a>
<a id="example-5-audit-trail-across-all-of-yesterday"></a>

### Read the data as it was

`AS OF` reads each document's version that was valid at an instant:

```sql
FROM [Shop].[Prices] AS OF '2026-02-01T00:00:00Z' ORDER BY [Sku] SELECT [Sku], [Price];
```

Returns:

| Sku | Price |
|---|---|
| 'CMP-1101' | 1490 |
| 'CMP-1102' | 790 |
| 'ELE-2001' | 2690 |
| 'HOM-3002' | 290 |

<a id="join-with-temporal-propagation"></a>

A join reads every temporal collection it joins at the `FROM` relation's `AS OF` too, while a collection that keeps no history reads its current documents. The price list of 1 February beside today's prices:

```sql
FROM [Shop].[Prices] [p] AS OF '2026-02-01T00:00:00Z'
JOIN [Shop].[Products] [x] ON [p].[Sku] = [x].[Sku]
ORDER BY [x].[Name]
SELECT [x].[Name] AS [Product], [p].[Price] AS [Then], [x].[Price] AS [Now];
```

Returns:

| Product | Then | Now |
|---|---|---|
| 'Aurora headphones' | 2690 | 2490 |
| 'Ceramic mug set' | 290 | 290 |
| 'Ergonomic mouse' | 790 | 690 |
| 'Mechanical keyboard' | 1490 | 1490 |

Only `AS OF` reaches the joined collections: under `IN BETWEEN` they read their current versions ([temporal relations](joins.md#temporal-relations)).

`IN BETWEEN` reads every version valid at some point between two instants, a document's history:

```sql
FROM [Shop].[Prices]
IN BETWEEN '2026-01-01T00:00:00Z' AND '2026-12-31T00:00:00Z'
WHERE [Sku] = 'ELE-2001'
ORDER BY [Meta].[ValidFrom]
SELECT [Price], [Meta].[ValidFrom] AS [From], [Meta].[ValidTo] AS [To];
```

Returns:

| Price | From | To |
|---|---|---|
| 2690 | '2026-01-01T00:00:00Z' | '2026-03-01T00:00:00Z' |
| 2490 | '2026-03-01T00:00:00Z' | NULL |

A filter on `[Meta].[ValidFrom]` keeps the versions that began in a period, such as one day ([temporal queries](temporal.md), [Meta fields](system-collections.md#meta-fields)).

<a id="scheduled-pricing"></a>

### Schedule a price change

An `UPDATE` with `VALID FROM` a future instant takes effect then. Each update replaces the version valid at its instant and keeps that version's end, so a campaign price and the return to the regular price are two updates, in either order:

```sql
UPDATE [Shop].[Prices] SET ([Price]: 2190)
WHERE [Sku] = 'ELE-2001' VALID FROM '2099-11-27T00:00:00Z';
UPDATE [Shop].[Prices] SET ([Price]: 2490)
WHERE [Sku] = 'ELE-2001' VALID FROM '2099-12-01T00:00:00Z';
FROM [Shop].[Prices]
IN BETWEEN '2026-03-01T00:00:00Z' AND '2100-01-01T00:00:00Z'
WHERE [Sku] = 'ELE-2001'
ORDER BY [Meta].[ValidFrom]
SELECT [Price], [Meta].[ValidFrom] AS [From], [Meta].[ValidTo] AS [To];
```

Returns:

| Price | From | To |
|---|---|---|
| 2490 | '2026-03-01T00:00:00Z' | '2099-11-27T00:00:00Z' |
| 2190 | '2099-11-27T00:00:00Z' | '2099-12-01T00:00:00Z' |
| 2490 | '2099-12-01T00:00:00Z' | NULL |

See [temporal collections](dml.md#temporal-collections).

<a id="unscheduling-a-mistakenly-scheduled-change"></a>

### Cancel a scheduled change

`CANCEL VERSION` removes a version that has not taken effect, and `UPDATE PREVIOUS VALID TO NULL` lets the version before it run on, so the timeline has no gap:

```sql
CANCEL VERSION AT '2099-12-01T00:00:00Z' FROM [Shop].[Prices]
WHERE [Sku] = 'ELE-2001'
UPDATE PREVIOUS VALID TO NULL;
FROM [Shop].[Prices]
IN BETWEEN '2026-03-01T00:00:00Z' AND '2100-01-01T00:00:00Z'
WHERE [Sku] = 'ELE-2001'
ORDER BY [Meta].[ValidFrom]
SELECT [Price], [Meta].[ValidFrom] AS [From], [Meta].[ValidTo] AS [To];
```

Returns:

| Price | From | To |
|---|---|---|
| 2490 | '2026-03-01T00:00:00Z' | '2099-11-27T00:00:00Z' |
| 2190 | '2099-11-27T00:00:00Z' | NULL |

A version that has taken effect stays for the queries of the past: end it with `DELETE … AT` instead ([CANCEL VERSION](dml.md#cancel-version)).

<a id="correct-the-past-backdate-a-fix"></a>

### Correct the past

An `UPDATE` with `VALID FROM` an instant in the past corrects history from that instant to the end of the version valid then, and leaves the later versions alone:

```sql
UPDATE [Shop].[Prices] SET ([Price]: 750)
WHERE [Sku] = 'CMP-1102' VALID FROM '2026-02-01T00:00:00Z';
FROM [Shop].[Prices]
IN BETWEEN '2026-01-01T00:00:00Z' AND '2026-12-31T00:00:00Z'
WHERE [Sku] = 'CMP-1102'
ORDER BY [Meta].[ValidFrom]
SELECT [Price], [Meta].[ValidFrom] AS [From], [Meta].[ValidTo] AS [To];
```

Returns:

| Price | From | To |
|---|---|---|
| 790 | '2026-01-01T00:00:00Z' | '2026-02-01T00:00:00Z' |
| 750 | '2026-02-01T00:00:00Z' | '2026-02-15T00:00:00Z' |
| 690 | '2026-02-15T00:00:00Z' | NULL |

To correct a period alone, `INSERT … VALID FROM <instant> TO <instant>` writes a version over it, and the version it splits keeps its body on either side ([temporal collections](dml.md#temporal-collections)).

<a id="soft-delete--temporal-resurrection"></a>

### End a document, and bring it back

`DELETE … AT` ends a document's current version at an instant, and the history before it stays. An insert with `VALID FROM` a later instant brings the document back:

```sql
DELETE FROM [Shop].[Prices] WHERE [Sku] = 'HOM-3002' AT '2026-04-01T00:00:00Z';
INSERT INTO [Shop].[Prices] ([Sku]: 'HOM-3002', [Price]: 320) VALID FROM '2026-05-01T00:00:00Z';
FROM [Shop].[Prices]
IN BETWEEN '2026-01-01T00:00:00Z' AND '2026-12-31T00:00:00Z'
WHERE [Sku] = 'HOM-3002'
ORDER BY [Meta].[ValidFrom]
SELECT [Price], [Meta].[ValidFrom] AS [From], [Meta].[ValidTo] AS [To];
```

Returns:

| Price | From | To |
|---|---|---|
| 290 | '2026-01-01T00:00:00Z' | '2026-04-01T00:00:00Z' |
| 320 | '2026-05-01T00:00:00Z' | NULL |

See [DELETE](dml.md#delete).

<a id="monthly-billing--last-active-tier-per-day-per-customer"></a>
<a id="example-14-top-n-per-group-with-last-per"></a>

### Take the last version of each period

`LAST PER` keeps one version for each period, the last one valid in it, which turns a history into one row a day or a month:

```sql
FROM [Shop].[Prices]
IN BETWEEN '2026-01-01T00:00:00+01:00' AND '2026-04-01T00:00:00+02:00'
WHERE [Sku] = 'CMP-1102'
LAST PER MONTH IN TIMEZONE 'Europe/Stockholm'
SELECT [Price], [Meta].[ValidFrom] AS [From];
```

Returns:

| Price | From |
|---|---|
| 790 | '2025-12-31T23:00:00Z' |
| 690 | '2026-01-31T23:00:00Z' |

Each row's `[Meta].[ValidFrom]` is its period's start, local midnight in the zone `IN TIMEZONE` names, and the bounds are written in that zone's offset. A period in which nothing changed has no row of its own: the row of the last change stands for it, as February's 690 stands for March here ([LAST PER](temporal.md#last-per-temporal-downsampling)).

<a id="highest-salary-per-month"></a>

### Answer once for each month

A `SERIES` of months drives a query for each month, which reads the data as it was at the month's start:

```sql
FROM SERIES '2026-01-01T00:00:00Z' TO '2026-04-01T00:00:00Z' EVERY 1 MONTH [m]
CROSS APPLY (
  FROM [Shop].[Prices] AS OF [m].[Start]
  ORDER BY [Price] DESC, [Sku]
  LIMIT 1
  SELECT [Sku], [Price]
) AS [top]
SELECT CAST([m].[Start] AS DATEONLY) AS [Month], [top].[Sku], [top].[Price];
```

Returns:

| Month | Sku | Price |
|---|---|---|
| '2026-01-01' | 'ELE-2001' | 2690 |
| '2026-02-01' | 'ELE-2001' | 2690 |
| '2026-03-01' | 'ELE-2001' | 2490 |

To keep ties, rank inside a `WITH` query and keep rank 1:

```sql
WITH [Ranked] AS (
  FROM SERIES '2026-01-01T00:00:00Z' TO '2026-04-01T00:00:00Z' EVERY 1 MONTH [m]
  CROSS APPLY (FROM [Shop].[Prices] AS OF [m].[Start] SELECT [Sku], [Price]) AS [p]
  SELECT CAST([m].[Start] AS DATEONLY) AS [Month], [p].[Sku] AS [Sku],
    RANK() OVER (PARTITION BY [m].[Start] ORDER BY [p].[Price] DESC) AS [Rank]
)
FROM [Ranked] WHERE [Rank] = 1 ORDER BY [Month], [Sku] SELECT [Month], [Sku];
```

Returns:

| Month | Sku |
|---|---|
| '2026-01-01' | 'ELE-2001' |
| '2026-02-01' | 'ELE-2001' |
| '2026-03-01' | 'ELE-2001' |

`AS OF DATEADD('SECOND', -1, [m].[End])` reads each month's closing state instead, and `IN BETWEEN [m].[Start] AND [m].[End]` every version valid during it ([per-period reads](temporal.md#per-period-reads), [SERIES](series.md)).

## Concurrency

<a id="batch-upsert-with-optimistic-concurrency"></a>
<a id="example-8-atomic-compare-and-swap-with-optimistic-concurrency"></a>

### Change a document only if nobody else did

Read the document's revision with its fields, and write with `EXPECTED REVISION`, which fails if another write came first:

```sql
FROM [Shop].[Products] WHERE [Sku] = 'CMP-1101' SELECT [Stock], [Meta].[Revision] AS [Revision];
```

Returns:

| Stock | Revision |
|---|---|
| 40 | 2 |

```sql
UPDATE [Shop].[Products] SET ([Stock]: [Stock] - 1)
WHERE [Sku] = 'CMP-1101' EXPECTED REVISION 2
RETURNING [Stock], [Meta].[Revision];
```

Returns:

| Stock | Meta |
|---|---|
| 39 | ([Revision]: 3, [Sealed]: FALSE, [CreatedAt]: <instant>, [SchemaVersion]: 1) |

The same statement again fails, since the revision moved on:

```sql
-- fails with REVISION_MISMATCH
UPDATE [Shop].[Products] SET ([Stock]: [Stock] - 1)
WHERE [Sku] = 'CMP-1101' EXPECTED REVISION 2;
```

A program binds the key and the revision it read as parameters. Read the document again and decide whether the change still applies. `SKIP IF UNCHANGED` leaves a document alone when the write would not change it ([concurrency control](dml.md#concurrency-control)).

## Live updates

<a id="live-dashboard-wiring"></a>
<a id="example-18-subscribe-to-changes"></a>
<a id="example-parameterized-plugin-channel-subscription"></a>

### Watch a collection for changes

`SUBSCRIBE` sends the connection a notification for each committed change of the documents its filter keeps. A dashboard watches the paid orders, whose status is 2:

```sql
SUBSCRIBE TO [Shop].[Orders] WHERE [Status] = 2;
```

A change is sent when the document before it or after it meets the filter, so an order that leaves the paid status is sent too. A detail pane that shows a product with its category's name watches the documents the product references. `SUBSCRIBE TO DEPENDENCY` sends a notification when one of them changes, here category 4, Audio, which an [earlier recipe](#add-a-reference-to-an-existing-collection) set, and not when the product itself does:

```sql
SUBSCRIBE TO DEPENDENCY [Shop].[Products] WHERE [Sku] = 'ELE-2001';
```

A plain `SUBSCRIBE TO [Shop].[Products] WHERE [Sku] = 'ELE-2001'` beside it reports the product's own changes ([SUBSCRIBE TO DEPENDENCY](subscriptions.md#subscribe-to-dependency)).

Each `SUBSCRIBE` answers with its subscription's id, which `UNSUBSCRIBE` takes when the pane closes. A session numbers its subscriptions from `sub_0000000000000001`, so the dependency subscription's is the second:

```sql
UNSUBSCRIBE 'sub_0000000000000002';
```

A plugin's events arrive the same way, by `SUBSCRIBE TO PLUGIN '<plugin id>' CHANNEL '<channel>'`. Each client delivers the notifications to the program ([subscriptions](subscriptions.md)).

## Operations

<a id="full-db-maintenance-cycle"></a>

### Back up a database, then compact it

Take a backup first, then move the documents together and give the free space back to the file system. Each is a statement of its own, outside a transaction:

```sql
BACKUP TO '/backups/shop-before-compaction.mnemic';
DEFRAGMENT;
SHRINK;
```

See [maintenance](maintenance.md) and [back up and restore](../backup-restore.md).

<a id="example-20-auth-admin-minimal-sequence"></a>

### Give a user access to one database

A user signs in with a password and holds roles, each on one database or on the server:

```sql
CREATE USER [alice] WITH PASSWORD 'correct-horse-battery';
GRANT [Reader] TO [alice] ON DATABASE [shop];
LIST GRANTS;
```

Returns:

| Username | RoleName | DatabaseName | GrantedAt |
|---|---|---|---|
| 'alice' | 'Reader' | 'shop' | <instant> |

```sql
REVOKE [Reader] FROM [alice] ON DATABASE [shop];
DROP USER [alice];
```

See [users and roles](auth-admin.md).

<a id="introspect-the-schema-via-system-virtual-collections"></a>
<a id="example-15-schema-discovery-on-an-unknown-collection"></a>

### Read the schema

`DESCRIBE COLLECTION [Shop].[Customers]` returns one row that describes a collection, with its fields in `Fields`. The system collections describe the whole schema, such as a collection's indexes:

```sql
FROM [Mnemic].[Indexes] WHERE [CollectionName] = '[Shop].[Products]' ORDER BY [IndexName]
SELECT [IndexName], [Kind], [IsUnique];
```

Returns:

| IndexName | Kind | IsUnique |
|---|---|---|
| 'arraytyped1_Tags' | 'ArrayInverted' | FALSE |
| 'pk' | 'PrimaryKey' | TRUE |

`[Mnemic].[Collections]`, `[Mnemic].[Enums]`, `[Mnemic].[Migrations]`, `[Mnemic].[ForeignKeys]` and `[Mnemic].[CollectionStats]` describe the rest ([system collections](system-collections.md)).

<a id="example-31-merge-and-replay-exact-migration-history"></a>

### Replay the migration history

`SCRIPT MIGRATION` returns the statements of a range of migrations, which build the same schema on another database:

```sql
SCRIPT MIGRATION 0 TO 2;
```

Returns:

| Script |
|---|
| ... |

The one row's `Script` holds the migrations' schema statements, from `BEGIN MIGRATION 0` on, with a NUL character (U+0000) between each two, so the table shows it as `...`. A program splits the script at each NUL and runs each part that is not empty on the other database.

`MERGE MIGRATION` joins a range of migrations into one, keeping each one's statements ([MERGE MIGRATION](migrations.md#merge-migration), [SCRIPT MIGRATION](migrations.md#script-migration)).

## See also

- [The sample database](sample-database.md) — the collections and data the recipes run on
- [Queries](queries.md) — `FROM`, `WHERE`, `ORDER BY` and `SELECT`
- [Insert, update and delete](dml.md) — inserts, updates, upserts and deletes
- [Migrations](migrations.md) — changing the schema
- [Temporal queries](temporal.md) — reading and writing history
- [Errors](errors.md) — each code a recipe can fail with
