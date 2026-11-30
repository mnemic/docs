# Document literals

Write a document's values in MQL's own literal syntax: fields in brackets, objects in parentheses and arrays in square brackets.

A document literal is the `(...)` an `INSERT`, `UPDATE`, `REPLACE` or `ON CONFLICT DO UPDATE` writes. It is no JSON: each field is `[Field]: value`, an object is another `(...)` and an array is `[...]`.

This page's examples also need:

```sql
BEGIN MIGRATION 1;

CREATE COLLECTION [Shop].[Bundles] WITH SCHEMA (
  [Id] INT32 PRIMARY KEY,
  [Name] STRING NOT NULL,
  [Parts] ARRAY OBJECT ([Sku] STRING NOT NULL, [Quantity] INT32 NOT NULL)
    WITH SUBTYPE [standard] ()
    WITH SUBTYPE [cable] ([LengthCm] INT32),
  [Offer] OBJECT ([Label] STRING)
    WITH SUBTYPE [discount] ([Percent] INT32)
    WITH SUBTYPE [gift] ([Sku] STRING),
  [Price] STRING PINNED REFERENCES [Shop].[Prices],
  [Alternatives] ARRAY STRING PINNED REFERENCES [Shop].[Prices]
);

COMMIT MIGRATION;
```

## Write a document

<a id="syntax-2-document-literals"></a>
<a id="detailed-syntax-and-execution"></a>
<a id="document-literals-1"></a>

Name each field in brackets, then a colon and its value, and separate the fields with commas:

```sql
INSERT INTO [Shop].[Products] (
  [Sku]: 'HOM-3003',
  [Name]: 'Tea towel set',
  [Price]: 190.50,
  [Stock]: 25,
  [Tags]: ['cotton', 'kitchen'],
  [Dimensions]: ([Width]: 500, [Height]: 700, [Depth]: 5)
);

FROM [Shop].[Products]
WHERE [Sku] = 'HOM-3003'
SELECT [Sku], [Price], [Tags], [Dimensions], [Embedding];
```

Returns:

| Sku | Price | Tags | Dimensions | Embedding |
|---|---|---|---|---|
| 'HOM-3003' | 190.50 | ['cotton', 'kitchen'] | ([Width]: 500, [Height]: 700, [Depth]: 5) | NULL |

- A field the literal leaves out takes its default, or NULL when it declares none, so `[Embedding]` reads NULL here.
- A literal names each field once, compared without regard to case, at every level and in a `SUBTYPE` literal. A field named twice is [`DUPLICATE_NAME`](errors.md#duplicate_name), and so is an `UPDATE` or `ON CONFLICT DO UPDATE` SET list that assigns one field twice.
- One literal holds at most 1,024 fields, as a stored schema does, and each nested object holds at most 1,024 more. The parser refuses the next field before it reads it.

## Values

| Type | Written as | Example |
|------------|--------|---------|
| `STRING` | Single quotes, with a quote doubled ([strings](syntax.md#strings)) | `'text'`, `'O''Brien'` |
| A number | Decimal digits ([numbers](syntax.md#numbers)) | `123`, `-45`, `3.14` |
| `DECIMAL` | A number or [numeric text](#numeric-text). Its scale is kept. | `12.50`, `'12.50'` |
| `BOOL` | `TRUE` or `FALSE`, or the text `'true'`, `'false'`, `'1'` or `'0'` in any case. The numbers `1` and `0` are refused. | `TRUE`, `'true'` |
| `GUID` | Text: hyphenated, 32 hexadecimal digits, or in braces or parentheses | `'550e8400-e29b-41d4-a716-446655440000'` |
| `BYTES` | Base64 text only, never hexadecimal: `'0x0102'` is read as Base64 or refused. ASCII white space is ignored, and the bits of the last character that no byte holds are zero (`'AQ=='`, never `'AR=='`). | `'AQID'`, the bytes 01 02 03 |
| `VECTOR` | `VECTOR[...]` of numbers. A plain `[...]` is an array, which a `VECTOR(n)` field refuses with [`TYPE_MISMATCH`](errors.md#type_mismatch). | `VECTOR[0.1, 0.2, 0.3]` |
| An enum value | The member's value as a number or its text, never its label ([enums](enums.md)) | `2`, `'2'` |
| `NULL` | The keyword | `NULL` |
| The field's default | `DEFAULT`, as a field's whole value only: its declared default, or NULL when it declares none ([DEFAULT](dml.md#default)) | `[Stock]: DEFAULT` |
| `DATETIME` | ISO 8601 [temporal text](#temporal-text) or `NOW`. Text without an offset is UTC. | `'2024-01-15T10:30:00Z'`, `'2024-01-15 10:30:00+02:00'`, `NOW` |
| `DATEONLY` | `'yyyy-MM-dd'`, the date a timestamp writes, or `NOW` | `'2025-01-02'` |
| `TIMEONLY` | `'HH:mm'`, `'HH:mm:ss'`, `'HH:mm:ss.fffffff'` with one to seven fraction digits, the time a timestamp writes, or `NOW` | `'10:30'`, `'10:30:15.25'` |
| A parameter | `@name` ([parameters](parameters.md)) | `@sku` |
| An object | Parentheses ([objects](#objects)) | `([Width]: 500, [Height]: 700)` |
| `ARRAY` | Square brackets ([arrays](#arrays)) | `['red', 'blue']` |
| `ARRAY OBJECT` | Square brackets around objects | `[([Sku]: 'A'), ([Sku]: 'B')]` |
| A subtype's object | `SUBTYPE [name]` before the object ([subtypes](#subtypes)) | `SUBTYPE [discount] ([Percent]: 10)` |
| A pinned reference | `PIN(key, revision)`, and an array of them in brackets ([pinned references](#pinned-references)) | `PIN('CMP-1101', 1)` |

A number follows the [exact `DECIMAL` literal rules](syntax.md#numbers) before it converts to the field's type. A value that `DECIMAL` would round or lose is refused while the statement is parsed, also inside nested objects and arrays.

<a id="numeric-text"></a>

### Numeric text

Numeric text is a string read as a number: one written to a numeric field, element or key, compared with a number, or converted by `CAST` or `TRY_CAST`. It has one grammar:

- optional white space around it, an optional leading `+` or `-`, decimal digits with an optional decimal point, and an optional exponent of `e` or `E`, an optional sign and digits;
- `NaN` and `Infinity` too, for a `FLOAT32` or `FLOAT64` destination.

A group separator (`'1,000'`), a currency symbol (`'¤8'`), parentheses for a negative (`'(5)'`), a trailing sign (`'5-'`) and hexadecimal (`'0x10'`) name no number. Written to a numeric field or key they are [`INVALID_VALUE`](errors.md#invalid_value), compared with a number they match nothing, and `TRY_CAST` reads them as NULL.

Numeric text written to `FLOAT32` or `FLOAT64` is read in the destination type, including array elements and string parameters. A small value such as `'1e-40'` for `FLOAT32` or `'1e-300'` for `FLOAT64` keeps its floating-point value instead of rounding through `DECIMAL` to zero.

### Integer fields

An integer field or key refuses fractional numeric text, including a primitive array's elements and an `ON CONFLICT` probe. Text such as `'1e-40'` or `'1.00000000000000000000000000001'` cannot become an integer by rounding through `DECIMAL`. Whole-number text such as `'100e-2'` or `'1.0'` is accepted when it fits the field's width.

### A value written to a field of another type

- **A number written to a `STRING` field or element**, as a literal, a parameter or an assignment expression, stores its canonical text: the text `CAST(... AS STRING)` renders and a comparison with a `STRING` reads ([comparison value notes](queries.md#comparison-value-notes)). A `FLOAT64` negative zero stores `'0'`, a `DECIMAL` keeps its scale (`1.0`), and a `FLOAT32` reads as the `FLOAT64` that holds its exact value. NaN and the infinities have no text and are [`INVALID_VALUE`](errors.md#invalid_value).
- **Every other scalar written to a `STRING` field** stores its cast text: a `BOOL` `'true'` or `'false'`, a `DATETIME`, `DATEONLY` or `TIMEONLY` its ISO 8601 round-trip text (`'2024-06-15T10:00:00.0000000+02:00'`, `'2024-06-15'`, `'10:30:00.0000000'`), a `GUID` its hyphenated text and `BYTES` their Base64 text.
- **A `FLOAT64` written to a `DECIMAL` field or element**, as a parameter or an assignment expression, stores the `DECIMAL` its canonical text names, the number `CAST(... AS DECIMAL)` gives ([computed projections](functions.md#computed-projections)). A `FLOAT64` parameter `0.1` stores `0.1`.
- **A `FLOAT32` written to a `DECIMAL` field** stores the `DECIMAL` of the `FLOAT64` that holds its exact value, so a 32-bit float parameter `0.1` stores `0.10000000149011612`. NaN, the infinities and a magnitude of 2^96 or more have no `DECIMAL` and are `INVALID_VALUE`.

### Temporal text

A temporal string is read only in its ISO 8601 forms, the same on every host and in every culture. That holds in a document literal, a parameter, a comparison, `CAST`, `TO_TIMESTAMP` and a field default:

- a date is `yyyy-MM-dd`: a four-digit year and a two-digit month and day;
- a time of day is `HH:mm`, `HH:mm:ss`, or `HH:mm:ss` followed by `.` and one to seven fraction digits, on a 24-hour clock;
- a timestamp is a date alone, which names its midnight, or a date and a time of day joined by `T` or one space. It may end with `Z` or a `±HH:mm` offset of two-digit hours and minutes. A timestamp without an offset is UTC, never the server's local time. Other offset spellings (`+0200`, `-0530`, `+2:00`, `+02`) name no timestamp.

Culture-shaped text names no value: `'01/02/2025'`, `'2024-06-15T10:00:00+0200'`, `'2025-1-2'`, `'June 15, 2024'`, `'Sat, 15 Jun 2024 10:00:00 GMT'` and `'10:00 PM'`. Such a literal is [`INVALID_VALUE`](errors.md#invalid_value), and a parameter is refused as [parameters](parameters.md#dates-and-times) says.

A `DATEONLY` reads a timestamp's date and a `TIMEONLY` its time of day as written, never shifted to UTC or the server's zone: `'2025-01-02T23:30:00-05:00'` stores 2025-01-02 and 23:30. A time of day alone is no `DATEONLY` or `DATETIME`, and a date alone is no `TIMEONLY`.

## Objects

<a id="nested-objects"></a>

An object is a `(...)` of its own fields, nested as deep as the schema nests:

```sql
UPDATE [Shop].[Products]
SET ([Dimensions]: ([Width]: 120, [Height]: 90, [Depth]: 110))
WHERE [Sku] = 'HOM-3002';

FROM [Shop].[Products] WHERE [Sku] = 'HOM-3002' SELECT [Sku], [Dimensions];
```

Returns:

| Sku | Dimensions |
|---|---|
| 'HOM-3002' | ([Width]: 120, [Height]: 90, [Depth]: 110) |

`()` is an object with no fields. A path reads one field of an object, `[Dimensions].[Width]` ([nested field access](queries.md#nested-field-access)).

## Arrays

An array is a `[...]` of its elements, and an `ARRAY OBJECT` is an array of objects:

```sql
INSERT INTO [Shop].[Bundles] (
  [Id]: 1,
  [Name]: 'Desk set',
  [Parts]: [
    SUBTYPE [standard] ([Sku]: 'CMP-1101', [Quantity]: 1),
    SUBTYPE [standard] ([Sku]: 'CMP-1102', [Quantity]: 2)
  ]
);

UPDATE [Shop].[Products] SET ([Tags]: ['wireless', 'bluetooth']) WHERE [Sku] = 'ELE-2001';

FROM [Shop].[Products] WHERE [Sku] = 'ELE-2001' SELECT [Sku], [Tags];
```

Returns:

| Sku | Tags |
|---|---|
| 'ELE-2001' | ['wireless', 'bluetooth'] |

- `[]` is an empty array, which differs from NULL.
- An array's element is never NULL: `['a', NULL]` is [`INVALID_VALUE`](errors.md#invalid_value).
- `ALTER [Tags] (APPEND ['new'])` in a SET list changes an array in place instead of replacing it ([editing arrays](arrays.md#editing-arrays)).
- A filter tests each element with `[]`, `WHERE [Tags][] = 'wireless'` ([array queries](arrays.md)).

## Subtypes

<a id="polymorphic-sub-documents"></a>

A field whose object has subtypes takes `SUBTYPE [name]` before each object, and so does each element of an `ARRAY OBJECT` with subtypes ([objects with subtypes](polymorphism.md#objects-with-subtypes)):

```sql
INSERT INTO [Shop].[Bundles] (
  [Id]: 2,
  [Name]: 'Cable kit',
  [Parts]: [
    SUBTYPE [standard] ([Sku]: 'CMP-1101', [Quantity]: 1),
    SUBTYPE [cable] ([Sku]: 'CMP-1102', [Quantity]: 1, [LengthCm]: 150)
  ],
  [Offer]: SUBTYPE [discount] ([Label]: 'Spring', [Percent]: 10)
);

FROM [Shop].[Bundles]
WHERE [Id] = 2
SELECT [Name], [Offer].[Label] AS [Label], [Offer].[Percent] AS [Percent];
```

Returns:

| Name | Label | Percent |
|---|---|---|
| 'Cable kit' | 'Spring' | 10 |

A document of a collection with subtypes names its subtype in the statement instead, `INSERT INTO [Shop].[Payments] SUBTYPE [card] (...)` ([insert a document of a subtype](polymorphism.md#insert-a-document-of-a-subtype)).

## Pinned references

A field declared `PINNED REFERENCES` holds `PIN(key, revision)`: the key of a document of a temporal collection and the revision of it that the field keeps. An array of pins takes a `PIN` for every element ([pinned references](ddl.md#pinned-references-pinned-references)):

```sql
UPDATE [Shop].[Bundles]
SET ([Price]: PIN('CMP-1101', 1), [Alternatives]: [PIN('ELE-2001', 1), PIN('ELE-2001', 2)])
WHERE [Id] = 1;

FROM [Shop].[Bundles]
WHERE [Id] = 1
SELECT [Price].[Id] AS [Sku], [Price].[Revision] AS [Revision];
```

Returns:

| Sku | Revision |
|---|---|
| 'CMP-1101' | 1 |

A `PIN` may stand in a subtype's field too, beside the subtype's other fields.

## Assignment expressions

<a id="syntax-assignment-expressions"></a>
<a id="assignment-expressions-1"></a>

An `UPDATE` SET list also takes a copy of a field, such as `[Target]: [Source]` or `[Target]: [Address].[City]`, and an expression in parentheses, such as `[Total]: ([Price] * [Qty])`. An expression reads the row as it was before the statement:

```sql
UPDATE [Shop].[Products] SET ([Stock]: ([Stock] + 5)) WHERE [Sku] = 'HOM-3002';

FROM [Shop].[Products] WHERE [Sku] = 'HOM-3002' SELECT [Sku], [Stock];
```

Returns:

| Sku | Stock |
|---|---|
| 'HOM-3002' | 5 |

- After `:` a `[` whose text begins as a value does opens an array ([square brackets](syntax.md#square-brackets-names-and-arrays)). `[1]`, `[TRUE]`, `[NULL]`, `[DEFAULT]`, `[@value]`, `['text']`, `[]` and an array that begins with a comment are arrays.
- An array that holds `DEFAULT` is refused, since `DEFAULT` is a field's whole value and never an element ([DEFAULT](dml.md#default)).
- To copy a field whose name begins as a value does, use parentheses: `[Target]: ([TRUE])`, `[Total]: ([1st]) + 1`. An array that the statement goes on with `.` or an operator is refused with that advice.
- The canonical printer writes parentheses around a copy of a field alone and around every expression whose first name begins as a value does.
- `()` and `([Field]: value)` are objects, and every other value in parentheses is an expression. `INSERT` refuses an expression that reads an existing row.
- A SET list also takes `ALTER [Tags] (APPEND ['new'])` beside value assignments. It changes an existing array and is no value ([editing arrays](arrays.md#editing-arrays)), with its own rules for `INSERT`, `REPLACE` and defaults.

## Common mistakes

### A JSON object is no document literal

A JSON object is a [`SYNTAX_ERROR`](errors.md#syntax_error):

```sql
-- fails with SYNTAX_ERROR
INSERT INTO [Shop].[Customers] {"Id": 4, "Name": "Dana Ruiz", "Country": "ES", "Since": "2026-01-05"};
```

Write each field in brackets and each text in single quotes:

```sql
INSERT INTO [Shop].[Customers] ([Id]: 4, [Name]: 'Dana Ruiz', [Country]: 'ES', [Since]: '2026-01-05');
```

### An enum field takes the value, not the label

An enum field takes the member's value, `[Status]: 2`, and its label is [`INVALID_VALUE`](errors.md#invalid_value):

```sql
-- fails with INVALID_VALUE
UPDATE [Shop].[Orders] SET ([Status]: 'Paid') WHERE [CustomerId] = 3;
```

A filter `WHERE [Status] = 'Paid'` fails with [`INVALID_VALUE`](errors.md#invalid_value) too, because the label is no member's value. `ENUM_VALUE` converts a label to its value ([enums](enums.md#write-and-filter-enum-values)).

## See also

- [Insert, update and delete](dml.md) — the statements that write documents
- [Subtypes](polymorphism.md) — collections and objects with subtypes
- [Collections and fields](ddl.md) — declaring `OBJECT` and `ARRAY` fields
- [Parameters](parameters.md) — values sent beside a statement's text
