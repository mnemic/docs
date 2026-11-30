# Joins and APPLY

Combine the rows of several collections with `JOIN`, and run a query once for each row of another with `CROSS APPLY` and `OUTER APPLY`.

A join pairs each row of the `FROM` relation with the rows of another relation whose key equals its own: `ON` states one equality, a field on each side. A plain `SELECT` over a join returns nested rows, an `outer` object with the first relation's fields and an `inner` object with the joined relation's, and any `AS` item flattens the whole result into columns. These examples run on the [sample database](sample-database.md):

```sql
FROM [Shop].[Orders] [o]
JOIN [Shop].[Customers] [c] ON [o].[CustomerId] = [c].[Id]
ORDER BY [o].[PlacedAt]
SELECT [o].[PlacedAt] AS [PlacedAt], [c].[Name] AS [Customer];
```

Returns:

| PlacedAt | Customer |
|---|---|
| '2026-03-02T09:15:00Z' | 'Ada Lindqvist' |
| '2026-03-10T14:40:00Z' | 'Bruno Costa' |
| '2026-03-18T08:05:00Z' | 'Ada Lindqvist' |
| '2026-03-20T19:30:00Z' | 'Chen Wei' |

The same join without `AS` keeps each relation's fields in its own object:

```sql
FROM [Shop].[Orders] [o]
JOIN [Shop].[Customers] [c] ON [o].[CustomerId] = [c].[Id]
ORDER BY [o].[PlacedAt]
SELECT [o].[PlacedAt], [c].[Name];
```

Returns:

| outer | inner |
|---|---|
| ([PlacedAt]: '2026-03-02T09:15:00Z') | ([Name]: 'Ada Lindqvist') |
| ([PlacedAt]: '2026-03-10T14:40:00Z') | ([Name]: 'Bruno Costa') |
| ([PlacedAt]: '2026-03-18T08:05:00Z') | ([Name]: 'Ada Lindqvist') |
| ([PlacedAt]: '2026-03-20T19:30:00Z') | ([Name]: 'Chen Wei') |

Each relation keeps its alias in every clause, so qualify each field with it, as `[o].[PlacedAt]` does.

## JOIN

<a id="syntax-join"></a>
<a id="join-1"></a>

`JOIN` pairs the rows whose keys are equal, `LEFT JOIN` also keeps an outer row that matches nothing, with a NULL `inner`, and `CROSS JOIN` pairs every row with every row.

```
FROM <relation> [<alias>]
  { [INNER] JOIN <relation> [<alias>] ON <field> = <field> [OMIT INNER KEY]
  | LEFT JOIN <relation> [<alias>] ON <field> = <field> [OMIT INNER KEY]
  | CROSS JOIN <relation> [<alias>] } ...
```

`INNER JOIN` is a synonym of `JOIN`. An order without a payment keeps its row under `LEFT JOIN`, with NULL for the payment's fields:

```sql
FROM [Shop].[Orders] [o]
LEFT JOIN [Shop].[Payments] [p] ON [o].[Id] = [p].[OrderId]
ORDER BY [o].[PlacedAt]
SELECT [o].[PlacedAt] AS [PlacedAt], [p].[Amount] AS [Paid];
```

Returns:

| PlacedAt | Paid |
|---|---|
| '2026-03-02T09:15:00Z' | 3870 |
| '2026-03-10T14:40:00Z' | 1490 |
| '2026-03-18T08:05:00Z' | 690 |
| '2026-03-20T19:30:00Z' | NULL |

Joins chain, and every alias stays in scope for each later `JOIN` and for the clauses after the joins:

```sql
FROM [Shop].[Lines] [l]
JOIN [Shop].[Orders] [o] ON [l].[OrderId] = [o].[Id]
JOIN [Shop].[Products] [p] ON [l].[Sku] = [p].[Sku]
WHERE [o].[CustomerId] = 1
ORDER BY [o].[PlacedAt], [p].[Name]
SELECT [p].[Name] AS [Product], [l].[Quantity] AS [Quantity];
```

Returns:

| Product | Quantity |
|---|---|
| 'Aurora headphones' | 1 |
| 'Ergonomic mouse' | 2 |
| 'Ergonomic mouse' | 1 |

`CROSS JOIN` takes no `ON`. Here it repeats a customer once per value of a series, and `SERIES 1 TO 4` yields 1, 2 and 3, since its `TO` is exclusive ([SERIES](series.md#series)):

```sql
FROM [Shop].[Customers] [c]
CROSS JOIN SERIES 1 TO 4 [s]
WHERE [c].[Id] = 1
ORDER BY [s].[Value]
SELECT [c].[Name] AS [Name], [s].[Value] AS [Copy];
```

Returns:

| Name | Copy |
|---|---|
| 'Ada Lindqvist' | 1 |
| 'Ada Lindqvist' | 2 |
| 'Ada Lindqvist' | 3 |

### Rules

- A joined relation is a stored collection, a plain view, a CTE, a `[Mnemic].*` [system collection](system-collections.md) or a [`SERIES`](series.md#series) whose bounds read no field of the joined relations, as in `JOIN SERIES 1 TO 100 [s] ON [o].[Slot] = [s].[Value]`.
- A system collection is read once per statement, before the planner orders the join, as the same point-in-time view it gives as a `FROM` source. It works in every join form, `APPLY` body and correlated `EXISTS` or `IN`.
- A derived table cannot be joined: `JOIN (FROM …) [x] ON …` fails with [`SYNTAX_ERROR`](errors.md#syntax_error), also under `LEFT JOIN` and `CROSS JOIN`. Name the query in a `WITH` and join the CTE, as below, make it the `FROM` relation (`FROM (FROM …) [x] JOIN …`), or read it per row as an [APPLY](#cross-apply) body.
- `ORDER BY`, `SKIP` and `LIMIT` apply to the joined result, not to the `FROM` relation before joining.
- Each alias is distinct. An alias that repeats the `FROM` alias or an earlier `JOIN`'s fails with [`SYNTAX_ERROR`](errors.md#syntax_error) and the message `JOIN relation qualifier 'o' collides with an existing qualifier in the FROM clause at position N. Pick a distinct alias for each joined relation.` A self-join gives the collection two aliases.
- A query holds at most 16 `JOIN` and `APPLY` clauses, and a 17th fails with [`LIMIT_EXCEEDED`](errors.md#limit_exceeded).

```sql
WITH [paid] AS (FROM [Shop].[Payments] WHERE [Amount] > 1000 SELECT [OrderId], [Amount])
FROM [Shop].[Orders] [o]
JOIN [paid] [p] ON [o].[Id] = [p].[OrderId]
ORDER BY [o].[PlacedAt]
SELECT [o].[CustomerId] AS [Customer], [p].[Amount] AS [Paid];
```

Returns:

| Customer | Paid |
|---|---|
| 1 | 3870 |
| 2 | 1490 |

### Keys

An `ON` equality names one field of an outer relation, the `FROM` relation or an earlier join's, and one field of the relation the `JOIN` introduces. A key compares as the same two fields of one row compare, on every join strategy:

- Numbers compare by value across `INT8`, `INT16`, `INT32`, `INT64`, `DECIMAL`, `FLOAT32` and `FLOAT64`, never rounded through `FLOAT64`: integer `9007199254740993` does not join floating-point `9007199254740992.0`, while decimal `0.5` joins floating-point `0.5`. A key pair of two numeric types never reads the joined collection by its primary key, even when the inner key is that key ([join order and algorithms](#join-order-and-algorithms)).
- A STRING key and a number key join on the number's canonical text ([comparison value notes](queries.md#comparison-value-notes)): `[a].[Code] = [b].[N]` pairs `'1'` with 1, never `'01'` or `'1.0'`, and a DECIMAL `1.0` pairs with `'1.0'` only. This holds for an `ON` key, a top-level `WHERE` equality between two relations and a recursive CTE's key, and such a key never uses a primary-key read. A NaN or infinite key has no text, so it fails with [`INVALID_VALUE`](errors.md#invalid_value) where a present STRING key meets it, and joins nothing where none does.
- A NULL key, also one below a NULL parent object, matches another NULL key and no present value, so a `CROSS JOIN` filtered by the same equalities returns the same rows. A `LEFT JOIN` null-extends an outer row only when no inner row matches.
- Other keys take one scalar type on both sides, and an OBJECT or ARRAY is no key. Keys of incompatible types fail with [`TYPE_MISMATCH`](errors.md#type_mismatch) before any row is read, and the engine never compares the stored bytes of two types.
- A key that the relation's subtypes declare must have the same type in every subtype that declares it. A subtype that does not declare the key leaves the others valid. A conflict fails with [`TYPE_MISMATCH`](errors.md#type_mismatch) before any row is read, also over empty inputs.
- A key is the complete path relative to its relation: `[s].[s].[Code]` reads the field `s.Code` of the relation `[s]`.

```sql
-- fails with TYPE_MISMATCH
FROM [Shop].[Orders] [o]
JOIN [Shop].[Customers] [c] ON [o].[Id] = [c].[Name];
```

The message names both keys: `Cannot JOIN 'Id' (GUID) to 'Name' (STRING): the key types have incompatible equality domains. Join equal scalar types or compatible numeric types.`

### Qualified and unqualified fields

A relation's qualifier is its alias, or the CTE's name for a CTE written without one. It names that relation in every clause and on every plan, whatever order the planner joins in:

- An unqualified field binds to the one relation that declares it. A name that two relations declare fails with [`AMBIGUOUS_FIELD`](errors.md#ambiguous_field), and the message `WHERE field 'Sku' is ambiguous in the joined result. Use an alias-qualified path.`
- A qualified field stays bound to its relation, and a field of the same name on another relation never makes it ambiguous.
- Outside `ON`, a relation's short or full collection name names it too, and so does the CTE name of a CTE written with an alias, when no qualifier claims that spelling. The latest relation that carries the name wins. A qualifier that spells another relation's collection name claims it: in `FROM [Shop].[Orders] JOIN [Shop].[Payments] [Orders] ON [Id] = [Orders].[OrderId]`, `[Orders]` is the payments, and `[Shop].[Orders].[CustomerId]` reads the orders.
- Qualifiers resolve before fields, so an OBJECT field named like another relation never captures a reference. Address such an OBJECT through its own relation, as `[d].[Items].[Name]`.
- A leading segment that names no relation and no declared field is part of the field's name, never a qualifier to drop: with no relation `[x]`, `[x].[Code]` fails with [`UNKNOWN_FIELD`](errors.md#unknown_field) in every clause.

```sql
-- fails with AMBIGUOUS_FIELD
FROM [Shop].[Lines] [l]
JOIN [Shop].[Products] [p] ON [l].[Sku] = [p].[Sku]
WHERE [Sku] = 'CMP-1101';
```

Inside `ON`, only a qualifier names a relation:

- A leading segment is a qualifier when it names the `FROM` alias, an earlier join's alias, the current join's alias, or a CTE written without an alias in one of those places. Otherwise the whole operand is a path: `[bogus].[Id]` is the field `bogus.Id`, and with `FROM [Shop].[Orders] [o]`, `[Orders].[Id]` is the field `Orders.Id`. Both fail with [`UNKNOWN_FIELD`](errors.md#unknown_field) and the message `Cannot JOIN on 'Orders.Id': field does not exist in outer relation.`
- When both operands are qualified, one names an outer relation and the other the relation the `JOIN` introduces, on either side of `=`. Two outer relations, or the joined relation twice, fail with [`SYNTAX_ERROR`](errors.md#syntax_error).
- With one qualified operand, the other takes the opposite side. With none, the left key is the outer key and the right key the inner key.
- An unqualified outer key reads the `FROM` relation on the first join. On a later join it reads the one earlier relation that declares its whole path, so a key that two declare fails with [`AMBIGUOUS_FIELD`](errors.md#ambiguous_field), and one that none declares with [`UNKNOWN_FIELD`](errors.md#unknown_field). A spelling such as `[outer].[Id]` is such an unqualified path, never a row address.
- A stored relation joins on its body, so a key under its `Meta` is an unknown field. A CTE's or derived table's own `Meta` column is an ordinary column.
- A missing or incompatible key is named relative to the relation that owns it, by statement validation, `EXPLAIN` and execution.

### Fields a relation does not declare

A name the relation does not declare fails with [`UNKNOWN_FIELD`](errors.md#unknown_field) in every clause that reads the joined rows, before any row is read and over empty inputs too, as a single source's `WHERE` refuses one. A name is undeclared when no subtype of its relation declares it, a CTE or derived input does not publish it, the `FROM` relation has no such metadata field (`[i].[Meta].[Nope]`), or, unqualified, no relation declares it.

The message names the field as written, by the clause that reads it:

| Clause | Message |
|---|---|
| A `WHERE` comparison with a value | `Query filter field 'Nope' does not exist in the collection schema.` |
| A `WHERE` comparison of two fields | `WHERE field-to-field equality references 'c.Nope', which does not resolve in the joined result.` |
| A `WHERE` expression | `Unknown field 'c.Nope' in WHERE expression.` |
| A `SELECT` with an `AS` or computed item, or `DISTINCT` | `SELECT field 'c.Nope' could not be resolved in the joined result. Use alias-qualified paths (e.g. [alias].[Field]).` |
| A plain `SELECT` path | `Column 'Nope' does not exist. Available columns: ...`, listing its relation's fields |
| `ORDER BY` | `Cannot sort by 'c.Nope': field does not exist in the joined result schema.` |
| `GROUP BY` | `GROUP BY field 'c.Nope' does not resolve in the joined result.` |
| An aggregate's argument | `Aggregate Sum field 'c.Nope' does not resolve in the joined result.` |
| A `SELECT` item beside `GROUP BY` | `SELECT field 'c.Nope' does not exist in the source schema.` |
| An APPLY body's outer reference | `Unknown outer field 'c.Nope' in subquery.` |
| A `WHERE` subquery's outer reference | `Unknown outer field 'c.Nope' in predicate subquery.` |

- A `WHERE` leaf's unknown name is reported before its operator's and value's checks, `GROUP BY` keys in written order and then each aggregate's inputs after the `WHERE`, and all of them before a `LAST PER` refusal ([`INVALID_STATEMENT`](errors.md#invalid_statement)).
- A declared field that a row lacks reads NULL: a field of another subtype, also a nested leaf whose parent the subtypes declare differently, the null side of a `LEFT JOIN`, and a NULL value, so `[c].[Email] IS NULL` matches those rows.
- A field the relation's subtypes declare with different types fails with [`TYPE_MISMATCH`](errors.md#type_mismatch) on every plan, never as an unknown field, and the message names it as written. As an `ORDER BY` key it reads `Cannot sort by 'g.Rating': field has incompatible schemas across polymorphic subtypes.`
- In a flattened projection, such a field reads `SELECT field 'g.Rating' has incompatible schemas across polymorphic subtypes. A JOIN projection has one fixed output schema, so every subtype declaration of the field must be structurally identical.`
- A plain nested projection of such a field reports its relation's own text: `Column 'Rating' has incompatible schemas across polymorphic subtypes; use distinct extension names or a common field schema before projecting it.`
- A parameter compared with a subtype field must suit at least one subtype that declares it. Each row compares by its own subtype's type, and a value that cannot compare with that type does not match the row.
- A qualified field names the same declared field whatever join tree runs, also when an `OR` across relations makes the predicate run after the join, and in a `MATCH` path.
- The `Body` rule of [nested field access](queries.md#nested-field-access) applies after the qualifier: an alias, also one named `Body`, first selects its relation, then a leading `Body` is shorthand only where no subtype of that relation declares a `Body` field. A declared field claims its whole path, so a missing child never falls back to a field of the same name elsewhere.

### Joined rows and metadata

A joined row's `Meta` is the `FROM` relation's. A joined relation's metadata reaches the result only through a CTE that projects it as a column:

```sql
WITH [c] AS (FROM [Shop].[Customers] SELECT [Id], [Meta].[Revision] AS [Revision])
FROM [Shop].[Orders] [o]
JOIN [c] ON [o].[CustomerId] = [c].[Id]
ORDER BY [o].[PlacedAt]
SELECT [o].[PlacedAt] AS [PlacedAt], [c].[Revision] AS [CustomerRevision];
```

Returns:

| PlacedAt | CustomerRevision |
|---|---|
| '2026-03-02T09:15:00Z' | 1 |
| '2026-03-10T14:40:00Z' | 1 |
| '2026-03-18T08:05:00Z' | 1 |
| '2026-03-20T19:30:00Z' | 1 |

- The `FROM` relation's `[Meta].[ValidFrom]`, `[Meta].[ValidTo]`, `[Meta].[Revision]`, `[Meta].[CreatedAt]`, `[Meta].[CreatedBy]`, `[Meta].[Sealed]` and `[Meta].[SchemaVersion]` work in the `WHERE`, `ORDER BY`, `SELECT` and aggregates after the joins. A raw row path reaches them too, since each `JOIN` nests the relations before it under `outer`: `[outer].[Meta].[Revision]` after one join, `[outer].[outer].[Meta].[Revision]` after two.
- A joined relation's `Meta` path fails with [`FEATURE_NOT_SUPPORTED`](errors.md#feature_not_supported) wherever a clause reads the joined rows, whether it names the relation by alias, by collection name or by a raw `inner` path, and on every plan the join runs. The message names the path as written: `Filtering by '[Meta]' on the inner side of a JOIN is not supported (path: 'c.Meta.Revision'). Pre-filter the inner collection in a CTE and join the CTE: ...`
- Where a clause reads a completed result, as the `ORDER BY` of a `DISTINCT` or grouped result, `HAVING`, a grouping key or an aggregate's argument does, a joined relation's `Meta` path is an unknown field, [`UNKNOWN_FIELD`](errors.md#unknown_field).
- A raw `outer` or `inner` path in the `WHERE` names the relation that its place in the written order holds, as that relation's alias would, whatever order the planner joins in. It never searches another relation, so a field only another relation declares is absent from it.

```sql
-- fails with FEATURE_NOT_SUPPORTED
FROM [Shop].[Orders] [o]
JOIN [Shop].[Customers] [c] ON [o].[CustomerId] = [c].[Id]
WHERE [c].[Meta].[Revision] = 1;
```

### Subtypes and computed fields

- A computed field of a joined relation is computed before any clause reads it, and plain nested projections and `AS` expressions read the computed values, also over polymorphic inputs. A joined relation keeps its ordinary scan and index when no clause reads its computed fields, and a CTE that names that boundary changes nothing.
- A subtype's field is read from its own relation's row and is NULL in rows of the other subtypes. An unmatched `LEFT JOIN` side is NULL too: `= NULL` matches an absent relation, an absent subtype field, a NULL parent and a NULL leaf, and `!= NULL` requires a present value. These filters run before counting, aggregation, ordering and paging.
- Each join key, and each subtype field a result projects or orders by, must have one type across the subtypes that declare it. A nested key of one type stays usable in later joins when its parent OBJECT differs between the subtypes, while projecting the whole OBJECT requires one declaration.
- A row-wise `WHERE` and `MATCH` read a path through each row's own subtype, but a join key, an ordering and a projection have one fixed type, and refuse a field whose subtypes disagree with [`TYPE_MISMATCH`](errors.md#type_mismatch).
- A present empty `OBJECT ()` stays present in plain, computed, aliased and wildcard output, and a window's `COUNT(field)` counts it. A NULL object, an absent subtype field and an unmatched side stay NULL.

```sql
FROM [Shop].[Orders] [o]
LEFT JOIN [Shop].[Payments] [p] ON [o].[Id] = [p].[OrderId]
WHERE [p].[Last4] = NULL
ORDER BY [o].[PlacedAt]
SELECT [o].[PlacedAt] AS [PlacedAt], [p].[Amount] AS [Amount];
```

Returns:

| PlacedAt | Amount |
|---|---|
| '2026-03-10T14:40:00Z' | 1490 |
| '2026-03-20T19:30:00Z' | NULL |

The invoice has no `[Last4]`, and the fourth order has no payment.

<a id="result-shape"></a>

### Flat and nested results

- A plain `SELECT` over a join returns nested rows, an `outer` and an `inner` object, holding only the selected fields of each. A relation none of whose fields is selected is an empty object, and an unmatched `LEFT JOIN` side is NULL.
- Any `AS` item, renaming (`[o].[Id] AS [OrderId]`) or computing (`[l].[Quantity] * [p].[Price] AS [Total]`), flattens the whole list into one column per item. Name colliding fields with `AS`.
- A plain `SELECT DISTINCT`, a join composed over its joined rows ([joins composed in written order](explain.md#joins-composed-in-written-order)), and `SELECT` aliases that read one another publish flat columns named by each path's leaf, so two selected paths with one leaf, as `SELECT DISTINCT [o].[Id], [c].[Id]`, fail with [`DUPLICATE_NAME`](errors.md#duplicate_name) before any input is read.
- A join whose `WHERE` reads its relations from a correlated subquery composes its joined rows, so its plain `SELECT` publishes flat leaf-named columns and its row without `SELECT` is the written-order `{outer, inner}` row. An `OR` in the subquery, or a CTE over the `FROM` input, does not change that shape.
- A plain item `[a].[Detail].[Code]` in a flat list publishes `Code`, and `[a].[Detail].[Payload]` the whole `Payload` OBJECT with its children.
- A flat column is NOT NULL only when it reads a NOT NULL field of the `FROM` relation through NOT NULL objects ([direct references](queries.md#select-projection)). Every joined relation's column is nullable, whatever join order runs.
- A [recursive CTE](cte.md#recursive-cte) member's plain items are flat leaf-named columns, as in `SELECT [n].[Id], [p].[Ref]`, which publishes `Id` and `Ref`. A set-operation branch keeps the nested shape, which combines with no flat branch ([set operations](queries.md#set-operations--union--intersect--except)).
- A stored, derived or CTE input publishes the same names and types. A nested subtype leaf of one type keeps its type and value through aliases, ordering, windows and correlation, also when the parents' layouts differ.
- A query over a join's result reads only the fields it publishes. A derived table or CTE over a raw join publishes `outer` and `inner`, never the aliases declared inside it.

### Temporal relations

`AS OF` on the `FROM` relation reads every temporal relation of the join at that instant, in a composed and a `NEAREST` query too. The `FROM` relation is temporal itself, so this query reads each product's price as it stood on 1 February:

```sql
FROM [Shop].[Prices] [p] AS OF '2026-02-01T00:00:00Z'
JOIN [Shop].[Products] [x] ON [p].[Sku] = [x].[Sku]
ORDER BY [x].[Name]
SELECT [x].[Name] AS [Product], [p].[Price] AS [Price];
```

Returns:

| Product | Price |
|---|---|
| 'Aurora headphones' | 2690 |
| 'Ceramic mug set' | 290 |
| 'Ergonomic mouse' | 790 |
| 'Mechanical keyboard' | 1490 |

Only `AS OF` propagates, and only from the query the `JOIN` is written in. Under `IN BETWEEN`, with or without `LAST PER`, a joined temporal collection reads its current versions, not the version each range row was valid at. A derived `FROM`'s `AS OF` stays inside its body, so `FROM (FROM [Shop].[Prices] AS OF @t) [a] JOIN [Shop].[Prices] [b] ON [a].[Sku] = [b].[Sku]` reads `[b]` current ([temporal](temporal.md#in-between-temporal-range)). [Read sources](read-sources.md) report each read's versions.

### Extra equalities in WHERE

A top-level `WHERE` equality between fields of two different relations, `[a].[k] = [c].[k]`, is one more join condition, an extra edge that can close a cycle of three relations joined pairwise:

```sql
FROM [Shop].[Orders] [o]
JOIN [Shop].[Lines] [l] ON [o].[Id] = [l].[OrderId]
JOIN [Shop].[Payments] [p] ON [o].[Id] = [p].[OrderId]
WHERE [l].[UnitPrice] = [p].[Amount]
ORDER BY [o].[PlacedAt]
SELECT [o].[PlacedAt] AS [PlacedAt], [l].[Sku] AS [Sku], [p].[Amount] AS [Paid];
```

Returns:

| PlacedAt | Sku | Paid |
|---|---|---|
| '2026-03-10T14:40:00Z' | 'CMP-1101' | 1490 |
| '2026-03-18T08:05:00Z' | 'CMP-1102' | 690 |

- The planner can use the equality as an edge only when the top-level `AND` chain requires it. Inside `OR` or `NOT` it is a row predicate over the joined rows, since an edge taken from one `OR` branch would drop the rows another branch admits.
- Its operands follow the rules of [keys](#keys): declared fields of one equality domain, or a STRING and a number, keyed on the number's text. An undeclared or ambiguous operand, a joined relation's metadata and two unrelated types ([`TYPE_MISMATCH`](errors.md#type_mismatch)) are refused before any row is read, with the operands named as written, whether or not the join is composed over its rows.
- A comparison of an array element path, as `[a].[Tags][] = [c].[Code]`, is never an edge. It compares each element with the other row's value, in the `WHERE` and in an APPLY's `ON`.
- Other field comparisons, such as `[Price] > [Cost]`, work over one collection too, in a write's `WHERE`, `HAVING` and an aggregate's `FILTER`. In a join's `HAVING` and `FILTER` they read the completed rows and add no edge.

<a id="grouping-and-distinct-over-a-join"></a>

### Grouping and DISTINCT over a join

`GROUP BY`, aggregates, `HAVING` and `SELECT DISTINCT` work over a join, a CTE and a system collection as over one collection. Qualify grouping keys and aggregate arguments with the relation's alias:

```sql
FROM [Shop].[Lines] [l]
JOIN [Shop].[Orders] [o] ON [l].[OrderId] = [o].[Id]
GROUP BY [o].[CustomerId]
ORDER BY [Customer]
SELECT [o].[CustomerId] AS [Customer], SUM([l].[Quantity] * [l].[UnitPrice]) AS [Total];
```

Returns:

| Customer | Total |
|---|---|
| 1 | 4560 |
| 2 | 1490 |
| 3 | 3980 |

- A grouping key's output name is its leaf, so `[o].[CustomerId]` publishes `CustomerId`. Two keys with one leaf, as in `GROUP BY [o].[Id], [c].[Id]`, fail with [`DUPLICATE_NAME`](errors.md#duplicate_name) unless distinct aliases name them or the `SELECT` leaves them out. A key the `SELECT` leaves out does not collide with an aggregate's alias, while a selected one does, as in `SELECT [o].[CustomerId], COUNT(*) AS [CustomerId]`.
- Grouping runs after the `WHERE` and before `ORDER BY`, `SKIP` and `LIMIT`. `HAVING` reads grouping paths, unambiguous key leaves and aggregate aliases, and a bare aggregate alias wins over a key of the same name: write `HAVING [Revenue] > 10000` beside `SUM([Amount]) AS [Revenue]`, not an aggregate call.
- A grouped `SELECT` returns only the selected columns. Its expressions run after `HAVING` over the keys and completed aggregate aliases, as `SUM([Amount]) AS [Total], [Total] * 2 AS [Doubled]` does, and a correlated subquery or window reads the emitted keys, also ones a join alias qualifies. Without `DISTINCT`, an unselected key can still order the result.
- `SELECT DISTINCT` compares only the selected columns, after `HAVING` and the projection, so two groups with the same selected total are one row. Its `ORDER BY` keys must be selected, and paging and the total count see the distinct rows.
- Over a join, a `DISTINCT` result's own column names come first: `ORDER BY [Name] SELECT DISTINCT [p].[Name]` names that column even when several relations declare `Name`. A qualified key, as `[p].[Name]` or `[Products].[Name]`, must address a selected path and names its column, and a key that does neither is an unknown field of the result.
- A key that names an output column reads its children too, so `ORDER BY [Body].[Size] SELECT DISTINCT [d].[Body]` orders by the selected `Body` OBJECT's `Size`. Under a declared `Body` field, `SELECT DISTINCT [Body].[Code]` reads that field's `Code`, never a top-level `Code`.
- `DISTINCT` does not make ungrouped source fields valid beside aggregates, and `COLLECT_ARRAY` keeps a structured input's whole element schema.

<a id="join-order-and-plans"></a>

### Join order and algorithms

- The planner chooses the order and shape of an all-inner join, including a bushy tree that joins two partial results, from fresh [`ANALYZE`](analyze.md) statistics, and from the collections' row counts when the statistics are stale. Run `ANALYZE` on joined collections for better plans. Written order never changes the rows.
- Qualified references, and raw `[outer]` and `[inner]` paths, name the same relation on every plan. A raw path names the relation written at its place: in a join of three, `[outer].[inner]` is the second.
- A raw or plain nested result follows the chosen `{outer, inner}` tree. A result whose `ORDER BY`, `SELECT` or wildcard modifiers read a raw path keeps the written order, also when another query reads it as a derived table, CTE, view or set-operation branch, so `[d].[outer].[inner].[x]` names the second written relation on every plan. Flatten fields with `AS` for a result whose shape no plan changes.
- [Read sources](read-sources.md#entries) report no entry under the envelope of such a raw result over two or more joins, and report one at each relation's place when a derived table reads it.
- The engine picks each join's algorithm when it runs. An equality on the joined collection's primary key reads that collection by key for each outer row, and switches to a hash join once those reads reach the collection's row count, so a long outer side costs at most about twice the cheaper of the two.
- A joined temporal collection read at a snapshot, which every engine takes by default ([What a server transaction gets](transactions.md#what-a-server-transaction-gets)), takes a hash join instead. Any other `JOIN`, and a primary-key join whose keys have different types, reads a joined collection of at most 50 rows once into a nested loop, and a larger one into a hash join.
- Above the engine's in-memory bound, a join's hash tables, sorts and counts spill to temporary files in the server's spill directory ([`--spill-dir`](../configuration.md#standalone-server-arguments)), and `EXPLAIN ANALYZE` reports the bytes in `SpilledBytes` ([EXPLAIN ANALYZE](explain.md#explain-analyze)).

<a id="omit-inner-key"></a>

### OMIT INNER KEY

`OMIT INNER KEY` after an `INNER JOIN`, `JOIN` or `LEFT JOIN` equality removes the joined relation's key from a result that would repeat it, a `SELECT *`, `SELECT [alias].*` or a query without `SELECT`:

```sql
FROM [Shop].[Reviews] [r]
JOIN [Shop].[Products] [p] ON [r].[Sku] = [p].[Sku] OMIT INNER KEY
WHERE [r].[Stars] = 5
SELECT [p].*;
```

Returns:

| Name | Price | Stock | Tags | Dimensions | Embedding |
|---|---|---|---|---|---|
| 'Aurora headphones' | 2490 | 12 | ['wireless'] | ([Width]: 180, [Height]: 200, [Depth]: 80) | VECTOR[0.9, 0.1, 0] |

- The inner relation is the one the written `JOIN` introduces, even when its key stands on the left of `=` or the planner joins in another order. The key is the leaf its `ON` operand resolves to under the `Body` rule of [nested field access](queries.md#nested-field-access).
- A nested key leaves its parent OBJECT and the key's siblings: after `ON [d].[Id] = [i].[Dims].[W] OMIT INNER KEY`, `SELECT [i].*` keeps `Dims` without `W`. A `REPLACE ([Qty] AS [Dims])` supplies that column's whole value, which the omission then leaves alone, and `RENAME ([Dims] AS [Body])` keeps the omission under the new name.
- A key among a polymorphic object's subtype fields, as in `ON [o].[N] = [p].[Part].[K]`, leaves every subtype that declares the whole path. A subtype that does not declare it keeps its fields, and a key among the object's base fields leaves its subtype fields as they are.
- The object's discriminator, as `[p].[Part].[_type]`, cannot be removed, since its subtype fields are read by it. A result that would publish the object without it fails with [`INVALID_STATEMENT`](errors.md#invalid_statement), while one that does not publish the object returns the rows the join returns.
- Over a polymorphic relation the modifier removes the key from the fields a result publishes, while the relation's `Envelope` keeps the original row with the key. A result that publishes no such field, as for a subtype field of a CTE or derived relation, returns the rows it returns without the modifier.
- An unqualified `SELECT *` with modifiers projects each relation's envelope, `outer` and `inner`, as a nullable column without the key, also after `RENAME ([inner] AS [I])`, and a `REPLACE` of an envelope supplies its whole value.
- The key stays in the query: later joins, the `WHERE`, `ORDER BY`, expressions and an explicit `SELECT [p].[Sku]` read it, and an unqualified name of it stays ambiguous.
- Beside a qualified wildcard, `EXCLUDE ([Sku])` of the key is harmless, while `REPLACE (... AS [Sku])` and `RENAME ([Sku] AS ...)` fail with [`INVALID_STATEMENT`](errors.md#invalid_statement), since the wildcard holds no such slot. So does a wildcard left with no fields.
- `OMIT INNER KEY` is refused on `CROSS JOIN` and `APPLY` with [`SYNTAX_ERROR`](errors.md#syntax_error), and does not count toward the 1,024 targets of the wildcard modifiers.

### Errors

| Code | When | Fix |
|---|---|---|
| [`AMBIGUOUS_FIELD`](errors.md#ambiguous_field) | An unqualified field that more than one relation declares. | Qualify it with its relation's alias. |
| [`UNKNOWN_FIELD`](errors.md#unknown_field) | A field its relation does not declare, in any clause ([fields a relation does not declare](#fields-a-relation-does-not-declare)). | Name a declared field through its alias. |
| [`TYPE_MISMATCH`](errors.md#type_mismatch) | Join keys of incompatible types, or a field whose subtypes declare different types. | Join keys of one type, or `CAST` one of them. |
| [`FEATURE_NOT_SUPPORTED`](errors.md#feature_not_supported) | A joined relation's `Meta` path. | Project the metadata in a CTE and join the CTE. |
| [`DUPLICATE_NAME`](errors.md#duplicate_name) | Two flat columns with one name, as `SELECT DISTINCT [o].[Id], [c].[Id]`. | Name the columns with `AS`. |
| [`INVALID_STATEMENT`](errors.md#invalid_statement) | A `REPLACE` or `RENAME` of a key that `OMIT INNER KEY` removed, or a result that would lose a discriminator. | Read the key explicitly, or leave the modifier out. |
| [`SYNTAX_ERROR`](errors.md#syntax_error) | A repeated alias, a joined derived table, an `ON` whose qualifiers name two outer relations, or `OMIT INNER KEY` after `CROSS JOIN`. | Give each relation its own alias, and join a CTE in place of a derived table. |
| [`INVALID_VALUE`](errors.md#invalid_value) | A NaN or infinite number key meets a STRING key. | Filter out the non-finite keys. |
| [`LIMIT_EXCEEDED`](errors.md#limit_exceeded) | A 17th `JOIN` or `APPLY`. | Join fewer relations, or join a CTE that holds some of them. |

## CROSS APPLY

<a id="syntax-cross-apply-lateral"></a>
<a id="cross-apply-lateral"></a>

`CROSS APPLY` runs a query once for each outer row, and its body can read that row's fields, such as each order's dearest line:

```
FROM <relation> [<alias>]
  { CROSS | OUTER } APPLY (<query>) AS <alias> [ON <condition>]
```

```sql
-- Each order's dearest line
FROM [Shop].[Orders] [o]
CROSS APPLY (
    FROM [Shop].[Lines]
    WHERE [OrderId] = [o].[Id]
    ORDER BY [UnitPrice] DESC
    LIMIT 1
    SELECT [Sku], [UnitPrice]
) AS [top]
ORDER BY [o].[PlacedAt]
SELECT [o].[PlacedAt] AS [PlacedAt], [top].[Sku] AS [Sku];
```

Returns:

| PlacedAt | Sku |
|---|---|
| '2026-03-02T09:15:00Z' | 'ELE-2001' |
| '2026-03-10T14:40:00Z' | 'CMP-1101' |
| '2026-03-18T08:05:00Z' | 'CMP-1102' |
| '2026-03-20T19:30:00Z' | 'ELE-2001' |

`CROSS APPLY` drops an outer row whose body returns no row, and `OUTER APPLY` keeps it with a NULL inner side, so every field read from that side is NULL:

```sql
-- Each order's payment; the order without one keeps its row
FROM [Shop].[Orders] [o]
OUTER APPLY (
    FROM [Shop].[Payments]
    WHERE [OrderId] = [o].[Id]
    SELECT [Amount]
) AS [pay]
ORDER BY [o].[PlacedAt]
SELECT [o].[PlacedAt] AS [PlacedAt], [pay].[Amount] AS [Paid];
```

Returns:

| PlacedAt | Paid |
|---|---|
| '2026-03-02T09:15:00Z' | 3870 |
| '2026-03-10T14:40:00Z' | 1490 |
| '2026-03-18T08:05:00Z' | 690 |
| '2026-03-20T19:30:00Z' | NULL |

A CTE can name an APPLY's result without a `SELECT`, and the main query reads its two columns, `outer` and `inner`:

```sql
WITH [applied] AS (
    FROM [Shop].[Orders] [o]
    CROSS APPLY (
        FROM [Shop].[Lines]
        WHERE [OrderId] = [o].[Id]
        SELECT [Sku], [Quantity]
    ) AS [line]
)
FROM [applied]
ORDER BY [outer].[PlacedAt] DESC, [inner].[Sku]
SKIP 0 LIMIT 3
SELECT [outer].[CustomerId] AS [Customer], [inner].[Sku] AS [Sku], [inner].[Quantity] AS [Quantity];
```

Returns:

| Customer | Sku | Quantity |
|---|---|---|
| 3 | 'CMP-1101' | 1 |
| 3 | 'ELE-2001' | 1 |
| 1 | 'CMP-1102' | 1 |

Use APPLY where the inner rows depend on the outer row in a way a `JOIN`'s equality cannot state, such as the top rows per outer row or a lookup by a computed value.

### Rules

- The body's `WHERE`, `SELECT` list and temporal instant (`AS OF`, `IN BETWEEN`) can read `[<outer alias>].[<field>]`, which is the current outer row's field with its declared type. An unaliased `[o].[N]` in the body's `SELECT` is named `N`.
- The body can read the `FROM` relation and earlier joins. A later join's alias cannot change an earlier reference, and the APPLY's own alias is not in scope inside its body.
- A nested query keeps its own enclosing rows: a reference to an alias of the body binds to the body's row, also when it shadows an outer alias, and an `EXISTS`, scalar or `IN` subquery that reads the outer row only through a nested APPLY or a selected expression is still correlated.
- The body is one query. A set operation written as the body, as `CROSS APPLY (FROM … UNION FROM …) AS [x]`, fails with [`SYNTAX_ERROR`](errors.md#syntax_error), also under `OUTER APPLY`, `JOIN LATERAL` and `LEFT JOIN LATERAL`. Make it the body's derived `FROM` relation instead: `CROSS APPLY (FROM (FROM … UNION FROM …) [u] SELECT [u].[Id]) AS [x]`, whose branches may read the outer row.
- Without a `SELECT`, the result has two columns, `outer` and `inner`, the outer row and the body's row. In the query's clauses, the aliases name the two sides, and raw `[outer]` and `[inner]` paths name them too.
- The optional `ON` is a condition over the current pair, which may read earlier aliases, parameters, expressions and subqueries. It runs after the body's ordering and paging, only `TRUE` makes a match, and `OUTER APPLY` keeps one NULL inner side for an outer row whose pairs all fail, even when the body returned rows. `ON TRUE` matches every pair.
- A condition that must keep an `OUTER APPLY` row with a NULL inner side belongs in its `ON`: in the `WHERE` it discards the row.
- `JOIN LATERAL` and `INNER JOIN LATERAL` are `CROSS APPLY`, and `LEFT JOIN LATERAL` is `OUTER APPLY`. A view's stored text, its `BodyText` ([the catalog](views.md#the-catalog)), writes `APPLY`.
- JOIN and APPLY chain in one `FROM`, up to the 16 clauses a query holds. A stored collection, CTE, derived table or system collection can supply the outer rows. The `WHERE`, grouping, `HAVING`, projection, windows, ordering and paging read the joined result, and per-outer-row ordering and paging belong inside the body.
- Over a query that reads an APPLY's result through a CTE or derived table, only the published fields are visible, never the producing query's aliases or the fields it left out.
- A request's total count counts the joined result: `CROSS APPLY` leaves out an outer row with no inner match, and `OUTER APPLY` counts its NULL-inner row. A counted request reads the whole result before returning its first row, while a request without a count streams.

### Nesting

Queries nest at most 100 levels deep, counting derived tables, set operations, CTE definitions, APPLY bodies, `EXISTS`, scalar and list subqueries:

- Every derived source, set-operation branch, `WITH` body, CTE definition and nested query is a level. A chain of derived set operations, each in a branch of the one before, takes three levels per derived table, so 33 fit, and a chain of `WITH` clauses, each inside the previous CTE's definition, takes two per `WITH`, so 50 fit.
- Deeper text fails with [`LIMIT_EXCEEDED`](errors.md#limit_exceeded) when the statement parses. Every statement within the bound runs, and an embedded caller that has already used most of its stack is refused with [`LIMIT_EXCEEDED`](errors.md#limit_exceeded) instead of ending the process.
- A chain of references, a CTE that reads the one before it or a view that reads another view, is no nesting and has no such bound. The views a statement reads do not count toward the 9,362 definitions a `WITH` list holds ([CTEs](cte.md#syntax-ctes)).

### Errors

| Code | When | Fix |
|---|---|---|
| [`UNKNOWN_FIELD`](errors.md#unknown_field) | The body reads an outer field its relation does not declare, with the message `Unknown outer field 'Nope' in subquery.` | Name a declared field through the outer relation's alias. |
| [`SYNTAX_ERROR`](errors.md#syntax_error) | The body is a set operation, or `OMIT INNER KEY` follows the APPLY. | Make the set operation the body's derived `FROM` relation. |
| [`LIMIT_EXCEEDED`](errors.md#limit_exceeded) | Queries nest deeper than 100 levels, or a 17th `JOIN` or `APPLY` ([nesting](#nesting)). | Name inner queries with `WITH`, which chains them without nesting. |

### Details

- `ON` and the body's correlations resolve an alias before the `Body` shorthand, also an alias named `[Body]`. A declared `[Body]` field of the chosen relation is a real field, and a missing child never resolves to a field of the same name elsewhere.
- `ON` and correlations can read a nested subtype leaf of one type when its parent OBJECT differs between subtypes. A comparison other than an array's needs one compatible declaration across the subtypes, also in a literal `IN` or `NOT IN` list, while an array comparison and `MATCH` read each row's own subtype fields, including a pinned reference's `Id` and `Revision`.
- The joined columns are bound before any row is returned, without running the body or its functions, so an empty outer source calls no function of the body. Field, operator and parameter mistakes, such as an unknown field ([`UNKNOWN_FIELD`](errors.md#unknown_field)) or an operand of the wrong type ([`TYPE_MISMATCH`](errors.md#type_mismatch)), fail before any row is returned, also over empty inputs and when a predicate short-circuits.
- `EXPLAIN` shows a `CrossApply` or `OuterApply` row, with the body's collection's document count as the worst case per outer row. The body's row shows the access path chosen for a placeholder of the outer value's type, which a real value or other statistics can change. `EXPLAIN ANALYZE` adds a `LateralApply(<collection>)` stage with its `RowsProduced` and `ElapsedMicros`, which slow-query attribution also counts ([EXPLAIN](explain.md#notes)).

## Common mistakes

<a id="detailed-syntax-and-execution"></a>
<a id="usage-pitfalls"></a>

<a id="pitfall-cross-apply-vs-outer-apply"></a>

### CROSS APPLY vs OUTER APPLY

`CROSS APPLY` drops an outer row whose body returns no row, and `OUTER APPLY` keeps it with a NULL inner side: choose by whether such rows belong in the result ([CROSS APPLY](#cross-apply)).

<a id="pitfall-lateral-apply-composition"></a>

### Lateral-apply composition

A condition that must keep an `OUTER APPLY` row with a NULL inner side belongs in the APPLY's `ON`: moved to the `WHERE`, it discards the row ([CROSS APPLY](#cross-apply)).

<a id="pitfall-join-projection-shape-nested-vs-flat"></a>

### JOIN projection shape: nested vs flat

A plain `SELECT [o].[Id], [c].[Name]` returns `outer` and `inner` objects, and any `AS` item flattens the whole list ([flat and nested results](#flat-and-nested-results)).

<a id="pitfall-omit-inner-key-does-not-hide-the-key-from-the-query"></a>

### `OMIT INNER KEY` does not hide the key from the query

`OMIT INNER KEY` removes the key only from a wildcard or implicit result: later joins, the `WHERE`, `ORDER BY` and an explicit `SELECT` still read it ([OMIT INNER KEY](#omit-inner-key)).

<a id="pitfall-group-by--aggregates--distinct-work-over-joins-and-ctes"></a>

### GROUP BY / aggregates / DISTINCT work over JOINs and CTEs

Grouping over a join needs alias-qualified keys and aggregate arguments, and distinct aliases for keys that share a leaf ([grouping and DISTINCT over a join](#grouping-and-distinct-over-a-join)).

<a id="pitfall-bare-field-names-after-a-join-error-when-ambiguous"></a>

### Bare field names after a JOIN error when ambiguous

An unqualified name that two joined relations declare fails with [`AMBIGUOUS_FIELD`](errors.md#ambiguous_field), and a self-join makes every name collide, so qualify every field after a join ([qualified and unqualified fields](#qualified-and-unqualified-fields)).

<a id="pitfall-fieldfield-where-is-a-join-edge-not-a-filter"></a>

### Field=field WHERE is a join edge, not a filter

A top-level `WHERE [a].[k] = [c].[k]` between two relations is an extra join edge, while the same equality inside `OR` or `NOT` is a row filter ([extra equalities in WHERE](#extra-equalities-in-where)).

## See also

- [Queries](queries.md) — `FROM`, `WHERE`, `ORDER BY` and `SELECT`, which work over joined rows too
- [WITH queries](cte.md) — naming a joined or applied result for reuse
- [Temporal queries](temporal.md) — `AS OF` across joined temporal collections
- [SERIES](series.md) — generated rows as a joined relation
- [EXPLAIN](explain.md) — the join plan the planner picks
