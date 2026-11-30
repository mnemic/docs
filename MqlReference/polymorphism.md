# Subtypes

Store documents of several kinds in one collection, each kind with fields of its own, and query them together or one kind at a time.

The examples run in order on the [sample database](sample-database.md), whose schema level is 1, and each `COMMIT MIGRATION` raises the level by one ([migrations](migrations.md)).

## What it is

A collection with subtypes holds documents that share its base fields, and each document has one subtype, which adds fields of its own. The sample database's `[Shop].[Payments]` has two: a `[card]` payment holds the card's last four digits, and an `[invoice]` payment the days the customer has to pay:

```sql
FROM [Shop].[Payments] ORDER BY [Amount] SELECT SUBTYPE, [Amount], [Last4], [DueDays];
```

Returns:

| _type | Amount | Last4 | DueDays |
|---|---|---|---|
| 'card' | 690 | '1881' | NULL |
| 'invoice' | 1490 | NULL | 30 |
| 'card' | 3870 | '4242' | NULL |

A field a document's subtype lacks reads NULL. An `OBJECT` field, or the objects of an array, can have subtypes too ([objects with subtypes](#field-level-polymorphism-polymorphic-sub-documents)).

Each client's way to read documents of several subtypes as its own types: [.NET](../Clients/DotNet/types.md#subtypes), [TypeScript](../Clients/TypeScript/types.md#subtypes), [Python](../Clients/Python/types.md#subtypes), [Go](../Clients/Go/types.md#subtypes), [Java](../Clients/Java/types.md#subtypes), [Rust](../Clients/Rust/types.md#subtypes) and [PHP](../Clients/PHP/types.md#subtypes).

<a id="collection-level-polymorphism"></a>

## Create a collection with subtypes

`WITH SUBTYPE` after the collection's schema declares a subtype and the fields it adds, once per subtype ([CREATE COLLECTION](ddl.md#create-collection)):

```
CREATE COLLECTION <collection> WITH SCHEMA ( <field definition> [, ...] )
    WITH SUBTYPE <subtype> ( [<field definition> [, ...]] ) ...
```

```sql
BEGIN MIGRATION 1;

CREATE COLLECTION [Shop].[Shipments] WITH SCHEMA (
  [Id] GUID PRIMARY KEY SEQUENTIAL,
  [OrderId] GUID NOT NULL REFERENCES [Shop].[Orders]
)
WITH SUBTYPE [parcel] ([Carrier] STRING NOT NULL, [Weight] INT32 NULLABLE)
WITH SUBTYPE [pickup] ([Store] STRING NOT NULL);

COMMIT MIGRATION;
```

The collection's first field is its discriminator, `_type`, a required `STRING` that holds each document's subtype. A subtype's field list may be empty, `()`, and the fields of different subtypes may share a name ([same extension name](#same-extension-name-in-more-than-one-subtype)).

## Insert a document of a subtype

An insert into a collection with subtypes names the subtype of its documents with `SUBTYPE`, and gives its base fields and its subtype's fields together:

```sql
INSERT INTO [Shop].[Payments] SUBTYPE [card] (
  [Id]: '30000000-0000-4000-8000-000000000004',
  [OrderId]: '10000000-0000-4000-8000-000000000004', [Amount]: 3980, [Last4]: '0005'
)
RETURNING [_type], [Amount], [Last4];
```

Returns:

| _type | Amount | Last4 |
|---|---|---|
| 'card' | 3980 | '0005' |

An insert without `SUBTYPE` fails with [`INVALID_STATEMENT`](errors.md#invalid_statement), since every document has a subtype:

```sql
-- fails with INVALID_STATEMENT
INSERT INTO [Shop].[Payments] ([OrderId]: '10000000-0000-4000-8000-000000000004', [Amount]: 10);
```

One statement inserts one subtype, so a row list takes one statement per subtype ([multi-row INSERT](dml.md#multi-row-insert)).

<a id="querying-by-subtype"></a>

## Query documents by subtype

In `WHERE` the `SUBTYPE` keyword tests a document's subtype with `IS`, `IS NOT` and `IN`, and in `SELECT` and `ORDER BY` it reads it:

```sql
FROM [Shop].[Payments] WHERE SUBTYPE IS [card] ORDER BY [Amount] SELECT [Amount], [Last4];
```

Returns:

| Amount | Last4 |
|---|---|
| 690 | '1881' |
| 3870 | '4242' |
| 3980 | '0005' |

```sql
FROM [Shop].[Payments]
WHERE SUBTYPE IN ([card], [invoice]) AND [Amount] > 1000
ORDER BY SUBTYPE ASC, [Amount] DESC
SELECT SUBTYPE, [Amount];
```

Returns:

| _type | Amount |
|---|---|
| 'card' | 3980 |
| 'card' | 3870 |
| 'invoice' | 1490 |

- `SUBTYPE IS NOT [card]` matches the documents of every other subtype, and `SUBTYPE IS @t` takes the name from a parameter, as every subtype test does wherever it takes a name.
- `SELECT SUBTYPE` projects the column `_type`, which a plain read (`FROM [Shop].[Payments]`, `SELECT *`) carries first. It holds the subtype's name as the schema declares it, whatever case the insert wrote.
- `SUBTYPE` takes no alias: `SELECT SUBTYPE AS [Kind]` is a [`SYNTAX_ERROR`](errors.md#syntax_error). Rename the column by its field name instead, as in `SELECT [_type] AS [Kind], [Amount]` or `GROUP BY SUBTYPE SELECT [_type] AS [Kind], COUNT(*) AS [N]`.
- A subtype's field reads NULL in a document of another subtype, so `WHERE [Last4] = '4242'` finds only card payments.
- `GROUP BY SUBTYPE` groups the documents by their subtype, and `COUNT(*)` counts each ([aggregation](aggregation.md)).

An unknown subtype name fails with [`UNKNOWN_OBJECT`](errors.md#unknown_object) instead of matching nothing, so a misspelled name never passes unnoticed:

```sql
-- fails with UNKNOWN_OBJECT
FROM [Shop].[Payments] WHERE SUBTYPE IS [crad];
```

The message lists the subtypes the collection has: `Unknown subtype 'crad'. Known subtypes: card, invoice.` Every statement that names a subtype reports it so: an insert, a filter over the collection or over an input that holds it, a `MATCH` body and a partial index.

## Update and delete documents of subtypes

UPDATE and DELETE work on every subtype. A base field changes in any document, and a subtype's field in documents of that subtype:

```sql
UPDATE [Shop].[Payments] SET ([Amount]: 1590) WHERE SUBTYPE IS [invoice];

UPDATE [Shop].[Payments] SET ([DueDays]: [DueDays] + 15) WHERE SUBTYPE IS [invoice];

DELETE FROM [Shop].[Payments] WHERE SUBTYPE IS [card] AND [Amount] > 3900;

FROM [Shop].[Payments] ORDER BY [Amount] SELECT SUBTYPE, [Amount], [DueDays];
```

Returns:

| _type | Amount | DueDays |
|---|---|---|
| 'card' | 690 | NULL |
| 'invoice' | 1590 | 45 |
| 'card' | 3870 | NULL |

An expression in `SET` reads the whole document, so base fields and subtype fields can read each other. An UPDATE, REPLACE or UPSERT that assigns a subtype's field checks each matched document by its own subtype ([write validation](#pitfall-same-named-subtype-objects-retain-their-own-write-validation)).

## Change a collection's subtypes

A migration adds a subtype, adds fields to one, renames one or drops one ([ALTER COLLECTION](ddl.md#alter-collection)):

```sql
BEGIN MIGRATION 2;

ALTER COLLECTION [Shop].[Payments] ADD SUBTYPE [voucher] ([Code] STRING NOT NULL);
ALTER COLLECTION [Shop].[Payments] ADD SUBTYPE [card] ([Brand] STRING NOT NULL DEFAULT 'unknown');
ALTER COLLECTION [Shop].[Shipments] RENAME SUBTYPE [pickup] TO [collect];

COMMIT MIGRATION;
```

| Statement | What it does |
|---|---|
| [`ADD SUBTYPE`](ddl.md#add-subtype) | Adds a subtype, or adds fields to one the collection has. Every stored version of the subtype, including history, takes each field's default, or NULL. |
| [`ADD SUBTYPE ... FOR EXISTING DOCUMENTS`](ddl.md#make-a-collection-polymorphic) | Gives a collection without subtypes its first one, which every document takes. |
| [`RENAME SUBTYPE`](ddl.md#rename-a-subtype) | Renames a subtype in the catalog and in every stored version. |
| [`DROP SUBTYPE`](ddl.md#drop-subtype) | Removes a subtype and deletes its documents. |
| [`DROP FIELD SUBTYPE`, `RENAME FIELD SUBTYPE`, `ALTER FIELD SUBTYPE`](ddl.md#alter-collection) | Change a field one subtype adds. |

A collection without subtypes becomes polymorphic once a migration names the subtype its documents take:

```sql
BEGIN MIGRATION 3;

ALTER COLLECTION [Shop].[Customers] ADD SUBTYPE [person] () FOR EXISTING DOCUMENTS;
ALTER COLLECTION [Shop].[Customers] ADD SUBTYPE [company] ([VatNumber] STRING NOT NULL);

COMMIT MIGRATION;
```

A `NOT NULL` field without a default fails with [`DOCUMENT_PAYLOAD_INVALID`](errors.md#document_payload_invalid) while documents of the subtype exist ([ADD SUBTYPE](ddl.md#add-subtype)). `RENAME SUBTYPE` fails with [`DEPENDENT_OBJECTS_EXIST`](errors.md#dependent_objects_exist) while a CHECK, computed field, partial index, view, materialized view or trigger names the subtype ([rename a subtype](ddl.md#rename-a-subtype)).

<a id="field-level-polymorphism-polymorphic-sub-documents"></a>

## Objects with subtypes

An `OBJECT` field, or the objects of an `ARRAY OBJECT` field, can have subtypes of their own. Each value then has one subtype, which adds fields to the object's own:

```
<name> OBJECT ( <field definition> [, ...] ) WITH SUBTYPE <subtype> ( [<field definition> [, ...]] ) ...
<name> ARRAY OBJECT ( <field definition> [, ...] ) WITH SUBTYPE <subtype> ( [<field definition> [, ...]] ) ...
```

```sql
BEGIN MIGRATION 4;

CREATE COLLECTION [Shop].[Kits] WITH SCHEMA (
  [Id] INT32 PRIMARY KEY,
  [Offer] OBJECT ([Label] STRING)
    WITH SUBTYPE [discount] ([Percent] INT32)
    WITH SUBTYPE [gift] ([Sku] STRING),
  [Parts] ARRAY OBJECT ([Sku] STRING NOT NULL, [Quantity] INT32 NOT NULL)
    WITH SUBTYPE [standard] ()
    WITH SUBTYPE [cable] ([LengthCm] INT32)
);

COMMIT MIGRATION;
```

A document literal names each value's subtype with `SUBTYPE` before its object:

```sql
INSERT INTO [Shop].[Kits] (
  ([Id]: 1,
   [Offer]: SUBTYPE [discount] ([Label]: 'Spring', [Percent]: 10),
   [Parts]: [
     SUBTYPE [standard] ([Sku]: 'CMP-1101', [Quantity]: 1),
     SUBTYPE [cable] ([Sku]: 'CMP-1102', [Quantity]: 2, [LengthCm]: 150)
   ]),
  ([Id]: 2,
   [Offer]: SUBTYPE [gift] ([Label]: 'Mug', [Sku]: 'HOM-3002'),
   [Parts]: [SUBTYPE [standard] ([Sku]: 'ELE-2001', [Quantity]: 1)])
);
```

<a id="filtering-and-sorting-on-polymorphic-extension-fields"></a>

A path reads the fields a value's subtype adds, and a value of another subtype reads NULL. `MATCH` tests an array's elements by their subtype:

```sql
FROM [Shop].[Kits]
WHERE [Parts][] MATCH (SUBTYPE IS [cable] AND [LengthCm] > 100)
SELECT [Id], [Offer].[Percent] AS [Percent];
```

Returns:

| Id | Percent |
|---|---|
| 1 | 10 |

```sql
FROM [Shop].[Kits] ORDER BY [Id] SELECT [Id], [Offer].[Label] AS [Label], [Offer].[Sku] AS [Gift];
```

Returns:

| Id | Label | Gift |
|---|---|---|
| 1 | 'Spring' | NULL |
| 2 | 'Mug' | 'HOM-3002' |

- A filter on an `ARRAY OBJECT`'s subtype field matches when any element matches: `WHERE [Parts][].[LengthCm] > 100`.
- `SUBTYPE IS` works inside a `MATCH` body, tested per element against the element's subtypes ([array queries](arrays.md)).
- A plain dotted item, `SELECT [Offer]`, returns the whole object with its subtype, and an aliased path such as `[Offer].[Sku] AS [Gift]` projects one field, NULL where the subtype lacks it.
- `SELECT SUBTYPE` reads the collection's own discriminator. Over a collection whose subtypes are only in its fields, such as `[Shop].[Kits]`, it is [`UNKNOWN_FIELD`](errors.md#unknown_field).

<a id="changing-a-polymorphic-fields-subtypes"></a>

### Change an object's subtypes

A field path reaches the fields one subtype of a polymorphic field adds through a `SUBTYPE <subtype>` segment after the field, and `ALTER FIELD` on the field adds or drops a subtype ([a polymorphic field's subtypes](ddl.md#field-subtypes)):

```sql
BEGIN MIGRATION 5;

ALTER COLLECTION [Shop].[Kits] ADD FIELD [Offer].SUBTYPE [gift].[Wrapped] BOOL DEFAULT FALSE;
ALTER COLLECTION [Shop].[Kits] RENAME FIELD [Parts][].SUBTYPE [cable].[LengthCm] TO [Length];
ALTER COLLECTION [Shop].[Kits] ALTER FIELD [Parts][].SUBTYPE [cable].[Length] SET TYPE INT64;
ALTER COLLECTION [Shop].[Kits] ALTER FIELD [Offer] ADD SUBTYPE [voucher] ([Code] STRING);
ALTER COLLECTION [Shop].[Kits] ALTER FIELD [Parts] ADD SUBTYPE [adapter] ([From] STRING, [To] STRING);
ALTER COLLECTION [Shop].[Kits] ALTER FIELD [Parts] DROP SUBTYPE [adapter];

COMMIT MIGRATION;
```

- Two subtypes of the field may each declare a field of one name, each with a type of its own. A subtype's field never takes the name of a field every value has ([`DUPLICATE_NAME`](errors.md#duplicate_name)).
- Fields added to a subtype the field has give its stored values their defaults. A `NOT NULL` field without one fails with [`DOCUMENT_PAYLOAD_INVALID`](errors.md#document_payload_invalid) while a stored value of the subtype exists.
- `DROP SUBTYPE` never removes data: it fails with [`DEPENDENT_OBJECTS_EXIST`](errors.md#dependent_objects_exist) while a stored value still has the subtype, and dropping the field's last subtype is [`INVALID_DEFINITION`](errors.md#invalid_definition) ([ALTER FIELD ... DROP SUBTYPE](ddl.md#alter-field--add-subtype-and-drop-subtype)).
- The field's own CHECKs test each value's subtype and read the fields it adds ([object CHECKs](ddl.md#check-constraints)).
- `ALTER TYPE` reaches a named type's polymorphic field the same way, in every use ([composite types](composite-types.md#change-a-polymorphic-fields-subtypes)).

<a id="syntax-12-polymorphism"></a>

## Rules

- Subtype names are schema identifiers: like collection and field names they are written in brackets, `SUBTYPE [card]`, on every surface, including DDL, INSERT and document literals, and match without regard to case. A quoted name, `SUBTYPE 'card'`, is a [`SYNTAX_ERROR`](errors.md#syntax_error).
- A test is `SUBTYPE IS`, `IS NOT` or `IN`. `SUBTYPE = 'card'`, `SUBTYPE = [card]` and `SUBTYPE IS NULL` are a [`SYNTAX_ERROR`](errors.md#syntax_error) whose message names the forms to use, such as `SUBTYPE is tested with IS / IS NOT / IN`. No document lacks a subtype, so `IS NULL` would match nothing.
- A parameter's subtype name is checked when the statement runs, by the same rule as a written one, and so is a name in `WHERE` and an aggregate's `FILTER` over a CTE or a joined input, even over an empty source.
- A reference belongs to the subtype field that declares it, so sibling subtypes may give one path different targets and removal actions ([references](ddl.md#references)).
- A subtype's fields, at collection level or inside an object, may declare `PINNED REFERENCES` ([pinned references](ddl.md#pinned-references-pinned-references)).
- A collection's base fields change under the rules of [`ADD FIELD`](ddl.md#add-field) and [`DROP FIELD`](ddl.md#drop-field), and each document keeps its subtype's fields ([base fields can evolve](#pitfall-polymorphic-base-fields-can-evolve)).
- An array path reads each element by its own subtype. Sibling subtypes may give one field name different element types or array dimensions, so write one `[]` for each array level of the shape you mean. A value of another shape gives that path no matching elements. Element predicates, `MATCH` and `LENGTH(predicate)` read each element's own declaration.

## Details

### The row a collection with subtypes returns

- A plain read (`FROM [Shop].[Payments]`, `SELECT *`) returns the base fields with `Meta` and a nullable `Envelope` that holds each document's subtype fields. The result carries the subtypes, so a derived table or CTE that imports the row reads and sorts by a subtype's field through it: `WITH [p] AS (FROM [Shop].[Payments]) FROM [p] ORDER BY [Last4]`.
- A qualified or modified wildcard (`SELECT [p].*`, `SELECT * EXCLUDE ([OrderId])`) instead lists the base fields and every subtype's fields as nullable columns, which a modifier may name. `ORDER BY` may name a subtype's field the wildcard leaves out, as it may an excluded base field (`ORDER BY [Last4] SELECT * EXCLUDE ([Last4])`). A modifier that names no field of the row fails with [`UNKNOWN_FIELD`](errors.md#unknown_field).
- As an input of a `JOIN`, the collection gives the joined row its base fields, each field its subtypes declare the same way as a nullable column, and its envelope, on either side of the join. A row that keeps its envelope keeps its own columns, including `Meta`, before the subtype columns.
- Such a column holds the field's value under the field's full declaration, differing from a base column only in being nullable and managed by the server. A subtype field that is a reference keeps its target, removal action and match mode on the column, a pinned reference its layout, a default its default and a computed field its expression. No result column enforces or writes the declaration.
- A field the subtypes declare differently is no column of the joined row. A wildcard has no slot for it, and a reference to it fails with [`TYPE_MISMATCH`](errors.md#type_mismatch) wherever one fixed output schema needs it, while a field they declare the same way beneath it stays readable.
- A `SELECT` item or `RETURNING` path that names the envelope (`SELECT [Id], [Envelope]`) returns a nullable `BYTES` column holding the document's envelope, every computed field of its subtype evaluated. Such a result carries no subtypes, so a relation that imports it reads the envelope as `BYTES` and no subtype field through it, and set operations combine two collections' envelopes as `BYTES` columns.
- The scan of a collection with subtypes evaluates its clauses over the stored row, which carries no envelope. `[Envelope]` in a `WHERE`, or as a single source's `ORDER BY`, `GROUP BY` or `DISTINCT` key, an aggregate's operand or its `FILTER`, is therefore [`UNKNOWN_FIELD`](errors.md#unknown_field) (`Query filter field 'Envelope' does not exist in the collection schema.`). A clause over a completed projection reads the column it presents (`ORDER BY [E] SELECT [Envelope] AS [E]`), and a derived table or CTE importing the row reads it in every clause.

### Same extension name in more than one subtype

Sibling subtypes may give one field path different schemas, at collection level or inside a polymorphic `OBJECT` or `ARRAY OBJECT`. A row-wise evaluation reads each document's or element's value by its own subtype's declaration, at every depth: `WHERE`, `MATCH`, `CHECK`, an UPDATE expression, a window aggregate's `FILTER` and a correlated outer reference. Array `ANY` and `ALL`, `IN`, `LENGTH(predicate)` and correlated `MATCH` read each element the same way, and `MATCH` considers every subtype's declaration of the outer path.

- A literal or a bound parameter is admitted when it converts to at least one subtype's declaration of the path, and every non-NULL member of an `IN` list, or of an `IN (FROM …)` subquery's values, likewise. A value no declaration accepts fails with [`INVALID_VALUE`](errors.md#invalid_value) instead of matching nothing, as `'yes'` does against a `BOOL` and a `GUID` declaration, and the order the subtypes are declared in never decides admission.
- Each row then compares by its own declaration, with the literal read as a value of that declaration's type. A row whose declaration refuses the literal, such as a number against a `DATEONLY` sibling of an `INT32` field, does not match, for every operator, in `WHERE` and in a CHECK.
- A nested query's comparison with an enclosing row's value follows the same rule. A row whose declaration has no order with the value does not match, and an ordering no declaration has with it is a [`TYPE_MISMATCH`](errors.md#type_mismatch).
- A scalar expression in a row-wise predicate reads the path by each row's declaration too. With `[V] INT32` in one subtype and `[V] STRING` in another, `WHERE [V] + 1 = 6` selects the `INT32` rows holding 5, and `WHERE UPPER([V]) = 'ABC'` the `STRING` rows holding `'abc'`. A row whose declaration does not type the expression does not match, so `NOT ([V] + 1 = 6)` selects it.
- The statement and `EXPLAIN` admit such an expression when one subtype's declarations type it, and refuse it with that typing's error when none does (`[V] - 'x'` is a [`TYPE_MISMATCH`](errors.md#type_mismatch) before rows are read). A failure on a row whose declaration types the expression stays the statement's error.
- An operator that flattens the path into one fixed result schema, or compares it in one domain, cannot tell which declaration owns the value: a computed or window projection, `ORDER BY`, `JOIN`, `GROUP BY`, an aggregate, `NEAREST`, `RETURNING`, and a `JOIN`'s `ON`, a non-window aggregate's `FILTER` and `HAVING`. They need the same schema in every subtype that declares the path, and a different one fails with [`TYPE_MISMATCH`](errors.md#type_mismatch) before rows are read or a write begins (`Cannot sort by 'V': field has incompatible schemas across polymorphic subtypes.`).
- Declarations that differ only in their reference are different schemas too, so those operators, including a plain `SELECT [Owner]`, refuse such a path with [`TYPE_MISMATCH`](errors.md#type_mismatch). Give the fields distinct names where one result column must hold them ([shared subtype paths](examples.md#example-independent-relationships-at-a-shared-subtype-path)).
- A plain dotted projection of a polymorphic object is the exception: it keeps the object and its subtype instead of flattening the field. The refusal applies too after the object passes through a derived query or a CTE, to computed join outputs and wildcard replacements, and in `EXPLAIN`, whatever the input holds.
- A scalar or window expression may read a field of one schema beneath parents of different shapes. If one subtype declares `[Payload] STRING` and another `[Payload] OBJECT ([Amount] INT32)`, `[Payload].[Amount] AS [Amount]` yields the integer for the `OBJECT` subtype and NULL for the other, whatever the declaration order. Queries, CTEs, scalar subqueries and stored views read such a field by this rule.
- A projection reads up to 1,024 distinct subtype fields this way. They count against no limit of output columns and stay hidden, so a field selected beside them returns its own value, whatever its name.

## Common mistakes

<a id="pitfall-polymorphic-insert-requires-subtype"></a>

### Polymorphic INSERT requires `SUBTYPE`

`INSERT INTO [Shop].[Payments] (...)` without `SUBTYPE [card]` or another subtype fails with [`INVALID_STATEMENT`](errors.md#invalid_statement) ([insert a document of a subtype](#insert-a-document-of-a-subtype)).

<a id="pitfall-subtype-names-are-bracketed-identifiers-not-strings"></a>

### Subtype names are bracketed identifiers, not strings

Write `SUBTYPE [card]`, never `SUBTYPE 'card'`, and test a subtype with `SUBTYPE IS [card]`, never `SUBTYPE = 'card'`: the quoted and the `=` forms are a [`SYNTAX_ERROR`](errors.md#syntax_error) ([rules](#rules)).

<a id="unknown-subtype-names-error--they-dont-return-zero-rows"></a>
<a id="pitfall-unknown-subtype-names-error--they-dont-return-zero-rows"></a>

### An unknown subtype name fails instead of matching nothing

`WHERE SUBTYPE IS [crad]` fails with [`UNKNOWN_OBJECT`](errors.md#unknown_object) (`Unknown subtype 'crad'. Known subtypes: card, invoice.`), and so does `SUBTYPE IS @t` each time `@t` holds a misspelled name ([query documents by subtype](#query-documents-by-subtype)).

<a id="pitfall-same-named-subtype-objects-retain-their-own-write-validation"></a>

### Same-named subtype objects retain their own write validation

An UPDATE, REPLACE or UPSERT conflict assignment checks each matched document by its own subtype, including nested field names, enum values and nullability. A literal valid for one subtype does not let another matched subtype, whose object has another shape, drop the fields it does not know. Such a mismatch fails the whole statement with [`UNKNOWN_FIELD`](errors.md#unknown_field), naming the field the other subtype lacks.

<a id="pitfall-polymorphic-base-fields-can-evolve"></a>

### Polymorphic base fields can evolve

`ADD FIELD` and `DROP FIELD` rebuild the base part of every document and keep its subtype's fields, including historical versions. An added base field cannot take a subtype field's name ([`DUPLICATE_NAME`](errors.md#duplicate_name)), and dropping the discriminator is [`FEATURE_NOT_SUPPORTED`](errors.md#feature_not_supported). A computed field a subtype declares may read a base field, and protects it from `DROP FIELD` and `RENAME FIELD` ([`DEPENDENT_OBJECTS_EXIST`](errors.md#dependent_objects_exist)) until the dependency goes ([ADD FIELD](ddl.md#add-field)).

## See also

- [Collections and fields](ddl.md) — `CREATE COLLECTION` and every `ALTER COLLECTION` action
- [Insert, update and delete](dml.md) — the `SUBTYPE` clause of INSERT, and UPDATE and REPLACE over subtypes
- [Document literals](document-literals.md) — a nested `SUBTYPE` in a value
- [Array queries](arrays.md) — a subtype test inside `MATCH`
- [Composite types](composite-types.md) — a named type's polymorphic fields
