# Array queries

Find rows by their arrays' elements, test several conditions on one element with `MATCH`, count matching elements, and edit an array in place.

`[Tags][]` reads the elements of the array `[Tags]`, and a condition on it holds when any element meets it. The examples on this page run on the [sample database](sample-database.md):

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

Shopping carts hold an array of objects, each with an array of its own, and an array of pinned prices. This page's examples also need:

```sql
BEGIN MIGRATION 1;
CREATE COLLECTION [Shop].[Carts] WITH SCHEMA (
  [Id] INT32 PRIMARY KEY,
  [Items] ARRAY OBJECT (
    [Sku] STRING NOT NULL,
    [Quantity] INT32 NOT NULL,
    [Labels] ARRAY STRING NOT NULL DEFAULT []
  ) NOT NULL DEFAULT [],
  [Quotes] ARRAY STRING PINNED REFERENCES [Shop].[Prices]
);
COMMIT MIGRATION;

INSERT INTO [Shop].[Carts] (
  ([Id]: 1,
   [Items]: [([Sku]: 'ELE-2001', [Quantity]: 1, [Labels]: ['gift']),
             ([Sku]: 'CMP-1102', [Quantity]: 3)],
   [Quotes]: [PIN('ELE-2001', 2), PIN('CMP-1102', 2)]),
  ([Id]: 2,
   [Items]: [([Sku]: 'CMP-1101', [Quantity]: 2, [Labels]: ['gift', 'urgent'])],
   [Quotes]: [PIN('CMP-1101', 1)]),
  ([Id]: 3)
);
```

<a id="any-element-semantics"></a>

## Element predicates

An element predicate compares the elements of an array, or a field of each object in it, with a value, and holds when any element matches.

```
<array>[] <operator> <value> [ANY | ALL]
<array>[].<field> <operator> <value> [ANY | ALL]
```

The operator is `=`, `!=`, `<`, `<=`, `>`, `>=`, `IN`, `NOT IN`, `LIKE`, `NOT LIKE`, `BETWEEN`, `CONTAINS`, `STARTSWITH`, `IS NULL` or `IS NOT NULL`. Without a quantifier, `ANY` applies, and [`ALL`](#all--every-element-must-satisfy) asks for every element:

```sql
FROM [Shop].[Carts]
WHERE [Items][].[Quantity] > 2
SELECT [Id];
```

Returns:

| Id |
|---|
| 1 |

Each `[]` reaches one array level, so `[Items][].[Labels][]` reads the labels of every item:

```sql
FROM [Shop].[Carts]
WHERE [Items][].[Labels][] = 'urgent'
SELECT [Id];
```

Returns:

| Id |
|---|
| 2 |

### Rules

- Two element predicates are independent: in `[Items][].[Sku] = 'ELE-2001' AND [Items][].[Quantity] = 3` one item may meet the first and another the second. Use [`MATCH`](#match--correlated-array-predicates) where one element must meet both.
- A negative operator is existential too: `['a', 'b']` matches `[Tags][] NOT IN ('a')`, since `'b'` lies outside the list, so the rows it returns are not the complement of `[Tags][] IN ('a')`. Add `ALL` to ask that every element lie outside it.
- `IS NULL` and `IS NOT NULL` are synonyms of `= NULL` and `!= NULL`, also inside `MATCH` and a counting `LENGTH`, with the same quantifiers: `[Items][] IS NOT NULL ALL` tests every element.
- A present empty `OBJECT` `()` is a value, apart from NULL, under `ANY`, `ALL`, `MATCH`, `IN (NULL)`, `NOT IN (NULL)` and a counting `LENGTH`, so `LENGTH([Items][] != NULL)` counts it. A field a subtype lacks, and a NULL parent, read NULL.
- An empty array has no element that matches, and a NULL array matches no element predicate, under either quantifier.
- `LIKE` and `NOT LIKE` keep their whole pattern rules, including `ESCAPE` ([LIKE](queries.md#pattern-matching-with-like)), and a quantifier applies to each element's match.
- An element path is a predicate's operand, never a value of its own ([element paths read no single value](queries.md#array-element-paths-read-no-single-value)). Select the array `[Items]`, or test its elements in a predicate.

### Errors

| Code | When | Fix |
|---|---|---|
| [`FEATURE_NOT_SUPPORTED`](errors.md#feature_not_supported) | An element path stands where one value is read: a `SELECT` or `RETURNING` item (`SELECT [Items][]`), a `GROUP BY`, `ORDER BY` or window key, an aggregate argument (`COUNT([Tags][])`), a function's operand (`UPPER([Tags][])`), a `SET` value or a computed field. | Select the array, or test its elements in a predicate. |
| [`TYPE_MISMATCH`](errors.md#type_mismatch) | `[Id]` or `[Revision]` of an array that holds no pinned references: ``[Tags][].[Revision]` is only valid on pinned-FK arrays. `Tags` is a non-pinned array — filter on element values directly.`` | Compare the elements, as `[Tags][] = 'x'`. |
| [`INVALID_VALUE`](errors.md#invalid_value) | A literal that names no value of the element's type, as `NOW` against a numeric element in `[Items][].[Quantity] = NOW` ([orderings and literals](queries.md#orderings-and-literals)). | Write a value of the element's type. |

```sql
-- fails with FEATURE_NOT_SUPPORTED
FROM [Shop].[Products]
SELECT [Tags][] AS [Tag];
```

### Details

- An array of arrays and an array inside each object need a `[]` at each level: `<array>[][] = 7` matches any inner element equal to 7, and `[Items][].[Labels][] = 'gift'` any label of any item. Separate comparisons may match in different inner arrays.
- A trailing `ALL` quantifies every `[]` its path crosses. Write a nested `MATCH` for different quantifiers, or several conditions, on one inner element.
- Each element path reads its row's own layout at every depth. Where an array's objects, or objects nested in them, have subtypes, `[]`, `IN`, a counting `LENGTH` and `MATCH` read the leaf with that element's subtype, so another subtype's field of the same name never changes the comparison.
- Each value, and each `IN` member, must be valid for at least one subtype that declares the leaf. A value valid for none fails, and an `IN (FROM …)` list's members follow the same rule.
- Sibling subtypes may give one field name different element types or dimensions. Write each `[]` of the shape you mean, and a row of another shape matches nothing there.
- An index on an array's elements serves `=`, `IN`, a range, `ALL`, `!=`, `NOT IN` and NULL comparisons, and every candidate row is checked against the whole predicate ([indexes](indexes.md), [array indexes](#pitfall-array-element-gin-index-serves-any-membership--equality-in-range)).

<a id="match--correlated-array-predicates"></a>

## MATCH

`MATCH` holds when one element meets every condition of its body, where separate element predicates may each match another element.

```
<array>[] MATCH [ANY | ALL] (<condition>)
```

Cart 1 holds three of `CMP-1102` in one item:

```sql
FROM [Shop].[Carts]
WHERE [Items][] MATCH ([Sku] = 'CMP-1102' AND [Quantity] = 3)
SELECT [Id];
```

Returns:

| Id |
|---|
| 1 |

Cart 1 also holds an `ELE-2001` and a quantity of 3, but in two items. The two separate element predicates each find an item, while `MATCH` finds no item that meets both:

```sql
FROM [Shop].[Carts]
WHERE [Id] = 1
SELECT [Items][].[Sku] = 'ELE-2001' AND [Items][].[Quantity] = 3 AS [TwoItems],
       [Items][] MATCH ([Sku] = 'ELE-2001' AND [Quantity] = 3) AS [OneItem];
```

Returns:

| TwoItems | OneItem |
|---|---|
| TRUE | FALSE |

<a id="nested-array-element-predicates-inside-match"></a>

A body may hold element predicates on an inner array of the element, which test that element's own inner array:

```sql
FROM [Shop].[Carts]
WHERE [Items][] MATCH ([Quantity] >= 2 AND [Labels][] = 'urgent')
SELECT [Id];
```

Returns:

| Id |
|---|
| 2 |

<a id="more-match-patterns"></a>

`[Id]` and `[Revision]` name the two halves of a pinned reference, so `MATCH` reads them from one element:

```sql
FROM [Shop].[Carts]
WHERE [Quotes][] MATCH ([Id] = 'ELE-2001' AND [Revision] >= 2)
SELECT [Id];
```

Returns:

| Id |
|---|
| 1 |

### Rules

- Paths in a body name the element's own fields: `MATCH ([Body].[Code] = 7)` reads the element's `Body` object, never a sibling `Code`.
- A body combines comparisons, nested `MATCH` and `MATCH ALL`, and a counting `LENGTH` with `AND`, `OR`, `NOT` and parentheses. `NOT` keeps an ordered or text comparison with NULL unknown.
- A body takes `IN` and `NOT IN` with a list or a one-column query, correlated or not, `LIKE` with `ESCAPE`, parameters, and `SUBTYPE IS [<name>]`, which tests each element's subtype: an unknown subtype name fails with [`UNKNOWN_OBJECT`](errors.md#unknown_object) instead of matching nothing.
- `MATCH ANY` and `MATCH` are the same, and a stored definition's text always writes the quantifier. `MATCH ALL` asks that every element meet the body.
- A quantifier applies to the scope it follows: `[Outer][] MATCH ALL ([Inner][] = X)` means every outer element has an inner element equal to X, and `[Outer][] MATCH ([Inner][] = X ALL)` means some outer element has every inner element equal to X.
- `[Id]` and `[Revision]` exist only on an array of pinned references, in any case, and take the element key's type and `INT64` ([pinned-array fields](#pitfall-pinned-array-id--revision-pseudo-fields-are-pinned-only)). `[Quotes][]` and `[Quotes][].[Id]` both compare the keys.
- A body holds at most 16,382 conditions, and bodies nest at most 100 deep, the parser's limit.

<a id="all--every-element-must-satisfy"></a>

## ALL

A trailing `ALL` asks that every element meet the predicate, where `ANY`, the default, asks for one:

```sql
FROM [Shop].[Carts]
WHERE [Items][].[Quantity] >= 2 ALL
ORDER BY [Id]
SELECT [Id];
```

Returns:

| Id |
|---|
| 2 |
| 3 |

An empty array meets `ALL`, since none of its elements fails the predicate, so cart 3, which holds no item, is returned. `ALL` also turns a negative operator's meaning around:

```sql
FROM [Shop].[Products]
WHERE [Tags][] NOT IN ('wireless') ALL
ORDER BY [Sku]
SELECT [Sku];
```

Returns:

| Sku |
|---|
| 'CMP-1101' |
| 'HOM-3002' |

- `ALL` works with every operator of an element predicate and inside `MATCH ALL`.
- An empty array meets `ALL` also when no element could match, as with an ordered comparison with NULL or an empty `IN` query. A NULL array meets neither quantifier.
- A trailing `ALL` or `ANY`, or a `MATCH` body, compares the elements with values fixed for the evaluation: literals, parameters and `NOW`, and in `WHERE` also subqueries and an enclosing query's fields ([operands](#quantifier-and-match-operands)).

<a id="length-op-value--count-matching-array-elements"></a>

## Counting matching elements

`LENGTH(<element predicate>)` counts the elements that meet the predicate, and is compared with a count:

```
LENGTH(<array>[] <operator> <value>) <comparison> <count>
LENGTH(<array>[] MATCH (<condition>)) <comparison> <count>
```

```sql
FROM [Shop].[Carts]
WHERE LENGTH([Items][].[Quantity] >= 1) >= 2
SELECT [Id];
```

Returns:

| Id |
|---|
| 1 |

`LENGTH([Items][] MATCH (...))` counts the items whose body holds, not the matches inside their inner arrays:

```sql
FROM [Shop].[Carts]
WHERE LENGTH([Items][] MATCH ([Labels][] = 'gift')) = 1
ORDER BY [Id]
SELECT [Id];
```

Returns:

| Id |
|---|
| 1 |
| 2 |

### Rules

- The inner predicate takes every operator of an element predicate, without a trailing `ALL`: the count already says "every" (`LENGTH(p) = <n>` for an array of `<n>` elements) or "some" (`LENGTH(p) > 0`).
- The count is compared with `=`, `!=`, `<`, `<=`, `>` or `>=`, against a literal, a parameter or a one-column scalar subquery.
- An uncompared `LENGTH(<element predicate>)` fails, with [`SYNTAX_ERROR`](errors.md#syntax_error) in `WHERE` and [`INVALID_STATEMENT`](errors.md#invalid_statement) in an expression, while `LENGTH([Tags])` is the array's length ([`LENGTH` of a condition](functions.md#pitfall-lengthpredicate-count-filter--lengthfield-scalar)).
- An empty array counts zero under any inner predicate. A NULL array is a non-match whatever the comparison, so `LENGTH([Tags][] = 'urgent') = 0` and `< 2` both leave out a row whose `[Tags]` is NULL, and `NOT (...)` selects it. `LENGTH([Tags])` of a NULL array is NULL.
- `LENGTH([Items][] MATCH (...))` takes no outer `ALL`, which fails with [`SYNTAX_ERROR`](errors.md#syntax_error) in `WHERE` and [`INVALID_STATEMENT`](errors.md#invalid_statement) in an expression, while the predicates inside may use `ALL` over their own arrays. `MATCH ALL` over an empty array holds.

### Details

- The count is an `INT64`, and a literal meets it as it meets an `INT64` field. A number compares by its value (`> 1.5` holds for 2), text as the number it names (`= '02'` matches 2, `> '1.0'` holds for 2), text naming no number as a non-match, and `TRUE` and `FALSE` as 1 and 0.
- A timestamp or `NOW` fails: with [`TYPE_MISMATCH`](errors.md#type_mismatch) under an ordering and [`INVALID_VALUE`](errors.md#invalid_value) under `=` and `!=`. A parameter must name an integer, as for an `INT64` field, or fails with [`TYPE_MISMATCH`](errors.md#type_mismatch).
- A scalar subquery returns at most one row, and no row reads NULL, so the comparison matches nothing. Its value, like an enclosing query's field the threshold reads, is a row's value: an integer is the threshold, and any other value meets the count as one row compares a number with it, a fraction as a number and text as the count's canonical text, so `= '02'` matches no count.
- A `GUID`, a time, `BYTES`, an `ARRAY` or an `OBJECT` has no order with a count, so `<`, `<=`, `>` or `>=` against one fails with [`TYPE_MISMATCH`](errors.md#type_mismatch) when the statement is bound, whether or not a row's array or the value is present.
- A body that nests `MATCH` or a counting `LENGTH` with `AND` keeps each inner `MATCH`'s own element, so independent inner comparisons may match different children, and parameters and subqueries keep those scopes.

<a id="element-predicates-in-expressions"></a>

## Element predicates in expressions

An element predicate keeps its `WHERE` meaning wherever an expression stands: in `CASE`, projections, computed fields, `CHECK` constraints and scalar conditions.

```sql
FROM [Shop].[Products]
ORDER BY [Sku]
SELECT [Sku], [Tags][] = 'wireless' AS [Wireless],
       CASE WHEN [Tags][] != 'usb-c' ALL THEN 'no' ELSE 'yes' END AS [UsbC],
       CASE WHEN LENGTH([Tags][] != '') > 1 THEN 'several' ELSE 'few' END AS [Count];
```

Returns:

| Sku | Wireless | UsbC | Count |
|---|---|---|---|
| 'CMP-1101' | FALSE | 'yes' | 'few' |
| 'CMP-1102' | TRUE | 'yes' | 'several' |
| 'ELE-2001' | TRUE | 'no' | 'few' |
| 'HOM-3002' | FALSE | 'no' | 'few' |

The value side may be a field of the same row, or an expression over fields, on either side, and each element is compared with that row's value:

```sql
FROM [Shop].[Carts]
WHERE [Items][].[Quantity] > [Id]
SELECT [Id];
```

Returns:

| Id |
|---|
| 1 |

### Rules

- A `SELECT` item that begins with an element path is such an expression, as are its parenthesized and mirrored spellings: `[Tags][] = 'urgent' AS [Urgent]`, `([Tags][] = 'urgent') AS [Urgent]` and `'urgent' = [Tags][] AS [Urgent]` return one `BOOL` column, while `SELECT [Tags][]` alone fails with [`FEATURE_NOT_SUPPORTED`](errors.md#feature_not_supported).
- A completed quantifier is `TRUE` or `FALSE`, never unknown: a NULL or empty array has no matching element, so `NOT ([Tags][] = 'x')` selects it and `CASE WHEN [Tags][] = 'x'` takes its `ELSE`.
- `BETWEEN` tests its two bounds independently, as in `WHERE`, and `1 < [Items][].[Quantity]` reads as `[Items][].[Quantity] > 1`, with the mirrored operator.
- A row's field as the value works in `WHERE`, `HAVING`, an aggregate `FILTER`, `CASE`, computed and `CHECK` expressions, a write's `WHERE` and a join's `WHERE` or `APPLY` `ON`.
- A trailing `ALL` or `ANY` and a `MATCH` body read with the `WHERE` grammar in an expression too, and keep its quantifier, element scope and NULL rules. A quantified comparison may put the element path on either side: `'hold' != [Tags][] ALL` means `[Tags][] != 'hold' ALL`, and is written in that form.

<a id="quantifier-and-match-operands"></a>

### Operands of a quantifier or MATCH

- A trailing `ANY` or `ALL`, and a `MATCH` body, compare the elements with values fixed for the evaluation: literals, parameters and `NOW`, and in `WHERE` also subqueries and an enclosing query's fields, as the value, on either side, or as an `IN` member. In a nested query of `[p]`, `[Items][].[Sku] = [p].[Sku] ALL` and `[Items][].[Sku] IN ([p].[Sku], 'HOM-3002') ALL` work.
- A field of the filtered row as such an operand, as in `[Tags][] = [Name] ALL`, `[Name] = [Tags][] ALL` or `[Items][] MATCH ([Sku] = [Name])`, fails with [`FEATURE_NOT_SUPPORTED`](errors.md#feature_not_supported) while the statement is read, with one message in every position, including a stored definition's. In an expression a subquery operand fails the same way.
- Write the comparison without the quantifier to compare each element with the row's value (`[Tags][] = [Name]`), or count the matching elements with `LENGTH([Tags][] = [Name])`. An arithmetic operand of a quantified predicate fails with [`SYNTAX_ERROR`](errors.md#syntax_error).

<a id="length-on-array-fields"></a>

## The length of an array

`LENGTH([Tags])` is the number of elements in `[Tags]`, in projections, conditions, computed fields and `CHECK` constraints, so `WITH CHECK (LENGTH([Tags]) > 0)` requires one tag at least ([CHECK constraints](ddl.md#check-constraints)):

```sql
FROM [Shop].[Products]
WHERE LENGTH([Tags]) > 0
ORDER BY [Sku]
SELECT [Sku], LENGTH([Tags]) AS [TagCount];
```

Returns:

| Sku | TagCount |
|---|---|
| 'CMP-1101' | 1 |
| 'CMP-1102' | 2 |
| 'ELE-2001' | 1 |

`LENGTH` of a text counts UTF-16 code units, and `OCTET_LENGTH` counts bytes ([text functions](functions.md#text-functions)).

<a id="editing-arrays"></a>

## Editing arrays

`ALTER <array> (<operation>, ...)` in an `UPDATE`'s or `ON CONFLICT DO UPDATE`'s `SET` edits an array in place, in standard and temporal collections:

```
UPDATE <collection> SET (ALTER <array> (<operation> [, <operation> ...]) [, ...]) [WHERE <condition>]
```

```sql
UPDATE [Shop].[Products]
SET (ALTER [Tags] (APPEND ['ergonomic'], DELETE AS [t] WHERE [t] = 'usb-c'))
WHERE [Sku] = 'CMP-1102'
RETURNING [Sku], [Tags];
```

Returns:

| Sku | Tags |
|---|---|
| 'CMP-1102' | ['wireless', 'ergonomic'] |

| Operation | What it does |
|---|---|
| `APPEND [<value>, ...]` | Adds values at the end. |
| `INSERT [<value>, ...] AT <index> [AS <alias>]` | Adds values before a position, or at the end. |
| `DELETE AT <index>` | Removes one element. |
| `DELETE AS <alias> WHERE <condition>` | Removes every element that meets the condition. |
| `REPLACE [<value>] AT <index> [AS <alias>]` | Replaces one whole element. |
| `UPDATE AT <index> [AS <alias>] SET (...)` | Changes fields of one object element. |
| `UPDATE AS <alias> WHERE <condition> SET (...)` | Changes fields of every object element that meets the condition. |
| `ALTER AT <index> [AS <alias>] (...)` | Edits one inner array. |
| `ALTER AS <alias> WHERE <condition> (...)` | Edits every inner array that meets the condition. |

Each client writes and reads nested documents, and edits their arrays, in its own way: [.NET](../Clients/DotNet/queries.md#nested-documents), [TypeScript](../Clients/TypeScript/queries.md#nested-documents), [Python](../Clients/Python/queries.md#nested-documents), [Go](../Clients/Go/queries.md#nested-documents), [Java](../Clients/Java/queries.md#nested-documents), [Rust](../Clients/Rust/queries.md#nested-documents) and [PHP](../Clients/PHP/queries.md#nested-documents).

An element `UPDATE` may edit an inner array of its own, and an upsert's `DO UPDATE` edits the conflicting row's array:

```sql
UPDATE [Shop].[Carts]
SET (ALTER [Items] (
  UPDATE AS [i] WHERE [i].[Sku] = 'CMP-1102'
  SET ([Quantity]: [i].[Quantity] + 1, ALTER [Labels] (APPEND ['bulk']))
))
WHERE [Id] = 1
RETURNING [Items];
```

Returns:

| Items |
|---|
| [([Sku]: 'ELE-2001', [Quantity]: 1, [Labels]: ['gift']), ([Sku]: 'CMP-1102', [Quantity]: 4, [Labels]: ['bulk'])] |

```sql
INSERT INTO [Shop].[Carts] ([Id]: 3)
ON CONFLICT DO UPDATE SET (ALTER [Items] (APPEND [([Sku]: 'HOM-3002', [Quantity]: 1)]))
RETURNING [Id], [Items];
```

Returns:

| Id | Items |
|---|---|
| 3 | [([Sku]: 'HOM-3002', [Quantity]: 1, [Labels]: [])] |

### Rules

- Operations run in the order written. Positions count from zero and name the array the operations before them produced, so `INSERT ['first'] AT 0, REPLACE ['second'] AT 1` replaces the element that was first.
- `INSERT` takes a position from zero to the array's length, and `DELETE`, `REPLACE`, `UPDATE` and `ALTER` an existing one. A negative, fractional, NULL or out-of-range position fails the statement.
- A NULL array, or a NULL object above it, fails rather than becoming an empty array. Assign `[]` with an ordinary `SET` before editing it.
- `APPEND`, `INSERT` and `REPLACE` take an array literal right after the verb, a list of exactly one value for `REPLACE`. `APPEND 5`, `APPEND '1, 2'`, `INSERT AT 0 [...]` and `REPLACE AT 0 WITH ...` fail, the last two with a message that names `INSERT [...] AT 0` or `REPLACE [...] AT 0`.
- Values take the array literal syntax, including parameters, objects, inner arrays and `PIN` references. Conditions and positions are scalar MQL, with no subquery or window function.
- A NULL condition matches no element, and a condition that is not a `BOOL` fails with [`TYPE_MISMATCH`](errors.md#type_mismatch). An element may be NULL only where the array's schema allows it, and an empty `APPEND` or `INSERT` list is valid at a valid position.
- An alias names the current element, and an outer alias stays visible in a nested edit. A row's field reads the document before the update, and `EXCLUDED` the proposed insert. The assignments of one element `UPDATE` read the element as it was, while the next operation sees their result.
- A `SET` block may mix `ALTER` entries and ordinary assignments, as `SET ([Stock]: 10, ALTER [Tags] (APPEND ['new']))`. Each target appears once, and paths that overlap fail with [`DUPLICATE_NAME`](errors.md#duplicate_name). A bracketed `[ALTER]: <value>` assigns a field named `ALTER`.

### Errors

| Code | When | Fix |
|---|---|---|
| [`SYNTAX_ERROR`](errors.md#syntax_error) | A value that is no array literal, as in `APPEND 'x'`, or an `EDIT ... USING` operation. | Write `APPEND ['x']`, and edit with `ALTER [<array>] (...)`. |
| [`UNKNOWN_FUNCTION`](errors.md#unknown_function) | An `ARRAY_EDIT(...)` assignment: `Unknown function 'ARRAY_EDIT'.` | Edit with `ALTER [<array>] (...)`. |
| [`TYPE_MISMATCH`](errors.md#type_mismatch) | The target is no array: `ALTER target 'Dimensions' must be an ARRAY.` | Edit an array field. |
| [`INVALID_VALUE`](errors.md#invalid_value) | A position outside the array, a fractional or NULL position, or a NULL array or object above it: `ALTER target 'Quotes' is NULL.` | Name an existing position, or assign `[]` first. |
| [`NOT_NULL_VIOLATION`](errors.md#not_null_violation) | An added object, or an element `UPDATE`, leaves a `NOT NULL` field without a value or a default. | Give the field a value. |

```sql
-- fails with NOT_NULL_VIOLATION
UPDATE [Shop].[Carts]
SET (ALTER [Items] (APPEND [([Sku]: 'HOM-3002')]))
WHERE [Id] = 2;
```

### Details

- The objects an edit adds and an element `UPDATE`'s `SET` list are checked as a `SET` list's values are, before any row is read, and in the same way by `EXPLAIN` and a trigger body's validation. An added object gets its fields' [declared defaults](dml.md#defaults), and a `NOT NULL` field left out without one, set to NULL or given `DEFAULT` without one fails.
- A path into a polymorphic object, or into a polymorphic element's subtype fields, takes the declaration of the subtype the element holds. An update keeps an object's subtype, so use `REPLACE [<value>] AT <index>` to change it, and a computed element field can be read but never assigned.
- A dotted target, such as `ALTER [Details].[Tags]`, keeps its sibling fields. An object literal replaces its whole target, so put nested array edits on explicit paths or in an element `UPDATE`'s `SET`.
- The final document meets every constraint, index, trigger, `RETURNING` and the transaction's rules, and a temporal collection records the resulting version, never the steps. A failure rolls the statement back.
- An upsert's edits run only when a row conflicts, and a row that does not conflict inserts the proposed document. `ALTER` is unavailable in an `INSERT`'s document, a `REPLACE` document, a default and a projection.
- An edit's state is bounded by its number of elements as well as the document's size, so a very large array of tiny elements can fail with [`LIMIT_EXCEEDED`](errors.md#limit_exceeded) where its bytes would fit.
- `ALTER [<array>] (...)` and a nested `ALTER ... (...)` are the only spellings, also in a stored trigger body, and a stored definition's text writes them. `ALTER COLLECTION` at the top of a statement still changes a schema.

## Common mistakes

<a id="pitfall-array-element-gin-index-serves-any-membership--equality-in-range"></a>

### An array index serves element membership

`CREATE INDEX ON [Shop].[Products] ([Tags][])` indexes the elements of a scalar array, and `CREATE INDEX ON [Shop].[Carts] ([Items][].[Sku])` a field of each object, and `EXPLAIN` shows `Strategy = ArrayMembership` for the queries they serve ([indexes](indexes.md)):

- `[Tags][] = 'wireless'`, `[Tags][] IN ('wireless', 'usb-c')` and a one-sided range such as `[Items][].[Sku] >= 'ELE'` find each matching row once, and so do the nested forms. `ALL`, `!=`, `NOT IN` and NULL comparisons use the index too, and every candidate row is checked against the whole predicate.
- Two predicates on one array are independent: `[Items][].[Quantity] > 1 AND [Items][].[Quantity] < 3` also matches cart 1, whose quantities 3 and 1 each meet one side, so an index on the path serves one side and the other is checked. Use `MATCH` where one element must meet both.
- A compound array index keeps each path's values apart, so it never proves that two values came from one element. `UNIQUE` compares values across rows, never element positions.
- An index on an array field without `[]`, as `CREATE INDEX ON [Shop].[Products] ([Tags])`, fails with [`TYPE_MISMATCH`](errors.md#type_mismatch): add the `[]`. A partial index serves a query that implies its filter.
- Reference arrays are indexable, and a pinned array is keyed by the identifier, whatever its revision, while `.Id` and `.Revision` may have indexes of their own. Arrays inside `OBJECT`s and subtype fields are indexable where every declaring subtype stores a scalar type, each type keeping values of its own.
- An uncorrelated `IN (<query>)` list also uses the index: the run reads the distinct values and checks each candidate row, while `EXPLAIN` describes the access without running the query.
- `INCLUDE` stores the row's scalar values per element key, and cannot rebuild an array from one element.
- `CREATE UNIQUE INDEX ON [Shop].[Carts] ([Items][].[Sku])` makes each SKU unique across carts, while one cart may repeat it. A conflicting element fails the whole write with [`UNIQUE_VIOLATION`](errors.md#unique_violation), an empty `STRING` or `BYTES` claims a value, and a NULL, missing or empty array claims none.
- On a temporal collection, an element belongs to one document at every instant, so another document conflicts only over an overlapping interval ([UNIQUE on a temporal collection](indexes.md#unique-on-a-temporal-collection)). An array index is never an `ON CONFLICT` target.
- `ARRAY BYTES` and a `BYTES` field of an array's objects are indexable, and `''` is an empty byte sequence, never NULL. An indexed field of an array's objects must be stored, never a virtual computed field.

<a id="pitfall-nested-array-element-predicates-inside-match-are-correlated-outer--existential-inner"></a>

### A nested predicate in MATCH tests that element's inner array

`[Items][] MATCH ([Labels][] = 'gift')` means some item of the cart has the label `'gift'`. Place each `ALL` on the scope it should quantify:

- `[Items][] MATCH ALL ([Labels][] = 'gift')` means every item has the label `'gift'`, which carts 2 and 3 meet, cart 3 having no item.
- `[Items][] MATCH ([Labels][] = 'gift' ALL)` means some item has only the label `'gift'`, which an item with no label meets, as cart 1's second item does.
- `[Items][] MATCH ALL ([Labels][] = 'gift' ALL)` means every item has only the label `'gift'`, which carts 1 and 3 meet.

<a id="pitfall-pinned-array-id--revision-pseudo-fields-are-pinned-only"></a>

### `[Id]` and `[Revision]` exist only on pinned arrays

`[Quotes][].[Id]` and `[Quotes][].[Revision]` read a pinned reference's key and revision, which an array of plain references or of values does not have, so `[Tags][].[Revision]` fails with [`TYPE_MISMATCH`](errors.md#type_mismatch). A pinned element is a scalar key, so it has no fields of its own these names could hide. Write `MATCH` where one element's key and revision must both match, as `[Quotes][] MATCH ([Id] = @sku AND [Revision] = 2)`, since two separate predicates may each match another element.

<a id="pitfall-nested-wildcard-modifiers-retain-their-containing-object-and-array"></a>

### Nested wildcard modifiers keep their object and array

A wildcard's `EXCLUDE`, `REPLACE` and `RENAME` may name nested fields and array elements ([wildcard projection](queries.md#wildcard-projection-exclude-replace-and-rename)):

- `SELECT * EXCLUDE ([Dimensions].[Depth])` removes `Depth` and keeps `Dimensions` and its other children, `REPLACE ([Dimensions].[Width] + 10 AS [Dimensions].[Width])` changes a child, and `RENAME ([Dimensions].[Width] AS [Breadth])` renames it inside `Dimensions`.
- A NULL parent stays NULL, and replacing a child never creates a missing parent. Every expression reads the original row, and a child modifier of a replaced parent, and renaming or replacing an excluded child, fail with [`INVALID_STATEMENT`](errors.md#invalid_statement).
- An array needs its `[]`: write `[Items][].[Quantity]`, since `[Items].[Quantity]` fails with [`TYPE_MISMATCH`](errors.md#type_mismatch). Each replacement reads its original element and the original outer fields, and an empty array stays empty, a NULL parent NULL, and a polymorphic element keeps its subtype.
- A scalar array's elements are targeted directly, as `REPLACE (UPPER([Tags][]) AS [Tags][])`, and an array of arrays' inner elements as `<array>[][]`. A replacement keeps the count and order, and a NULL or unrepresentable element result fails with [`INVALID_VALUE`](errors.md#invalid_value) rather than becoming a zero or an empty value.
- `EXCLUDE` and `RENAME` need a named field, so naming the elements `[Tags][]` fails with [`INVALID_STATEMENT`](errors.md#invalid_statement). Replacing pinned elements returns plain values, and a window in `REPLACE` gives its row's value to every element.
- An unknown target fails with [`UNKNOWN_FIELD`](errors.md#unknown_field), and an `EXCLUDE` that removes every field with [`INVALID_STATEMENT`](errors.md#invalid_statement), over a `WITH` query, a system collection and a derived table as over a collection.

<a id="pitfall-stored-row-corruption-never-degrades-to-null-or-a-non-match"></a>

### A damaged row fails, never reads as NULL

Every query that reads rows checks each whole stored document before `WHERE`, `ORDER BY`, aggregation, projection or delivery. Invalid framing of a `STRING`, `ARRAY`, `OBJECT` or subtype, invalid UTF-8 or bit patterns, a NULL in a field that does not allow one and a key that differs from its slot's fail with [`DOCUMENT_PAYLOAD_CORRUPT`](errors.md#engine-faults) and quarantine the collection, so a damaged row is never skipped or sorted under an empty key.

- An unfiltered scalar `COUNT(*)` may read the collection's row counter, which counts committed rows without reading them and is no integrity check. The counter is recovered with the same commits as the rows.
- Writing raw bytes through the engine's binary write interface refuses the same shapes before they are stored, with [`DOCUMENT_PAYLOAD_INVALID`](errors.md#document_payload_invalid), so seeing that code through MQL points to a caller or plugin that supplied the bytes.
- A row is read only with its exact catalogued layout. `DOCUMENT_LAYOUT_GENERATION_UNKNOWN`, `DOCUMENT_LAYOUT_TRANSLATION_FAILED`, `CATALOG_LAYOUT_HISTORY_MISSING` and `CATALOG_LAYOUT_HISTORY_CORRUPT` mean the engine cannot prove how to read a row and returns none, and `SLOT_PAGE_TYPE_INVALID` and `SLOT_INDEX_OUT_OF_RANGE` refuse an impossible row location ([engine faults](errors.md#engine-faults)).
- Never retry these as empty results: check the database's health and restore from a good backup ([health](health.md)).

<a id="pitfall-array-statistics-count-postings-separately-from-source-rows"></a>

### Array statistics count elements apart from rows

`ANALYZE` of an array index marks its statistics with `IsArrayComponent = TRUE`, counting each distinct value of a row once ([analysis](analyze.md)). A frequent value's count never exceeds `CollectionDocCountAtAnalyze`, while the counts of all values together can, and an empty source has none.

These statistics can make one selective path cheaper than a larger intersection, and `EXPLAIN` and the run make the same choice while checking every row in full. They describe each path alone, never values that occur together.

## See also

- [Queries](queries.md) — `WHERE`, element paths and wildcard projection
- [Functions and operators](functions.md) — `LENGTH` and the other functions
- [Subtypes](polymorphism.md) — discriminators and the `SUBTYPE` keyword
- [Collections and fields](ddl.md) — declaring `ARRAY` and `ARRAY OBJECT` fields
- [Indexes](indexes.md) — indexes on array elements
