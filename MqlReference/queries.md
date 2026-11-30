# Queries

Read documents with `FROM`, filter them with `WHERE`, and choose their order, page and fields with `ORDER BY`, `SKIP`, `LIMIT` and `SELECT`.

<a id="basic-queries"></a>

A query starts with the collection it reads and ends with the fields it returns, its clauses written in the order the [`FROM` outline](#from) shows. This query, on the [sample database](sample-database.md), returns the products under 1,500, the dearest first:

```sql
FROM [Shop].[Products]
WHERE [Price] < 1500
ORDER BY [Price] DESC
SELECT [Sku], [Name], [Price];
```

Returns:

| Sku | Name | Price |
|---|---|---|
| 'CMP-1101' | 'Mechanical keyboard' | 1490 |
| 'CMP-1102' | 'Ergonomic mouse' | 690 |
| 'HOM-3002' | 'Ceramic mug set' | 290 |

A query without `SELECT` returns every field of each document and its `Meta` object, the revision and timestamps ([Meta fields](system-collections.md#meta-fields)). Each client's way: [.NET](../Clients/DotNet/queries.md), [TypeScript](../Clients/TypeScript/queries.md), [Python](../Clients/Python/queries.md), [Go](../Clients/Go/queries.md), [Java](../Clients/Java/queries.md), [Rust](../Clients/Rust/queries.md), [PHP](../Clients/PHP/queries.md).

## FROM

`FROM` names the rows a query reads: a collection, or another relation such as a CTE, a view, a system collection or a generated series.

<a id="syntax-clause-ordering--strict"></a>
<a id="clause-ordering--strict"></a>
<a id="syntax-from"></a>
<a id="from-1"></a>

```
[WITH <name> AS (<query>) [, ...]]
FROM <source> [<alias>]
  [AS OF <instant> | IN BETWEEN <instant> AND <instant>]
  [<join> ...]
  [WHERE <condition>]
  [NEAREST [APPROXIMATE] <vector field> TO <vector> USING { COSINE | L2 | DOT } TOP <n>]
  [LAST PER <granularity> [STARTING <weekday>] [IN TIMEZONE '<zone>']]
  [GROUP BY <expression> [, ...]]
  [HAVING <condition>]
  [ORDER BY <key> [ASC | DESC] [, ...]]
  [SKIP <n>]
  [LIMIT <n>]
  [SELECT [DISTINCT] <item> [, ...]]
  [WINDOW <name> AS (<window>) [, ...]]
  [OPTION (<key> <value> [, ...])]
```

A `<join>` is a `JOIN` or an `APPLY` clause ([joins and APPLY](joins.md)). A query that names only its collection returns every document, here in the order of its key:

```sql
FROM [Shop].[Customers]
ORDER BY [Id];
```

Returns:

| Id | Name | Email | Country | Since | Meta |
|---|---|---|---|---|---|
| 1 | 'Ada Lindqvist' | 'ada@example.com' | 'SE' | '2024-03-14' | ([Revision]: 1, [Sealed]: FALSE, [CreatedAt]: <instant>, [SchemaVersion]: 1) |
| 2 | 'Bruno Costa' | 'bruno@example.com' | 'PT' | '2025-01-09' | ([Revision]: 1, [Sealed]: FALSE, [CreatedAt]: <instant>, [SchemaVersion]: 1) |
| 3 | 'Chen Wei' | NULL | 'SE' | '2025-06-30' | ([Revision]: 1, [Sealed]: FALSE, [CreatedAt]: <instant>, [SchemaVersion]: 1) |

A query in parentheses is a source too, a derived source, which the outer query reads by its alias:

```sql
FROM (FROM [Shop].[Lines] WHERE [Quantity] > 1 SELECT [Sku], [Quantity]) [l]
SELECT [l].[Sku], [l].[Quantity];
```

Returns:

| Sku | Quantity |
|---|---|
| 'CMP-1102' | 2 |

The clauses after `SELECT` name a window and set the statement's options:

```sql
FROM [Shop].[Products]
ORDER BY [Sku]
SELECT [Sku], ROW_NUMBER() OVER [w] AS [Rn]
WINDOW [w] AS (ORDER BY [Sku])
OPTION (TIMEOUT '5s');
```

Returns:

| Sku | Rn |
|---|---|
| 'CMP-1101' | 1 |
| 'CMP-1102' | 2 |
| 'ELE-2001' | 3 |
| 'HOM-3002' | 4 |

<a id="syntax-reminders"></a>
<a id="syntax-18-syntax-reminders"></a>

### Rules

- `FROM` is required and every other clause is optional. Write the clauses in the order the outline shows: a clause out of order fails with [`SYNTAX_ERROR`](errors.md#syntax_error).
- A `WITH` block precedes `FROM` ([CTEs](cte.md)).
- A `SERIES` source's `TO`, `EVERY` and `IN TIMEZONE` belong to the source and precede its alias: `FROM SERIES @from TO @to EVERY 1 DAY IN TIMEZONE 'Europe/Stockholm' [d] JOIN ...`.
- `WINDOW` follows `SELECT`, whose `OVER [w]` reads it, and `OPTION (...)`, with its keys `TIMEOUT` and `MAXDOP`, comes last ([statement options](cancellation.md#option---per-statement-options)). A `WINDOW` before `SELECT` or after `OPTION` fails with [`SYNTAX_ERROR`](errors.md#syntax_error).
- `AS OF` and `IN BETWEEN` read the versions of a temporal collection ([temporal queries](temporal.md)). On any other collection they fail with [`WRONG_OBJECT_TYPE`](errors.md#wrong_object_type), since ignoring the clause would hide a mistake.

```sql
-- fails with SYNTAX_ERROR
FROM [Shop].[Products] SELECT [Sku] WHERE [Price] > 1000;
```

### Errors

| Code | When | Fix |
|---|---|---|
| [`SYNTAX_ERROR`](errors.md#syntax_error) | A clause out of the outline's order, as a `WHERE` after `SELECT` or a `WINDOW` after `OPTION`. | Write the clauses in the order of the outline. |
| [`COLLECTION_NOT_FOUND`](errors.md#collection_not_found) | `FROM` names a collection the database does not hold. | Check the name in `[Mnemic].[Collections]`. |
| [`WRONG_OBJECT_TYPE`](errors.md#wrong_object_type) | `AS OF` or `IN BETWEEN` on a collection that is not temporal. | Read a temporal collection, or drop the clause. |

### Details

- An `<instant>` is a timestamp string, `NOW`, an `@parameter` or an instant expression such as `DATEADD('MONTH', -1, NOW)`. In an APPLY body or a correlated subquery it may read the enclosing row's columns ([instant expressions](temporal.md#instant-expressions)).
- A source is a collection, a CTE, a view, a `[Mnemic].*` system collection, a derived source, or a generated [`SERIES`](series.md#series) of calendar steps or integers, as `FROM SERIES 1 TO 11 [s]`, which reads no collection.
- A derived source, `FROM (<query>) [<alias>]`, may hold `WITH` bindings and set operations. Its ordering and paging are its own, and the outer clauses read the rows it returns.
- `NEAREST` runs a top-k vector search with an explicit `TOP` ([vector search](vectors.md)). It follows `WHERE`, so the filter decides which rows can rank. It ranks joined, derived, CTE and temporal sources, keeps the `TOP` nearest rows, and passes them to grouping, projection, ordering and paging.

## WHERE

<a id="where-operators"></a>
<a id="syntax-where"></a>

`WHERE` keeps the rows its condition holds for: comparisons of fields with values, with other fields or with expressions, joined with `AND`, `OR` and `NOT`.

```
WHERE <condition>
```

```sql
FROM [Shop].[Customers]
WHERE [Country] = 'SE' AND [Email] IS NOT NULL
SELECT [Id], [Name], [Email];
```

Returns:

| Id | Name | Email |
|---|---|---|
| 1 | 'Ada Lindqvist' | 'ada@example.com' |

### Operators

| Operator | Example | Description |
|----------|---------|-------------|
| `=` | `[Country] = 'SE'` | Equality |
| `!=` | `[Country] != 'SE'` | Inequality. `<>` is the same operator. |
| `>` | `[Price] > 1000` | Greater than |
| `>=` | `[Stock] >= 30` | Greater than or equal |
| `<` | `[Price] < 1500` | Less than |
| `<=` | `[Quantity] <= 1` | Less than or equal |
| `CONTAINS` | `[Name] CONTAINS 'mouse'` | Substring match (strings) |
| `STARTSWITH` | `[Email] STARTSWITH 'ada'` | Prefix match (strings) |
| `LIKE` | `[Sku] LIKE 'CMP-11_%'` | Pattern match: `%` is any sequence and `_` one character ([LIKE](#pattern-matching-with-like)) |
| `NOT LIKE` | `[Name] NOT LIKE '%mouse%'` | Negated pattern match |
| `BETWEEN` | `[Price] BETWEEN 690 AND 1490` | Matches both ends and the values between. `NOT BETWEEN` matches the values outside them. |
| `IN` | `[Country] IN ('SE', 'PT')` | Matches when the field equals any value in the list |
| `NOT IN` | `[Country] NOT IN ('PT', 'ES')` | Matches when the field equals none of the values. NULL matches only if NULL is absent from the list. |
| `= NULL` | `[Email] = NULL` | Null check (`IS NULL` is accepted as a synonym) |
| `!= NULL` | `[DeliverOn] != NULL` | Not-null check (`IS NOT NULL` is accepted as a synonym) |

### Per-operator examples

```sql
-- Comparisons of numbers, dates, instants and text
FROM [Shop].[Products] WHERE [Stock] = 0 SELECT [Sku];
FROM [Shop].[Products] WHERE [Price] >= 690 AND [Price] < 2000 SELECT [Sku];
FROM [Shop].[Customers] WHERE [Since] < '2025-01-01' SELECT [Name];                -- DATEONLY
FROM [Shop].[Orders] WHERE [PlacedAt] >= '2026-03-10T00:00:00Z' SELECT [CustomerId];      -- DATETIME (UTC)
FROM [Shop].[Orders] WHERE [PlacedAt] >= '2026-03-10T00:00:00+01:00' SELECT [CustomerId]; -- DATETIME with an offset
FROM [Shop].[Orders] WHERE [PlacedAt] >= '2026-03-10T00:00:00' SELECT [CustomerId];       -- no offset: UTC
FROM [Shop].[Products] WHERE [Name] >= 'M' AND [Name] < 'N' SELECT [Sku];          -- alphabetical bucket
```

```sql
-- Text: substring, prefix and pattern, without regard to case.
-- '%' and '_' also match '\n' and '\r'.
FROM [Shop].[Products] WHERE [Name] CONTAINS 'mouse' SELECT [Sku];
FROM [Shop].[Customers] WHERE [Email] STARTSWITH 'ada@' SELECT [Name];
FROM [Shop].[Products] WHERE [Name] LIKE 'Mech%' SELECT [Sku];          -- prefix
FROM [Shop].[Products] WHERE [Name] LIKE '%set' SELECT [Sku];           -- suffix
FROM [Shop].[Products] WHERE [Sku] LIKE 'CMP-110_' SELECT [Sku];        -- exactly one character
FROM [Shop].[Products] WHERE [Name] NOT LIKE '%mouse%' SELECT [Sku];    -- negation
-- ESCAPE makes the character after the escape character a literal, so '!%' is a '%'.
FROM [Shop].[Products] WHERE [Name] LIKE '%!%%' ESCAPE '!' SELECT [Sku];
```

```sql
-- Membership, NULL checks and ranges; BETWEEN includes both ends
FROM [Shop].[Orders] WHERE [Status] IN (2, 3) SELECT [CustomerId];
FROM [Shop].[Customers] WHERE [Country] NOT IN ('PT', 'ES') SELECT [Name];
FROM [Shop].[Customers] WHERE [Email] = NULL SELECT [Name];
FROM [Shop].[Customers] WHERE [Email] IS NULL SELECT [Name];             -- the same, ANSI form
FROM [Shop].[Orders] WHERE [DeliverOn] != NULL SELECT [CustomerId];
FROM [Shop].[Orders] WHERE [DeliverOn] IS NOT NULL SELECT [CustomerId];  -- the same, ANSI form
FROM [Shop].[Lines] WHERE [UnitPrice] NOT BETWEEN 690 AND 1490 SELECT [Sku];
```

```sql
FROM [Shop].[Products]
WHERE [Price] BETWEEN 690 AND 1490
ORDER BY [Price]
SELECT [Sku], [Price];
```

Returns:

| Sku | Price |
|---|---|
| 'CMP-1102' | 690 |
| 'CMP-1101' | 1490 |

### Logical operators

`NOT` binds more tightly than `AND`, which binds more tightly than `OR`. Use parentheses for grouping:

```sql
FROM [Shop].[Products]
WHERE ([Stock] = 0 OR [Price] > 2000) AND NOT ([Name] LIKE '%set')
SELECT [Sku];
```

Returns:

| Sku |
|---|
| 'ELE-2001' |

Either side of a comparison may be an expression, such as a function call, arithmetic or another field of the row:

```sql
FROM [Shop].[Products]
WHERE [Price] * [Stock] > 30000 AND LENGTH([Name]) > 10
ORDER BY [Sku]
SELECT [Sku];
```

Returns:

| Sku |
|---|
| 'CMP-1101' |
| 'CMP-1102' |

- `NOT` keeps the [NULL semantics](#null-semantics): a comparison that is unknown for a NULL stays unknown under `NOT`, while an equality is never unknown.
- `OR` and `AND` nest freely, also across fields, as in `[A] = 1 OR ([B] = 2 AND ([C] = 3 OR [D] = 4))`, and a row matches when any branch of an `OR` holds. Equality `OR`s on one field, as `[S] = 'a' OR [S] = 'b'`, read as `[S] IN ('a', 'b')`.
- An expression may start with a literal, as `[Price] > 10 + 5` and `[Name] = 'A' || 'da'` do, and arithmetic binds before the comparison. A field compared with a lone literal or parameter keeps its index.
- The same conditions work in a write's `WHERE`, in `HAVING` and in an aggregate's `FILTER`. `WHERE` filters rows before grouping and windows, `HAVING` filters groups, and `FILTER` chooses its aggregate's input. An indexable `AND` conjunct keeps the index, and the rest of the condition is evaluated over the rows the index finds.
- An expression can read a subtype's leaf of one type beneath parent OBJECTs that differ between subtypes, and a subtype without the leaf reads NULL. An unknown leaf fails with [`UNKNOWN_FIELD`](errors.md#unknown_field), and one whose subtypes disagree with [`TYPE_MISMATCH`](errors.md#type_mismatch), before any row is read, over empty inputs and in `EXPLAIN` too.

<a id="pattern-matching-with-like"></a>

### LIKE

`LIKE` matches a STRING against a pattern, in `WHERE` and in expressions such as `CASE WHEN [N] LIKE '%x%' …`, with one meaning in both:

- `%` matches any sequence of characters, and `_` exactly one, also a line break `\n` or `\r`.
- A character is one Unicode code point, so an emoji or another astral character is one `_`, and two `_` cannot split it: `é😀` does not match `LIKE 'é__'` or `LIKE 'é_%_'`, while `é😀x` matches both.
- Letters compare without regard to case, as `=` compares them ([string case-sensitivity](#string-case-sensitivity)). No Unicode normalization applies, so a pattern with a precomposed `é` (U+00E9) does not match a decomposed `e` and U+0301, and an ignorable character such as a soft hyphen counts.
- `ESCAPE '<c>'` makes the character after `<c>` a literal. The escape is one character, and a pattern cannot end with it, since a trailing escape escapes nothing. `LIKE 'ab!' ESCAPE '!'` fails with [`INVALID_VALUE`](errors.md#invalid_value) when the statement parses, and a parameter pattern that ends that way fails when its value is bound.
- An astral character, which UTF-16 writes as a surrogate pair, cannot be the escape.

<a id="null-semantics--null-permissive-not-full-ansi-3vl"></a>
<a id="syntax-14-null-semantics--null-permissive-not-full-ansi-3vl"></a>

### NULL semantics

One set of rules applies in `WHERE`, in expressions (`CASE WHEN`, `SELECT`, computed columns, `CHECK`) and in an aggregate's or window's `FILTER (WHERE …)`:

- Equality is NULL-safe: NULL equals NULL and differs from present values, so `NOT ([F] = 1)` includes a NULL `[F]`.
- `IN` is a disjunction of equalities, and `NOT IN` is its exact complement, including NULL list members. `IN (NULL)` selects NULL rows and never means `IN ('')`, and `NOT IN ('x', NULL)` selects the present values other than `'x'`.
- `IS NULL` and `IS NOT NULL` are synonyms of `= NULL` and `!= NULL`, also inside array predicates, `MATCH` bodies and a counting `LENGTH`.
- Ordered and text comparisons are UNKNOWN for NULL, also under `NOT`, so `NOT ([F] > 1)` excludes a NULL `[F]`. Use `IS NOT NULL` where NULLs must go.
- A NULL right-hand value is a null check only for `=` and `!=`. With any other comparison it matches no row.
- `BETWEEN a AND b` is `>= a AND <= b`, and `NOT BETWEEN a AND b` is `< a OR > b`. A NULL bound is therefore UNKNOWN only while the other bound does not decide the result: `5 BETWEEN NULL AND 3` is FALSE.
- Arithmetic: `NULL + 1` is `NULL`. Any NULL operand makes the result NULL.
- Logic: `TRUE AND NULL` is `NULL`, `FALSE AND NULL` is `FALSE`, `TRUE OR NULL` is `TRUE` and `FALSE OR NULL` is `NULL`.
- `WHERE` and `FILTER` keep a row only when the condition is `TRUE`. `FALSE` and `NULL` exclude it.
- Aggregates: `COUNT(*)` counts every row and `COUNT(field)` skips NULLs. `SUM`, `AVG`, `MIN` and `MAX` skip NULLs and return `NULL` when a group has no non-NULL input.

Equality that treats NULL as a value differs from SQL's: a customer without an email is not `'ada@example.com'`, so `!=` keeps it.

```sql
FROM [Shop].[Customers]
WHERE [Email] != 'ada@example.com'
ORDER BY [Id]
SELECT [Name];
```

Returns:

| Name |
|---|
| 'Bruno Costa' |
| 'Chen Wei' |

- An absent `[Meta].[ValidFrom]` and an open-ended `[Meta].[ValidTo]` follow these rules too: they match `IN (NULL)`, match no date range, and differ from a present minimum timestamp. The same rules choose the targets of `UPDATE` and `DELETE`.
- `IN (NULL)` and `NOT IN (NULL)` keep these rules on every collection and field type, including `BOOL`. A NULL-only list holds no empty `STRING` or `BYTES` member.
- An `IN` member bound through a string parameter keeps every character, including NUL, as an equality operand does: `[Name] IN (@p)` with `@p = "a\0b"` matches only `"a\0b"`.
- Members that name one value, written twice, spelled differently (`7`, `7.0`, `'7'`) or bound twice, are one member: a list, and `OR` groups whose lists overlap, select each row once, in a query, a history or `AS OF` read and an `UPDATE` or `DELETE`.

### String case-sensitivity

All string comparisons (`=`, `!=`, `LIKE`, `CONTAINS`, `STARTSWITH`, `IN`, `ORDER BY`, the comparisons of `CASE`, computed columns and `CHECK`, and the `POSITION` and `REPLACE` functions) ignore case: the engine compares the texts after the *simple lowercase mapping* of Unicode 16.0, ordinally. `'WIDGET' = 'widget'`, `'café' = 'CAFÉ'`, `'Åland' = 'ÅLAND'` and `'ДЕНЬ' = 'день'` all match.

```sql
FROM [Shop].[Products] WHERE [Name] = 'ergonomic MOUSE' SELECT [Sku];
```

Returns:

| Sku |
|---|
| 'CMP-1102' |

- Secondary index keys, sort keys, `IN` sets and join keys use the same lowercase key, so a query in any case finds every case variant. Documents keep their own casing in storage.
- The comparison is ordinal after lowercasing, not linguistic collation or Unicode Default Case Folding: it ignores no character (a soft hyphen `U+00AD` counts), applies no Unicode normalization, and orders by code point.
- The mappings are Unicode 16.0's on every server, whatever Unicode version its operating system has. A pair that version maps, such as `'Ꟍ' = 'ꟍ'` (U+A7CC and U+A7CD), matches everywhere, and a pair only a later version maps, such as U+A7CE and U+A7CF, does not.
- Comparisons lowercase, so `'I'` and the dotless `'ı'` (U+0131) differ, as do `'S'` and the long `'ſ'` (U+017F), and the dotted capital `'İ'` (U+0130) keeps its case, so it differs from `'i'`.
- Each database stores a fingerprint of the mapping. A server whose mappings are of another Unicode version rebuilds every derived index from the documents when it opens the database, before it records its own fingerprint, and a crash repeats that work rather than mixing keys of two versions.
- A BYTES literal is Base64, so its letter case is data: `'AQ=='` and `'aQ=='` are different bytes.

To compare case-sensitively, use `EXACT_EQUALS`, which compares two STRING values ordinally and treats NULL as a value ([letter case](syntax.md#syntax-case-sensitivity)):

```sql
FROM [Shop].[Products] WHERE EXACT_EQUALS([Name], 'Ergonomic mouse') SELECT [Sku];
```

Returns:

| Sku |
|---|
| 'CMP-1102' |

### Comparison value notes

How two values compare depends on their types. These rules hold in `WHERE`, in expressions, in a write's `WHERE` and wherever a value meets another, on every plan, with or without an index.

#### Numbers

- Numbers of different types compare by their mathematical values, never rounded through `FLOAT64` first: integer `9007199254740993` is greater than, and not equal to, floating-point `9007199254740992.0`. This holds for `=`, ordered comparisons, `IN`, `BETWEEN`, `NULLIF`, joins, grouping, `DISTINCT` and window ordering. Arithmetic keeps its own [promotion rules](#numeric-promotion).
- A typed `FLOAT64` or `FLOAT32` value, such as a parameter, an enclosing row's value, a nested query's value or an `IN` subquery's member, meets an integer or `DECIMAL` field by that value: a `FLOAT64` 2^60 equals the `INT64` `1152921504606846976`, although its text `1.152921504606847E+18` names `1152921504606847000`. Such a value past 2^53 whose text names another integer is compared by a scan, not through an integer index.
- A numeric literal keeps its exact value against an integer field: `[Count] > 0.5` matches 1 and above, `[Count] = 1.5` matches nothing, and `[Count] != 1.5` matches every row, including NULL, which is unequal to a present value. Numeric text such as `'0.5'` behaves the same.
- An index serves a comparison only when the operand converted to the index's key keeps the exact comparison, so a fractional bound on an indexed integer field or primary key reads the collection instead of the index.
- A range comparison (`>`, `>=`, `<`, `<=`, a `BETWEEN` bound) with an integer field needs a literal inside the field's signed range: `INT8` −128…127, `INT16` −32768…32767, `INT32` ±2,147,483,647 and `INT64` ±9,223,372,036,854,775,807. Every integer type is stored signed, so `[Stock] > 5000000000` on an `INT32` fails with [`RANGE_LITERAL_OUT_OF_SIGNED_RANGE`](errors.md#range_literal_out_of_signed_range), whatever the literal's width, in a `WHERE`, a `BETWEEN` bound, a `CASE` condition and a projected comparison.
- Equality with such a literal is allowed and exact: no stored integer equals it, so `=` and `IN` match no row, and `!=` and `NOT IN` match every row, including NULL. Native equality on `INT8` and `INT16` reads the literal's bit pattern instead: `200` or `'2E+2'` matches a stored `INT8` `-56`, and `40000` a stored `INT16` `-25536`, including on primary keys and temporal reads.
- A bound parameter needs the field's signed range, also as a string ([parameter validation](parameters.md)).

```sql
-- fails with RANGE_LITERAL_OUT_OF_SIGNED_RANGE
FROM [Shop].[Products] WHERE [Stock] > 5000000000;
```

<a id="floating-point-nan"></a>

#### Floating-point NaN and infinities

- `NaN`, which a `FLOAT32` or `FLOAT64` field holds when a parameter or a client writes it and which no MQL literal spells, is greater than every other number and equal to itself, as in PostgreSQL and DuckDB. So `WHERE [F] = @nan` matches NaN rows, `WHERE [F] > @x` for a finite `@x` includes them, a finite bound of `<` or `<=` excludes them, and `ORDER BY [F]` puts them last ascending and first descending.
- Aggregates and joins follow the same order: `MAX([F])` is NaN when any input is, `MIN([F])` is the smallest other value, `GROUP BY [F]` and `COUNT(DISTINCT [F])` count every NaN as one value, and `JOIN … ON [a].[F] = [b].[F]` pairs NaN rows. All of them treat `-0.0` as `+0.0`.
- Expressions agree with `WHERE` on every plan: `CASE WHEN [F] > @x …` selects the rows the `WHERE` admits, a window's `ORDER BY` places NaN where the query's does, `PARTITION BY` makes every NaN a peer, `MIN` and `MAX` `OVER (…)` return the aggregates' extremes, and `WHERE [F] IN (<query>)` matches a NaN member as `IN (@nan)` does.
- A floating-point result keeps NaN and the infinities as values, never NULL: `/`, `%`, `ABS`, `ROUND`, `FLOOR`, `CEILING`, `POWER`, `SQRT` and `MOD` return them, also in computed columns. An exact zero divisor fails with [`INVALID_VALUE`](errors.md#invalid_value) (`Attempted to divide by zero.`), as do `SIGN(NaN)` and a conversion that an integer or `DECIMAL` cannot hold, which `TRY` recovers as NULL. `SIGN` of the infinities is `1` and `-1`.

#### Numeric text

- A string literal or parameter compared with a number is read by the one [numeric text grammar](document-literals.md#numeric-text), so `'(5)'`, `'1,000'` and `'¤8'` name no number and match nothing. It is parsed in the invariant culture as an exact `INT64`, then an exact `DECIMAL`, or else a `FLOAT64`, and compared by value.
- A `DECIMAL` reading must keep the text's value, so text that would round reads as a `FLOAT64` instead, and `'1e-300'` keeps its value rather than becoming a `DECIMAL` zero. A large integer is not rounded because the other operand is floating-point.
- So `[Count] = '5'` and `[Count] IN ('4', '5')` match 5, in `WHERE`, `IN`, expression comparisons and the targets of `UPDATE` and `DELETE`.
- A stored `FLOAT64` `0.1` differs from the exact decimal `'0.1'`, while a `FLOAT64` parameter `0.1` keeps its binary value and equals it. A scalar or `IN` subquery keeps its numeric type too: a `FLOAT64` `0.1` from an inner query equals the stored floating value and differs from a `DECIMAL` `0.1`, also when the members spill to disk.
- Text that names no number matches nothing in every comparison, including `!=`, by index or by scan, also on primary keys, temporal reads and `OR` groups: `'ABCD'` never becomes an `INT32` key. In an `IN` list, such a member matches nothing while the others keep their meaning.
- A number outside a field's storage width matches nothing for `=` and `IN`, apart from the `INT8` and `INT16` bit patterns above, and follows the range rule for an ordering.
- On a path whose subtypes declare different types, a value that suits one subtype does not match the rows of a subtype it does not suit.

#### Text compared with a number

- A STRING value that meets a number, in a field, an expression or an enclosing row, compares with the number's canonical text, by the STRING order and its case-insensitive identity: `[S] = [N]` holds for `'1'` and `N = 1`, never for `'01'`, `'1.0'`, `' 1'` or `'1,000'`, and `[S] < [N]` orders the two texts.
- An integer's canonical text is its plain digits (`-42`), and a `DECIMAL`'s its digits with the scale it carries (`1.0`, `2.50`). A `FLOAT64`'s is the shortest text that reads back as the same value, in plain digits for decimal exponents -4 to 16 (`1.5`, `1E+20`, `1E-05`), and a negative zero is `0`.
- A `FLOAT32` reads as the `FLOAT64` that holds its exact value, so a stored `0.1` is `0.10000000149011612`.
- NaN and the infinities have no text: comparing one with a STRING fails with [`INVALID_VALUE`](errors.md#invalid_value), and so does converting one to text, which `TRY` and `TRY_CAST` recover as NULL. A write has no recovery form.
- The canonical text is a number's only text. `CAST` and `TRY_CAST` to STRING, `TO_STRING`, `||`, `CONCAT`, `JOIN_STRING`, a STRING result and a number written to a STRING field render it, so `CAST([N] AS STRING) = [N]` holds for every finite `[N]`.
- The rule holds in one row, between joined rows, in a nested query with either value enclosing, for an element path, `IN`, `BETWEEN`, every ordering, `CASE`, `CHECK`, computed columns, views and triggers.
- A number literal or parameter compared with a STRING reads the same way, so `[S] = 1.0` matches only `'1.0'`. A text literal or parameter compared with a number keeps the numeric reading, so `[Count] = '05'` matches 5.

#### Values from nested queries and enclosing rows

A scalar subquery's value, an `IN` subquery's members and an enclosing row's value compare with a field as two fields of one row compare, never as literals. `EXISTS`, `NOT EXISTS`, `IN`, scalar subqueries, `CROSS APPLY` and `EXPLAIN` give the same results, with the outer value on either side, as an `IN` member, against an element path or in a `MATCH` body:

- Values of unrelated types are unequal, a BOOL orders with a number as 0 or 1, and in an equality text converts to the other value's type as the values meet. An ordering of two types without a common order fails with [`TYPE_MISMATCH`](errors.md#type_mismatch) before any row is read.
- Text a subquery yields meets a number as text, so `[Count] = (… SELECT [Code])` with `'05'` matches no 5. A number it yields meets a STRING as its canonical text, and a narrower integer field as a number: `200` is no `INT8` `-56`, and every `INT8` is less than it.
- A value that names nothing of the field's type equals none of its values instead of failing: `[Day] = (… SELECT [Note])` with `'1'` matches nothing.
- Row metadata, as `[Meta].[Revision]` and `[Meta].[Sealed]`, and a counting `LENGTH(<element predicate>)` compare the same way. A count orders only with a value whose type orders with a number, so `<` against a GUID, temporal, BYTES, ARRAY or OBJECT value fails with [`TYPE_MISMATCH`](errors.md#type_mismatch) when the statement is bound.
- An `IN` subquery's member that names no value of the field's type equals none, and no member is refused, apart from NaN and the infinities against a present STRING, which fail with [`INVALID_VALUE`](errors.md#invalid_value). A polymorphic path compares each row by its own declaration, and the members spill to disk as they grow.
- An element compares by the same rule, so `[Tags][] = [Name]` in one row and `[b].[Tags][] = [a].[Name]` in a nested query read each element as `[Tag] = [Name]` would.

The field's index serves such a comparison when the value is of the field's type, a number meets a numeric field, or the value converts exactly to the field's type:

- Text that names a GUID, a timestamp, a date, a time, a BOOL or a Base64 payload, against a GUID, DATETIME, DATEONLY, TIMEONLY, BOOL or BYTES field.
- A DATETIME's date or time of day in its own offset, against a DATEONLY or TIMEONLY field.
- `0` or `1` against a BOOL, a BOOL against a numeric field, and a number against a STRING field, as its canonical text.
- For `=`, `!=` and `IN`, an integer's canonical text, as `'42'`, against an integer field.

Any other such comparison is evaluated row by row, and the statement then reads its source without an index, for its other conditions too. Examples are a DATETIME field against an enclosing DATEONLY or TIMEONLY, a STRING field against a BOOL, temporal, GUID or BYTES value, whose text the field is read as, and a numeric field against other text, which compares with the number's canonical text.

#### Dates and times

- DATETIME literals compare by instant. A literal with an offset (`…Z`, `…+02:00`) keeps it, and a literal without one (`'2024-06-15T10:30:00'`) is UTC, never the server's time zone, so a query returns the same rows on every host.
- DATEONLY and TIMEONLY compare with a DATETIME by its date or time of day in its own offset: `[Day] = [At]`, `[Clock] > [At]` and `[Day] IN ([At])` read the DATETIME's local date or time, on either side, so `[Day] < [At]` is false for a timestamp on that day. `CAST` the date to `DATETIME` to compare instants, as `CAST([Day] AS DATETIME) < [At]`.
- A nested query compares its own field with an enclosing row's by the same rule, whichever side holds the DATETIME: inside a nested query of `[a]`, `[b].[At] = [a].[Day]` and `[b].[Day] = [a].[At]` select what `[At] = [Day]` selects in one row.

#### BYTES, BOOL, ARRAY and OBJECT

- A string compared with a `BYTES` field is decoded as Base64 before `=`, `!=`, an ordering, `IN` or `BETWEEN` compares it, and is never compared as UTF-8 text. Invalid Base64 fails with [`INVALID_VALUE`](errors.md#invalid_value) when every candidate field is binary. Where a subtype's other type admits the text, it equals no binary value, and `IN` and `NOT IN` keep their polarity.
- `BYTES` values compare by their unsigned bytes, a strict prefix first. Neither Base64 text order, case folding nor UTF-8 decoding takes part, so bind byte parameters or write Base64 literals. `ORDER BY` and expressions use the same order, including for `Meta.CreatedBy`, which is NULL where a row has no attribution.
- A present empty `BYTES` value is no NULL. It is a real join key on every plan, while a NULL matches only another NULL, and the same holds in a correlated `MATCH` and on polymorphic array elements. A range never matches a NULL.
- A string compared with a `BOOL` reads as `'true'` or `'false'`, in any case, or `'1'` or `'0'`, so `[Active] = 'true'` matches `TRUE`, in `WHERE`, `CHECK`, `CASE`, `HAVING` and computed columns. Other text, as `'yes'`, fails with [`INVALID_VALUE`](errors.md#invalid_value).
- An ARRAY or OBJECT equals a value of its own layout when the two are one value, and is unequal to every other type: a scalar, BYTES that hold its stored payload, text from a row and the other composite. This holds in one row, in a nested query with the composite on either side, and as an `IN` member. Composite equality is binary identity within one declared layout, never structural equality across layouts.
- An ordering of an ARRAY or OBJECT fails with [`TYPE_MISMATCH`](errors.md#type_mismatch), since composites have no order, while `MIN` and `MAX` still order their payloads. A Base64 text literal names a composite's payload, so `[Body] = 'AQ=='` compares payloads, and any other literal against a composite fails with [`INVALID_VALUE`](errors.md#invalid_value).

#### Orderings and literals

- `<`, `<=`, `>`, `>=` and the bounds of `BETWEEN` order values of one type, numeric values (`BOOL` reads as 0 or 1), a STRING and a number, as texts, and DATEONLY or TIMEONLY against DATETIME.
- Any other ordering, such as a STRING with a temporal value, DATEONLY with TIMEONLY, a temporal value with a number, or GUID or BYTES with another type, fails with [`TYPE_MISMATCH`](errors.md#type_mismatch) when both types are known: a field, an element path, a `CAST`, `NOW`, a typed parameter or a nested query's column. The statement, `EXPLAIN` and the creation of a stored definition refuse it before any row is read, as `[Since] < [Name]` is refused with `Cannot order a DATEONLY value against a STRING value: …`.
- Equality of unrelated types is no error, only unequal: `[Day] = [Clock]` matches only when both are NULL.
- A literal compared with a field or expression of a known type must name a value of that type. This holds for `=`, `!=`, an ordering, a `BETWEEN` bound and an `IN` member, on either side, and for `NULLIF` and the simple `CASE [x] WHEN v` form, which compare as `=` does: `NULLIF([Count], '05')` is NULL exactly where `[Count] = '05'` holds.
- A number, BOOL or timestamp, including `NOW`, against a temporal or GUID value fails with [`TYPE_MISMATCH`](errors.md#type_mismatch) for an ordering and [`INVALID_VALUE`](errors.md#invalid_value) for equality and `IN`. Text that names no value of the type fails with [`INVALID_VALUE`](errors.md#invalid_value): `'10:00:00'` and `'1'` name no date and no timestamp, `'2024-06-15'` names no time of day, and `'yes'` no BOOL.
- Timestamp text names its date and its time, as `[Day] = '2024-06-15T10:00:00Z'` does. A BOOL reads `TRUE`, `FALSE`, `'true'`, `'false'`, `'1'`, `'0'` and the integers `0` and `1`, and any other number or a timestamp fails with [`INVALID_VALUE`](errors.md#invalid_value).
- A numeric field reads a BOOL literal as 0 or 1, and keeps text that names no number as a non-match. It refuses a timestamp such as `NOW` with [`INVALID_VALUE`](errors.md#invalid_value) for equality and [`TYPE_MISMATCH`](errors.md#type_mismatch) for an ordering. A STRING field reads any literal as the text it names, a number as its canonical text: `[Code] = 1.0` compares with `'1.0'`, and `[Code] = TRUE` with `'True'`, without regard to case.
- An enum field reads only its members' values: a label, a BOOL, or a number or text no member has, fails with [`INVALID_VALUE`](errors.md#invalid_value) in every comparison, including a bound parameter's value and a stored definition's, such as a CHECK ([enums](enums.md#write-and-filter-enum-values)).
- A BYTES, ARRAY or OBJECT field reads Base64 text only. `WHERE`, expressions, writes, computed columns, `CHECK` and stored definitions refuse any other literal with [`INVALID_VALUE`](errors.md#invalid_value) before any row is read, as `[Tags] = 'not base64!'` is refused, while a window's `FILTER` keeps malformed literal text as a non-match. A literal stored into a DATEONLY or TIMEONLY field follows the same text rule.

```sql
-- fails with INVALID_VALUE
FROM [Shop].[Customers] WHERE [Since] = 1;
```

The message says why: `Cannot convert the number 1 compared with 'Since' to DATEONLY: a literal compared with a value is read as a value of its type.`

### Array elements

An array element path such as `[Tags][]` tests the elements of an array: the row matches when at least one element does, and a trailing `ALL` asks that every element does. `MATCH` tests several conditions on one element, and `LENGTH(<element condition>)` counts the elements that match ([array queries](arrays.md)):

```sql
FROM [Shop].[Products]
WHERE [Tags][] = 'usb-c'
ORDER BY [Sku]
SELECT [Sku], [Tags];
```

Returns:

| Sku | Tags |
|---|---|
| 'CMP-1101' | ['usb-c'] |
| 'CMP-1102' | ['wireless', 'usb-c'] |

On a collection with subtypes, `SUBTYPE IS [card]` and `SUBTYPE IN ([card], [invoice])` test a document's subtype, and an unknown subtype name fails with [`UNKNOWN_OBJECT`](errors.md#unknown_object) instead of matching nothing ([query documents by subtype](polymorphism.md#query-documents-by-subtype)).

### Errors

| Code | When | Fix |
|---|---|---|
| [`UNKNOWN_FIELD`](errors.md#unknown_field) | A field the source does not declare, also on an empty collection and beside a true `OR` branch: `Query filter field 'Nope' does not exist in the collection schema.` | Name a declared field, or [check the path](#nested-field-access). |
| [`TYPE_MISMATCH`](errors.md#type_mismatch) | `LIKE`, `CONTAINS` or `STARTSWITH` on a field that is no STRING (`Query filter operator Like requires a STRING field; 'Price' is DECIMAL.`), or an ordering of two types without a common order. | Compare a STRING, or `CAST` one operand. |
| [`INVALID_VALUE`](errors.md#invalid_value) | A literal that names no value of the field's type, a pattern that ends with its escape, or invalid Base64 against a BYTES field. | Write a value of the field's type. |
| [`RANGE_LITERAL_OUT_OF_SIGNED_RANGE`](errors.md#range_literal_out_of_signed_range) | A range comparison with an integer outside the field's signed range. | Compare within the range, or with `=`. |
| [`UNKNOWN_OBJECT`](errors.md#unknown_object) | `SUBTYPE IS` names a subtype the collection does not have. | Name one of the collection's subtypes. |
| [`FEATURE_NOT_SUPPORTED`](errors.md#feature_not_supported) | An array element path where one value is read, such as a function's argument ([element paths](#array-element-paths)). | Test the elements in a predicate or `MATCH`. |

```sql
-- fails with UNKNOWN_FIELD
FROM [Shop].[Products] WHERE [Nope] = 1 OR TRUE;
```

### Details

- Field paths and operator types are checked before the scan, so an unknown field fails with [`UNKNOWN_FIELD`](errors.md#unknown_field) rather than reading NULL, also when no row would reach it.
- For a single stored, view, derived, CTE or system source, every native predicate's field must exist in the source, also beside a scalar or correlated expression. A join's predicates follow the same rule on every plan, each named relative to the relation it reads ([joins and APPLY](joins.md#fields-a-relation-does-not-declare)).
- A `WHERE` keeps its meaning however deeply its `AND` and `OR` nest. Its whole condition is evaluated before grouping, projection, counting and paging, while the parts an index can serve still read through the index. `LAST PER` instead refuses, before it samples, a `WHERE` whose `AND` of `OR` groups expands into more than 1,024 groups or 8,192 predicate occurrences, with [`LIMIT_EXCEEDED`](errors.md#limit_exceeded) and `LAST PER WHERE exceeds the native Boolean preparation limit of 1024 groups or 8192 predicate occurrences; simplify the predicate.` ([temporal downsampling](temporal.md#last-per-temporal-downsampling)).
- Function arity and parameters are checked before any row is returned, also over empty inputs. A polymorphic reference reads each row's own subtype, and NULL for a field its subtype lacks, while declarations that disagree fail with [`TYPE_MISMATCH`](errors.md#type_mismatch) when the statement is bound.
- A qualified reference names the most specific visible relation, the inner scope winning a tie. An inner source's alias leaves an enclosing collection-qualified reference free for an explicit correlation, and a nested predicate keeps reading its own enclosing row, also when a join is added or a nested alias is named `outer` or `inner`.
- A field equality inside `OR` or `NOT` stays a row predicate over joined rows, and only one the top-level `AND` chain requires can become a join edge ([extra equalities in WHERE](joins.md#extra-equalities-in-where)).
- An absent outer operand of a correlated `IN` is a non-match even when the inner result holds NULL, also beside a scalar predicate, while a declared NULL operand compares by NULL equality. `NOT IN` stays the complement of `IN`.

A statement's expressions hold at most 256 operators together and its text at most 65,536 tokens ([limits](syntax.md#limits)), which bounds its lists and nesting:

- Parentheses nest at most 100 levels deep.
- An explicit `IN` or `NOT IN` list holds 1 to 32,766 values. An `IN (<query>)` has no such bound, since its members are held in a set that spills to disk.
- A function call holds at most 32,767 arguments, and a `CASE` 1 to 16,383 `WHEN` branches.
- An array literal holds at most 32,767 elements, its brackets and commas counting as tokens, and a `VECTOR[...]` literal at most 32,767 components.

A statement past one of these bounds fails with [`LIMIT_EXCEEDED`](errors.md#limit_exceeded) when it parses.

## Subqueries

A query in parentheses inside another reads values the outer query tests: `EXISTS` asks whether it returns a row, `IN` whether it returns the outer value, and a scalar subquery returns one value.

```
[NOT] EXISTS (<query>)
<value> [NOT] IN (<query>)
<value> <operator> (<query>)
```

```sql
-- Products nobody has ordered
FROM [Shop].[Products] [p]
WHERE NOT EXISTS (FROM [Shop].[Lines] WHERE [Sku] = [p].[Sku])
SELECT [Sku];
```

Returns:

| Sku |
|---|
| 'HOM-3002' |

```sql
-- Customers with an order that is placed but not paid
FROM [Shop].[Customers]
WHERE [Id] IN (FROM [Shop].[Orders] WHERE [Status] = 1 SELECT [CustomerId])
SELECT [Name];
```

Returns:

| Name |
|---|
| 'Chen Wei' |

```sql
-- Products dearer than the average product
FROM [Shop].[Products]
WHERE [Price] > (FROM [Shop].[Products] SELECT AVG([Price]))
ORDER BY [Price] DESC
SELECT [Sku], [Price];
```

Returns:

| Sku | Price |
|---|---|
| 'ELE-2001' | 2490 |
| 'CMP-1101' | 1490 |

### Rules

- `EXISTS` and `NOT EXISTS` test whether the inner query returns a row, and its projection is ignored.
- `IN (<query>)` matches when the value equals a member of the inner query's one column, as an `IN` list does.
- A scalar subquery is one value, in a comparison, an expression or a `SELECT` item. With no row it is NULL, as `MAX` over no rows is, and that NULL compares by the [NULL semantics](#null-semantics): `=` matches a NULL operand, while an ordered or text comparison excludes the row.
- An `IN` or scalar subquery selects exactly one column, or the statement fails with [`ARITY_MISMATCH`](errors.md#arity_mismatch). A single plain path over a join is that one column, named by its leaf, never the `{outer, inner}` shape of a joined row.
- A scalar subquery returns at most one row. It reads only far enough to tell zero, one or more rows apart, and a second row fails the statement with [`CARDINALITY_VIOLATION`](errors.md#cardinality_violation), before the first outer row is returned or while the rows stream.
- `LIKE`, `NOT LIKE`, `CONTAINS` and `STARTSWITH` against a scalar subquery keep the field typing, lowercase matching, `ESCAPE` and NULL rules of an ordinary `WHERE`.
- A subquery's value compares with a field as two fields of one row compare ([values from nested queries](#values-from-nested-queries-and-enclosing-rows)).
- A subquery that names a relation of the query around it is correlated, and reads one outer row at a time ([correlated subqueries](#correlated-subqueries)).
- Writes take the same subquery forms in their `WHERE` ([subqueries in DML predicates](dml.md#subqueries-in-dml-predicates)).
- Queries nest at most 100 levels deep, counting every subquery, derived table and CTE definition ([nesting](joins.md#nesting)).

### Scalar subqueries in projections

A parenthesized query is a `SELECT` expression with one result column. It may appear alone with `AS`, inside arithmetic or functions, in a `CASE` arm, or as a window's value or partition expression:

```sql
FROM [Shop].[Customers] [c]
ORDER BY [Id]
SELECT [Name], (FROM [Shop].[Orders] WHERE [CustomerId] = [c].[Id] SELECT COUNT(*)) AS [Orders];
```

Returns:

| Name | Orders |
|---|---|
| 'Ada Lindqvist' | 2 |
| 'Bruno Costa' | 1 |
| 'Chen Wei' | 1 |

- The result keeps the inner column's declared type and nested schema. A scalar pinned reference yields its identifier without the stored revision, as other expression values do, while an OBJECT or ARRAY result keeps its whole value, including stored pins.
- Outer references in the inner `WHERE` read the current source row, joined relation or grouping key, on either side of a comparison: `[c].[Country] = [Country]` and `[Country] = [c].[Country]` mean the same.
- The inner `SELECT` list may read them too: `(FROM [Shop].[Orders] [o] WHERE [o].[CustomerId] = [c].[Id] SELECT [c].[Country] AS [Country])` yields the current row's `Country`, typed as the field is declared. This holds in an expression, a window function, a `* REPLACE` entry, a grouped or `DISTINCT` body and an `IN` subquery's column.
- A single outer collection is named by its alias, its collection name (`[Customers].[Id]`) or its full name (`[Shop].[Customers].[Id]`).
- An uncorrelated subquery runs once per statement. A statement run again binds its parameters and reads the data afresh.
- `ORDER BY` can sort by a scalar subquery's alias, also in grouped output, after the value is computed and before `SKIP` and `LIMIT`. `DISTINCT` compares the values before paging, and a window function can take them as its argument.
- A persisted computed field and a `CHECK` read one row and refuse a subquery with [`INVALID_DEFINITION`](errors.md#invalid_definition) ([CHECK constraints](ddl.md#check-constraints)).

#### Evaluation order

- `CASE`, `AND`, `OR`, `COALESCE` and `IFNULL` evaluate only the branches their short-circuit rules need, so a skipped branch's scalar subquery never runs. `AND` and `OR` produce a BOOL or NULL, also when an integer condition short-circuits them.
- `||` evaluates left to right and stops at the first NULL or failing operand, and an empty STRING is a value. `CONCAT(...)` evaluates every argument and leaves out NULLs.
- `IN` and `NOT IN` evaluate their input once and stop at the first matching member, also a NULL that matches NULL, so later members' subqueries do not run. Cancellation is checked before the members are read.
- Arithmetic, comparisons, `LIKE` and `BETWEEN` evaluate their operands in order, so `TRY` can recover an earlier operand's failure before a later scalar subquery runs. A NULL operand still lets the later operands run.
- A function's name and argument count are checked before its arguments are evaluated. An eager function evaluates each argument before the next, so an earlier error keeps later arguments from running. `ENUM_VALUE` returns NULL for a NULL label without reading its enum's name.
- Every collection and view a statement names is checked before any row is read, also one that only a branch the statement may skip reads, such as a subquery of an aggregate's argument, an aggregate's `FILTER` or a grouping expression: a server plugin that vets reads is asked about it, and a view is expanded into the collections it reads.

### Correlated subqueries

A subquery that names a relation of the query around it reads one outer row's values at a time. `NOT EXISTS (FROM [Shop].[Lines] WHERE [Sku] = [p].[Sku])` above reads each product's `[Sku]`.

- **Naming the outer row.** A bracketed operand of a comparison, or a field of the inner `SELECT` list, that names an enclosing relation is an outer reference, read from the current outer row and not from the inner `FROM`. An enclosing relation is named as in its own clauses ([qualified fields](joins.md#qualified-and-unqualified-fields)): by its alias, or by its short or full collection name, whether or not it has an alias.
- A `JOIN` input is named as the `FROM` input is, as `[Payments].[OrderId]` over `FROM [Shop].[Orders] JOIN [Shop].[Payments] [p] ON ...`. Two-segment (`[Customers].[Id]`) and three-segment (`[Shop].[Customers].[Id]`) references bind to the named outer source, and `[Id]` works too when it is unambiguous.
- The outer field need not appear in the outer `SELECT`: correlation reads the whole row, so `SELECT [Id]` with a correlated reference to `[Shop].[Customers].[Country]` works.
- **Outer values compare as values.** Each outer reference is a value the inner query reads, as it reads a parameter, and a caller's own parameter never collides with it, whatever its name. The value keeps the outer value's type and compares as that value does in one row, so an `INT64` outer key outside an inner `INT32` field's width, or a fractional `FLOAT64` key, equals no inner value instead of failing a parameter's range check.
- A subquery inside a correlated subquery reads every enclosing row's value the same way, so a correlation two levels deep compares by value on every plan too.
- **Set-wise or once per outer row.** The engine runs an eligible equality correlation set-wise, as a semi or anti join, or through an aggregate CTE for a scalar aggregate, and runs any other shape once per outer row. Both return the same rows, and `EXPLAIN`'s `Notes` say which applies ([EXPLAIN](explain.md#notes)).
- An inner predicate over the inner relation's metadata, as `[o].[Meta].[Revision] > 1`, keeps the set-wise form. A key the set-wise join cannot use runs per outer row: a key, `IN` operand, `IN` column or compared value over either relation's metadata, an OBJECT or ARRAY column, an array element path, two unrelated scalar types, an undeclared field and an `IN` column that names a nested path.
- **A sibling that needs the whole row.** The set-wise forms apply only when no sibling `WHERE` leaf needs the complete row. Every correlated predicate runs per outer row beside a negated or scalar leaf, such as `NOT ([Id] = 5)` or `[Price] + 1 > 0`, and beside an aggregate `FILTER` that holds one. So does each in a `JOIN` query that composes its rows before `WHERE` for another clause ([joins composed in written order](explain.md#joins-composed-in-written-order)), or that reads a CTE, view, derived or system `FROM` input.
- A `JOIN` query's correlated `WHERE` composes its joined rows either way, and over a stored `FROM` input the set-wise joins filter that composition.
- **What a per-row evaluation compares.** The statement returns what its per-row evaluation returns. OBJECT and ARRAY values compare whole, and an element path matches when any element, or with `ALL` every element, satisfies the equality. A nested path projects its parent OBJECT, so membership compares that OBJECT: project `[d].[Body].[Size] AS [S]` to compare the leaf. An undeclared field reports the nested query's own diagnostic.
- **Keys of two equality domains.** A key pair of two equality domains, such as text against a number, which an authored `JOIN` keys on the number's text, never runs set-wise, since a set-wise join keys on one domain only. The predicate keeps its per-row evaluation, where text meets a numeric key as the number's canonical text, over a stored, derived or CTE outer relation and whichever relation the outer key belongs to.
- **Uncorrelated parts run once.** An uncorrelated subquery beside a correlated one runs once and does not prevent the set-wise form. Neither does one in the correlated subquery's own `WHERE` beside its correlation, as `[l].[UnitPrice] > (FROM [Shop].[Lines] SELECT AVG([UnitPrice]))`, which runs once before any row is read. Its error, such as a [`CARDINALITY_VIOLATION`](errors.md#cardinality_violation), then ends the statement even when no outer row reaches the correlated subquery.
- **The outer query reads its own relation.** The set-wise form never makes the nested query's relation a source of the statement: on every plan the statement's `SELECT` and `ORDER BY` read its `FROM` relation alone. A path spelled like the nested query's relation is a path of the `FROM` relation, which reads that relation's OBJECT of that name when it declares one. A scalar input the `FROM` relation does not declare reads NULL, and a plain item or ordering key it does not declare fails with [`UNKNOWN_FIELD`](errors.md#unknown_field).
- **Joins, grouping and projection.** A correlated `WHERE` works with `JOIN`, `GROUP BY` and aggregate projections. It reads every joined alias of the joined row after computed values are added, before grouping, projection, counting and paging, and a polymorphic extension value is read from the surviving row's subtype before `DISTINCT` compares the values.
- **`Body` and nested paths.** The source qualifier is removed once, then the `Body` shorthand only when the named source declares no `Body` field: `[r].[Body].[Detail].[Code]` names `[Detail].[Code]` when `Body` is undeclared. A declared `Body` field owns the rest of the path, even when the child is missing or belongs to another subtype. Derived and CTE inputs apply this to their own published fields, and an inner `EXISTS` predicate's `[c].[Body].[Code]` keeps a declared `Body` OBJECT even when `Code` also exists at the root.
- **Schema changes and computed values.** A statement run again after an inner schema change binds its paths and parameters against the current inner schema. Selecting a computed value never redirects a nested `Body` field to a root field of the same name, whether the stored predicate uses a scan or an index.
- **`NOW`.** `NOW` keeps the statement's one value for every outer row, and only the correlated values change from row to row.

### Errors

| Code | When | Fix |
|---|---|---|
| [`ARITY_MISMATCH`](errors.md#arity_mismatch) | An `IN` or scalar subquery selects more than one column: `Predicate subquery must project exactly one column; got 2.` | Select the one column the comparison needs. |
| [`CARDINALITY_VIOLATION`](errors.md#cardinality_violation) | A scalar subquery returns a second row: `Scalar subquery returned more than one row; expected at most one.` | Aggregate the inner rows, or order them and add `LIMIT 1`. |
| [`FEATURE_NOT_SUPPORTED`](errors.md#feature_not_supported) | The inner query reads an outer row's array element path, such as `[p].[Tags][]`. | Test the outer array in the outer query. |
| [`UNKNOWN_FIELD`](errors.md#unknown_field) | The inner query reads an outer field the outer relation does not declare: `Unknown outer field 'Nope' in predicate subquery.` | Name a declared field through the outer relation's alias. |

```sql
-- fails with CARDINALITY_VIOLATION
FROM [Shop].[Customers]
WHERE [Id] = (FROM [Shop].[Orders] SELECT [CustomerId]);
```

### Details

- A correlated `EXISTS` or `IN` keeps full `CASE` and `NOT` semantics, which the inner query evaluates row by row when a set-wise join cannot represent them. An inner-only scalar predicate can still take part in a scalar aggregate's set-wise form, while one that reads the outer row stays per row.
- A correlated predicate that remains a filter reads the complete joined row, its references bound to the original aliases, over stored, CTE, derived and computed sources. Filtering precedes grouping, aggregation, projection, the total count and paging.
- Correlated parameters and scalar comparisons keep a present empty OBJECT (`()`) distinct from NULL, also in nested and subtype fields, while a missing subtype field or a NULL parent stays NULL. A pinned reference compares by its identifier. A missing child below a present scalar or empty OBJECT is NULL.
- A scalar subquery that yields NULL or no row leaves an ordered or text comparison UNKNOWN, also under `NOT`. A non-NULL operand is still checked against the field, so invalid binary text fails with [`INVALID_VALUE`](errors.md#invalid_value) and an out-of-range integer bound with [`RANGE_LITERAL_OUT_OF_SIGNED_RANGE`](errors.md#range_literal_out_of_signed_range) even when the outer value is NULL, after the inner query's own schema, cardinality and execution errors.
- An uncorrelated scalar subquery that returns `()` is a present empty OBJECT in a comparison, and `IN (NULL)` and `NOT IN (NULL)` treat an empty OBJECT as a value, also in array predicates and `MATCH`.
- A correlated `WHERE` and an aggregate's `FILTER` read polymorphic values from the outer row's own subtype, also the values they pass to inner queries. An expression field and the scalar subqueries it reads need one compatible declaration across the subtypes.
- `EXPLAIN` checks the original field declarations without running the inner queries. An outer value is checked against the inner field when its row runs, and a caller's parameters on every run against every candidate declaration.
- An `IN` parameter's type follows the value it addresses: `[Tags]` is the whole ARRAY, `[Tags][]` its elements, and each further `[]` one ARRAY level deeper.
- An inner query can read a temporal collection: its `AS OF`, `IN BETWEEN` and `LAST PER` run for each outer row with the outer values bound, as the same query run by hand with `@param = outerValue` would. The instant may read the outer row, as `AS OF [o].[PlacedAt]` or `IN BETWEEN DATEADD('DAY', -7, [o].[PlacedAt]) AND [o].[PlacedAt]` do, and is evaluated once per outer row ([instant expressions](temporal.md#instant-expressions)).
- Such an instant admits a `DATETIME` or text column, and refuses any other declared type with [`TYPE_MISMATCH`](errors.md#type_mismatch) before any row is read, and a NULL outer value with [`INVALID_VALUE`](errors.md#invalid_value). An enclosing row's column as an `IN` list member or a `CONTAINS` or `STARTSWITH` operand makes its predicate an expression, which `LAST PER` refuses with [`INVALID_STATEMENT`](errors.md#invalid_statement) in a term that also reads the inner collection's validity ([LAST PER](temporal.md#semantics)).
- `EXISTS` and `NOT EXISTS` work over CTE and derived outer sources as over stored collections. The inner query may read a collection, a view, a CTE, a derived table, including a set operation or nested `WITH`, or a system collection.
- An equality-correlated `EXISTS`, `NOT EXISTS` or `IN` reads an inner relation that does not read the outer row once per statement, so duplicate inner rows never duplicate outer rows. A derived inner body that reads the outer row runs per outer row, with the `WITH` block's own definitions.
- A correlated scalar `SUM`, `AVG`, `MIN`, `MAX` or `COUNT` equality runs set-wise through an aggregate CTE when the outer and aggregate fields share a join equality domain, whatever relation the inner query reads. `SUM` and `AVG` need numeric fields, and `COUNT` keeps its meaning for a missing group, which counts zero, and for a NULL key.
- Window functions beside such a predicate read the rows that passed it, including zero-count matches. An aggregate `FILTER` keeps the per-row form, since the filter is part of the answer.

## Nested field access

A path names a field inside an object, one bracketed segment per level, as `[Dimensions].[Width]` does, in every clause of a query:

```sql
FROM [Shop].[Products]
WHERE [Dimensions].[Width] > 100
SELECT [Sku], [Dimensions].[Width];
```

Returns:

| Sku | Dimensions |
|---|---|
| 'ELE-2001' | ([Width]: 180, [Height]: 200, [Depth]: 80) |

A plain nested item returns its whole parent object. Name the leaf with `AS` to return it alone:

```sql
FROM [Shop].[Products]
WHERE [Dimensions].[Width] > 100
SELECT [Sku], [Dimensions].[Width] AS [Width];
```

Returns:

| Sku | Width |
|---|---|
| 'ELE-2001' | 180 |

### Rules

- Bracket each segment of a path. A compact single-token path is accepted too: `[Address.City]` reads as `[Address].[City]`, and a segment whose name ends with `[]`, written `[Items[]]]` with its `]` doubled, reads as `[Items][]`. An empty segment, as in `[Address..City]`, and any other `[` or `]` inside one token fail with [`SYNTAX_ERROR`](errors.md#syntax_error).
- A plain nested `SELECT` item returns its whole parent OBJECT or ARRAY, and several plain children of one parent return it once. Every child named must exist in the base declaration or a subtype, so a missing child, or a path through a scalar, fails with [`UNKNOWN_FIELD`](errors.md#unknown_field), also on empty input.
- A dotted child path of an `ARRAY OBJECT`, as `SELECT [Items].[Name]`, reads every element: it checks that the child exists and returns the whole array, with each element's other fields.
- A plain nested item computes every computed child of the parent it returns, also siblings of the selected leaf. An `AS` item returns the leaf alone and computes nothing else.
- A computed item's name must differ from a parent that a plain nested item returns: `SELECT [Dimensions].[Width], 9 AS [Dimensions]` fails with [`DUPLICATE_NAME`](errors.md#duplicate_name) and the message `SELECT produces a duplicate output column 'Dimensions': each computed AS alias must be distinct from every emitted plain field or container.`
- The virtual `[Meta]` object on every row uses the same paths ([Meta fields](system-collections.md#meta-fields)).

### Array element paths

<a id="array-element-paths-read-no-single-value"></a>

An array element path (`[Items][]`, `[Items][].[Name]`, `[Matrix][][]`) is a predicate operand, never a single per-row value: it addresses every element, while a projection, a key or an operand reads one value per row. Each of these positions refuses it with [`FEATURE_NOT_SUPPORTED`](errors.md#feature_not_supported) before any row is read, also in `EXPLAIN`, a write, and a view, materialized view, trigger, computed column or `CHECK` definition:

| Position | Example |
|---|---|
| Projected column — plain or `DISTINCT` SELECT item, nested `IN` or derived query column, `RETURNING` item | `SELECT [Items][]` |
| `GROUP BY` key, plain or inside an expression | `GROUP BY [Tags][]` |
| `ORDER BY` key — query, set operation, `DISTINCT`, aggregate-local ordering | `ORDER BY [Tags][]` |
| Window `PARTITION BY` or `ORDER BY` key, inline or in `WINDOW` | `OVER (PARTITION BY [Tags][])` |
| Aggregate or window function argument | `COUNT([Tags][])`, `MIN([Tags][])` |
| Function argument, operator operand, `CAST` operand, `CASE` result | `UPPER([Tags][])`, `[Name] \|\| [Tags][]` |
| `SET` or `ON CONFLICT DO UPDATE SET` value, array-edit position | `SET ([Name]: [Tags][])` |
| Computed column expression | `[First] STRING AS ([Tags][])` |
| `JOIN` key, `NEAREST` vector | `ON [p].[Tags][] = [r].[Sku]` |
| Outer reference — an enclosing row's field read by a nested query | `WHERE EXISTS (FROM [Shop].[Lines] [l] WHERE [l].[Sku] = [p].[Tags][])` |

The message names the position. An `ORDER BY` key reads `Array element path '[Tags][]' cannot be an ORDER BY key: ordering compares one value per row and an element path addresses every element.`, and suggests a scalar field or a predicate (`WHERE`, `MATCH`, `LENGTH(...)`). A projected element path reads `cannot be projected: a projection emits one value per row …` and suggests projecting the array field (`[Tags]`) instead.

```sql
-- fails with FEATURE_NOT_SUPPORTED
FROM [Shop].[Products] ORDER BY [Tags][];
```

- An element path keeps its meaning where it is tested: the element side of a comparison, on either side and with an optional trailing `ANY` or `ALL`, `IN`, `LIKE`, `CONTAINS`, `STARTSWITH`, `BETWEEN` and `IS [NOT] NULL`. This holds in `WHERE`, `HAVING`, an aggregate's `FILTER`, `CASE WHEN`, computed and `CHECK` expressions, `MATCH`, a counting `LENGTH(<element predicate>)`, the target of a wildcard `REPLACE` and the per-element expression it maps, and array-element index keys.
- The other operands of such a predicate are values, which may be a field of the same row or an expression over fields: `[Tags][] = [Name]`, `[Name] = [Tags][]`, `[Tags][] > [Low] + 1`, `[Tags][] IN ([Name], 'x')` and `LENGTH([Tags][] = [Name]) > 0` compare each element with that row's value.
- A second element path is no value, so `[Tags][] = UPPER([Items][].[Sku])` fails with [`FEATURE_NOT_SUPPORTED`](errors.md#feature_not_supported). A trailing `ANY` or `ALL`, or a `MATCH` body, tests the elements against values fixed for the evaluation, so its operands cannot be fields of the filtered row ([quantifier operands](arrays.md#quantifier-and-match-operands)).
- A nested query binds one value of its enclosing row, so an outer row's element path is no outer reference. `INSERT` values refuse every field reference with [`INVALID_STATEMENT`](errors.md#invalid_statement), and a partial index's filter refuses array paths with its own message ([array queries](arrays.md)).

### Errors

| Code | When | Fix |
|---|---|---|
| [`UNKNOWN_FIELD`](errors.md#unknown_field) | A child its object does not declare, or a path through a scalar, as `Column 'Sku.Nope' cannot be selected: 'Sku' is a STRING, not an OBJECT or ARRAY …` says. | Name a declared child of an OBJECT or ARRAY. |
| [`SYNTAX_ERROR`](errors.md#syntax_error) | An empty segment: `Field path cannot contain an empty segment`. | Bracket each segment, as `[Address].[City]`. |
| [`DUPLICATE_NAME`](errors.md#duplicate_name) | A computed item named like a parent that a plain nested item returns. | Give the computed item another name. |
| [`FEATURE_NOT_SUPPORTED`](errors.md#feature_not_supported) | An array element path where one value is read ([array element paths](#array-element-paths)). | Test the elements in a predicate or `MATCH`. |

### Details

- A path's qualifier resolves first: a source alias or collection name. Stored collections use their declarations, and derived queries and CTEs their published schema and its subtype declarations.
- `Body` is an optional first segment only when the source declares no `Body` field, in its base or a subtype. A declared `Body` field owns the rest of the path, so `[Body].[Code]` reads its child, and a missing child never falls back to `[Code]` or to metadata. `[r].[Body].[Code]` and `[r].[Code]` then read different fields.
- An alias named `[Body]` still selects its relation: `[Body].[Code]` reads the root `Code`, and `[Body].[Body].[Code]` the stored `Body.Code` where that OBJECT exists. Without a declared `Body` field, `[r].[Body].[Detail].[Code]` and `[Body].[r].[Detail].[Code]` both name the source's `Detail.Code`.
- Plain projection and a scalar expression refuse a missing path with [`UNKNOWN_FIELD`](errors.md#unknown_field). Only a declared path reads NULL where a row lacks it, as a child of a NULL OBJECT or a field another subtype declares.
- The same address holds in `WHERE`, `IN`-subquery targets, `SELECT`, `ORDER BY`, window inputs, correlation and `EXPLAIN`, for streaming and buffered reads. A join's `ON` keys follow it after their qualifier ([qualified fields](joins.md#qualified-and-unqualified-fields)). A statement run again after its collection is replaced binds against the new schema.
- Ordering by a nested path that `SELECT` leaves out reads the source's field, so `ORDER BY [Body].[Body].[Code]` with an alias `[Body]` sorts by the stored nested `Code`, while `[Body].[Code]` sorts by the root `Code`, also without a `SELECT`. A missing nested sort key never reads a root field of the same name.
- Over a join, a key spelled through `Body` names a computed output only where no joined relation declares a `Body` field: `ORDER BY [Body].[Total]` then sorts by `... AS [Total]`, including its children. Where a relation declares one, the key names that field's child, and fails with [`UNKNOWN_FIELD`](errors.md#unknown_field) and `Cannot sort by 'Body.Total': field does not exist in the joined result schema.` when the field has none, or under `DISTINCT` with `... in the SELECT DISTINCT result schema.` when no selected path names it.
- Ordering by a computed child computes it even when `SELECT` leaves it out. A nested scalar operand reads its row's own subtype layout, also where another subtype declares the same leaf in a differently shaped object, and an absent extension value is NULL.
- A polymorphic CTE's filtering and projection stream, while ordering and a total count spill to disk as they grow.
- A pinned-reference item, as `SELECT [Ref]`, `SELECT *` or `SELECT [Ref] AS [Alias]`, returns the whole stored pin: the field keeps the key's type and its reference, is marked a pinned reference, and holds the identifier and the stored revision. This holds beside scalar subqueries and window functions, across alias chains, through views and CTEs, in `RETURNING` and in join output.
- A client reads such a field as a pinned reference, and Studio shows it as `PIN(id, revision)`, the literal that writes it. `[Ref].[Id]` returns the identifier alone, with the key's type, `[Ref].[Revision]` the revision as `INT64`, and an expression over the reference, such as `CAST([Ref] AS STRING)`, its identifier.

<a id="createdby-attribution-columns"></a>

#### CreatedBy columns

A result column that holds a row's [CreatedBy attribution](dml.md#createdby-attribution) is marked as one in the result schema, the CreatedBy marker ([extended flags](../Protocol/result-schema.md#extended-flags)), so a client can decode its bytes as an actor by the database's [CreatedBy policy](maintenance.md#set-createdby):

- `[Meta].[CreatedBy]` carries the mark, and so does every column that passes its bytes through unchanged, such as `SELECT [Meta].[CreatedBy] AS [Author]`.
- The mark follows the value as a pin's does: across alias chains, `SELECT *` and the `[Meta]` object, beside scalar subqueries and window functions, through views, materialized views, CTEs and derived tables, in the `FROM` side's metadata of a join, as a `GROUP BY` key, under `SELECT DISTINCT` and in `RETURNING`.
- A set operation's column is marked only when every branch's column is. A [recursive CTE](cte.md#recursive-cte)'s column is marked only when its seed's column is and its member's column is on every level. A member column that passes through a column of the rows the previous level added, as `[t].[Author] AS [Author]`, is marked only where that column of the CTE is, and a member that reads those rows keeps the mark only on a column that names one field of a relation directly, as a plain item or its `AS`.
- A value an expression computes carries no mark, even when it holds the same bytes: `CAST`, `COALESCE`, `CASE`, any other function, an aggregate such as `MIN`, `MAX` or `COLLECT_ARRAY`, a window function such as `LAG`, and a scalar subquery.

## ORDER BY

<a id="order-by-1"></a>
<a id="syntax-order-by"></a>

`ORDER BY` sorts the rows by one or more keys, each ascending unless it says `DESC`.

```
ORDER BY <key> [ASC | DESC] [, ...]
```

```sql
FROM [Shop].[Customers]
ORDER BY [Country], [Since] DESC
SELECT [Name], [Country], [Since];
```

Returns:

| Name | Country | Since |
|---|---|---|
| 'Bruno Costa' | 'PT' | '2025-01-09' |
| 'Chen Wei' | 'SE' | '2025-06-30' |
| 'Ada Lindqvist' | 'SE' | '2024-03-14' |

```sql
FROM [Shop].[Products] ORDER BY [Name] ASC SELECT [Sku];                -- ascending, the default
FROM [Shop].[Products] ORDER BY [Price] DESC SELECT [Sku];              -- descending
FROM [Shop].[Products] ORDER BY [Dimensions].[Width] DESC SELECT [Sku]; -- a nested field
FROM [Shop].[Customers] ORDER BY [Meta].[Revision] DESC SELECT [Name];  -- most recently changed first
FROM [Shop].[Customers] ORDER BY [Meta].[CreatedBy] SELECT [Name];      -- attribution bytes, unsigned
-- The latest versions first, over a temporal collection's history
FROM [Shop].[Prices] IN BETWEEN '2026-01-01T00:00:00Z' AND '2026-12-31T00:00:00Z'
ORDER BY [Meta].[ValidFrom] DESC
SELECT [Sku], [Price];
```

### Rules

- `NULL` and missing fields sort first ascending, and last descending, as standard SQL's `NULLS FIRST` default does, on every sort path. A row that holds an extreme value, such as the smallest `INT64`, `FLOAT64` negative infinity or the empty string, sorts after a NULL row ascending, never tied with it.
- A key that its source or the output does not declare fails with [`UNKNOWN_FIELD`](errors.md#unknown_field), over stored collections, CTEs, system collections and joins, never as a silent no-op.
- A computed `SELECT` alias wins over a source field of the same name, and qualifying the source field reads the source, also when that field is itself computed. A computed OBJECT alias keeps its children: after `SELECT [Detail] AS [Body]`, `ORDER BY [Body].[Code]` reads that output child, unless `Body` is a source's qualifier in the query.
- With `GROUP BY`, `ORDER BY` ranks the groups, by a grouping key or an aggregate alias such as `ORDER BY [Count] DESC`. `HAVING` and grouped expressions read the same keys and aliases, while `WHERE` and aggregate arguments read the source.
- A key is a scalar with a total order. An OBJECT, ARRAY or VECTOR key fails with [`TYPE_MISMATCH`](errors.md#type_mismatch) before any row is read, on every sort path: `Cannot sort by 'Dimensions': ORDER BY is not supported on OBJECT fields.` Select a scalar child, or order by a projected distance or a `TO_STRING` result for a vector.
- An array element path is no key and fails with [`FEATURE_NOT_SUPPORTED`](errors.md#feature_not_supported) ([element paths](#array-element-paths)). Ordering inside `COLLECT_ARRAY` and `JOIN_STRING` is a separate operation ([aggregation](aggregation.md#aggregate-local-ordering-tuples)).
- STRING keys order by Unicode scalar value after lowercasing ([string case-sensitivity](#string-case-sensitivity)), in every tuple, including beside a GUID key.
- BYTES keys order by their unsigned bytes, a strict prefix first, never as text: NULL comes before a present empty value, which comes before every other, and `DESC` reverses this, also for `Meta.CreatedBy` ([BYTES](#bytes-bool-array-and-object)).
- A `PINNED REFERENCES` field orders by its referenced identifier, and the stored revision never tells keys apart, so later keys and the primary-key tie-break order references to one id. A pinned BYTES identifier orders by its bytes alone, and an empty one stays distinct from NULL.
- A query's `ORDER BY` holds at most 64 keys, and a 65th fails with [`LIMIT_EXCEEDED`](errors.md#limit_exceeded) when the statement parses.
- Full, partial, in-memory and spilled sorts give the same order, and so do `EXPLAIN`, saved views and nested queries.

```sql
-- fails with TYPE_MISMATCH
FROM [Shop].[Products] ORDER BY [Dimensions];
```

### Errors

| Code | When | Fix |
|---|---|---|
| [`UNKNOWN_FIELD`](errors.md#unknown_field) | A key the source or the output does not declare. | Order by a declared field or a `SELECT` alias. |
| [`TYPE_MISMATCH`](errors.md#type_mismatch) | An OBJECT, ARRAY or VECTOR key. | Order by a scalar child, or by a computed scalar. |
| [`FEATURE_NOT_SUPPORTED`](errors.md#feature_not_supported) | An array element path as a key. | Order by a scalar field. |
| [`LIMIT_EXCEEDED`](errors.md#limit_exceeded) | More than 64 keys. | Order by fewer keys. |

### Details

- When a secondary index proves the leading key, the read keeps the index order and sorts each run of an equal leading key by the other keys and the primary-key tie-break. This holds for bounded ranges and whole scans over numeric, date and time, and STRING keys.
- An index serves the order only when it holds every row the query reads. A nullable index needs a `WHERE` that proves the key non-NULL, such as `IS NOT NULL`, an equality, a range or an `IN` without a NULL member, since NULL rows are absent from a secondary index, also for a `NOT NULL` leaf below a nullable object. A partial index needs a query whose `WHERE` implies its filter.
- Mixed directions, NaN and signed zero, case-insensitive ties of non-ASCII text and paging give the order a full sort gives, and paging never cuts a run of equal leading keys before its later keys are ordered.
- A compound-index plan keeps the primary-key tie-break and page membership of a full sort. A compound index that appends the primary key after the ordering fields still needs a final sort, unless the `ORDER BY` names the primary key itself.
- An `ORDER BY` that mixes computed aliases and source fields reads every input as written. The values a sort keeps internally never stand in for an absent input, and never take a declared field's name.

## SKIP and LIMIT

<a id="skip--limit"></a>
<a id="syntax-skip--limit"></a>

`SKIP` leaves out the first rows of the result and `LIMIT` caps how many it returns, so together they read one page.

```
[SKIP <n>] [LIMIT <n>]
```

```sql
FROM [Shop].[Products]
ORDER BY [Price] DESC
SKIP 1 LIMIT 2
SELECT [Sku], [Price];
```

Returns:

| Sku | Price |
|---|---|
| 'CMP-1101' | 1490 |
| 'CMP-1102' | 690 |

### Rules

- `SKIP` defaults to 0, and a query without `LIMIT` returns every row, so cap `LIMIT` on a query that can match many rows.
- Each takes an integer literal or a parameter, as in `SKIP @offset LIMIT @pageSize` ([parameters](parameters.md)).
- `SKIP` takes 0 through 2,147,483,647, and `LIMIT` 1 through 2,147,483,647. An integer-valued floating-point parameter must fit that range. A fraction, an infinity, NaN or a value outside the range fails with [`INVALID_VALUE`](errors.md#invalid_value): a literal reports `SKIP value must be an integer, got '2147483648'` or `LIMIT value must be positive, got 0`, and a parameter `LIMIT parameter '@n' of type INT64 cannot be converted to a non-negative integer`.
- Pair them with `ORDER BY` for stable pages: without an order, `SKIP` and `LIMIT` slice an unspecified order. `SKIP 0 LIMIT 1` reads the first row after the filter.

```sql
-- fails with INVALID_VALUE
FROM [Shop].[Products] ORDER BY [Sku] SKIP 0 LIMIT 0 SELECT [Sku];
```

### Total count

A request can ask for the total count beside the rows ([request options](connecting.md#request-options)). `TotalCount` is then the number of rows after `WHERE` and `HAVING` and before `SKIP` and `LIMIT`, whatever the projection. It holds over joins, CTE results, `[Mnemic]` system collections and collections whose filters or sorts read computed fields.

- A derived source's own count does not carry across the outer query: the outer request counts its own rows, and a request that asks for no count gets no `TotalCount`. The count is absent or a non-negative number, and the wire writes an absent count as `-1` ([ResultEnd](../Protocol/requests.md#resultend)).
- A count over a stored collection reads the whole filtered input before paging, also when the query has no `WHERE`.
- The count and the rows come from one read. Every engine reads a statement at one snapshot by default, so a commit that lands while the count runs changes neither ([What a server transaction gets](transactions.md#what-a-server-transaction-gets)). On an engine whose host turns snapshots off, a counted read reads every matching row in one pass before it returns the first, so the count and the rows still agree.
- A `WITH` statement reports the count its main query reports on its own, over recursive CTEs too: a query counts before its `SKIP` and `LIMIT`, a [set operation](#set-operations--union--intersect--except) before its trailing `SKIP` and `LIMIT`, and a nested `WITH` statement as its own main query counts.
- A derived table's own `SKIP` and `LIMIT` are inside the relation: `FROM (… UNION ALL … LIMIT 2) [d]` counts the two rows `[d]` holds, before the outer query's own `SKIP` and `LIMIT`.

### Paging a statement's result

A client that shows a statement's result a page at a time asks for the page in its request, beside the statement's text, not in MQL: the page flag and fields of the [`ExecuteMql`](../Protocol/requests.md#executemql) request ([request options](connecting.md#request-options)). The text is sent as written, so a page adds nothing to it, and its own `SKIP` and `LIMIT` keep their meaning. Each client's request options: [.NET](../Clients/DotNet/queries.md#request-options), [TypeScript](../Clients/TypeScript/queries.md#request-options), [Python](../Clients/Python/queries.md#request-options), [Go](../Clients/Go/queries.md#request-options), [Java](../Clients/Java/queries.md#request-options), [Rust](../Clients/Rust/queries.md#request-options), [PHP](../Clients/PHP/queries.md#request-options).

- **One rule.** The page is rows `[offset, offset + limit)` of the result the statement returns, in the order it returns them, after everything the statement does: its own `ORDER BY`, `SKIP` and `LIMIT`, a set operation's trailing clauses, a `WITH` statement's main query, `DISTINCT`, `GROUP BY` and `HAVING`, window functions, `LAST PER`, `SERIES` and `NEAREST`'s `TOP`. `FROM [Shop].[Orders] ORDER BY [Id] SKIP 10 LIMIT 50` with the page at offset 20 and limit 100 returns the statement's rows 21 to 50, that is 30 rows.
- **Nothing else changes.** The page changes no column, schema, polymorphic envelope, key role, [read source](read-sources.md) or plan of the statement. A range read's wildcard keeps `Meta` on every page, a window computed over the whole result continues (`ROW_NUMBER() OVER ()` on the second page of 100 starts at 101), and a raw join of two or more edges keeps the envelope its plan publishes.
- **Domains.** The offset is 0 to 2,147,483,647 and the limit 1 to 2,147,483,647, the domains of `SKIP` and `LIMIT`, and a page past the end returns no rows.
- **Where it applies.** A query, a `WITH` statement or a set operation, with or without a trailing `OPTION (…)` list. Around any other statement, such as `EXPLAIN`, a write with or without `RETURNING`, DDL, `LIST`, `SUBSCRIBE`, transaction control or a plugin's statement, the request fails with [`FEATURE_NOT_SUPPORTED`](errors.md#feature_not_supported) before the statement runs.
- **Total count.** With `IncludeTotalCount`, a page's `TotalCount` is the number of rows the statement returns, after its own `SKIP` and `LIMIT`, of which the page is a part. The statement's rows are counted in the same pass that keeps the page's, so the count and the page describe the same rows. Without a page the count stays the statement's own (above).
- **Order.** Pages partition a result only under `ORDER BY`, and each page is a separate execution: writes between pages shift rows, and pages of a statement without `ORDER BY` may overlap or miss rows. Without a count, a streamed page stops reading the statement's rows after its last row.
- **Plans.** Every page of one text runs the plan of the statement without a page, so the page changes no plan.
- **Plugins.** A statement that a server plugin answers in place of the engine is paged and counted the same way: the server cuts the page from the plugin's whole result, and counts it.

### Errors

| Code | When | Fix |
|---|---|---|
| [`INVALID_VALUE`](errors.md#invalid_value) | A `SKIP` below 0, a `LIMIT` below 1, either above 2,147,483,647, or a value that is no whole number. | Pass a whole number in the clause's range. |
| [`FEATURE_NOT_SUPPORTED`](errors.md#feature_not_supported) | A request asks for a page of a statement that is no query ([paging](#paging-a-statements-result)). | Page a query, a `WITH` statement or a set operation. |

## SELECT

<a id="select-projection"></a>
<a id="syntax-select-projection--explicit-list-and-wildcard-modifiers"></a>
<a id="select-projection--explicit-list-and-wildcard-modifiers"></a>

`SELECT` chooses the columns a query returns: fields, renamed fields, computed values and wildcards.

```
SELECT [DISTINCT] { * | <field> [AS <name>] | <expression> AS <name> } [, ...]
```

```sql
FROM [Shop].[Lines]
WHERE [OrderId] = '10000000-0000-4000-8000-000000000001'
ORDER BY [Sku]
SELECT [Sku], [Quantity] * [UnitPrice] AS [Amount];
```

Returns:

| Sku | Amount |
|---|---|
| 'CMP-1102' | 1380 |
| 'ELE-2001' | 2490 |

```sql
-- Fields
FROM [Shop].[Products] SELECT [Sku], [Name];
-- A nested field, which returns its parent object
FROM [Shop].[Products] SELECT [Sku], [Dimensions].[Width];
-- Row metadata
FROM [Shop].[Products] SELECT [Sku], [Meta].[Revision], [Meta].[CreatedAt], [Meta].[Sealed];
```

On a collection with subtypes, `SUBTYPE` selects each document's subtype, and a field of one subtype is NULL in the documents of the others:

```sql
FROM [Shop].[Payments]
ORDER BY [Amount]
SELECT SUBTYPE, [Amount], [Last4];
```

Returns:

| _type | Amount | Last4 |
|---|---|---|
| 'card' | 690 | '1881' |
| 'invoice' | 1490 | NULL |
| 'card' | 3870 | '4242' |

### Rules

- Without `SELECT`, a query returns every field of its source, and with `GROUP BY` the grouping columns only.
- A field the source does not declare fails with [`UNKNOWN_FIELD`](errors.md#unknown_field) rather than being left out.
- Every output name is unique, without regard to case: repeating a field, giving a computed item a plain field's leaf name, or one alias twice fails with [`DUPLICATE_NAME`](errors.md#duplicate_name), on stored collections, CTEs, joins and system collections, also on an empty source.
- A computed item needs `AS <name>`, and one without it fails with [`SYNTAX_ERROR`](errors.md#syntax_error).
- Items keep their written order, whatever their kind, so `SELECT [Price] + 1 AS [Next], [Sku]` publishes `Next, Sku`, and a grouped `SELECT COUNT(*) AS [Total], [Country]` publishes `Total, Country`. A plain nested field returns its parent at the parent's first selected place.
- One `SELECT` list holds at most 1,024 items, plain, aggregate and computed, and at most 1,024 output columns once its wildcards are expanded. A lone `SELECT *` counts as one item.
- The row presentation a read adds to a relation's fields, the `Meta` object and a polymorphic source's `_type` and `Envelope`, takes no data column. A result carries at most 1,024 data columns beside it, so a collection with 1,024 fields stays readable by `SELECT *`, by a read without `SELECT` and by a wildcard beside items up to 1,024 columns.
- A plain nested path returns its OBJECT or ARRAY whole, so a client can read the child, also beside computed or window items, on streaming and buffered reads.
- A read's [result schema](../Protocol/result-schema.md), the columns the server describes before the rows, is the same wherever the statement stands: run on its own, or read as a view, CTE or derived table. Over one stored collection it carries the schema version of the collection as the statement read it, and a foreign-key column carries its target collection's identity, which the `CollectionId` of [`[Mnemic].[Collections]`](system-collections.md) names, also after the target was renamed.

```sql
-- fails with DUPLICATE_NAME
FROM [Shop].[Products] SELECT [Sku], [Price] AS [Sku];
```

#### AS

An `AS` alias renames a column and keeps its declaration. A direct reference under `AS`, as `[Price] AS [Amount]`, `[o].[Id] AS [Id]` or `[Dimensions].[Width] AS [Width]`, publishes the field's type, nested layout and nullability as the plain item would:

- It keeps no primary-key role and no `AUTOINCREMENT` or `SEQUENTIAL` generation, which only a key carries. A scalar subquery that projects a key, a joined or `APPLY` column, and a CTE or derived column read from one carry no key role either.
- It is NOT NULL exactly when the field is declared NOT NULL and every row holds it: a field the `FROM` relation itself declares, reached through NOT NULL objects and no array element.
- A field that only a subtype declares, a path through a nullable object or an array, a field of a joined relation, which an unmatched `LEFT JOIN` or `OUTER APPLY` row leaves NULL, a scalar subquery and every other expression publish a nullable column. Grouping and `DISTINCT` keys keep their nullable key schema.
- So a set-operation branch, a recursive CTE member, a view and a materialized view's stored columns read `SELECT [Id] AS [Id]` as they read `SELECT [Id]`, and the declaration is the same whether the statement runs or a view or CTE reads it.

<a id="alias-repeating-an-input-field"></a>

### Aliases

Items may read other items' aliases, earlier or later in the list. Each alias is evaluated once per row, the output keeps the written order, and a cycle fails with [`INVALID_STATEMENT`](errors.md#invalid_statement).

An alias that repeats an input field's name makes that name ambiguous wherever a computed item reads it unqualified, so the statement fails with [`AMBIGUOUS_FIELD`](errors.md#ambiguous_field):

```sql
-- fails with AMBIGUOUS_FIELD
FROM [Shop].[Orders] SELECT [Id], ENUM_LABEL([Status]) AS [Status];
```

The message is `SELECT reference 'Status' is ambiguous between an input field and an alias; qualify the input field.` Read the input through its relation, by the collection's name or the relation's alias:

```sql
FROM [Shop].[Orders]
WHERE [CustomerId] = 1
ORDER BY [PlacedAt]
SELECT [PlacedAt], ENUM_LABEL([Orders].[Status]) AS [Status];
```

Returns:

| PlacedAt | Status |
|---|---|
| '2026-03-02T09:15:00Z' | 'Delivered' |
| '2026-03-18T08:05:00Z' | 'Paid' |

- Or keep the field's column and replace its value in place, with `SELECT * REPLACE (ENUM_LABEL([Status]) AS [Status])`.
- A nested leaf under its parent's name is ambiguous too: `[Dimensions].[Width] AS [Dimensions]` fails with [`AMBIGUOUS_FIELD`](errors.md#ambiguous_field) as well.
- A field passed through under its own name, as `[Status] AS [Status]`, is not ambiguous, and neither is a grouped projection, which reads keys and aggregates: `GROUP BY [Status] SELECT ENUM_LABEL([Status]) AS [Status], COUNT(*) AS [N]`. An unchanged field a wildcard passes through keeps its input meaning.
- The rule is the same in views, materialized views and CTE bodies, and it covers fields that only a subtype declares.
- An unqualified reference names an alias as written or through the optional `Body` shorthand, without regard to case, where no relation declares a `Body` field: `[Body].[K]` beside `... AS [K]` reads the alias, and `[Body].[Rating]` beside `... AS [Rating]`, over a relation that declares `Rating`, fails with [`AMBIGUOUS_FIELD`](errors.md#ambiguous_field) as `[Rating]` does.
- `WHERE`, `GROUP BY`, aggregate arguments and `FILTER` read input fields, and `HAVING` reads grouping keys and aggregate outputs.
- A window's inputs cannot read `SELECT` aliases, and fail with [`INVALID_STATEMENT`](errors.md#invalid_statement) and the message `Window inputs cannot depend on SELECT aliases.` An independent window may feed a later alias.
- Over a join whose items read sibling aliases, outside `DISTINCT`, an `ORDER BY` key that names no alias reads the joined relations, never another output column, with the join's own diagnostics ([fields a relation does not declare](joins.md#fields-a-relation-does-not-declare)).
- The values an item holds internally have no MQL name, so no reference reads one, and a diagnostic names the value as the statement does: `ENUM_LABEL([N])` over an alias `N` of an expression that is no enum reports `ENUM_LABEL: field 'N' is not an enum-typed field.`
- An item may begin with a function such as `REPLACE(...)` or `LEFT(...)`, as in `SELECT LEFT([Name], 3) AS [Prefix]`, and either side of a `WHERE` comparison may be one, as in `WHERE [Name] = REPLACE('old', 'old', 'new')`.
- An invalid `SKIP` or `LIMIT` parameter fails with [`INVALID_VALUE`](errors.md#invalid_value) and its own message when items read other aliases too.

### Computed items

A computed item is an expression with a name, such as `[Quantity] * [UnitPrice] AS [Amount]`. [Functions and operators](functions.md) lists what an expression may use, and the rules below are those of the `SELECT` list.

```sql
FROM [Shop].[Lines]
WHERE [Quantity] = 2
SELECT [Quantity] * [UnitPrice] AS [Amount],
       TRY([UnitPrice] / 0) AS [Ratio],
       TRY_CAST([Sku] AS INT32) AS [Parsed];
```

Returns:

| Amount | Ratio | Parsed |
|---|---|---|
| 1380 | NULL | NULL |

- Integer arithmetic, also unary negation and `MOD`, returns an `INT64`, and mixed numeric arithmetic returns the [promoted](#numeric-promotion) type.
- Overflow, a zero divisor, an invalid conversion and another numeric-domain failure fail with [`INVALID_VALUE`](errors.md#invalid_value), whether they end the statement or surface while rows stream, and so does a value too wide for a computed field's declared type.
- `TRY(<expression>)` returns NULL for its own numeric or conversion failure and for a string slice out of bounds, and `TRY_CAST(<value> AS <type>)` for a cast that fails. Neither recovers a binding error, an unknown function, an aggregate's overflow, cancellation, a resource failure, a corruption or a plugin's own exception.
- A NULL operand gives NULL. NaN and the infinities stay values in a floating-point result ([NaN](#floating-point-nan)), and converting one to STRING fails with an [`INVALID_VALUE`](errors.md#invalid_value) that `TRY` and `TRY_CAST` recover.
- `+`, `-`, `*`, `/`, `%` and the unary signs need numeric operands, and text never converts to a number for them: `1 + '2'` and `'2' + 1` fail with [`TYPE_MISMATCH`](errors.md#type_mismatch), as `Arithmetic (+) needs numeric operands; got a DECIMAL and a STRING value.` says. The text a comparison reads as a number is for comparisons only, so `CAST` it, as in `1 + CAST('2' AS INT64)`.
- MQL has no temporal arithmetic: `[Day] + 1`, `[At] - [At]` and `NOW - [At]` fail with [`TYPE_MISMATCH`](errors.md#type_mismatch). Move a date with `DATEADD(<unit>, <count>, <timestamp>)` and measure one with `DATEDIFF(<unit>, <from>, <to>)`.
- GUID, DATEONLY, TIMEONLY, DATETIME, BYTES, BOOL, STRING, OBJECT and ARRAY operands fail with [`TYPE_MISMATCH`](errors.md#type_mismatch) in either order. The statement or definition fails when it is bound wherever the operand's type is known, such as a field, a literal, a `CAST`, a typed parameter or a nested query's column, and otherwise as the value is read. `TRY` does not recover the refusal.
- A condition, an operand of `AND`, `OR` or `NOT` or a `CASE WHEN`, reads a BOOL, or an integer by its truth, zero being false. A value of any other type fails with [`TYPE_MISMATCH`](errors.md#type_mismatch), by the same rule.
- Functions follow the same rule. `POWER`, `SQRT` and `MOD` take numeric arguments only, so numeric-looking text and BOOLs need a `CAST` or a `TO_*` conversion, and `MOD(7, '3')` fails with [`TYPE_MISMATCH`](errors.md#type_mismatch) in either order.
- Every built-in function refuses an argument of a kind it does not read with [`TYPE_MISMATCH`](errors.md#type_mismatch), with one text, when the statement is bound wherever the type is known, in projections, `WHERE`, `HAVING`, `FILTER`, `CASE`, writes, computed columns, `CHECK`, views, triggers and `EXPLAIN`, and otherwise as the value is read.
- Every argument's kind is checked before any argument's value, so a NULL argument or an unknown unit never hides a wrong kind: `SUBSTRING([N], NULL)` with an `INT64` `[N]` fails with [`TYPE_MISMATCH`](errors.md#type_mismatch). A NULL `ENUM_VALUE` label is NULL without its enum's name being read.
- Kinds refused with [`TYPE_MISMATCH`](errors.md#type_mismatch) include a non-numeric `ABS`, `ROUND`, `FLOOR`, `CEILING` or `SIGN` argument, a non-text `UPPER`, `TRIM`, `SUBSTRING`, `REPLACE`, `LEFT`, `RIGHT`, `POSITION`, `LIKE` or `CONTAINS` operand, a `LENGTH` of a number, and a non-text unit.
- A `DATE_TRUNC`, `EXTRACT`, `DATEADD` or `DATEDIFF` timestamp must be temporal or text. Timestamp text converts as `TO_TIMESTAMP` converts it, and text that names no timestamp is a conversion failure that `TRY` recovers. A `VECTOR` metric needs two vectors of one dimension.
- A value outside an argument's domain fails with [`INVALID_VALUE`](errors.md#invalid_value): an unknown unit such as `DATEADD('fortnight', …)`, a fractional position or count, a non-finite vector component and a zero-norm cosine operand.
- An explicit `NULL` literal takes no type when `CASE`, `COALESCE` or `IFNULL` combines value arms, so `CASE WHEN ... THEN [Id] ELSE NULL END` and `COALESCE([Id], NULL)` keep `[Id]`'s type. An expression whose arms are all `NULL` is a `STRING`, and `CAST(NULL AS STRING)` is a typed arm.
- Arms of different numeric types promote, and arms of other different types return a lossless `STRING`, a number as its canonical text. A DATEONLY arm and a TIMEONLY arm share no values, so `CASE WHEN … THEN [Day] ELSE [Clock] END`, `COALESCE([Day], [Clock])` and such a `LAG` or `LEAD` default fail with [`TYPE_MISMATCH`](errors.md#type_mismatch): `CAST` the arms to one type.
- A bound parameter keeps one type for the statement and gives a computed item its type: `@id` bound as a GUID projects a `GUID`, and `@payload` bound as bytes projects `BYTES`, not text. A NULL parameter takes no type in the same arm forms as a `NULL` literal, and alone it is a `STRING` ([parameterized queries](parameters.md)).
- A grouped `SELECT`'s expressions read grouping keys and completed aggregate aliases, so `SUM([Amount]) AS [Total], [Total] * 2 AS [Doubled]` computes once per group after `HAVING`. Only selected columns are returned, while an unselected key may still feed an expression or the ordering. This holds over stored, derived, CTE and joined sources.

<a id="syntax-15-numeric-promotion"></a>

### Numeric promotion

Arithmetic between two integers of any width yields `INT64`: `INT8 + INT8` is an `INT64`, never a narrower integer. Any other numeric pair takes the wider kind in the order `FLOAT64` > `FLOAT32` > `DECIMAL` > integer: `INT64 + DECIMAL` → `DECIMAL`, `DECIMAL + FLOAT64` → `FLOAT64`, and `FLOAT32 + FLOAT32` or `FLOAT32 + INT32` stays `FLOAT32`.

### Metadata

- `[Meta].[Sealed]` is a non-null BOOL wherever other row metadata works: filtering, projection, ordering, grouping, joins, polymorphic envelopes and counts. On a temporal read it is the document's seal state at the read's snapshot, which every engine takes by default ([What a server transaction gets](transactions.md#what-a-server-transaction-gets)), not a property of the version the read selects.
- Its comparisons read the BOOL text forms, `'true'` and `'false'` in any case and `'1'` and `'0'`, with the same result from a literal and a bound value, also when they choose a write's targets.
- A wildcard over a CTE, derived query or plain view selects its declared fields, without the `Meta` object it carries for explicit references, also for a bare `SELECT *`. Select metadata explicitly, best under an alias when you store its value. A wildcard over a stored collection keeps its `Meta` column.

### DISTINCT

<a id="select-distinct"></a>

`SELECT DISTINCT` returns each combination of the selected values once:

```sql
FROM [Shop].[Lines] [l]
JOIN [Shop].[Products] [p] ON [l].[Sku] = [p].[Sku]
ORDER BY [Name]
SELECT DISTINCT [p].[Name];
```

Returns:

| Name |
|---|
| 'Aurora headphones' |
| 'Ergonomic mouse' |
| 'Mechanical keyboard' |

- `DISTINCT` compares the selected values before ordering, paging and the total count, so unselected source fields never keep two rows apart. A computed item takes part by its value.
- Its `ORDER BY` keys address the selected values, by an output name or by a selected path. A plain nested path keeps its place: after `SELECT DISTINCT [p].[Dimensions].[Width]`, a key `[Dimensions].[Width]`, `[p].[Dimensions].[Width]` or, without a declared `Body` field, `[p].[Body].[Dimensions].[Width]` orders the leaf column `Width`.
- A correlated `WHERE` only decides which rows are compared: `WHERE EXISTS (...) SELECT DISTINCT [Dimensions].[Width]` publishes the column `Width`, as it does without the `WHERE`. Write `SELECT DISTINCT [Dimensions]` to compare the whole parent.
- A selected key keeps its identity through an alias: after `SELECT DISTINCT [p].[Sku] AS [Key]`, `ORDER BY` may name `[Key]`, `[p].[Sku]` or `[Products].[Sku]`. A selected whole OBJECT keeps its child paths through an alias, and a bare output name wins over a source field.
- A key that names a source field the `SELECT` leaves out fails with [`UNKNOWN_FIELD`](errors.md#unknown_field), also when an aggregate or another output OBJECT publishes the same spelling: `SELECT DISTINCT CAST(99 AS INT32) AS [Code]` allows `ORDER BY [Code]` and refuses `[r].[Code]`.
- Over a join, a key resolves through the selected identities, whatever the `WHERE` reads, so `ORDER BY [b].[Title] SELECT DISTINCT [Title], [a].[Id] AS [X]` orders the selected `Title`. An unknown qualifier, or a relation the `SELECT` leaves out, cannot borrow an output column of the same name ([grouping and DISTINCT over a join](joins.md#grouping-and-distinct-over-a-join)).
- `DISTINCT` publishes the grouping-key schema: its columns are nullable, a scalar pinned reference becomes its identifier, and a whole pinned array keeps its values, including their revisions.

### Wildcard projection, `EXCLUDE`, `REPLACE`, and `RENAME`

Three modifiers trim or transform a wildcard projection:

- `SELECT * EXCLUDE ([F1], [F2], …)` leaves fields out of the wildcard, so a projection keeps its shape when the schema grows.
- `SELECT * REPLACE (<expression> AS [F1], …)` replaces the named fields' values while every other field passes through, as in masking (`REPLACE (NULL AS [Password])`), normalizing (`REPLACE (UPPER([Name]) AS [Name])`) or converting units (`REPLACE ([Cents] / 100.0 AS [Cents])`).
- `SELECT * RENAME ([F1] AS [NewF1], …)` changes output names without changing values or types.

```sql
FROM [Shop].[Customers]
WHERE [Id] = 3
SELECT * EXCLUDE ([Email], [Since]) RENAME ([Name] AS [Customer]);
```

Returns:

| Id | Customer | Country | Meta |
|---|---|---|---|
| 3 | 'Chen Wei' | 'SE' | ([Revision]: 1, [Sealed]: FALSE, [CreatedAt]: <instant>, [SchemaVersion]: 1) |

```sql
-- Every declared field and Meta, as a query without SELECT returns them
FROM [Shop].[Customers] SELECT *;

-- Leave fields out without listing the others
FROM [Shop].[Products] SELECT * EXCLUDE ([Embedding], [Dimensions]);

-- Mask a field and keep every other one
FROM [Shop].[Customers] SELECT * REPLACE (NULL AS [Email]);

-- Combine: drop one field and change another
FROM [Shop].[Customers] SELECT * EXCLUDE ([Since]) REPLACE (UPPER([Name]) AS [Name]);

-- Rename columns without listing the projection
FROM [Shop].[Customers] [c] SELECT [c].* RENAME ([Name] AS [Customer], [Country] AS [Land]);

-- A replacement reads the original row, and a rename names only the output
FROM [Shop].[Customers] [c]
SELECT [c].*
REPLACE (UPPER([Name]) AS [Name])
RENAME ([Name] AS [DisplayName]);
```

#### What a wildcard expands to

- `SELECT *` projects every top-level field the source declares, as omitting `SELECT` does. Over a stored collection both append the virtual [`Meta`](system-collections.md#meta-fields) column after the fields, and over a polymorphic collection they lead with the `_type` column and end with the virtual `Envelope` ([polymorphism](polymorphism.md#querying-by-subtype)).
- A derived table, CTE or view has no versions of its own, so `SELECT *` over it publishes its declared columns only, and the `Meta` it carries from the collection it reads is read by an explicit reference, as `SELECT [Id], [Meta].[Revision]`.
- `Meta` and `Envelope` are not declared fields: `EXCLUDE ([Meta])`, `REPLACE (... AS [Meta])` and `RENAME ([Meta] AS ...)` fail with [`UNKNOWN_FIELD`](errors.md#unknown_field). List the wanted columns to leave them out.
- A wildcard that presents `Meta` reserves that name: `SELECT *, [Meta]`, `SELECT [Meta], *`, `SELECT *, [Name] AS [Meta]` and `SELECT * RENAME ([Name] AS [Meta])` fail with [`DUPLICATE_NAME`](errors.md#duplicate_name), whose message names the presented metadata. Name the other item differently with `AS`.
- A wildcard over a direct, non-polymorphic stored source keeps its `Meta` column and each kept field's declared type under every modifier, including `EXCLUDE` alone and a nested path such as `EXCLUDE ([Dimensions].[Depth])`, and beside other items, as `SELECT *, [Price] * 2 AS [Double]` publishes `Meta` after the wildcard's fields. A statement with several wildcards publishes `Meta` once, after the first one's fields, also when a correlated `WHERE` runs as a join.
- Over such a source, a column that passes the primary key through keeps the key's declaration: an unreplaced key slot of a wildcard, under a `RENAME` too, and an item that names the key under its own name beside a wildcard, as `SELECT * EXCLUDE ([Sku]), [Sku]`. A client can then tell which rows are stored documents and read them again by that key.
- A replaced key, an `AS` alias of it, a `DISTINCT` or grouped projection, a join's columns, and a [set operation](#set-operations--union--intersect--except)'s column whose branch column is no key carry no key role.
- The other wildcard forms list the declared fields only, without `Meta`, each typed by its declaration: a `DISTINCT` wildcard, a wildcard among items beside `GROUP BY` or an aggregate, a lone wildcard with modifiers beside `GROUP BY`, and a polymorphic source's qualified or modified wildcard, whose subtype fields are nullable columns that a modifier may name.
- Beside `GROUP BY`, every field a wildcard expands must be a grouping key, or the statement fails with [`GROUPING_ERROR`](errors.md#grouping_error), while a lone unmodified wildcard publishes the keys themselves. `FROM [Shop].[Lines] GROUP BY [OrderId] SELECT COUNT(*) AS [Count], * EXCLUDE ([Id], [Sku], [Quantity], [UnitPrice])` publishes `Count` and `OrderId`.
- These columns are the same whether the source is read directly or through a derived table or CTE, and a derived table's or CTE's plain `SELECT *` lists the columns it publishes.
- Every kept field keeps its position. A replacement's type is its column's type, and it reads the original row, before exclusion and renaming, and a direct field or scalar subquery that replaces a column keeps its whole OBJECT, ARRAY or VECTOR schema, as `SELECT * REPLACE ([Dimensions] AS [Dimensions])` keeps `Dimensions`'s children. `RENAME` keeps the layout too.

#### Qualified wildcards

- `SELECT [u].*` projects one relation's top-level fields in its schema order, whatever the join order, and a field of a relation an outer join leaves unmatched is NULL. Only a bracketed qualifier works: `SELECT u.*` fails with [`SYNTAX_ERROR`](errors.md#syntax_error).
- The qualifier resolves as a qualified field's does: an alias, or the name of a CTE written without one, then a short or full collection name that no qualifier claims, the latest relation that carries it winning. So `FROM [Shop].[Orders] [o] JOIN [Shop].[Customers] [c] ON [o].[CustomerId] = [c].[Id] SELECT [Customers].*` expands `[c]`, and an alias wins over another relation's collection name.
- A single-source query's qualifier may be the bare collection or view name, the CTE name or the `FROM` alias, without regard to case, so `FROM [Shop].[Customers] SELECT [Customers].*` and `WITH [R] AS (FROM [Shop].[Customers]) FROM [R] SELECT [R].*` need no alias. A field name is no qualifier.
- A qualifier that names no relation fails with [`UNKNOWN_OBJECT`](errors.md#unknown_object): `Qualified wildcard alias 'x' does not identify a source relation in this query.`, also on empty input.
- After a join, no expanded column has a primary-key role, a column is NOT NULL only when it is a NOT NULL field of the `FROM` relation, and only the relation's declared fields expand, never the `Meta` that a CTE or derived relation carries.
- A `REPLACE` expression of a qualified wildcard reads that relation's fields first, so `SELECT [p].* REPLACE ([Price] + 1 AS [Price])` is not ambiguous with another relation's `Price`. The same holds over a CTE, derived query or view, where a CTE's name also qualifies the expression, as in `REPLACE ([v].[Price] + 0 AS [Price])`.
- A polymorphic relation's qualified wildcard expands its declared fields, then each extension field its subtypes declare with one type, as a nullable column, wherever the relation stands: as the `FROM` input or a joined or `APPLY` input. An extension field its subtypes declare differently has no slot, so a modifier that names it fails with [`UNKNOWN_FIELD`](errors.md#unknown_field), while a leaf of one type beneath it stays readable by its path.
- A native join sorts its rows before it projects a wildcard, so `ORDER BY` reads source fields there, and a renamed slot's output name is an unknown sort key: `ORDER BY [Customer] SELECT [c].* RENAME ([Name] AS [Customer])` fails with [`UNKNOWN_FIELD`](errors.md#unknown_field). A wildcard among other items, a `DISTINCT` wildcard, nested modifiers and a window `REPLACE` compose the joined rows, so they order by an output column, a source field first.

#### Modifier rules

- Each modifier appears once, in any order. They apply in the order `EXCLUDE`, `REPLACE`, `RENAME`, in which a view's stored text ([`BodyText`](views.md#the-catalog)) writes them: exclusion removes slots, replacement changes a kept slot's value and type in place, and renaming changes its name in place.
- Wildcards and explicit items mix, several wildcards expanding in written order, each with its own modifiers. Output names must be unique across everything expanded: `SELECT * EXCLUDE ([Name]), [Name]` works, while `SELECT *, [Name]` fails with [`DUPLICATE_NAME`](errors.md#duplicate_name), as two wildcards that both keep one OBJECT do, whatever they change inside it.
- Computed items and windows may stand beside wildcards, and `DISTINCT` compares the expanded values.
- The modifiers take top-level fields and nested OBJECT paths: `EXCLUDE ([Dimensions].[Depth])` removes only `Depth`, `REPLACE ([Dimensions].[Width] * 10 AS [Dimensions].[Width])` replaces `Width`, and `RENAME ([Dimensions].[Width] AS [W])` renames the child inside `Dimensions`.
- A NULL parent stays NULL, untouched siblings keep their types, a replacement may change its leaf's type, and removing every child leaves a present empty OBJECT, distinct from a NULL parent. A polymorphic OBJECT keeps its subtypes, a subtype-child modifier applies only to the subtypes that declare the child, and its discriminator may be renamed but not removed or replaced.
- Beside `GROUP BY`, a nested modifier rewrites a grouping key's value once the groups are formed, before `DISTINCT`, and a `REPLACE` value may read grouping keys and aggregate aliases. A `REPLACE` of array elements beside `GROUP BY` or an aggregate fails with [`FEATURE_NOT_SUPPORTED`](errors.md#feature_not_supported), since its expression reads one source row: replace the whole array instead.
- OBJECT children inside ARRAY values use `[]` for each array level, as `[Items][].[Price]` or `[Matrix][][].[Price]`. `EXCLUDE` and `RENAME` keep the element count and order, and `REPLACE` evaluates once per element and can read the original element, its enclosing elements and the document, including through correlated scalar subqueries.
- `REPLACE` can target whole elements, also of scalars, as `REPLACE ([Values][] * [Factor] AS [Values][])`, and the expression sets the element type. An element cannot be NULL, so a NULL or unrepresentable result fails with [`INVALID_VALUE`](errors.md#invalid_value). `EXCLUDE` and `RENAME` need named fields, so name the ARRAY or an OBJECT child instead of `[]`.
- An element replacement of a pinned-reference ARRAY reads the original identifiers and returns plain values without the revisions, while an expression that returns a whole ARRAY keeps its element schema and pins. A replaced value keeps no foreign-key action or match mode of its source.
- `REPLACE` accepts window functions, also ones that name a trailing `WINDOW`. A window runs over the source rows, and an array-child target receives its row's value in each element. A `SELECT` holds at most 64 window functions, its items' and its replacements' together.
- Nested targets bind to the original source paths, also when the parent is renamed. Replacing a parent and changing one of its descendants together is ambiguous and fails with [`INVALID_STATEMENT`](errors.md#invalid_statement), and so does renaming or replacing a target below an excluded parent, while an excluded descendant of an excluded parent is harmless.
- One field cannot be both excluded and replaced, and an excluded field cannot be renamed: both fail with [`INVALID_STATEMENT`](errors.md#invalid_statement), as `SELECT * REPLACE target 'Name' is also in EXCLUDE.` says. Two `REPLACE` targets of one field fail with [`INVALID_STATEMENT`](errors.md#invalid_statement) too.
- `REPLACE` and `RENAME` may target one field: the replacement reads the original row, and the new name is visible only in the output.
- Renames apply at once, so a swap such as `RENAME ([Name] AS [Email], [Email] AS [Name])`, a rename of letter case only, and the reuse of a name an exclusion or another rename freed all work. Two renames of one source fail with [`INVALID_STATEMENT`](errors.md#invalid_statement), and two final names that collide, also with a kept field without regard to case, with [`DUPLICATE_NAME`](errors.md#duplicate_name).
- A rename names the result only. `WHERE`, `GROUP BY` and an ordinary `ORDER BY` read the source names, while after `SELECT DISTINCT` the `ORDER BY` reads the renamed output. A qualified source path that `EXCLUDE` or `RENAME` removed fails with [`UNKNOWN_FIELD`](errors.md#unknown_field) even when a computed item publishes the old name, and a replaced slot keeps its source identity with the replacement's type.
- Excluding every field leaves nothing to project and fails with [`INVALID_STATEMENT`](errors.md#invalid_statement), whatever metadata the source presents. A modifier's mistake is reported after the source's `WHERE`, in the order of [how mistakes are reported](#how-mistakes-are-reported), by `EXPLAIN` as by execution.
- The modifiers do not count toward the 1,024 items of a `SELECT` list, and hold at most 1,024 targets together. Their checks are the same over stored collections, CTEs and system collections, including computed and polymorphic fields.
- A rebuilt OBJECT keeps its empty OBJECT children present, and a kept pinned reference keeps its identifier and revision, in base and subtype fields, also when `REPLACE ([Items][].[Ref] AS [Items][].[Copy])` copies one. Beside `NEAREST`, the wildcard expands after the ranking keeps its `TOP` rows.

### Errors

| Code | When | Fix |
|---|---|---|
| [`UNKNOWN_FIELD`](errors.md#unknown_field) | An item, or a modifier's target, names a field the source does not declare. | Name a declared field. |
| [`DUPLICATE_NAME`](errors.md#duplicate_name) | Two output columns with one name, also a wildcard's field and another item. | Rename an item with `AS`, or exclude the field from the wildcard. |
| [`AMBIGUOUS_FIELD`](errors.md#ambiguous_field) | A computed item reads a name that is both an input field and an alias. | Qualify the input field, or replace it in place with `* REPLACE`. |
| [`INVALID_STATEMENT`](errors.md#invalid_statement) | Aliases that read each other in a cycle, a window that reads an alias, or modifiers that exclude every field or exclude and replace one field. | Break the cycle, or change the modifiers. |
| [`UNKNOWN_OBJECT`](errors.md#unknown_object) | A wildcard's qualifier names no relation of the query. | Qualify the wildcard with a relation's alias or collection name. |
| [`GROUPING_ERROR`](errors.md#grouping_error) | Beside `GROUP BY`, a field that is neither a key nor an aggregate. | Group by the field, aggregate it, or leave it out. |
| [`SYNTAX_ERROR`](errors.md#syntax_error) | A computed item without `AS`, or an unbracketed wildcard qualifier. | Write `AS <name>` after the expression, and bracket the qualifier. |
| [`LIMIT_EXCEEDED`](errors.md#limit_exceeded) | More than 1,024 items or output columns. | Select fewer columns. |

```sql
-- fails with INVALID_STATEMENT
FROM [Shop].[Customers] SELECT * EXCLUDE ([Id], [Name], [Email], [Country], [Since]);
```

### Details

- Source qualification is resolved once. A real OBJECT may carry its relation's alias or collection name: with alias `[p]`, `[p].[p].[Code]` reads `Code` inside the source's OBJECT named `p`, also beside computed items.
- A polymorphic source's extension fields compute through filtering and plain or scalar projection, and a subtype field another subtype lacks is NULL.
- A dependent alias never makes a missing source field readable: each clause keeps its unknown-field rule after qualification and the `Body` shorthand.

## Set operations — UNION / INTERSECT / EXCEPT

<a id="set-operations"></a>
<a id="syntax-set-operations"></a>

`UNION`, `INTERSECT` and `EXCEPT` combine the rows of two queries that return the same columns.

```
<query> { UNION | INTERSECT | EXCEPT } [ALL] <query>
  [ORDER BY <key> [ASC | DESC] [, ...]] [SKIP <n>] [LIMIT <n>]
```

```sql
FROM [Shop].[Lines] SELECT [Sku]
UNION
FROM [Shop].[Reviews] SELECT [Sku]
ORDER BY [Sku];
```

Returns:

| Sku |
|---|
| 'CMP-1101' |
| 'CMP-1102' |
| 'ELE-2001' |

- `UNION` returns the rows of both sides once each, and `UNION ALL` keeps duplicates and streams.
- `INTERSECT` returns the rows on both sides once each, and `INTERSECT ALL` counts occurrences: a row 3 times on the left and twice on the right returns twice.
- `EXCEPT` returns the left rows that the right side does not hold, once each, and `EXCEPT ALL` subtracts per occurrence.

### Rules

- `INTERSECT` binds more tightly than `UNION` and `EXCEPT`, and operators of one precedence apply left to right. Group a part explicitly with `FROM (<query>) [<alias>]`.
- A set operation can be a CTE's definition, a `WITH` statement's main query, a nested query or a view's body, and an APPLY body reads one as its derived `FROM` relation ([CROSS APPLY](joins.md#cross-apply)).
- Both sides return the same number of columns, or the statement fails with [`ARITY_MISMATCH`](errors.md#arity_mismatch), and each pair of columns has one value layout, or it fails with [`TYPE_MISMATCH`](errors.md#type_mismatch) naming the first position that differs.
- Scalar columns may differ in name, role and nullability, so a primary key combines with an ordinary field of its type. The result takes the left column's name, is nullable when either column is, and keeps a primary-key role only when every branch's column is a primary key.
- Both branches read the statement's one snapshot, which every engine takes by default ([What a server transaction gets](transactions.md#what-a-server-transaction-gets)): a commit that lands after the left branch starts cannot make the right branch see a newer state. Temporal versions resolve at that snapshot before valid-time filtering, and the whole result, including a lazy `UNION ALL`, is produced before the snapshot is released.

A result column holds one reference target, so a column that references a collection combines only with a column that references the same collection. `[Shop].[Lines].[Sku]` references `[Shop].[Products]`, so it does not combine with `[Shop].[Products].[Sku]` itself:

```sql
-- fails with TYPE_MISMATCH
FROM [Shop].[Products] SELECT [Sku]
EXCEPT
FROM [Shop].[Lines] SELECT [Sku];
```

A `CAST` returns a plain value without the reference, so it combines:

```sql
FROM [Shop].[Products] SELECT [Sku]
EXCEPT
FROM [Shop].[Lines] SELECT CAST([Lines].[Sku] AS STRING) AS [Sku];
```

Returns:

| Sku |
|---|
| 'HOM-3002' |

- A structured value combines only with one of its exact layout: vector dimensions, nested field names and order, array element schemas, nested nullability, enum and named-type identities, reference targets, pinned-reference width, and a polymorphic value's discriminator and subtype layouts. A mismatch fails with [`TYPE_MISMATCH`](errors.md#type_mismatch) before any row is returned, also under `EXPLAIN` and when a view, CTE or derived table reads the set operation.
- A `JOIN` branch whose `SELECT` lists only plain fields publishes them nested under `outer` and `inner`, as does one without a `SELECT` or with an unqualified `SELECT *` ([flat and nested results](joins.md#flat-and-nested-results)). It combines only with a branch of that nested shape, and the refusal, a [`TYPE_MISMATCH`](errors.md#type_mismatch), names the `AS` spelling that publishes each column flat.
- So `FROM [Shop].[Customers] SELECT [Id], [Email] UNION FROM [Shop].[Orders] [o] JOIN [Shop].[Customers] [c] ON [o].[CustomerId] = [c].[Id] SELECT [c].[Id] AS [Id], [c].[Email] AS [Email]` combines, while the same right branch written `SELECT [c].[Id], [c].[Email]` fails with [`TYPE_MISMATCH`](errors.md#type_mismatch). A set result keeps its left layout when a CTE, derived query or APPLY reads it.
- Matching uses the equality of `WHERE =`, `DISTINCT` and `GROUP BY`: strings compare without regard to case, so `'Cafe'` and `'cafe'` are one row, every NaN is one value, `-0` equals `+0`, a `DECIMAL`'s scale is no identity (`1.0` equals `1.00`), and DATETIMEs that name one instant are equal whatever their offsets. `VECTOR`s with equal components are one value, and NULL differs from an empty `BYTES`.
- A scalar pinned reference matches by its identifier, ignoring the stored revision, and the row returned keeps its whole pin. A whole pinned array matches by its complete value, including its elements' revisions. `UNION` returns the first representation it meets, and spilled or parallel set operations match the same way.

### ORDER BY, SKIP and LIMIT after a set operation

`ORDER BY`, `SKIP` and `LIMIT` after the last branch apply to the combined result, after duplicates are removed or occurrences counted:

```sql
FROM [Shop].[Lines] SELECT [Sku]
EXCEPT
FROM [Shop].[Reviews] WHERE [Stars] >= 4 SELECT [Sku]
ORDER BY [Sku] LIMIT 10;
```

Returns:

| Sku |
|---|
| 'CMP-1101' |

- The keys read the result's column names, the left branch's, and only scalar keys: a missing field fails with [`UNKNOWN_FIELD`](errors.md#unknown_field) (`Set operation ORDER BY field 'Name' is not present in the combined output schema.`), and an OBJECT or ARRAY key with [`TYPE_MISMATCH`](errors.md#type_mismatch), before any combined row is read.
- The same clauses written before the last branch's `SELECT`, in MQL's ordinary clause order, also apply to the combined result, and a view's stored text ([`BodyText`](views.md#the-catalog)) writes them after it. Writing one in both places fails with [`SYNTAX_ERROR`](errors.md#syntax_error).
- To order or page one branch, make it a derived source, whose own clauses stay inside it:

```sql
FROM (FROM [Shop].[Customers] WHERE [Email] IS NOT NULL ORDER BY [Email] LIMIT 1 SELECT [Email]) [a]
UNION ALL
FROM [Shop].[Customers] WHERE [Id] = 3 SELECT [Email]
ORDER BY [Email];
```

Returns:

| Email |
|---|
| NULL |
| 'ada@example.com' |

- `SKIP` takes a non-negative integer and `LIMIT` a positive one, as for a query ([SKIP and LIMIT](#skip-and-limit)). An empty outer input skips no check of a nested set operation's ordering or paging values, and a view checks its ordering when it is stored, while its paging values are inputs of each run.
- Paging without an order streams in the operator's own order and stops once `LIMIT` is reached. A combined `ORDER BY` reads every combined row before paging, and spills to disk past the 64 MiB a statement keeps in memory ([limits](../configuration.md#limits-and-background-work)), reporting the bytes in `SpilledBytes`.
- `INTERSECT ALL` and `EXCEPT ALL` keep their occurrence counts within the same bound and spill the rest, independently of the server's query-admission budget ([`MNEMIC_ADMISSION_MAX_BYTES`](../configuration.md#memory-settings)).
- A request's total count is the combined row count after the operator's `ALL`, distinct or occurrence rule and before the trailing `SKIP` and `LIMIT`, also as a `WITH` statement's main query ([total count](#total-count)). The combined result is kept, spilling as it grows, so only the requested page is returned and the count is exact, over TCP and in process.
- `EXPLAIN` shows a set operation as `Concatenation` for `UNION ALL` and `HashSetOperation` for the others, with both branches' plans below it and a `Sort` above it for a combined `ORDER BY` ([EXPLAIN](explain.md)). The combined rows claim no source index or early exit, and `EXPLAIN ANALYZE` runs the whole operator to count its rows.
- A recursive CTE's seed and member are described with [CTEs](cte.md#recursive-cte).

### Errors

| Code | When | Fix |
|---|---|---|
| [`ARITY_MISMATCH`](errors.md#arity_mismatch) | The branches return different numbers of columns: `Set operation column count mismatch: left has 1, right has 2.` | Select the same columns on both sides. |
| [`TYPE_MISMATCH`](errors.md#type_mismatch) | A pair of columns differs in type or layout: `Set operation column type mismatch at position 0: left.Sku=STRING, right.Id=INT32.` | `CAST` one column, or name a joined branch's columns with `AS`. |
| [`UNKNOWN_FIELD`](errors.md#unknown_field) | The combined `ORDER BY` names a column the result does not have. | Order by the left branch's column names. |
| [`SYNTAX_ERROR`](errors.md#syntax_error) | A combined clause written twice, before and after the last branch. | Write each clause once, after the last branch. |

## JOIN

<a id="syntax-join"></a>
<a id="omit-inner-key-does-not-hide-the-key-from-the-query"></a>
<a id="pitfall-join-projection-shape-nested-vs-flat"></a>
<a id="pitfall-omit-inner-key-does-not-hide-the-key-from-the-query"></a>
<a id="pitfall-group-by--aggregates--distinct-work-over-joins-and-ctes"></a>
<a id="pitfall-bare-field-names-after-a-join-error-when-ambiguous"></a>
<a id="pitfall-fieldfield-where-is-a-join-edge-not-a-filter"></a>

<a id="join-1"></a>
<a id="join-projection-shape-nested-vs-flat"></a>
<a id="group-by--aggregates--distinct-work-over-joins-and-ctes"></a>
<a id="bare-field-names-after-a-join-error-when-ambiguous"></a>
<a id="fieldfield-where-is-a-join-edge-not-a-filter"></a>

[Joins and APPLY](joins.md#join) describes `JOIN`, `LEFT JOIN`, `CROSS JOIN` and `OMIT INNER KEY`.

## Functions and operators

<a id="computed-projections"></a>
<a id="syntax-computed-projections"></a>
<a id="syntax-scalar-contains-and-startswith"></a>
<a id="pitfall-integer-valued-function-arguments-never-truncate-implicitly"></a>
<a id="pitfall-lengthpredicate-count-filter--lengthfield-scalar"></a>
<a id="pitfall-length-counts-native-elements-octet_length-counts-bytes"></a>
<a id="pitfall-scalar-text-matching-preserves-null-and-literal-characters"></a>

<a id="scalar-text-predicates"></a>
<a id="scalar-contains-and-startswith"></a>
<a id="integer-valued-function-arguments-never-truncate-implicitly"></a>
<a id="lengthpredicate-count-filter--lengthfield-scalar"></a>
<a id="length-counts-native-elements-octet_length-counts-bytes"></a>
<a id="scalar-text-matching-preserves-null-and-literal-characters"></a>

[Functions and operators](functions.md) describes computed projections, the built-in functions and the scalar `CONTAINS` and `STARTSWITH` operators.

## CROSS APPLY

<a id="syntax-cross-apply-lateral"></a>
<a id="pitfall-cross-apply-vs-outer-apply"></a>
<a id="pitfall-lateral-apply-composition"></a>

<a id="cross-apply-lateral"></a>
<a id="cross-apply-vs-outer-apply"></a>
<a id="lateral-apply-composition"></a>

[Joins and APPLY](joins.md#cross-apply) describes `CROSS APPLY`, `OUTER APPLY` and `JOIN LATERAL`.

## SERIES

<a id="pitfall-series-anchor-is-an-instant"></a>
<a id="pitfall-series-month-end-anchor"></a>
<a id="pitfall-series-skipped-date"></a>

<a id="a-series-start-is-an-instant-also-in-a-zone"></a>
<a id="month-steps-anchored-on-the-31st-keep-the-31st"></a>
<a id="a-date-a-zone-skips-is-an-empty-step"></a>

[Generated series](series.md#series) describes `SERIES`, a row source of calendar steps or integers.

## EXPLAIN — query plan introspection

<a id="format-json--structured-plan-output"></a>
<a id="syntax-explain--explain-analyze"></a>
<a id="pitfall-explain-does-not-execute-a-write-predicate-to-predict-its-result"></a>
<a id="pitfall-explain-checks-join-predicates-even-when-inputs-are-empty"></a>

<a id="explain--explain-analyze"></a>
<a id="explain-does-not-execute-a-write-predicate-to-predict-its-result"></a>
<a id="explain-checks-join-predicates-even-when-inputs-are-empty"></a>

[EXPLAIN](explain.md#explain--query-plan-introspection) describes `EXPLAIN`, `EXPLAIN ANALYZE` and `FORMAT JSON`.

## Schema and aggregate rules

<a id="detailed-syntax-and-execution"></a>
<a id="change-a-computed-expression"></a>
<a id="syntax-change-a-computed-expression"></a>
<a id="sequential-schema-and-data-changes-in-a-migration"></a>
<a id="syntax-sequential-schema-and-data-changes-in-a-migration"></a>
<a id="aggregate-local-ordering-tuples"></a>
<a id="syntax-aggregate-local-ordering-tuples"></a>
<a id="base-fields-in-polymorphic-collections"></a>
<a id="syntax-base-fields-in-polymorphic-collections"></a>

[Changing a computed expression](ddl.md#change-a-computed-mode), [schema and data changes in one migration](migrations.md#multi-step-migration), [ordering inside `COLLECT_ARRAY` and `JOIN_STRING`](aggregation.md#aggregate-local-ordering-tuples) and [the base fields of a collection with subtypes](polymorphism.md#polymorphic-base-fields-can-evolve) are described with their statements.

## How mistakes are reported

A statement is checked before it reads a row, so a mistake in its text, such as an unknown field, fails it even on an empty collection and even when no row would reach the clause. `EXPLAIN` reports the same mistake execution does, and a statement that reads the query as a view, CTE or derived table fails with it too. When a statement holds several mistakes, it reports the first in this order:

1. A recursive CTE's mistakes, since it is bound before the main query ([CTEs](cte.md)).
2. A `SELECT` that writes one output name twice: two plain fields, an `AS` alias or an aggregate alias with one name ([`DUPLICATE_NAME`](errors.md#duplicate_name)). It is a mistake of the `SELECT` alone and comes before every other mistake of its query, including one in a non-recursive CTE the statement reads.
3. `AS OF` or `IN BETWEEN` on a collection that is not temporal ([`WRONG_OBJECT_TYPE`](errors.md#wrong_object_type)), before any mistake of a later clause.
4. A mistake in the `WHERE`.
5. The projection. A wildcard's own mistakes come first: an `EXCLUDE`, `RENAME` or `REPLACE` target the relation does not declare, or a `REPLACE` target that `OMIT INNER KEY` removes. A `REPLACE` expression's input that no relation declares comes after them. A name collision that only the source's fields produce comes last: a wildcard's expanded or renamed field (`SELECT *, [Price] AS [Sku]`, `SELECT * RENAME ([Price] AS [Name])`), or the container a nested plain path returns (`SELECT [Dimensions].[Width], [Price] AS [Dimensions]`).

A subquery that runs per outer row is bound before the first row is returned. An unknown inner field ([`UNKNOWN_FIELD`](errors.md#unknown_field)) or collection ([`COLLECTION_NOT_FOUND`](errors.md#collection_not_found)), an undeclared outer field it correlates with ([`UNKNOWN_FIELD`](errors.md#unknown_field)), or an `IN` or scalar subquery that does not select exactly one column ([`ARITY_MISMATCH`](errors.md#arity_mismatch)) is the statement's error over every source kind. It is reported even when the outer relation is empty or a sibling predicate decides the row first, so such a statement never fails partway through its rows.

A `MATCH` mistake fails before any row is read, with the code and message below wherever the predicate stands: a `WHERE` over a collection, join, derived table, CTE or view, under `NOT`, an aggregate's `FILTER`, a correlated or uncorrelated subquery, an APPLY body, `HAVING`, and an `UPDATE` or `DELETE` filter. `EXPLAIN` reports the same:

- An array path the relation does not declare fails with [`UNKNOWN_FIELD`](errors.md#unknown_field): `Cannot MATCH on 'Nope': field does not exist in the collection schema.`
- A declared path that is no ARRAY fails with [`TYPE_MISMATCH`](errors.md#type_mismatch): `Cannot MATCH on 'Name': MATCH requires an array field.`
- An element field the element does not declare, including any named field of a scalar array, fails with [`UNKNOWN_FIELD`](errors.md#unknown_field): `Cannot MATCH 'Tags (X)': field 'X' does not exist in the array element schema.`
- Over a join the path is named relative to the relation it reads. A join whose `WHERE` holds the `MATCH` under `NOT` or beside a scalar expression joins its relations before it filters them, which changes one case: a declared path that is no ARRAY reads as a non-match instead of failing. An undeclared array path, and an element field the element does not declare, still fail with [`UNKNOWN_FIELD`](errors.md#unknown_field).

```sql
-- fails with UNKNOWN_FIELD
FROM [Shop].[Products] WHERE [Tags][] MATCH ([X] = 1);
```

## Common mistakes

<a id="usage-pitfalls"></a>
<a id="expected--in-square-brackets-eg-name"></a>
<a id="unexpected-token-x"></a>
<a id="expected-from-but-found-select"></a>
<a id="cascade-is-rejected-for-pinned-references"></a>
<a id="insert--update--replace-on-a-computed-field-is-rejected"></a>
<a id="drop-field-is-rejected-while-a-partial-indexs-filter-references-the-field"></a>
<a id="expected-revision-mismatch-fails-the-statement"></a>
<a id="when-a-update-silently-affects-more-than-expected"></a>
<a id="alter-rename--drop-field-is-rejected-when-the-collections-own-check-or-computed-column-references-the-field"></a>
<a id="budget-requires-incremental-scoped-full-defragment-is-rejected"></a>

<a id="pitfall-expected-in-square-brackets"></a>
<a id="pitfall-unexpected-token-x"></a>
<a id="pitfall-expected-from-but-found-select"></a>
<a id="pitfall-cascade-is-rejected-for-pinned-references"></a>
<a id="pitfall-insert--update--replace-on-a-computed-field-is-rejected"></a>
<a id="pitfall-drop-field-is-rejected-while-a-partial-indexs-filter-references-the-field"></a>
<a id="pitfall-expected-revision-mismatch-throws"></a>
<a id="pitfall-when-a-update-silently-affects-more-than-expected"></a>
<a id="pitfall-alter-rename--drop-field-is-rejected-when-the-collections-own-check-or-computed-column-references-the-field"></a>
<a id="pitfall-budget-requires-incremental-scoped-full-defragment-is-rejected"></a>

Mistakes that other statements share with queries are described with those statements:

- Parser messages: [`Expected FROM but found 'SELECT'`](errors.md#pitfall-expected-from-but-found-select), [`Unexpected token 'X'`](errors.md#pitfall-unexpected-token-x) and [`Expected … in square brackets`](errors.md#pitfall-expected-in-square-brackets).
- [`Cascade` on `PINNED REFERENCES`](ddl.md#pitfall-cascade-is-rejected-for-pinned-references) and [renaming or dropping a field that a CHECK or a computed column reads](ddl.md#pitfall-alter-rename--drop-field-is-rejected-when-the-collections-own-check-or-computed-column-references-the-field).
- [Writing a computed field](dml.md#pitfall-insert--update--replace-on-a-computed-field-is-rejected), [`EXPECTED REVISION`](dml.md#pitfall-expected-revision-mismatch-throws) and [an `UPDATE` that affects more rows than expected](dml.md#pitfall-when-a-update-silently-affects-more-than-expected).
- [Dropping a field that a partial index's filter reads](indexes.md#pitfall-drop-field-is-rejected-while-a-partial-indexs-filter-references-the-field).
- [`BUDGET` and a scoped `DEFRAGMENT`](maintenance.md#pitfall-budget-requires-incremental-scoped-full-defragment-is-rejected).

<a id="pitfall-like-character-counts"></a>

### LIKE character counts

An emoji is one character to `_`, so `é😀` does not match `LIKE 'é__'` ([LIKE](#pattern-matching-with-like)).

<a id="pitfall-an-alias-that-repeats-an-input-field-needs-a-qualified-input"></a>

### An alias that repeats an input field needs a qualified input

`ENUM_LABEL([Status]) AS [Status]` fails with [`AMBIGUOUS_FIELD`](errors.md#ambiguous_field): write `ENUM_LABEL([Orders].[Status]) AS [Status]` ([aliases](#alias-repeating-an-input-field)).

<a id="pitfall-order-by-an-unknown-field-is-an-error-never-a-silent-no-op"></a>

### ORDER BY an unknown field is an error, never a silent no-op

`ORDER BY [Typo]` fails with [`UNKNOWN_FIELD`](errors.md#unknown_field) on every source, and a computed alias wins over a source field of its name unless you qualify the field ([ORDER BY](#order-by)).

<a id="pitfall-order-by-uses-raw-byte-order-for-bytes-and-rejects-composite-values"></a>

### ORDER BY uses raw byte order for BYTES and rejects composite values

BYTES keys sort by their unsigned bytes, never as text, and an OBJECT, ARRAY or VECTOR key fails with [`TYPE_MISMATCH`](errors.md#type_mismatch) ([ORDER BY](#order-by)).

<a id="pitfall-field-comparisons-and-scalar-predicates-use-the-current-row"></a>

### Field comparisons and scalar predicates use the current row

`[Price] > [Stock]` and `LENGTH([Name]) >= 4` compare fields of the same row, in a query's or a write's `WHERE`, `HAVING` and `FILTER` ([logical operators](#logical-operators)).

<a id="pitfall-strings-comparing-case-insensitively"></a>

### Strings comparing case-insensitively

`WHERE [Name] = 'foo'` also matches `'Foo'` and `'FOO'`, so compare with `EXACT_EQUALS([Name], 'foo')` to respect case ([string case-sensitivity](#string-case-sensitivity)).

<a id="pitfall-like-lowercases-but-never-canonical-normalizes-unicode"></a>

### LIKE lowercases but never canonical-normalizes Unicode

A precomposed `é` in a pattern does not match a decomposed `e` and accent in stored text ([LIKE](#pattern-matching-with-like)).

<a id="pitfall-null-semantics-are-null-permissive-not-ansi-3vl"></a>

### NULL semantics are null-permissive, not ANSI 3VL

NULL equals NULL, so `!=` and `NOT IN` keep NULL rows, while ordered comparisons exclude them ([NULL semantics](#null-semantics)).

<a id="pitfall-or-across-different-fields"></a>

### `OR` across different fields

`WHERE [A] = 1 OR [B] = 2` matches a row when either branch holds, and `OR` and `AND` nest freely ([logical operators](#logical-operators)).

<a id="pitfall-unary-not-preserves-unknown-results"></a>

### Unary `NOT` preserves unknown results

`NOT ([F] > 1)` excludes a NULL `[F]`, while `NOT ([F] = 1)` includes it ([NULL semantics](#null-semantics)).

<a id="pitfall-float-nan-uses-a-total-order-greatest-equal-to-itself"></a>

### Floating-point `NaN` uses a total order: greatest, equal to itself

NaN equals NaN and sorts after every number, so `[F] > @x` includes NaN rows ([NaN](#floating-point-nan)).

<a id="pitfall-integer-range-comparisons-must-use-an-in-range-literal"></a>

### Integer range comparisons must use an in-range literal

`[Stock] > 5000000000` on an `INT32` fails with [`RANGE_LITERAL_OUT_OF_SIGNED_RANGE`](errors.md#range_literal_out_of_signed_range) instead of returning no rows ([numbers](#numbers)).

<a id="pitfall-offset-less-datetime-literals-are-utc-not-server-local"></a>

### Offset-less DATETIME literals are UTC, not server-local

`'2026-03-10T00:00:00'` is midnight UTC on every server: write `Z` or an offset to say which instant you mean ([dates and times](#dates-and-times)).

<a id="pitfall-floating-point-sumavg-order-is-unspecified"></a>

### Floating-point `SUM`/`AVG` order is unspecified

A floating-point `SUM` or `AVG` can differ in its last digits between runs, so round it, or sum a `DECIMAL` or integer column ([aggregation](aggregation.md#supported-aggregates)).

<a id="pitfall-mixed-wildcards-require-unique-final-output-names"></a>

### Mixed wildcards require unique final output names

`SELECT *, [Name]` repeats `Name`, and `SELECT *, [Meta]` repeats the `Meta` the wildcard presents: write `SELECT * EXCLUDE ([Name]), [Name]` ([modifier rules](#modifier-rules)).

<a id="pitfall-rename-is-simultaneous-and-result-only"></a>

### `RENAME` is simultaneous and result-only

`RENAME ([A] AS [B], [B] AS [A])` swaps two names, and `WHERE`, `GROUP BY` and `ORDER BY` still read the source names ([modifier rules](#modifier-rules)).

<a id="pitfall-select-output-names-must-be-unique"></a>

### SELECT output names must be unique

Two items with one name fail with [`DUPLICATE_NAME`](errors.md#duplicate_name), without regard to case, also when a computed item takes a plain nested item's parent name ([SELECT](#select)).

## See also

- [Joins and APPLY](joins.md) — combine collections with `JOIN`, `CROSS APPLY` and `OUTER APPLY`
- [Aggregation](aggregation.md) — `GROUP BY`, `HAVING` and aggregate functions
- [Functions and operators](functions.md) — the functions and operators an expression uses
- [WITH queries](cte.md) — `WITH` and `WITH RECURSIVE`
- [Temporal queries](temporal.md) — `AS OF`, `IN BETWEEN` and `LAST PER`
- [Array queries](arrays.md) — element paths and `MATCH`
- [Parameters](parameters.md) — values a statement takes from its request
- [Generated series](series.md) — `SERIES` row sources
- [EXPLAIN](explain.md) — the plan a query runs
- [Transactions](transactions.md#what-a-server-transaction-gets) — what a query reads while other transactions commit
