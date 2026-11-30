# Parameters

Send values beside a statement's text as `@name` parameters, so the text never holds them and each value keeps its type.

Write `@name` where a value goes, and give the value beside the statement through your client. The server reads the statement and the values apart, so a value can never change what the statement does, and a statement the server keeps parsed serves every run whatever values it binds.

<a id="parameterized-queries"></a>

## Use a parameter

<a id="syntax-parameters"></a>
<a id="detailed-syntax-and-execution"></a>

This query reads the products that cost less than `@maxPrice` and carry the tag `@tag`:

```sql
-- @maxPrice = 1500, @tag = 'wireless'
FROM [Shop].[Products]
WHERE [Price] < @maxPrice AND [Tags][] = @tag
ORDER BY [Price]
SELECT [Sku], [Name], [Price];
```

Returns:

| Sku | Name | Price |
|---|---|---|
| 'CMP-1102' | 'Ergonomic mouse' | 690 |

The comment on the first line shows the values this example binds, which a client sends beside the text. Studio binds them in a query ([bind a query's parameters](../studio.md#bind-a-querys-parameters)), and the shell binds none. A parameter may stand beside literals, as in `WHERE [Sku] IN (@first, @second, 'HOM-3002')`. Each client's way of binding values: [.NET](../Clients/DotNet/values.md#binding-values), [TypeScript](../Clients/TypeScript/values.md#binding-values), [Python](../Clients/Python/values.md#binding-values), [Go](../Clients/Go/values.md#binding-values), [Java](../Clients/Java/values.md#binding-values), [Rust](../Clients/Rust/values.md#binding-values), [PHP](../Clients/PHP/values.md#binding-values).

A statement whose parameter the request does not bind fails before it reads a row:

```sql
-- fails with UNKNOWN_PARAMETER
FROM [Shop].[Products] WHERE [Sku] = @sku SELECT [Name];
```

### Rules

- A parameter's name is exact and case-sensitive: `@sku` binds only the value named `sku`, never `SKU`. A statement and its `EXPLAIN` bind it the same way, in process and over the wire.
- A name is strict UTF-8 of at most 255 bytes, and one request binds at most 65,535 values.
- A parameter stands for a value, and for a subtype's name in a subtype test (`SUBTYPE IS @t`), never for a collection or a field: `FROM @collection` is a [`SYNTAX_ERROR`](errors.md#syntax_error).
- `'@sku'` in quotes is the text `@sku`, not a parameter.
- A binding of your own whose name the server also uses for its own work, such as `@__corr_0`, keeps its value: the server never overwrites a name the request binds.

## Supported parameter types

A parameter travels as its name, a type tag and its value in that tag's encoding, so a client in any language binds the types the tags define ([parameter tags](../Protocol/values.md#parameter-tags)): `STRING`, `BOOL`, `INT8`, `INT16`, `INT32`, `INT64`, `FLOAT64`, `DECIMAL`, `GUID`, `DATETIME`, `DATEONLY`, `TIMEONLY`, `BYTES` and `VECTOR`, or NULL. Each client's guide gives the type of its language that binds each tag, at the links above.

- A `VECTOR` parameter keeps its 32-bit floating-point components as sent. The field or the query it meets checks its dimension and that its values are finite.
- A `STRING` parameter is text strict UTF-8 can carry. Text that holds an unpaired UTF-16 surrogate is refused, by an embedded engine and by every client before it sends the request, while a surrogate pair such as an emoji is accepted. A value is never written with U+FFFD in place of what it held ([strict UTF-8](../Protocol/framing.md#strict-utf-8)).
- A NULL parameter is no value, as `= NULL` is.
- A value of a type the client has no tag for is refused, or converted as its guide says. Convert it to a tagged type first when the statement needs the exact wire type.
- A parameter in a computed `SELECT` item gives the column its tag's type: an `INT8` parameter projects an `INT8` column, a `DECIMAL` one a `DECIMAL` column, and so on for every tag. Bytes stay bytes rather than Base64 text, and a vector stays its components. A NULL binding takes the type of the value beside it, so `COALESCE([GuidField], @null)` stays a `GUID`, and projected alone it is a `STRING`.

### Dates and times

- A `DATETIME` parameter is an instant and the offset of the clock it was written in. A projection that reads its wall clock (`EXTRACT('day', …)`, `DATE_TRUNC`, a conversion to `DATEONLY` or `TIMEONLY`) sees the date and time at that offset.
- A client binds a date and time its language holds without an offset at offset zero, so a statement binds the same instant on every host.
- A `STRING` parameter where MQL expects a `DATETIME`, `DATEONLY` or `TIMEONLY` is read only in the ISO 8601 forms of [temporal text](document-literals.md#temporal-text). Culture-shaped text such as `'06/15/2024'` is refused, with [`TYPE_MISMATCH`](errors.md#type_mismatch) where it is compared and [`INVALID_VALUE`](errors.md#invalid_value) where it is written.
- That text keeps an explicit offset, and text without one, such as `'2024-06-15T14:30:00'`, is UTC on every host. The rule is the same for filters, document values and primary keys, temporal clauses, `CAST(... AS DATETIME)` and `TO_TIMESTAMP`.
- A `DATEONLY` or `TIMEONLY` also accepts a timestamp's text, such as `'0001-01-01 00:00:00'`, and takes its written date or time. Text that writes only a time of day (`'10:00:00'`) is no `DATEONLY` and no `DATETIME`, and is never read as a time on the current date. Text that writes only a date is no `TIMEONLY`.
- An explicit offset is kept, and a timestamp whose UTC instant lies outside the representable range is refused.

### Every run checks its values

A statement the server keeps parsed checks each run's values afresh, by the rule a first run applies. A value accepted on an earlier run never lets a later one through: a narrow integer, text that names a `BOOL`, a `GUID` or a date, and a finite `DECIMAL` do not admit a later value of the same language type that is out of range, does not parse or is not finite. When several values are refused, a later run reports the refusal a first run of the same values reports.

- A plan is reused only for the same names, types and NULL shape of the bindings, in any order. A change to a collection's schema, including a drop and a re-create under the same name, gives the next run a new plan.
- `NOW` and the parameters are bound afresh for every run.

A parameter is checked against the field it is compared with, on a first run and on every later one:

- in an `EXISTS` or `NOT EXISTS` subquery, against the inner collection's field, not a field of the same name on the outer collection;
- in `HAVING`, against the grouped result's columns and the aggregates' aliases, not a field of the source;
- in an aggregate's `FILTER (WHERE ...)` over a `JOIN`, against the field its qualifier names, and in a `WHERE` after a join likewise;
- in a path that subtypes declare differently, against every subtype's declaration ([subtypes](polymorphism.md#same-extension-name-in-more-than-one-subtype)).

A statement keeps the values it was sent. An embedded program that reuses its buffers after the call returns does not change the values of a result it is still reading.

### Coercion edge cases

- **Wherever an integer is expected, a whole number of any numeric type binds it.** A key, an integer field of a document literal or a filter, `LIMIT`, `SKIP` and `EXPECTED REVISION` accept a `DECIMAL`, a floating-point value or integer text whose value is a whole number in the place's range, whatever its scale. A `DECIMAL` `7.0` finds the document whose `INT64` key is `7`, and a `DECIMAL` `1` is `LIMIT 1`. A client that binds a 64-bit unsigned value as a `DECIMAL` relies on this rule. A fraction, a value that is not finite and a value outside the place's range are refused.
- **An integer field takes an exact whole number within its range.** A floating-point fraction stays invalid even where conversion to `DECIMAL` would round it to zero or to another integer. For `INT64`, the floating-point value `-2^63` is accepted and `+2^63` is refused. Numeric text is checked without rounding through `DECIMAL`: `'1e-40'` and `'1.00000000000000000000000000001'` are refused, while the whole number `'100e-2'` is accepted when its value fits the field.
- **A `BOOL` field takes the integers `0` and `1`**, of every integer tag, and the text `'true'`, `'false'`, `'1'` and `'0'` in any case. It refuses floating-point and `DECIMAL` values, so `1.0` sent as a `FLOAT64` or a `DECIMAL` fails.
- **NaN and the infinities depend on the target type.** `FLOAT32` and `FLOAT64` fields store them, and so do their text spellings `'NaN'`, `'+Infinity'` and `'-Infinity'`. `DECIMAL` and the integer types refuse them, since `DECIMAL` has no such value and an integer takes only a whole number. The check that validates a statement and the write that stores its values apply the same rule.
- **`DECIMAL` refuses a finite floating-point value or numeric text outside its range.** A `FLOAT64` written to a `DECIMAL` field stores the `DECIMAL` its canonical text names, so `0.1` stores `0.1`. A client that binds a 32-bit float as the `FLOAT64` holding its exact value stores that value's decimal: `0.1` as a 32-bit float stores `0.10000000149011612`.
- **Floating-point expressions keep their IEEE results**, and NaN orders above every other number and equals itself, in every comparison, aggregate, join, plan and expression ([floating-point NaN and infinities](queries.md#floating-point-nan)). An integer or `DECIMAL` overflow, a conversion to an integer or a `DECIMAL` that cannot hold the value, and a `ROUND` scale out of its range are errors, which `TRY` and `TRY_CAST` turn into NULL. Integer arithmetic and `MOD` produce an `INT64`, a `MOD` column takes the promoted type of its operands, and `TO_DECIMAL` always gives a `DECIMAL`.

## Sites that accept `@parameters`

| Clause | Example |
|--------|---------|
| `WHERE`, `HAVING`, `IN` and `MATCH` values | `WHERE [X] = @x`, `HAVING [Total] > @min`, `WHERE [S] IN (@a, @b)`, `MATCH ([P] > @min)` |
| A document literal's values | `INSERT INTO [C] ([X]: @x)`, `UPDATE [C] SET ([X]: @x) …` |
| `LIMIT` and `SKIP` | `SKIP @offset LIMIT @pageSize` |
| `AS OF` and `IN BETWEEN` | `FROM [C] AS OF @ts`, `FROM [C] IN BETWEEN @from AND @to` |
| `VALID FROM` and `VALID TO` of `INSERT` and `UPDATE` | `INSERT … VALID FROM @vf TO @vt`, `UPDATE … VALID FROM @vf` |
| `DELETE … AT` | `DELETE FROM [C] WHERE [Id] = @id AT @cutoff` |
| `EXPECTED REVISION` of `UPDATE` and `REPLACE` | `… EXPECTED REVISION @rev` |
| A `SUBSCRIBE` filter | `SUBSCRIBE TO [App].[Items] WHERE [Value] >= @minimum` |
| The id of `UNSUBSCRIBE` | `UNSUBSCRIBE @subId` |
| The `GUID` of `JOIN TRANSACTION` | `JOIN TRANSACTION @id` ([distributed transactions](transactions.md#distributed-cross-connection-transactions)) |
| `WITH PASSWORD` of `CREATE USER` and `ALTER USER` | `CREATE USER [alice] WITH PASSWORD @password` ([user administration](auth-admin.md)) |
| The text and position of `COMPLETE` and `VALIDATE` | `COMPLETE @text AT @position`, `VALIDATE @text` ([editor assistance](editor-assistance.md)) |

A missing parameter fails with [`UNKNOWN_PARAMETER`](errors.md#unknown_parameter), and a value the place cannot take with [`TYPE_MISMATCH`](errors.md#type_mismatch) or [`INVALID_VALUE`](errors.md#invalid_value), when the statement runs ([coercion edge cases](#coercion-edge-cases)). Text that names no number, compared with a number, matches nothing, as the same literal does ([numeric text](document-literals.md#numeric-text)). A parameter in a document literal is checked when the statement runs, against the field it is written to.

## Common mistakes

### A parameter is no name

A parameter stands where a value goes. A collection or a field is a name, which the statement's text holds in brackets:

```sql
-- fails with SYNTAX_ERROR
FROM @collection;
```

Build the name into the text instead, writing it as [a bracketed name](syntax.md#characters-in-a-bracketed-name), and keep the values in parameters.

### A parameter in quotes is text

`WHERE [Sku] = '@sku'` compares with the four characters `@sku` and binds nothing, so it matches no product:

```sql
FROM [Shop].[Products] WHERE [Sku] = '@sku' SELECT [Sku];
```

Returns:

| Sku |
|---|

## See also

- [Queries](queries.md) — where a filter's values go
- [Insert, update and delete](dml.md) — the values a write takes
- [Document literals](document-literals.md) — the values a statement's text holds
- [Values](../Protocol/values.md#parameter-tags) — the wire encoding of each tag
