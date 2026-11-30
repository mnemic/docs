# Functions and operators

Compute values in projections, conditions and computed fields with MQL's operators and built-in functions.

An expression stands wherever a statement takes a value: a `SELECT` item, a `WHERE` condition, a `SET` value, a computed field or a `CHECK`. The examples on this page run on the [sample database](sample-database.md).

```sql
FROM [Shop].[Products]
WHERE [Stock] > 0
ORDER BY [Sku]
SELECT [Sku], UPPER([Name]) AS [Label], [Price] * [Stock] AS [StockValue],
       CASE WHEN [Stock] >= 30 THEN 'plenty' ELSE 'few' END AS [Supply];
```

Returns:

| Sku | Label | StockValue | Supply |
|---|---|---|---|
| 'CMP-1101' | 'MECHANICAL KEYBOARD' | 44700 | 'plenty' |
| 'CMP-1102' | 'ERGONOMIC MOUSE' | 31050 | 'plenty' |
| 'ELE-2001' | 'AURORA HEADPHONES' | 29880 | 'few' |

`[Mnemic].[Functions]` lists the functions the server looks up by name, with the number of arguments each takes ([system collections](system-collections.md)). That is every scalar function, including those a plugin registers, and every window function, except four the parser reads as keywords: `CAST` and `TRY_CAST`, which take a type, and `COLLECT_ARRAY` and `JOIN_STRING`, which only aggregate. The aggregates that also run over a window, such as `SUM`, list as `Window` functions:

```sql
FROM [Mnemic].[Functions]
WHERE [Kind] = 'Window'
ORDER BY [Name]
SELECT [Name], [MinArguments], [MaxArguments];
```

Returns:

| Name | MinArguments | MaxArguments |
|---|---|---|
| 'AVG' | 1 | 1 |
| 'COUNT' | 0 | 1 |
| 'CUME_DIST' | 0 | 0 |
| 'DENSE_RANK' | 0 | 0 |
| 'LAG' | 1 | 3 |
| 'LEAD' | 1 | 3 |
| 'MAX' | 1 | 1 |
| 'MIN' | 1 | 1 |
| 'NTILE' | 1 | 1 |
| 'PERCENT_RANK' | 0 | 0 |
| 'PERCENTILE_CONT' | 1 | 1 |
| 'PERCENTILE_DISC' | 1 | 1 |
| 'RANK' | 0 | 0 |
| 'ROW_NUMBER' | 0 | 0 |
| 'SUM' | 1 | 1 |

## Operators

An operator combines the values on its sides. The table lists them from the one that binds most tightly to the one that binds least, so `2 + 3 * 4` is `14`:

| Binds | Operators | What they do |
|---|---|---|
| 1, most tightly | unary `-`, unary `+` | Negate a number, or keep it as it is. |
| 2 | `*`, `/`, `%` | Multiply, divide and take the remainder. Two integers divide to an integer, so `7 / 2` is `3`. |
| 3 | `+`, `-`, `\|\|` | Add and subtract numbers, and join two values as text. |
| 4 | `=`, `!=`, `<>`, `<`, `<=`, `>`, `>=`, `CONTAINS`, `STARTSWITH`, `[NOT] LIKE`, `[NOT] IN`, `[NOT] BETWEEN`, `IS [NOT] NULL` | Compare two values, and give a `BOOL`. |
| 5 | `NOT` | Negate a condition. |
| 6 | `AND` | Hold when both conditions hold. |
| 7, least tightly | `OR` | Hold when either condition holds. |

Operators of one level group from the left, so `10 - 4 - 3` is `3`. Parentheses group explicitly. `NOT 1 = 2 AND FALSE` is `FALSE`, since `NOT` reads the comparison `1 = 2` and `AND` then reads the negation:

```sql
FROM [Shop].[Products]
WHERE [Sku] = 'HOM-3002'
SELECT 2 + 3 * 4 AS [Sum], 10 - 4 - 3 AS [Left], 7 / 2 AS [Quotient], 7.0 / 2 AS [Exact],
       'Mug' || ' set' = 'mug set' AS [Joined], NOT 1 = 2 AND FALSE AS [NotFirst],
       TRUE OR TRUE AND FALSE AS [AndFirst];
```

Returns:

| Sum | Left | Quotient | Exact | Joined | NotFirst | AndFirst |
|---|---|---|---|---|---|---|
| 14 | 3 | 3 | 3.5 | TRUE | FALSE | TRUE |

### Rules

- Arithmetic takes numeric operands only, and text never converts to a number for it. Two integers of any width give an `INT64`, and any other pair gives the wider type ([numeric promotion](queries.md#numeric-promotion)).
- MQL has no arithmetic on dates and times. Move an instant with `DATEADD` and measure between two with `DATEDIFF` ([date and time functions](#date-and-time-functions)).
- `||` joins its operands as text, a number as its canonical text, and a NULL operand makes the result NULL. `CONCAT` leaves NULL arguments out instead.
- Equality is NULL-safe: `NULL = NULL` is `TRUE`, and an ordered comparison with NULL is unknown ([NULL semantics](queries.md#null-semantics)). Text compares without regard to case ([string case-sensitivity](queries.md#string-case-sensitivity)).
- A condition, an operand of `AND`, `OR` or `NOT`, or a `CASE WHEN`, reads a `BOOL`, or an integer as true when it is not zero.
- `AND` and `OR` evaluate their right side only when the left side does not decide the result ([evaluation order](queries.md#evaluation-order)).
- `WHERE` reads its conditions with these levels too ([logical operators](queries.md#logical-operators)).

### Errors

| Code | When | Fix |
|---|---|---|
| [`TYPE_MISMATCH`](errors.md#type_mismatch) | An arithmetic operand is not a number, as in `1 + '2'`, or a condition is not a `BOOL` or an integer. | `CAST` the operand, or compare it: `WHERE NOT ([Sku] = 'ELE-2001')`. |
| [`INVALID_VALUE`](errors.md#invalid_value) | A division by zero, or arithmetic that overflows its type. | Guard the divisor, or wrap the expression in `TRY` to read NULL instead. |

<a id="syntax-computed-projections"></a>

## Computed projections

A computed item is an expression with a name, which the result returns as a column. It may read any field the relation declares, including its row's `Meta` and each subtype's own fields, and a parenthesized query that returns one value:

```sql
FROM [Shop].[Customers] [c]
ORDER BY [c].[Id]
SELECT [c].[Name],
       (FROM [Shop].[Orders] WHERE [CustomerId] = [c].[Id] SELECT COUNT(*)) AS [Orders];
```

Returns:

| Name | Orders |
|---|---|
| 'Ada Lindqvist' | 2 |
| 'Bruno Costa' | 1 |
| 'Chen Wei' | 1 |

### Rules

- A NULL operand makes arithmetic NULL, and a declared field a row lacks reads NULL.
- A name the relation does not declare fails with [`UNKNOWN_FIELD`](errors.md#unknown_field) before any row is read, also over an empty input and in `EXPLAIN`, and never reads as NULL. `FROM [Shop].[Products] SELECT [Price] + [Nope] AS [X]` reports `Unknown field 'Nope' in expression.`, naming the field relative to its relation.
- A statement the server serves from its plan cache is bound again once a field it reads is dropped, so it fails at its next run with [`UNKNOWN_FIELD`](errors.md#unknown_field).
- A parenthesized query returns one column and at most one row: no row reads NULL, and a second row fails with [`CARDINALITY_VIOLATION`](errors.md#cardinality_violation) ([scalar subqueries in projections](queries.md#scalar-subqueries-in-projections)).
- The rules of the `SELECT` list hold for computed items, including their names and types ([computed items](queries.md#computed-items)).

### Details

- `CASE`, `COALESCE`, `IFNULL`, `NULLIF` and `TRY` keep an `OBJECT`, `ARRAY` or `VECTOR` value's shape when every arm that can give a value has a compatible layout. A NULL literal arm takes no part.
- Arms of shapes that differ give a lossless `STRING`: Base64 of the value for an `OBJECT` or `ARRAY`, and component text for a `VECTOR`. Plain projections, wildcard replacements, empty inputs and schema discovery follow the same rule.
- Such an expression returns a pinned reference as its identifier, while a direct projection of the field keeps the whole reference ([nested field access](queries.md#nested-field-access)). A whole pinned array keeps its revisions.
- A dotted plain item beside computed items keeps its containing `OBJECT` or `ARRAY` in the result, as a plain projection does, in scalar and window projections. Read the child through its parent's path, not as a top-level column.
- Over a polymorphic collection, a subtype's own fields work in scalar and window expressions, beside base fields or not. The row's subtype gives the value its type, and other subtypes read NULL, so `[Seats] * 2` and `SUM([Seats]) OVER (...)` stay numeric for a `[Car]` row.
- A nested polymorphic `OBJECT` follows the same rule: a leaf only a later subtype declares stays readable by aliases, wildcard `REPLACE`, scalar expressions and windows. A missing subtype field and a NULL parent read NULL, while a present empty `OBJECT`, `BYTES` or `ARRAY` keeps its value and type.
- A scalar subquery keeps an `OBJECT` root named like the source's alias: with alias `[r]` and an `OBJECT` named `r`, `[r].[r].[Code]` and `[r].[Body].[r].[Code]` read that object. An enclosing row's metadata, such as `[r].[Meta].[Revision]`, stays readable when a correlated `WHERE` and an ordering come before the scalar projection.
- `ORDER BY` can sort by a scalar projection's alias, also in grouped output, without selecting the fields the sort reads, and those fields never take the place of a field an expression names.
- A request's total count counts the rows before `SKIP` and `LIMIT` with computed items as without them ([total count](queries.md#total-count)).

## CASE

`CASE` returns the value of the first branch whose condition holds.

```
CASE WHEN <condition> THEN <value> [WHEN <condition> THEN <value> ...] [ELSE <value>] END
CASE <value> WHEN <value> THEN <value> [WHEN <value> THEN <value> ...] [ELSE <value>] END
```

The second form compares its first value with each `WHEN` value, as `=` does:

```sql
FROM [Shop].[Orders]
ORDER BY [PlacedAt]
SELECT [Status],
       CASE [Status] WHEN 4 THEN 'done' WHEN 5 THEN 'cancelled' ELSE 'open' END AS [Progress],
       CASE WHEN [DeliverOn] IS NULL THEN 'unscheduled' END AS [Delivery];
```

Returns:

| Status | Progress | Delivery |
|---|---|---|
| 4 | 'done' | NULL |
| 3 | 'open' | NULL |
| 2 | 'open' | NULL |
| 1 | 'open' | 'unscheduled' |

### Rules

- A `CASE` without `ELSE` returns NULL when no condition holds, and an unknown condition takes no branch.
- A condition reads a `BOOL`, or an integer as true when it is not zero. A `STRING`, `GUID`, `DATETIME`, `BYTES`, `ARRAY`, `DECIMAL` or `FLOAT64` condition fails with [`TYPE_MISMATCH`](errors.md#type_mismatch): `A condition (AND, OR, NOT, CASE WHEN) needs a BOOL operand; got a STRING value.`
- `CASE` evaluates only the branch it takes, so a skipped branch never fails.
- The result's type covers every arm: numeric arms promote to the widest, and arms of other different types give a `STRING` that keeps whichever arm fires ([computed items](queries.md#computed-items)).
- A `CASE` with no `WHEN` fails with [`SYNTAX_ERROR`](errors.md#syntax_error).

<a id="cast-try_cast-and-try"></a>

## CAST, TRY_CAST and TRY

`CAST` converts a value to a type, `TRY_CAST` converts it or returns NULL, and `TRY` returns NULL where the expression inside it fails to convert or compute.

```
CAST(<value> AS <type>)
TRY_CAST(<value> AS <type>)
TRY(<expression>)
```

`<type>` is `STRING`, `BOOL`, `INT8`, `INT16`, `INT32` (or `INT`), `INT64` (or `LONG`), `FLOAT32` (or `SINGLE`), `FLOAT64` (or `FLOAT` and `DOUBLE`), `DECIMAL`, `GUID`, `DATETIME`, `DATEONLY`, `TIMEONLY` or `BYTES`.

```sql
FROM [Shop].[Orders]
WHERE [CustomerId] = 2
SELECT CAST([PlacedAt] AS DATEONLY) AS [Day], CAST('12' AS INT32) AS [Twelve],
       CAST(-2.9 AS INT32) AS [Truncated], TRY_CAST('twelve' AS INT32) AS [NotANumber],
       TRY(CAST('x' AS GUID)) AS [NotAGuid], CAST(1.50 AS STRING) AS [Text];
```

Returns:

| Day | Twelve | Truncated | NotANumber | NotAGuid | Text |
|---|---|---|---|---|---|
| '2026-03-10' | 12 | -2 | NULL | NULL | '1.50' |

### Rules

- A number becomes its canonical text, the text a comparison with a `STRING` reads ([comparison value notes](queries.md#comparison-value-notes)): integer digits, a `DECIMAL` with its scale (`1.50`), the shortest text that reads back as the same `FLOAT64` (`1E+20`), and a negative zero as `0`. A `FLOAT32` converts as the `FLOAT64` that holds its exact value.
- A `VECTOR` becomes the text of its components, such as `[1.25, -2.5]`. NULL stays NULL.
- An integer conversion truncates a fraction toward zero, and converts a `FLOAT64` directly, so an exact integer such as `9007199254740992` keeps every digit.
- A `FLOAT64` becomes the `DECIMAL` its canonical text names, so `0.1` converts to `0.1`, and a `FLOAT32` `0.1` converts to `0.10000000149011612`. Digits below the `DECIMAL` scale of 28 round away.
- A comparison converts nothing: a `FLOAT64` field and a `DECIMAL` field compare by their exact values, so a `FLOAT64` `0.1` does not equal a `DECIMAL` `0.1`.
- Text becomes a `BOOL` from `'true'` or `'false'`, in any case, or from exactly `'1'` or `'0'`. A number becomes `TRUE` when it is not zero.
- A `DATETIME` becomes a `DATEONLY` or `TIMEONLY` by its own offset's date or clock, so `2031-01-05T00:30:00+02:00` gives January 5 and 00:30, also in computed columns and `RETURNING` rows.
- A `DATEONLY` and a `TIMEONLY` keep their type through expressions. `CAST` one to `DATETIME` where an instant is meant.

### Errors

| Code | When | Fix |
|---|---|---|
| [`INVALID_VALUE`](errors.md#invalid_value) | The value has no form in the type: text that names no number, `GUID`, timestamp or `BOOL`, as in `Cannot convert STRING value 'x' to GUID.`, a NaN or an infinity converted to text, an integer or a `DECIMAL`, a magnitude from 2^96 up converted to `DECIMAL`, or a number outside the target's range. | Use `TRY_CAST`, or `TRY`, to read NULL instead. |
| [`SYNTAX_ERROR`](errors.md#syntax_error) | The type is none of those above. | Name one of the types above. |

### Details

- `TRY` and `TRY_CAST` return NULL for a conversion failure, a numeric failure such as a zero divisor or an overflow, and a text slice out of bounds.
- Neither recovers a binding error, an unknown function, an aggregate's overflow, cancellation, a resource failure, corruption or a failure of a function a plugin registered.
- `TRY` and `EXACT_EQUALS` are part of the language, and no plugin or host can replace them.

## Text functions

| Function | Signature | Returns | NULL input | Example |
|---|---|---|---|---|
| `UPPER` | `UPPER(<text>)` | `STRING` | NULL | `UPPER('straße')` is `'STRAßE'` |
| `LOWER` | `LOWER(<text>)` | `STRING` | NULL | `LOWER('Ceramic MUG')` is `'ceramic mug'` |
| `LENGTH` | `LENGTH(<text>)`, `LENGTH(<array>)`, `LENGTH(<bytes>)` | `INT64` | NULL | `LENGTH('mug😀')` is `5` |
| `OCTET_LENGTH` | `OCTET_LENGTH(<text>)`, `OCTET_LENGTH(<bytes>)` | `INT64` | NULL | `OCTET_LENGTH('å😀')` is `6` |
| `TRIM` | `TRIM(<text>)` | `STRING` | NULL | `TRIM('  mug  ')` is `'mug'` |
| `LTRIM` | `LTRIM(<text>)` | `STRING` | NULL | `LTRIM('  mug  ')` is `'mug  '` |
| `RTRIM` | `RTRIM(<text>)` | `STRING` | NULL | `RTRIM('  mug  ')` is `'  mug'` |
| `CONCAT` | `CONCAT(<value>, ...)` | `STRING` | Left out | `CONCAT('mug', NULL, '-', 3)` is `'mug-3'` |
| `SUBSTRING` | `SUBSTRING(<text>, <start> [, <length>])` | `STRING` | NULL | `SUBSTRING('keyboard', 4, 3)` is `'boa'` |
| `LEFT` | `LEFT(<text>, <length>)` | `STRING` | NULL | `LEFT('keyboard', 3)` is `'key'` |
| `RIGHT` | `RIGHT(<text>, <length>)` | `STRING` | NULL | `RIGHT('keyboard', 5)` is `'board'` |
| `REPLACE` | `REPLACE(<text>, <search>, <replacement>)` | `STRING` | NULL | `REPLACE('Wireless mouse', 'MOUSE', 'pad')` is `'Wireless pad'` |
| `POSITION` | `POSITION(<search>, <text>)` | `INT64` | NULL | `POSITION('BOARD', 'keyboard')` is `4` |
| `EXACT_EQUALS` | `EXACT_EQUALS(<text>, <text>)` | `BOOL` | `TRUE` for two NULLs, `FALSE` for one | `EXACT_EQUALS('Mug', 'mug')` is `FALSE` |

```sql
FROM [Shop].[Products]
WHERE [Sku] = 'HOM-3002'
SELECT UPPER('straße') AS [UPPER], LOWER('Ceramic MUG') AS [LOWER], LENGTH('mug😀') AS [LENGTH],
       OCTET_LENGTH('å😀') AS [OCTET_LENGTH], TRIM('  mug  ') AS [TRIM],
       LTRIM('  mug  ') AS [LTRIM], RTRIM('  mug  ') AS [RTRIM];
```

Returns:

| UPPER | LOWER | LENGTH | OCTET_LENGTH | TRIM | LTRIM | RTRIM |
|---|---|---|---|---|---|---|
| 'STRAßE' | 'ceramic mug' | 5 | 6 | 'mug' | 'mug  ' | '  mug' |

```sql
FROM [Shop].[Products]
WHERE [Sku] = 'HOM-3002'
SELECT CONCAT('mug', NULL, '-', 3) AS [CONCAT], SUBSTRING('keyboard', 4, 3) AS [SUBSTRING],
       LEFT('keyboard', 3) AS [LEFT], RIGHT('keyboard', 5) AS [RIGHT],
       REPLACE('Wireless mouse', 'MOUSE', 'pad') AS [REPLACE],
       POSITION('BOARD', 'keyboard') AS [POSITION], EXACT_EQUALS('Mug', 'mug') AS [EXACT_EQUALS];
```

Returns:

| CONCAT | SUBSTRING | LEFT | RIGHT | REPLACE | POSITION | EXACT_EQUALS |
|---|---|---|---|---|---|---|
| 'mug-3' | 'boa' | 'key' | 'board' | 'Wireless pad' | 4 | FALSE |

### Rules

- `UPPER` and `LOWER` replace each character by its simple uppercase or lowercase mapping in Unicode 16.0, on every server, or keep it when it has none. No character becomes two, so `UPPER('straße')` is `'STRAßE'` and the result is as long as the text.
- `LOWER` gives the text every case-insensitive comparison compares, so `LOWER([A]) = LOWER([B])` holds exactly when `[A] = [B]` does. It keeps the dotted capital `'İ'` (U+0130), and `UPPER` keeps the dotless `'ı'` (U+0131) and the long `'ſ'` (U+017F).
- `REPLACE` and `POSITION` find the search text without regard to case, as `CONTAINS` does, and `REPLACE` keeps the case of the text it does not replace. An empty search text leaves the text as it is.
- `POSITION` counts from 1 and returns `0` when the text does not hold the search text.
- `EXACT_EQUALS` compares two texts character by character, with regard to case, where `=` ignores case.
- `TRIM`, `LTRIM` and `RTRIM` remove every white-space character, including U+00A0, from both ends, the start or the end.
- `CONCAT` takes 1 to 64 values and joins them as text, a number as its canonical text.

### Details

- `LENGTH` counts a text's UTF-16 code units, including trailing spaces, so a character outside the Basic Multilingual Plane, such as an emoji, counts as two. It counts an array's elements and the bytes of a `BYTES` value.
- `OCTET_LENGTH` counts a text's bytes in strict UTF-8, and the bytes of a `BYTES` value. `WITH CHECK (OCTET_LENGTH([Text]) <= 1024)` bounds a review's text to 1,024 bytes.
- `SUBSTRING`'s start and `LEFT`'s and `RIGHT`'s length count UTF-16 code units too. `SUBSTRING` counts from 1, and a window that reaches before the first character keeps only what falls inside the text, so `SUBSTRING('hello', -2, 4)` is `'h'`.
- A slice that is not empty must begin and end between whole characters. Splitting an emoji fails with [`INVALID_VALUE`](errors.md#invalid_value), which `TRY` recovers: `LEFT('😀', 2)` is the emoji, and `TRY(LEFT('😀', 1))` is NULL. An empty slice is a value.
- A position or a length must be an exact integer, so `2`, the `DECIMAL` `2.0` and the `FLOAT64` `2.0` are the same, and `2.9`, `TRUE` and `'2'` fail with [`INVALID_VALUE`](errors.md#invalid_value) rather than truncate ([integer arguments never truncate](#pitfall-integer-valued-function-arguments-never-truncate-implicitly)).
- An argument of a kind the function does not read fails with [`TYPE_MISMATCH`](errors.md#type_mismatch), such as `UPPER argument must be a string; got INT64.`, when the statement is bound wherever its type is known, and otherwise as the value is read ([computed items](queries.md#computed-items)).

<a id="scalar-text-predicates"></a>
<a id="syntax-scalar-contains-and-startswith"></a>
<a id="scalar-contains-and-startswith"></a>

## Text operators

`CONTAINS`, `STARTSWITH` and `LIKE` test a text, and `||` joins two values as text, in `WHERE` and in any expression:

| Operator | Example | What it does |
|---|---|---|
| `\|\|` | `'mug' \|\| '-' \|\| 3` is `'mug-3'` | Joins two values as text. A NULL operand makes the result NULL. |
| `CONTAINS` | `[Name] CONTAINS 'mouse'` | Holds when the right text occurs in the left one. |
| `STARTSWITH` | `[Name] STARTSWITH 'ERGO'` | Holds when the left text begins with the right one. |
| `LIKE` | `[Name] LIKE '%m_use'` | Matches a pattern: `%` is any run of characters and `_` one character ([LIKE](queries.md#pattern-matching-with-like)). |

```sql
FROM [Shop].[Products]
WHERE [Sku] = 'CMP-1102'
SELECT 'mug' || '-' || 3 AS [Joined], [Name] CONTAINS 'mouse' AS [Contains],
       [Name] STARTSWITH 'ERGO' AS [StartsWith], [Name] LIKE '%m_use' AS [Like],
       NOT (NULL CONTAINS 'x') AS [Unknown];
```

Returns:

| Joined | Contains | StartsWith | Like | Unknown |
|---|---|---|---|---|
| 'mug-3' | TRUE | TRUE | TRUE | NULL |

- `CONTAINS` and `STARTSWITH` compare without regard to case, by the lowercase mapping every `STRING` comparison uses, and `%` and `_` are characters like any other there.
- Both operands are text, and a parameter is read at each run. Beside `WHERE`, where the right operand may also be a field or a function call, they work in projections, `CASE WHEN` and computed fields.
- A NULL operand makes the result NULL, also under `NOT`, so `NOT (NULL CONTAINS 'x')` is NULL and a `CASE WHEN` takes its `ELSE` branch.

## Numeric functions

| Function | Signature | Returns | NULL input | Example |
|---|---|---|---|---|
| `ABS` | `ABS(<number>)` | The argument's type, `INT64` for an integer | NULL | `ABS(-7)` is `7` |
| `ROUND` | `ROUND(<number> [, <digits>])` | The argument's type, `INT64` for an integer | NULL | `ROUND(2.345, 2)` is `2.35` |
| `FLOOR` | `FLOOR(<number>)` | The argument's type, `INT64` for an integer | NULL | `FLOOR(-2.5)` is `-3` |
| `CEILING` | `CEILING(<number>)` | The argument's type, `INT64` for an integer | NULL | `CEILING(2.1)` is `3` |
| `CEIL` | `CEIL(<number>)`, the same as `CEILING` | The argument's type, `INT64` for an integer | NULL | `CEIL(2.1)` is `3` |
| `SIGN` | `SIGN(<number>)` | `INT64`: `-1`, `0` or `1` | NULL | `SIGN(-3.5)` is `-1` |
| `POWER` | `POWER(<number>, <exponent>)` | `FLOAT64` | NULL | `POWER(2, 10)` is `1024` |
| `SQRT` | `SQRT(<number>)` | `FLOAT64` | NULL | `SQRT(16)` is `4` |
| `MOD` | `MOD(<number>, <divisor>)` | The promoted type, `INT64` for integers | NULL | `MOD(17, 5)` is `2` |

```sql
FROM [Shop].[Products]
WHERE [Sku] = 'HOM-3002'
SELECT ABS(-7) AS [ABS], ROUND(2.345, 2) AS [ROUND], FLOOR(-2.5) AS [FLOOR],
       CEILING(2.1) AS [CEILING], CEIL(2.1) AS [CEIL], SIGN(-3.5) AS [SIGN],
       POWER(2, 10) AS [POWER], SQRT(16) AS [SQRT], MOD(17, 5) AS [MOD];
```

Returns:

| ABS | ROUND | FLOOR | CEILING | CEIL | SIGN | POWER | SQRT | MOD |
|---|---|---|---|---|---|---|---|---|
| 7 | 2.35 | -3 | 3 | 3 | -1 | 1024 | 4 | 2 |

### Rules

- `ROUND` rounds to `<digits>` fractional places, `0` when it is left out, and a midpoint away from zero, so `ROUND(2.5)` is `3` and `ROUND(-2.5)` is `-3`.
- Negative digits round to the nearest power of ten, so `ROUND(1250, -2)` is `1300`. A NULL `<digits>` gives NULL.
- `ABS`, `ROUND`, `FLOOR`, `CEILING` and `CEIL` return an `INT64` for every integer argument, so `ABS(CAST(-128 AS INT8))` is `128` and `ROUND(CAST(127 AS INT8), -1)` is `130`. An `INT64` overflow fails with [`INVALID_VALUE`](errors.md#invalid_value).
- `MOD(x, y)` takes the sign of `x`, as `%` does, and a zero divisor fails with [`INVALID_VALUE`](errors.md#invalid_value).
- `POWER`, `SQRT` and `MOD` take numbers only, so numeric text and a `BOOL` need a `CAST`: `MOD(7, '3')` fails with [`TYPE_MISMATCH`](errors.md#type_mismatch).
- A function with a floating-point result keeps NaN and the infinities, which `SIGN` and a conversion to an integer or a `DECIMAL` cannot hold: those fail with [`INVALID_VALUE`](errors.md#invalid_value), and `TRY` returns NULL instead.

### Details

- `ROUND`'s digits must lie in the range the type can represent: `-28` to `28` for a `DECIMAL`, `-308` to `15` for a `FLOAT64`, and from `-28` up for an integer. Digits outside it fail with [`INVALID_VALUE`](errors.md#invalid_value), and `TRY` returns NULL. Within it, a `FLOAT64` NaN or infinity stays as it is.
- A `DECIMAL` midpoint is decided from its exact value at full precision: `ROUND(4.9999999999999999999999999999, -1)` is `0` and `ROUND(5.0, -1)` is `10`, and their negatives are `0` and `-10`.
- A `FLOAT64` rounded to negative digits is decided from its binary value against the exact power of ten, then returned as the nearest `FLOAT64`. `ROUND(TO_DOUBLE('1.7499999999999999e22'), -21)` is `1.7e22`, and `ROUND(TO_DOUBLE('2.5e23'), -23)` is `2e23`, since that binary value lies below the midpoint. A signed zero and an IEEE overflow stay as they are.

## Date and time functions

| Function | Signature | Returns | NULL input | Example |
|---|---|---|---|---|
| `DATE_TRUNC` | `DATE_TRUNC(<unit>, <timestamp>)` | `DATETIME` | NULL | `DATE_TRUNC('month', '2026-03-10T14:40:00Z')` is `'2026-03-01T00:00:00Z'` |
| `EXTRACT` | `EXTRACT(<part>, <timestamp>)` | `INT64` | NULL | `EXTRACT('week', '2026-03-10T14:40:00Z')` is `11` |
| `DATEADD` | `DATEADD(<unit>, <count>, <timestamp>)` | `DATETIME` | NULL | `DATEADD('day', 3, '2026-03-10T14:40:00Z')` is `'2026-03-13T14:40:00Z'` |
| `DATEDIFF` | `DATEDIFF(<unit>, <from>, <to>)` | `INT64` | NULL | `DATEDIFF('day', '2026-03-01T23:59:59Z', '2026-03-02T00:00:00Z')` is `1` |
| `CURRENT_DATE` | `CURRENT_DATE()` | `DATETIME` | None | `CURRENT_DATE()` is `<instant>`, the statement's day at midnight UTC |
| `CURRENT_TIMESTAMP` | `CURRENT_TIMESTAMP()` | `DATETIME` | None | `CURRENT_TIMESTAMP()` is `<instant>`, the statement's instant, as `NOW` is |

```sql
FROM [Shop].[Products]
WHERE [Sku] = 'HOM-3002'
SELECT DATE_TRUNC('month', '2026-03-10T14:40:00Z') AS [DATE_TRUNC],
       EXTRACT('week', '2026-03-10T14:40:00Z') AS [EXTRACT],
       DATEADD('day', 3, '2026-03-10T14:40:00Z') AS [DATEADD],
       DATEDIFF('day', '2026-03-01T23:59:59Z', '2026-03-02T00:00:00Z') AS [DATEDIFF],
       CURRENT_DATE() AS [CURRENT_DATE], CURRENT_TIMESTAMP() AS [CURRENT_TIMESTAMP];
```

Returns:

| DATE_TRUNC | EXTRACT | DATEADD | DATEDIFF | CURRENT_DATE | CURRENT_TIMESTAMP |
|---|---|---|---|---|---|
| '2026-03-01T00:00:00Z' | 11 | '2026-03-13T14:40:00Z' | 1 | <instant> | <instant> |

A unit or a part is text, in any case:

| Function | Units |
|---|---|
| `DATE_TRUNC` | `'second'`, `'minute'`, `'hour'`, `'day'`, `'week'`, `'month'`, `'quarter'`, `'year'` |
| `EXTRACT` | `'second'`, `'minute'`, `'hour'`, `'day'`, `'week'`, `'month'`, `'quarter'`, `'year'`, `'dow'` (the day of the week, `0` for Sunday), `'doy'` (the day of the year) and `'epoch'` (seconds since 1970-01-01T00:00:00Z) |
| `DATEADD`, `DATEDIFF` | `'second'`, `'minute'`, `'hour'`, `'day'`, `'week'`, `'month'`, `'year'` |

### Rules

- A timestamp argument is a `DATETIME`, `DATEONLY` or `TIMEONLY` value, or text that names one, which converts as `TO_TIMESTAMP` converts it. Text that names no timestamp is a conversion failure that `TRY` recovers.
- Every function reads the calendar of the timestamp's own offset, never UTC, so a `DATETIME` and its parts agree.
- A week starts on Monday. `DATE_TRUNC('week', …)` returns the Monday, and `EXTRACT('week', …)` returns the ISO 8601 week number, in which week 1 holds the year's first Thursday, so `GROUP BY DATE_TRUNC('week', …)` and `GROUP BY EXTRACT('week', …)` put a row in the same bucket.
- `DATEDIFF` counts the boundaries of the unit it crosses, not the elapsed time cut to the unit. One second that crosses midnight counts `1` for `'day'`, `'hour'`, `'minute'` and `'second'`, and reversing the operands negates the count.
- `CURRENT_DATE()`, `CURRENT_TIMESTAMP()` and `NOW` read one clock value per statement, the statement's instant, so every row sees the same value.
- An unknown unit fails with [`INVALID_VALUE`](errors.md#invalid_value), such as `DATEADD: unknown unit 'fortnight'.`

### Details

- `DATEADD`'s count is an exact integer in the `INT64` range ([integer arguments never truncate](#pitfall-integer-valued-function-arguments-never-truncate-implicitly)). `'second'` to `'week'` apply the whole count, and `'month'` and `'year'` need a count in the `INT32` range.
- A result outside the `DATETIME` range fails with [`INVALID_VALUE`](errors.md#invalid_value), and `TRY(DATEADD(...))` returns NULL. A `'week'` count's seven-day expansion past the `INT64` range fails the same way.
- `DATE_TRUNC` fails with [`INVALID_VALUE`](errors.md#invalid_value) too when the boundary it truncates to lies outside the `DATETIME` range, which happens at year 1 when the earliest instant is read through a positive offset.

## Conversion functions

| Function | Signature | Returns | NULL input | Example |
|---|---|---|---|---|
| `CAST` | `CAST(<value> AS <type>)` | `<type>` | NULL | `CAST('12' AS INT32)` is `12` |
| `TRY_CAST` | `TRY_CAST(<value> AS <type>)` | `<type>` | NULL | `TRY_CAST('twelve' AS INT32)` is NULL |
| `TRY` | `TRY(<expression>)` | The expression's type | NULL | `TRY(1 / 0)` is NULL |
| `TO_INT` | `TO_INT(<value>)` | `INT64` | NULL | `TO_INT(7.9)` is `7` |
| `TO_DECIMAL` | `TO_DECIMAL(<value>)` | `DECIMAL` | NULL | `TO_DECIMAL('19.90')` is `19.90` |
| `TO_DOUBLE` | `TO_DOUBLE(<value>)` | `FLOAT64` | NULL | `TO_DOUBLE('2.5')` is `2.5` |
| `TO_STRING` | `TO_STRING(<value>)` | `STRING` | NULL | `TO_STRING(TRUE)` is `'true'` |
| `TO_TIMESTAMP` | `TO_TIMESTAMP(<value>)` | `DATETIME` | NULL | `TO_TIMESTAMP('2026-03-02T09:15:00Z')` is `'2026-03-02T09:15:00Z'` |

```sql
FROM [Shop].[Products]
WHERE [Sku] = 'HOM-3002'
SELECT CAST('12' AS INT32) AS [CAST], TRY_CAST('twelve' AS INT32) AS [TRY_CAST],
       TRY(1 / 0) AS [TRY], TO_INT(7.9) AS [TO_INT], TO_DECIMAL('19.90') AS [TO_DECIMAL],
       TO_DOUBLE('2.5') AS [TO_DOUBLE], TO_STRING(TRUE) AS [TO_STRING],
       TO_TIMESTAMP('2026-03-02T09:15:00Z') AS [TO_TIMESTAMP];
```

Returns:

| CAST | TRY_CAST | TRY | TO_INT | TO_DECIMAL | TO_DOUBLE | TO_STRING | TO_TIMESTAMP |
|---|---|---|---|---|---|---|---|
| 12 | NULL | NULL | 7 | 19.90 | 2.5 | 'true' | '2026-03-02T09:15:00Z' |

- `TO_INT`, `TO_DECIMAL`, `TO_DOUBLE` and `TO_STRING` convert as `CAST` to `INT64`, `DECIMAL`, `FLOAT64` and `STRING` does ([CAST rules](#cast-try_cast-and-try)), and `TO_TIMESTAMP` as `CAST` to `DATETIME` does.
- Text that names no value of the type fails with [`INVALID_VALUE`](errors.md#invalid_value), such as `Cannot convert STRING value 'x' to DATETIME.`, and so does a value outside the type's range. `TRY` returns NULL instead.
- `TO_STRING` writes a `BOOL` as `true` or `false`, an instant as round-trip text, and a `BYTES`, `OBJECT` or `ARRAY` value as Base64, so `LENGTH(TO_STRING([Dimensions]))` counts Base64 characters, not bytes.

## NULL functions

| Function | Signature | Returns | NULL input | Example |
|---|---|---|---|---|
| `COALESCE` | `COALESCE(<value>, ...)` | The arms' common type | Skipped | `COALESCE(NULL, NULL, 'mug')` is `'mug'` |
| `IFNULL` | `IFNULL(<value>, <fallback>)` | The arms' common type | Skipped | `IFNULL([Email], 'no email')` is `'no email'` for a customer without an email |
| `NULLIF` | `NULLIF(<value>, <other>)` | The first value's type | NULL | `NULLIF([Country], 'SE')` is NULL for a customer in Sweden |

```sql
FROM [Shop].[Customers]
ORDER BY [Id]
SELECT [Name], COALESCE(NULL, NULL, 'mug') AS [COALESCE], IFNULL([Email], 'no email') AS [IFNULL],
       NULLIF([Country], 'SE') AS [NULLIF];
```

Returns:

| Name | COALESCE | IFNULL | NULLIF |
|---|---|---|---|
| 'Ada Lindqvist' | 'mug' | 'ada@example.com' | NULL |
| 'Bruno Costa' | 'mug' | 'bruno@example.com' | 'PT' |
| 'Chen Wei' | 'mug' | 'no email' | NULL |

- `COALESCE` takes 1 to 64 values and returns the first that is not NULL, and `IFNULL` is its two-value form. Both evaluate their arguments in turn and stop at the first value, so `COALESCE([DeliverOn], CAST('soon' AS DATEONLY))` never fails while `[DeliverOn]` holds a value.
- `NULLIF` returns NULL when its two values are equal and the first value otherwise. It evaluates both, and compares them as `=` does, so a literal or a parameter reads as a value of the other argument's type: `NULLIF([Stock], '012')` is NULL for a `[Stock]` of 12.
- The result of `COALESCE` and `IFNULL` has a type that covers every arm: numeric arms promote to the widest, and arms of other types give a `STRING`, so `COALESCE([Stock], 'n/a')` returns the `STRING` `'12'` for a stock of 12. `CAST` the fallback for a typed result, as in `COALESCE([DeliverOn], CAST('2026-04-01' AS DATEONLY))`.
- A NULL literal arm takes no type, so `COALESCE([OrderId], NULL)` stays a `GUID`. When every arm is NULL the result is a `STRING`, and `CAST(NULL AS STRING)` is a typed arm.
- A declared computed field whose expression's type differs from its declaration fails with [`INVALID_DEFINITION`](errors.md#invalid_definition) when it is defined, naming the type the expression has: add the `CAST`.

## Enum functions

| Function | Signature | Returns | NULL input | Example |
|---|---|---|---|---|
| `ENUM_LABEL` | `ENUM_LABEL(<enum field>)` | `STRING` | NULL | `ENUM_LABEL([Status])` is `'Shipped'` for status 3 |
| `ENUM_VALUE` | `ENUM_VALUE(<label>, <enum name>)` | The enum's value type, `INT64` or `GUID` | NULL | `ENUM_VALUE('Shipped', '[Shop].[OrderStatus]')` is `3` |

```sql
FROM [Shop].[Orders]
WHERE [CustomerId] = 2
SELECT [Status], ENUM_LABEL([Status]) AS [ENUM_LABEL],
       ENUM_VALUE('Shipped', '[Shop].[OrderStatus]') AS [ENUM_VALUE];
```

Returns:

| Status | ENUM_LABEL | ENUM_VALUE |
|---|---|---|
| 3 | 'Shipped' | 3 |

- `ENUM_LABEL` reads a field of an enum type, written as a bracketed field, and returns the label its `CREATE ENUM` gives the value. A value the enum does not list reads NULL. A literal, as in `ENUM_LABEL('Low')`, and a field of another type fail with [`TYPE_MISMATCH`](errors.md#type_mismatch): `ENUM_LABEL argument must be a bracketed field reference, e.g. ENUM_LABEL([Status]).`
- `ENUM_LABEL` needs an existing row, so it works in projections, computed fields, `CHECK` constraints and an `UPDATE`'s values, which read the row before the update, and not in an `INSERT`'s values.
- `ENUM_VALUE` finds a label without regard to case. An unknown label reads NULL, and an unknown enum name fails with [`UNKNOWN_OBJECT`](errors.md#unknown_object). A NULL label is NULL without the name being read.
- The enum name is the one `[Mnemic].[Enums]` lists, as `'[Shop].[OrderStatus]'` in a namespace or `'[<name>]'` at the top level, and its parts may also be written without brackets (`'[Shop].OrderStatus'`, `'Shop.OrderStatus'`).
- A literal or a bound name gives the result the enum's value type, which a computed field may declare. A name that varies by row gives a `STRING`, which keeps the values of numeric and `GUID` enums whole. `ENUM_VALUE` works in projections, computed fields, `CHECK` constraints and an `INSERT`'s or `UPDATE`'s values.
- `WHERE ENUM_LABEL([Status]) = 'Shipped'` evaluates per row, while `WHERE [Status] = 3` can use an index on the field ([enums](enums.md)).

## Vector functions

| Function | Signature | Returns | NULL input | Example |
|---|---|---|---|---|
| `COSINE_DISTANCE` | `COSINE_DISTANCE(<vector>, <vector>)` | `FLOAT64`, smaller for nearer vectors | NULL | `COSINE_DISTANCE(VECTOR[1, 0], VECTOR[0, 1])` is `1` |
| `L2_DISTANCE` | `L2_DISTANCE(<vector>, <vector>)` | `FLOAT64`, smaller for nearer vectors | NULL | `L2_DISTANCE(VECTOR[0, 0], VECTOR[3, 4])` is `5` |
| `DOT_PRODUCT` | `DOT_PRODUCT(<vector>, <vector>)` | `FLOAT64`, larger for more similar vectors | NULL | `DOT_PRODUCT(VECTOR[1, 2, 3], VECTOR[4, 5, 6])` is `32` |

```sql
FROM [Shop].[Products]
WHERE [Sku] = 'HOM-3002'
SELECT COSINE_DISTANCE(VECTOR[1, 0], VECTOR[0, 1]) AS [COSINE_DISTANCE],
       L2_DISTANCE(VECTOR[0, 0], VECTOR[3, 4]) AS [L2_DISTANCE],
       DOT_PRODUCT(VECTOR[1, 2, 3], VECTOR[4, 5, 6]) AS [DOT_PRODUCT];
```

Returns:

| COSINE_DISTANCE | L2_DISTANCE | DOT_PRODUCT |
|---|---|---|
| 1 | 5 | 32 |

Both vectors need the same dimension, or the call fails with [`TYPE_MISMATCH`](errors.md#type_mismatch), and `COSINE_DISTANCE` refuses a vector whose components are all zero with [`INVALID_VALUE`](errors.md#invalid_value) ([vector search](vectors.md#exact-distance-functions)).

## Aggregate functions

An aggregate computes one value from the rows of a group, or of the whole input without `GROUP BY` ([aggregation](aggregation.md)):

| Function | Signature | Returns | NULL input | Example |
|---|---|---|---|---|
| `COUNT` | `COUNT(*)`, `COUNT(<value>)`, `COUNT(DISTINCT <value>)` | `INT64` | `COUNT(*)` counts it, the others skip it | `COUNT([Embedding])` over the products is `3` |
| `SUM` | `SUM(<number>)` | `INT64` for integers, `FLOAT64` for floating point, `DECIMAL` for `DECIMAL` | Skipped | `SUM([Stock])` over the products is `87` |
| `AVG` | `AVG(<number>)` | `FLOAT64`, or `DECIMAL` for `DECIMAL` | Skipped | `AVG([Price])` over the products is `1240` |
| `MIN` | `MIN(<value>)` | The value's type | Skipped | `MIN([Price])` over the products is `290` |
| `MAX` | `MAX(<value>)` | The value's type | Skipped | `MAX([Price])` over the products is `2490` |
| `COLLECT_ARRAY` | `COLLECT_ARRAY(<value> [ORDER BY <key> [ASC \| DESC], ...])` | An `ARRAY` of the value's type | Skipped | `COLLECT_ARRAY([Stock] ORDER BY [Stock])` over the products is `[0, 12, 30, 45]` |
| `JOIN_STRING` | `JOIN_STRING(<value>, <separator> [ORDER BY <key> [ASC \| DESC], ...])` | `STRING` | Skipped | `JOIN_STRING([Sku], ', ' ORDER BY [Sku])` over the products is `'CMP-1101, CMP-1102, ELE-2001, HOM-3002'` |

```sql
FROM [Shop].[Products]
SELECT COUNT([Embedding]) AS [COUNT], SUM([Stock]) AS [SUM], AVG([Price]) AS [AVG],
       MIN([Price]) AS [MIN], MAX([Price]) AS [MAX],
       COLLECT_ARRAY([Stock] ORDER BY [Stock]) AS [COLLECT_ARRAY],
       JOIN_STRING([Sku], ', ' ORDER BY [Sku]) AS [JOIN_STRING];
```

Returns:

| COUNT | SUM | AVG | MIN | MAX | COLLECT_ARRAY | JOIN_STRING |
|---|---|---|---|---|---|---|
| 3 | 87 | 1240 | 290 | 2490 | [0, 12, 30, 45] | 'CMP-1101, CMP-1102, ELE-2001, HOM-3002' |

Every aggregate takes a `FILTER (WHERE <condition>)` that limits its input, and `SUM`, `AVG`, `MIN`, `MAX` and `COUNT` also compute over a window with `OVER (...)` ([supported aggregates](aggregation.md#supported-aggregates)).

## Window functions

A window function computes a value for each row from the rows of its window, which `OVER (...)` defines ([window functions](windows.md)):

| Function | Signature | Returns | NULL input | Example |
|---|---|---|---|---|
| `ROW_NUMBER` | `ROW_NUMBER() OVER (...)` | `INT64` | None | `ROW_NUMBER() OVER (ORDER BY [UnitPrice], [Id])` gives `1, 2, 3, 4, 5, 6` |
| `RANK` | `RANK() OVER (...)` | `INT64` | None | `RANK() OVER (ORDER BY [UnitPrice])` gives `1, 1, 3, 3, 5, 5` |
| `DENSE_RANK` | `DENSE_RANK() OVER (...)` | `INT64` | None | `DENSE_RANK() OVER (ORDER BY [UnitPrice])` gives `1, 1, 2, 2, 3, 3` |
| `NTILE` | `NTILE(<buckets>) OVER (...)` | `INT64` | None | `NTILE(4) OVER (ORDER BY [UnitPrice], [Id])` gives `1, 1, 2, 2, 3, 4` |
| `PERCENT_RANK` | `PERCENT_RANK() OVER (...)` | `FLOAT64` | None | `PERCENT_RANK() OVER (ORDER BY [UnitPrice])` gives `0, 0, 0.4, 0.4, 0.8, 0.8` |
| `CUME_DIST` | `CUME_DIST() OVER (...)` | `FLOAT64` | None | `CUME_DIST() OVER (ORDER BY [UnitPrice])` gives `0.3333333333333333, 0.3333333333333333, 0.6666666666666666, 0.6666666666666666, 1, 1` |
| `LAG` | `LAG(<value> [, <offset> [, <default>]]) OVER (...)` | The value's type | Returned as it is | `LAG([Price]) OVER (ORDER BY [Price])` gives `NULL, 290, 690, 1490` |
| `LEAD` | `LEAD(<value> [, <offset> [, <default>]]) OVER (...)` | The value's type | Returned as it is | `LEAD([Price], 1, 0) OVER (ORDER BY [Price])` gives `690, 1490, 2490, 0` |
| `PERCENTILE_CONT` | `PERCENTILE_CONT(<fraction>) OVER (ORDER BY <number>)` | `FLOAT64` | Left out of the ranking | `PERCENTILE_CONT(0.5) OVER (ORDER BY [Price])` gives `1090` on every row |
| `PERCENTILE_DISC` | `PERCENTILE_DISC(<fraction>) OVER (ORDER BY <key>)` | The key's type | Left out of the ranking | `PERCENTILE_DISC(0.5) OVER (ORDER BY [Price])` gives `690` on every row |

```sql
FROM [Shop].[Lines]
ORDER BY [UnitPrice], [Id]
SELECT [UnitPrice], ROW_NUMBER() OVER (ORDER BY [UnitPrice], [Id]) AS [ROW_NUMBER],
       RANK() OVER (ORDER BY [UnitPrice]) AS [RANK],
       DENSE_RANK() OVER (ORDER BY [UnitPrice]) AS [DENSE_RANK],
       NTILE(4) OVER (ORDER BY [UnitPrice], [Id]) AS [NTILE],
       PERCENT_RANK() OVER (ORDER BY [UnitPrice]) AS [PERCENT_RANK],
       CUME_DIST() OVER (ORDER BY [UnitPrice]) AS [CUME_DIST];
```

Returns:

| UnitPrice | ROW_NUMBER | RANK | DENSE_RANK | NTILE | PERCENT_RANK | CUME_DIST |
|---|---|---|---|---|---|---|
| 690 | 1 | 1 | 1 | 1 | 0 | 0.3333333333333333 |
| 690 | 2 | 1 | 1 | 1 | 0 | 0.3333333333333333 |
| 1490 | 3 | 3 | 2 | 2 | 0.4 | 0.6666666666666666 |
| 1490 | 4 | 3 | 2 | 2 | 0.4 | 0.6666666666666666 |
| 2490 | 5 | 5 | 3 | 3 | 0.8 | 1 |
| 2490 | 6 | 5 | 3 | 4 | 0.8 | 1 |

```sql
FROM [Shop].[Products]
ORDER BY [Price]
SELECT [Price], LAG([Price]) OVER (ORDER BY [Price]) AS [LAG],
       LEAD([Price], 1, 0) OVER (ORDER BY [Price]) AS [LEAD],
       PERCENTILE_CONT(0.5) OVER (ORDER BY [Price]) AS [PERCENTILE_CONT],
       PERCENTILE_DISC(0.5) OVER (ORDER BY [Price]) AS [PERCENTILE_DISC];
```

Returns:

| Price | LAG | LEAD | PERCENTILE_CONT | PERCENTILE_DISC |
|---|---|---|---|---|
| 290 | NULL | 690 | 1090 | 690 |
| 690 | 290 | 1490 | 1090 | 690 |
| 1490 | 690 | 2490 | 1090 | 690 |
| 2490 | 1490 | 0 | 1090 | 690 |

## Functions a plugin or host registers

A plugin, and the application that embeds the engine, can register scalar functions of their own and replace the built-in ones other than `TRY` and `EXACT_EQUALS`. `[Mnemic].[Functions]` lists them while they are registered.

- A registration holds for the whole process and takes effect at once. Each statement keeps the functions it started with for every row, retry and nested query, and for every row its result streams later, so it never mixes two versions of a function.
- The next statement sees a replacement, including one served from the plan cache.
- Names compare without regard to case. The registering call itself fails when the fewest arguments are negative or more than the most, so no statement sees such a function.
- A function a host registers declares no argument types and no result type, so its result is a `STRING` and it reads any argument.
- A persisted computed field and a vector index's filter call only the built-in implementations, so replacing a function never changes a value already stored ([vector search](vectors.md#optional-vamana-index)).

## Common mistakes

<a id="pitfall-integer-valued-function-arguments-never-truncate-implicitly"></a>

### Integer arguments never truncate

`SUBSTRING`'s start and length, `LEFT`'s and `RIGHT`'s length, `ROUND`'s digits, `DATEADD`'s count, `LAG`'s and `LEAD`'s offset and `NTILE`'s bucket count take an exact finite integer. The `DECIMAL` and `FLOAT64` `2.0` are accepted, while `2.9`, `TRUE` and `'2'` fail with [`INVALID_VALUE`](errors.md#invalid_value). Use `CAST(... AS INT64)` or `TO_INT(...)` where you mean to truncate or convert.

A window's offset and bucket count must also be literals in the `INT32` range, an offset not negative and a bucket count above zero ([window functions](windows.md#functions)). `NTILE(n)` takes an `n` larger than its partition, and each row then takes one of the first buckets.

<a id="pitfall-lengthpredicate-count-filter--lengthfield-scalar"></a>

### `LENGTH` of a condition counts matching elements

`LENGTH` reads two kinds of argument:

- `LENGTH([Tags])` is the number of elements of the whole array, a value for any expression.
- `LENGTH([Tags][] = 'urgent')` is the number of elements that meet the condition, and must be compared with a count, as in `LENGTH([Tags][] = 'urgent') > 2` ([element predicates in expressions](arrays.md#element-predicates-in-expressions)).

An uncompared `LENGTH(<condition>)` fails, with [`SYNTAX_ERROR`](errors.md#syntax_error) in `WHERE` and [`INVALID_STATEMENT`](errors.md#invalid_statement) in an expression, so write `LENGTH(<condition>) > 0` for "at least one". The count's threshold, a nested `MATCH` inside the condition and the empty and NULL arrays are on the [array queries](arrays.md#counting-matching-elements) page.

<a id="pitfall-length-counts-native-elements-octet_length-counts-bytes"></a>

### `LENGTH` counts UTF-16 code units, `OCTET_LENGTH` counts bytes

`LENGTH('å😀')` is `3`, since the emoji counts two code units, and `OCTET_LENGTH('å😀')` is `6`, the text's bytes in UTF-8. Bound a text's stored size with `OCTET_LENGTH`, and an array's cardinality with `WITH CHECK (LENGTH([Tags]) > 0)`.

<a id="pitfall-scalar-text-matching-preserves-null-and-literal-characters"></a>

### `CONTAINS` and `STARTSWITH` have no wildcards

`%` and `_` are characters like any other in `CONTAINS` and `STARTSWITH`, so use `LIKE` for a pattern. A NULL operand gives NULL, also under `NOT`.

### `REPLACE` and `POSITION` ignore case

`REPLACE('Wireless mouse', 'MOUSE', 'pad')` replaces the lowercase `mouse`. Compare with `EXACT_EQUALS` where case matters.

## See also

- [Queries](queries.md) — the `SELECT` and `WHERE` clauses expressions appear in
- [Aggregation](aggregation.md) — aggregate functions over groups
- [Window functions](windows.md) — functions over a window of rows
- [Enums](enums.md) — enum types and their labels
- [Vector search](vectors.md) — vector fields, distances and `NEAREST`
