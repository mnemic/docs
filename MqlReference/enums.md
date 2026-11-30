# Enums

Give a field a fixed set of named values with an enum, and read each stored value as its label.

An enum names each of its members' values with a label, and a field of the enum's type stores the value. The sample database's `[Shop].[OrderStatus]` is an `INT32` enum, from `1 = 'Placed'` to `5 = 'Cancelled'`, and `[Shop].[Orders].[Status]` is a field of it.

> [!IMPORTANT]
> Run `CREATE ENUM`, `ALTER ENUM` and `DROP ENUM` inside a migration, between `BEGIN MIGRATION` and `COMMIT MIGRATION` ([migrations](migrations.md)). Outside one, the server refuses them with [`INVALID_TRANSACTION_STATE`](errors.md#invalid_transaction_state) (`CREATE ENUM requires a migration context. Use BEGIN MIGRATION / COMMIT MIGRATION.`).

The examples run in order on the [sample database](sample-database.md), at schema level 1, and each `COMMIT MIGRATION` raises the level by one. A `-- fails with` block ends its migration without changing the level, so the next example opens that level again ([a failed statement ends the migration](migrations.md#a-failed-statement-ends-the-migration)).

Each client's way to read an enum field as its own type: [TypeScript](../Clients/TypeScript/types.md#enums), [Python](../Clients/Python/types.md#enums), [Go](../Clients/Go/types.md#enums), [Java](../Clients/Java/types.md#enums), [Rust](../Clients/Rust/types.md#enums) and [PHP](../Clients/PHP/types.md#enums). The .NET client maps a CLR enum to the integer field of its underlying type ([.NET types](../Clients/DotNet/types.md)).

<a id="syntax-create--alter--drop-enum"></a>

## CREATE ENUM

`CREATE ENUM` creates an enum of an integer or `GUID` type, with its members:

```
CREATE ENUM <enum> ( { INT8 | INT16 | INT32 | INT64 | GUID } )
    VALUES ( <value> = '<label>' [, ...] )
```

```sql
BEGIN MIGRATION 1;

CREATE ENUM [Shop].[Priority] (INT16)
VALUES (1 = 'Low', 2 = 'Medium', 3 = 'High');

CREATE ENUM [Shop].[Category] (GUID)
VALUES (
  '550e8400-e29b-41d4-a716-446655440000' = 'Electronics',
  '6ba7b810-9dad-11d1-80b4-00c04fd430c8' = 'Books'
);

COMMIT MIGRATION;
```

A field takes the enum as its type, and the field's values are the members' values ([field types](ddl.md#field-types)):

```sql
BEGIN MIGRATION 2;

ALTER COLLECTION [Shop].[Reviews] ADD FIELD [Priority] [Shop].[Priority] DEFAULT 1;

COMMIT MIGRATION;
```

### Rules

- The underlying type is `INT8`, `INT16`, `INT32`, `INT64` or `GUID`.
- `VALUES` holds at least one member and at most 32,767.
- An enum's name is bracketed in `CREATE`, `ALTER` and `DROP ENUM` and in a field's type: `[Namespace].[Enum]`, or `[Enum]` for a top-level enum. An enum may take a type keyword's letters, `[Int64]`, while a bare `INT64` names the built-in type ([identifiers](syntax.md#identifiers)).
- Each value is read as a value of the underlying type and stored in one form: invariant decimal for an integer and lowercase `D` format for a `GUID`. So `1` and `01`, or two spellings of one `GUID`, are the same member, and the server's culture never changes how a leading `-` reads.
- A label is the name [`ENUM_VALUE`](#enum_value) looks a member up by, so the labels of one enum differ without regard to case, as names compare ([names](../Protocol/result-schema.md#names)).
- A label doubles a quote to hold one: `1 = 'It''s active'`.

### Errors

| Code | When it happens | How to fix it |
|---|---|---|
| [`INVALID_TRANSACTION_STATE`](errors.md#invalid_transaction_state) | The statement runs outside a migration. | Run it between `BEGIN MIGRATION` and `COMMIT MIGRATION`. |
| [`SYNTAX_ERROR`](errors.md#syntax_error) | The underlying type is another type, such as `STRING`, `VALUES` is empty, or the name is not bracketed. | Use one of the five underlying types, list a member, and bracket the name. |
| [`DUPLICATE_NAME`](errors.md#duplicate_name) | Two members share a value or a label, compared as the rules above say, or an enum or a type already has the name. | Give each member its own value and label, and the enum its own name. |
| [`LIMIT_EXCEEDED`](errors.md#limit_exceeded) | `VALUES` holds more than 32,767 members. | Split the enum. |

### Details

- An enum built by a program, not parsed from text, is held to the same rules: its type, its members, which must be present and well-formed UTF-16, and its member count are checked before it is printed or stored, so its printed form parses again.
- A dense statement with many members may reach the statement-wide token limit before 32,767.

<a id="using-enum-values-in-insert--update--where"></a>

## Write and filter enum values

An enum field takes its member's value, never its label, in an insert, an update and a filter:

```sql
UPDATE [Shop].[Reviews] SET ([Priority]: 3) WHERE [Stars] <= 3;

FROM [Shop].[Reviews] WHERE [Priority] >= 2 SELECT [Sku], [Stars], [Priority];
```

Returns:

| Sku | Stars | Priority |
|---|---|---|
| 'CMP-1101' | 3 | 3 |

A label where a value belongs fails with [`INVALID_VALUE`](errors.md#invalid_value), in a write and in a filter:

```sql
-- fails with INVALID_VALUE
UPDATE [Shop].[Reviews] SET ([Priority]: 'High') WHERE [Stars] <= 3;
```

```sql
-- fails with INVALID_VALUE
FROM [Shop].[Reviews] WHERE [Priority] = 'High' SELECT [Sku];
```

The message names the enum, the value and the member whose label it is: `Value 'High' is not a valid member of enum '[Shop].[Priority]' for field 'Priority' in WHERE. 'High' is the label of member 3: use its value 3, or ENUM_VALUE('High', '[Shop].[Priority]'). Valid values: 1 (Low), 2 (Medium), 3 (High).`

`[Mnemic].[Enums]` lists each enum with its members in `Values` ([system collections](system-collections.md)), and [`ENUM_VALUE`](#enum_value) converts a label in a statement:

```sql
FROM [Mnemic].[Enums] WHERE [Name] = '[Shop].[Priority]' SELECT [Name], [Values];
```

Returns:

| Name | Values |
|---|---|
| '[Shop].[Priority]' | [([Value]: '1', [Description]: 'Low'), ([Value]: '2', [Description]: 'Medium'), ([Value]: '3', [Description]: 'High')] |

### Rules

- A value compared with an enum field must be one of its members' values, as a value written to it must. This holds for `=`, `!=`, an ordering, `BETWEEN`, `IN`, the simple `CASE` form, `NULLIF`, an [element predicate](arrays.md#element-predicates) and a [`MATCH`](arrays.md#match) body.
- A statement follows the rule in every clause: a query's `WHERE`, `HAVING`, `ON`, `CASE` and an aggregate's or a window's `FILTER`, an `UPDATE`'s or a `DELETE`'s `WHERE`, the expressions of a `SET` list, an array edit's conditions and a subscription's `WHERE`.
- A stored definition follows it when it is declared: a view, a materialized view, a CHECK, a computed field, a partial index's filter, the `CreatedBy` display and a trigger's `WHEN` and body, which compare the `OLD` and `NEW` images by the same rule.
- Any other value fails with [`INVALID_VALUE`](errors.md#invalid_value) before a document is read: a label, a number no member has, such as `[Priority] = 9`, a BOOL, or text that names neither.
- A bound parameter is held to the same rule on every execution, so `[Priority] = @p` fails when `@p` is `'High'` or `9`.
- Where a collection's subtypes declare the field differently, such as an enum in one and `STRING` in another, a value one subtype's declaration admits is admitted, in a query and in a write's `WHERE`, and matches only that subtype's rows. A value no subtype's declaration admits fails ([same name in more than one subtype](polymorphism.md#same-extension-name-in-more-than-one-subtype)).
- An integer enum reads a whole number or text that names one, such as `'3'`. A `GUID` enum reads the text of a `GUID` in any case.
- An expression over the field is compared by its own type: `ENUM_LABEL([Priority]) = 'High'` compares the label, and `[Priority] = ENUM_VALUE('High', '[Shop].[Priority]')` the value the label names.

<a id="enum_label--value--description-scalar-function"></a>

## ENUM_LABEL

`ENUM_LABEL` returns the label of the member whose value an enum field holds:

```
ENUM_LABEL( <field> )
```

```sql
FROM [Shop].[Orders]
ORDER BY [PlacedAt]
SELECT [CustomerId], [Status], ENUM_LABEL([Status]) AS [StatusLabel];
```

Returns:

| CustomerId | Status | StatusLabel |
|---|---|---|
| 1 | 4 | 'Delivered' |
| 2 | 3 | 'Shipped' |
| 1 | 2 | 'Paid' |
| 3 | 1 | 'Placed' |

A computed field can hold the label, and an UPDATE can store it, reading the document before the update:

```sql
BEGIN MIGRATION 3;

ALTER COLLECTION [Shop].[Orders] ADD FIELD [StatusText] STRING AS (ENUM_LABEL([Status]));

COMMIT MIGRATION;

FROM [Shop].[Orders] WHERE ENUM_LABEL([Status]) = 'Shipped' SELECT [CustomerId], [StatusText];
```

Returns:

| CustomerId | StatusText |
|---|---|
| 2 | 'Shipped' |

| Surface | Supported |
|---|---|
| `SELECT` projection | ✅ |
| Virtual computed column (`STRING AS (ENUM_LABEL([F]))`) | ✅ |
| `CHECK` constraint | ✅ |
| `UPDATE` value expression | ✅ (reads the pre-update row) |
| `INSERT` value expression | ❌ ([`INVALID_STATEMENT`](errors.md#invalid_statement)) |
| `WHERE` / `HAVING` | ✅ (scalar predicate evaluation) |

### Rules

- A NULL value gives NULL, and so does a value that is no member of the enum.
- The argument is a bracketed field reference of an enum type. `ENUM_LABEL(1)`, `ENUM_LABEL('Low')` and `ENUM_LABEL([Name])` over a `STRING` field fail with [`TYPE_MISMATCH`](errors.md#type_mismatch) when the call is first evaluated for a row, and never read as NULL.
- A call evaluated for no row reports no mistake: over an empty input, or a `WHERE` that matches nothing, a statement holding one succeeds with no rows and a `STRING` column. Test a new projection against data.
- An INSERT value cannot call it, since an insert has no existing document for its field reference to read. It is refused with [`INVALID_STATEMENT`](errors.md#invalid_statement), as every field reference in an INSERT value is.
- `ENUM_LABEL` is an expression over a field, so `WHERE ENUM_LABEL([Status]) = 'Shipped'` evaluates it for each document, while `WHERE [Status] = 3` can use an index ([`ENUM_LABEL` can filter](#pitfall-enum_label-can-filter-an-enum-field)).
- A label projected under its field's own name is [`AMBIGUOUS_FIELD`](errors.md#ambiguous_field) ([label under its own name](#pitfall-label-an-enum-field-under-its-own-name-through-a-qualified-input)).

<a id="enum_value--label--value-scalar-function"></a>

## ENUM_VALUE

`ENUM_VALUE` is the inverse of `ENUM_LABEL`: it returns the value of the member a label names, in a named enum. It lands a label an application carries, such as form input, in an enum field:

```
ENUM_VALUE( <label>, <enum> )
```

```sql
FROM [Shop].[Orders]
WHERE [Status] = ENUM_VALUE('Paid', '[Shop].[OrderStatus]')
SELECT [CustomerId];
```

Returns:

| CustomerId |
|---|
| 1 |

```sql
INSERT INTO [Shop].[Orders] ([CustomerId]: 2, [Status]: ENUM_VALUE('Placed', 'Shop.OrderStatus'))
RETURNING [CustomerId], [Status];
```

Returns:

| CustomerId | Status |
|---|---|
| 2 | 1 |

| Surface | Supported |
|---|---|
| `SELECT` projection | ✅ |
| Virtual computed column | ✅ |
| `CHECK` constraint | ✅ |
| `INSERT` / `UPDATE` value expression | ✅ |
| `WHERE` / `HAVING` | ✅ (scalar predicate evaluation) |

### Rules

- The first argument is any expression of type `STRING`, and the second a `STRING` expression, nearly always a literal.
- A label compares without regard to case, so a lookup never depends on the order of the members ([labels](#create-enum)).
- A NULL label gives NULL, and so does a label the enum does not have.
- A NULL enum name is [`INVALID_VALUE`](errors.md#invalid_value), since the name is part of the statement's structure. An unknown name is [`UNKNOWN_OBJECT`](errors.md#unknown_object), so a misspelling (`ENUM_VALUE('High', 'Priroty')`) is caught when the call is first evaluated for a row. Like `ENUM_LABEL`'s mistakes, it passes unreported when no row is evaluated.
- The enum is named as `[Mnemic].[Enums]` names it, `'[Priority]'` at the top level and `'[Core.Facility].[ChargeState]'` in a namespace, or with unbracketed segments: `'Priority'`, `'[Core.Facility].ChargeState'` or `'Core.Facility.ChargeState'`, where an unbracketed qualified name splits at its last dot. A stored definition prints the call with the bracketed name.
- The result is an `INT64` for an `INT8`, `INT16`, `INT32` or `INT64` enum, and a `GUID` for a `GUID` enum. In a projection, a literal enum name or a bound string parameter is resolved before rows are packed, so the result schema carries that type, and a computed field can declare it.
- An enum name that varies by row, including an enclosing row's field a nested query reads, makes the projection a `STRING`, one schema that holds numeric and `GUID` values ([a row-varying enum name](#pitfall-a-row-varying-enum_value-enum-name-projects-as-string)).

### Stored `ENUM_VALUE` calls

A computed field, CHECK, view, materialized view or trigger stores its `ENUM_VALUE` calls with the definition:

- A stored `ENUM_VALUE('<label>', '<enum>')` binds the enum's identity when its definition is declared, and a literal label binds the member it names. The call keeps giving that member's value after `RENAME VALUE` changes its label, and prints with the current label.
- A literal label the enum does not have is [`UNKNOWN_OBJECT`](errors.md#unknown_object) when the definition is declared, since it would give NULL when the call runs and a CHECK comparing with it would pass every row.
- The binding holds through a rename of the enum and a reopened database, in nested schemas and named types too. The stored text is unchanged by a rename, and a different enum that takes the former name never redirects it, including in a stored scalar subquery whose arguments an outer row gives. A materialized view keeps its rows without an implicit refresh.
- An enum name the statement computes, such as `ENUM_VALUE('Ready', [EnumName])`, is looked up each time it runs, and neither blocks a rename nor binds the enum. After a rename an expression that still computes the old name finds no enum, until another enum takes that name.
- A definition binds the enum as its migration sees it, and keeps that identity. When structural work that committed meanwhile, such as an online index build, changed the enum, a definition it depends on or a rename's destination, `COMMIT MIGRATION` rolls the migration back with the transient [`MIGRATION_CONFLICT`](errors.md#migration_conflict). Run it again ([concurrent migrations](migrations.md#concurrent-migrations)).

## ALTER ENUM

`ALTER ENUM` changes an enum's members, their values, its underlying type or its name. Each statement takes one action:

```
ALTER ENUM <enum> ADD VALUE <value> = '<label>'
ALTER ENUM <enum> REMOVE VALUE <value> [REPLACE <value>]
ALTER ENUM <enum> RENAME VALUE <value> TO '<label>'
ALTER ENUM <enum> SET VALUE <value> TO <value>
ALTER ENUM <enum> SET TYPE { INT8 | INT16 | INT32 | INT64 }
ALTER ENUM <enum> RENAME TO <enum>
```

There is no `REPLACE VALUE x = 'label'` form.

### Rules

- A change reaches every collection and named type that stores the enum in the same migration, and other sessions see it after commit ([named types](composite-types.md#change-a-fields-type)). An abort restores every value, field type, named type and the enum's definition.
- `REMOVE VALUE`, `SET VALUE` and `SET TYPE` close and drain writes to every collection whose schema stores the enum before they read it, and keep them closed until the migration commits or rolls back. A write to one of them that arrives meanwhile waits, and fails with the transient [`STRUCTURAL_WRITE_UNAVAILABLE`](errors.md#structural_write_unavailable) when writes reopen or its lock timeout runs out. An explicit transaction counts as a write until it commits or rolls back.
- A migration that already wrote one of those collections refuses the three with [`INVALID_TRANSACTION_STATE`](errors.md#invalid_transaction_state), so commit that DML in an earlier migration ([REMOVE VALUE after a write](#pitfall-remove-value-after-a-write-in-the-same-migration)).
- A computed field, CHECK, view, materialized view or trigger that names a member through a stored `ENUM_VALUE` refuses `REMOVE VALUE` and `SET VALUE` of it with [`DEPENDENT_OBJECTS_EXIST`](errors.md#dependent_objects_exist) ([stored calls](#stored-enum_value-calls)). Change that definition first, for example with `DROP CHECK` and `ADD CHECK`, in the same migration.
- Subtypes of one polymorphic object that declare a field of one name, one with the enum and one with another type, refuse `REMOVE VALUE` and `SET VALUE` with [`FEATURE_NOT_SUPPORTED`](errors.md#feature_not_supported), with or without `REPLACE`. The check and the rewrite reach the field by its path, which holds the other subtype's values too.
- The statistics of every rewritten collection are dropped, and a materialized view over one holds the new values: an incremental one is rebuilt from its sources, and a manual one's stored values are rewritten with the collections.

### Errors

| Code | When it happens | How to fix it |
|---|---|---|
| [`INVALID_TRANSACTION_STATE`](errors.md#invalid_transaction_state) | The statement runs outside a migration, or `REMOVE VALUE`, `SET VALUE` or `SET TYPE` follows a write to a collection that stores the enum. | Run it in a migration, and commit the write in an earlier one. |
| [`UNKNOWN_OBJECT`](errors.md#unknown_object) | The enum does not exist. | Check its name in `[Mnemic].[Enums]`. |
| [`DUPLICATE_NAME`](errors.md#duplicate_name) | A new value or label is another member's, or another enum or type holds the name `RENAME TO` gives. | Choose another value, label or name. |
| [`INVALID_VALUE`](errors.md#invalid_value) | A value the enum lacks, a new value that is no value of the underlying type, a member `SET TYPE`'s type cannot hold, or a stored definition that compares a field with the member `REMOVE VALUE` or `SET VALUE` takes away: a view, a materialized view, a trigger, a CHECK, a computed field or a partial index's filter. | Name a member the enum has, or a value that fits, and drop or change the definition first. |
| [`OBJECT_IN_USE`](errors.md#object_in_use) | `REMOVE VALUE` without `REPLACE` names a member a document holds. | Add `REPLACE`, or change the documents first. |
| [`DEPENDENT_OBJECTS_EXIST`](errors.md#dependent_objects_exist) | A stored `ENUM_VALUE`, a partial-index filter, a stored computed field or the `CreatedBy` display depends on the value the change removes or rewrites. | Change that definition first, in the same migration. |
| [`FEATURE_NOT_SUPPORTED`](errors.md#feature_not_supported) | A primary key or a reference stores the enum, `SET TYPE` changes to or from `GUID`, or subtypes declare the field with the enum and with another type. | Change those fields first. |
| [`CHECK_VIOLATION`](errors.md#check_violation) | A rewritten value fails a CHECK. | Replace the member with one the CHECK accepts. |
| [`INVALID_DEFINITION`](errors.md#invalid_definition) | After `SET TYPE`, a computed field's declared type would not fit its expression. | Change the computed field first. |
| [`RESERVED_NAMESPACE`](errors.md#reserved_namespace) | `RENAME TO` names a destination in `[Mnemic]` or a `[Mnemic.*]` namespace. | Use a namespace of your own. |
| [`STRUCTURAL_WRITE_UNAVAILABLE`](errors.md#structural_write_unavailable) | A write meets a collection whose writes a running `REMOVE VALUE`, `SET VALUE` or `SET TYPE` closed. Transient. | Retry the write after the migration settles. |

### ADD VALUE

`ADD VALUE` adds a member:

```
ALTER ENUM <enum> ADD VALUE <value> = '<label>'
```

```sql
BEGIN MIGRATION 4;

ALTER ENUM [Shop].[OrderStatus] ADD VALUE 6 = 'Returned';

COMMIT MIGRATION;
```

A value or a label another member has is [`DUPLICATE_NAME`](errors.md#duplicate_name), compared as at creation.

### REMOVE VALUE

`REMOVE VALUE` removes a member that no stored document holds, and with `REPLACE` first gives the documents that hold it another member:

```
ALTER ENUM <enum> REMOVE VALUE <value> [REPLACE <value>]
```

```sql
BEGIN MIGRATION 5;

ALTER ENUM [Shop].[OrderStatus] REMOVE VALUE 5;
ALTER ENUM [Shop].[OrderStatus] REMOVE VALUE 6 REPLACE 4;

COMMIT MIGRATION;
```

A member a document holds stays without `REPLACE`, and the statement fails with [`OBJECT_IN_USE`](errors.md#object_in_use):

```sql
-- fails with OBJECT_IN_USE
BEGIN MIGRATION 6;
ALTER ENUM [Shop].[OrderStatus] REMOVE VALUE 4;
```

#### Rules

- The check for documents that hold the member and the `REPLACE` rewrite must both succeed before the member leaves the enum. If the check fails on any collection, the statement fails with the check's error, since removing a member whose use cannot be proven would strand documents.
- A stored definition that compares a field of the enum with the member refuses the removal with [`INVALID_VALUE`](errors.md#invalid_value), since a value no member has fails wherever it is compared ([write and filter enum values](#write-and-filter-enum-values)). This holds for a view, a materialized view, a trigger, a CHECK, a computed field and a partial index's filter, and the message names the definition. Drop or change it first, in the same migration.
- The `CreatedBy` display refuses the removal with [`DEPENDENT_OBJECTS_EXIST`](errors.md#dependent_objects_exist) when it compares a field of the enum with the member. Restate `SET CREATEDBY` without `DISPLAY` first, in the same migration.
- The check reads every retained version, including expired history, scheduled versions and a version starting on the final UTC tick. `REPLACE` must take the member out of all of them. A rewrite that leaves it in history or a scheduled version fails the final check below and rolls back, since a new current version does not change history.
- If the rewrite fails anywhere, for example because a CHECK refuses the replacement with [`CHECK_VIOLATION`](errors.md#check_violation) or an `AFTER UPDATE` trigger fails, the statement fails with that error, the enum stays as it was, and the migration's rollback undoes the part of the rewrite that ran.
- The rewrite reaches every place the enum is stored: top-level fields, nested objects at any depth, plain enum arrays, `ARRAY OBJECT` elements, polymorphic objects and elements, arrays of arrays and arrays inside an array's objects at any depth, and collection subtypes. Each subtype's part of a document is changed only where the field is declared, and the other parts keep their bytes. A final check proves the value is gone from every collection, or the statement fails with [`OBJECT_IN_USE`](errors.md#object_in_use), naming the collection.
- A malformed stored array, such as a truncated count or element, trailing bytes or a bad subtype, fails with `ARRAY_PAYLOAD_CORRUPT`, a structural corruption ([engine health](health.md)), and the migration and the enum stay as they were. A corrupt element is never skipped.

### RENAME VALUE

`RENAME VALUE` gives a member another label, and keeps its value:

```
ALTER ENUM <enum> RENAME VALUE <value> TO '<label>'
```

```sql
BEGIN MIGRATION 6;

ALTER ENUM [Shop].[OrderStatus] RENAME VALUE 3 TO 'Dispatched';

COMMIT MIGRATION;

FROM [Shop].[Orders] WHERE [Status] = 3 SELECT [CustomerId], ENUM_LABEL([Status]) AS [StatusLabel];
```

Returns:

| CustomerId | StatusLabel |
|---|---|
| 2 | 'Dispatched' |

#### Rules

- Documents store the value, so none is rewritten, and a stored `ENUM_VALUE` that named the member keeps naming it ([stored calls](#stored-enum_value-calls)).
- The new label must be no other member's, compared without regard to case ([`DUPLICATE_NAME`](errors.md#duplicate_name)), and a value the enum lacks is [`INVALID_VALUE`](errors.md#invalid_value).
- A change of the label's case alone is allowed, and renaming a member to the label it has changes nothing.
- An abort keeps the old label, and `[Mnemic].[Enums]`, `ENUM_LABEL` and printed definitions show the new one after commit.

### SET VALUE

`SET VALUE` gives a member another value and keeps its label. Every retained version that stores the old value then stores the new one:

```
ALTER ENUM <enum> SET VALUE <value> TO <value>
```

```sql
BEGIN MIGRATION 7;

ALTER ENUM [Shop].[OrderStatus] SET VALUE 3 TO 30;

COMMIT MIGRATION;

FROM [Shop].[Orders] WHERE ENUM_LABEL([Status]) = 'Dispatched' SELECT [CustomerId], [Status];
```

Returns:

| CustomerId | Status |
|---|---|
| 2 | 30 |

#### Rules

- Both values are literals, as `ADD VALUE` takes them. The new value must be a value of the underlying type ([`INVALID_VALUE`](errors.md#invalid_value)) and no other member's, compared in its stored form, so `03` is `3` ([`DUPLICATE_NAME`](errors.md#duplicate_name)). A value the enum lacks is [`INVALID_VALUE`](errors.md#invalid_value), and setting a member to the value it has changes nothing.
- The rewrite reaches every retained version, including history and expired and scheduled versions, so `AS OF` reads the new value too. It reaches the enum wherever it is stored, as `REMOVE VALUE`'s does, and in every use of a named type, and indexes over those fields are rebuilt.
- A default that names the member names the new value: a field's own default and a value inside an object or array default, in collections and named types.
- A stored definition that compares a field with the old value refuses the change with [`INVALID_VALUE`](errors.md#invalid_value), naming the definition, as it refuses `REMOVE VALUE`. This holds for a view, a materialized view, a trigger, a CHECK, a computed field and a partial index's filter. Drop it first and declare it again with the new value after the change, in the same migration. The `CreatedBy` display that compares a field with the old value refuses the change with [`DEPENDENT_OBJECTS_EXIST`](errors.md#dependent_objects_exist).
- A primary key that stores the enum, or a reference, which holds a key's value, refuses it with [`FEATURE_NOT_SUPPORTED`](errors.md#feature_not_supported), since those values identify documents.
- Any other partial-index filter, including an expiry index's, that reads a field of the enum refuses it with [`DEPENDENT_OBJECTS_EXIST`](errors.md#dependent_objects_exist), whose meaning the change would alter. So does a stored computed field that reads one, whose stored values would stop following from its expression: make it virtual with `DROP STORED`, or drop it, first.
- A converted version that fails a CHECK reading a field of the enum refuses it with [`CHECK_VIOLATION`](errors.md#check_violation).

### SET TYPE

`SET TYPE` changes an integer enum's underlying type among `INT8`, `INT16`, `INT32` and `INT64`. Every field of the enum, in every collection and named type, takes the new width, and every retained version keeps its values in it:

```
ALTER ENUM <enum> SET TYPE { INT8 | INT16 | INT32 | INT64 }
```

```sql
BEGIN MIGRATION 8;

ALTER ENUM [Shop].[OrderStatus] SET TYPE INT64;

COMMIT MIGRATION;
```

#### Rules

- An integer member's value reads the same in every width, so labels, `ENUM_LABEL`, stored `ENUM_VALUE` calls and CHECKs keep meaning the same members. Indexes over the fields are rebuilt.
- Each member must fit the new type ([`INVALID_VALUE`](errors.md#invalid_value), naming the member).
- A change to or from `GUID` is [`FEATURE_NOT_SUPPORTED`](errors.md#feature_not_supported), since no member's value would carry over, and setting the type the enum has changes nothing.
- A primary key, a reference or a partial-index filter over the enum refuses `SET TYPE` as it refuses `SET VALUE`, and a computed field whose declared type would not fit its expression afterwards refuses it with [`INVALID_DEFINITION`](errors.md#invalid_definition).

<a id="rename-or-move-an-enum"></a>

### RENAME TO

`RENAME TO` gives the enum a complete new name, and a name in another namespace moves it there:

```
ALTER ENUM <enum> RENAME TO <enum>
```

```sql
BEGIN MIGRATION 9;

ALTER ENUM [Shop].[Priority] RENAME TO [Support].[Priority];
ALTER ENUM [Support].[Priority] RENAME TO [Priority];

COMMIT MIGRATION;
```

#### Rules

- The destination is the complete name: `[Priority]` means the top level. A namespace needs no creation, and names stay bracketed.
- An enum that does not exist is [`UNKNOWN_OBJECT`](errors.md#unknown_object), a destination another enum or type holds [`DUPLICATE_NAME`](errors.md#duplicate_name), and a destination in `[Mnemic]` or a `[Mnemic.*]` namespace [`RESERVED_NAMESPACE`](errors.md#reserved_namespace). The same name changes nothing, and a change of letter case alone respells the enum.
- The enum keeps its identity, values, labels, field references and defaults, and no document is rewritten. The migration sees the new name at once, other sessions after commit, and an abort or a failed migration restores the old one. `[Mnemic].[Enums]` and generated schemas report the new name.
- An application's queries use the new name after commit. Migration history keeps its text ([migrations](migrations.md), [type renames](composite-types.md#rename-or-move-a-type)).

## DROP ENUM

`DROP ENUM` removes an enum that no field and no stored definition uses:

```
DROP ENUM <enum>
```

```sql
BEGIN MIGRATION 10;

DROP ENUM [Shop].[Category];

COMMIT MIGRATION;
```

An enum a field uses cannot be dropped:

```sql
-- fails with DEPENDENT_OBJECTS_EXIST
BEGIN MIGRATION 11;
DROP ENUM [Shop].[OrderStatus];
```

### Rules

- While a field uses the enum, `DROP ENUM` fails with [`DEPENDENT_OBJECTS_EXIST`](errors.md#dependent_objects_exist), naming the field (`Cannot drop enum '<full-name>': field '<field-path>' in collection '<collection>' uses it.`). Drop or change the field first, or retire single members with [`REMOVE VALUE`](#remove-value).
- A view, materialized view, trigger, CHECK or computed field that names the enum through a stored `ENUM_VALUE` refuses the drop the same way (`Cannot drop enum '<full-name>': '<definition>' names it. Change that definition first.`).

## Common mistakes

<a id="pitfall-filter-an-enum-field-by-its-label"></a>

### Filter an enum field by its label

An enum field holds its member's value, so a filter that compares it with a label fails with [`INVALID_VALUE`](errors.md#invalid_value):

```sql
-- fails with INVALID_VALUE
FROM [Shop].[Orders] WHERE [Status] = 'Paid' SELECT [CustomerId];
```

Compare with the value, `[Status] = 2`, which an index can serve, convert the label with `ENUM_VALUE('Paid', '[Shop].[OrderStatus]')`, or compare the label itself, `ENUM_LABEL([Status]) = 'Paid'` ([write and filter enum values](#write-and-filter-enum-values)).

A definition that compares a label fails when it is declared, so a CHECK, a computed field, a partial index or a trigger never holds one:

```sql
-- fails with INVALID_VALUE
BEGIN MIGRATION 11;
ALTER COLLECTION [Shop].[Orders] ADD CHECK ([Status] != 'Paid');
```

<a id="pitfall-enum_label-can-filter-an-enum-field"></a>

### `ENUM_LABEL` can filter an enum field

`WHERE ENUM_LABEL([Status]) = 'Shipped'` computes the label for each document, so filter on the value, `WHERE [Status] = 3`, where the field's index should serve the filter ([ENUM_LABEL](#enum_label)).

<a id="pitfall-label-an-enum-field-under-its-own-name-through-a-qualified-input"></a>

### Label an enum field under its own name through a qualified input

`FROM [Shop].[Orders] SELECT [Id], ENUM_LABEL([Status]) AS [Status]` is [`AMBIGUOUS_FIELD`](errors.md#ambiguous_field), since `[Status]` inside the projection names both the stored field and the new alias. Qualify the field, `ENUM_LABEL([Orders].[Status]) AS [Status]`, keep its slot with `SELECT * REPLACE (ENUM_LABEL([Status]) AS [Status])`, or choose another alias such as `[StatusLabel]` ([alias rules](queries.md#alias-repeating-an-input-field)).

<a id="pitfall-a-row-varying-enum_value-enum-name-projects-as-string"></a>

### A row-varying `ENUM_VALUE` enum name projects as `STRING`

An enum name that comes from a row expression makes `ENUM_VALUE` a `STRING`, since rows could name enums of different types ([ENUM_VALUE](#enum_value)). Compare or `CAST` explicitly where a consumer needs one type.

<a id="pitfall-enum-descriptions-are-case-insensitive-identifiers"></a>
<a id="enum-descriptions-are-case-insensitive-identifiers"></a>

### Two labels that differ only in case are one label

A label is more than display text: `ENUM_VALUE` finds a member by it, so `CREATE ENUM` and `ADD VALUE` refuse a second label that differs only in case, as they refuse a second spelling of one value, with [`DUPLICATE_NAME`](errors.md#duplicate_name) ([CREATE ENUM](#create-enum)).

<a id="pitfall-remove-value-after-a-write-in-the-same-migration"></a>

### `REMOVE VALUE` after a write in the same migration

A migration that wrote a collection that stores the enum cannot then change the enum's values ([ALTER ENUM](#alter-enum)):

```sql
-- fails with INVALID_TRANSACTION_STATE
BEGIN MIGRATION 11;
UPDATE [Shop].[Orders] SET ([DeliverOn]: '2026-04-01') WHERE [CustomerId] = 3;
ALTER ENUM [Shop].[OrderStatus] REMOVE VALUE 4 REPLACE 2;
```

Commit the DML in an earlier migration, then change the enum.

## See also

- [Collections and fields](ddl.md) — an enum as a field's type, and `ALTER FIELD ... SET TYPE` into or out of one
- [System collections](system-collections.md) — `[Mnemic].[Enums]`
- [Migrations](migrations.md) — the wrapper every enum change runs in
- [Composite types](composite-types.md) — named types, whose fields may be enums
