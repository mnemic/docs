# Composite types

Declare a set of fields once as a named type, then use it as a field's type or extend it in collections and types.

> [!IMPORTANT]
> Run `CREATE TYPE`, `ALTER TYPE` and `DROP TYPE` inside a migration, between `BEGIN MIGRATION` and `COMMIT MIGRATION` ([migrations](migrations.md)). Outside one, the server refuses them with [`INVALID_TRANSACTION_STATE`](errors.md#invalid_transaction_state). The migration is what makes a change reach every user of the type at once, and lets `SCRIPT MIGRATION` replay the type into another database.

The examples run in order on the [sample database](sample-database.md), whose schema level is 1, and each `COMMIT MIGRATION` raises the level by one. A refused statement ends its migration and leaves the level as it was, so the example after a `-- fails with` block opens the same level again ([a failed statement ends the migration](migrations.md#a-failed-statement-ends-the-migration)).

Each client's generator writes a named type as a type of its own language: [TypeScript](../Clients/TypeScript/codegen.md), [Python](../Clients/Python/codegen.md), [Go](../Clients/Go/codegen.md), [Java](../Clients/Java/codegen.md), [Rust](../Clients/Rust/codegen.md) and [PHP](../Clients/PHP/codegen.md). A .NET class reads a field of a named type through a nested class ([.NET types](../Clients/DotNet/types.md)).

## What it is

A composite type, or named type, is a reusable set of fields: an [enum](enums.md) names a set of values, and a type a set of fields. A field whose type is a named type holds an object of the type's fields, and every collection that uses the type changes with it:

```sql
BEGIN MIGRATION 1;

CREATE TYPE [Shop].[Address] AS (
  [Street] STRING NOT NULL,
  [City] STRING NOT NULL,
  [Country] STRING NOT NULL
);

ALTER COLLECTION [Shop].[Customers] ADD FIELD [Billing] [Shop].[Address];

COMMIT MIGRATION;

UPDATE [Shop].[Customers]
SET ([Billing]: ([Street]: 'Storgatan 1', [City]: 'Uppsala', [Country]: 'SE'))
WHERE [Id] = 1;

FROM [Shop].[Customers] WHERE [Billing].[City] = 'Uppsala' SELECT [Name], [Billing].[Street] AS [Street];
```

Returns:

| Name | Street |
|---|---|
| 'Ada Lindqvist' | 'Storgatan 1' |

A collection or a type may also extend a type, which gives it the type's fields as its own top-level fields ([EXTENDS](#extends--type-and-collection-inheritance)).

<a id="syntax-create--drop-type--named-composite-types"></a>

## CREATE TYPE

`CREATE TYPE` declares a named type with its fields and the CHECKs every use of it keeps:

```
CREATE TYPE <type> [EXTENDS <type> [, ...]] AS ( [<field definition> [, ...]] )
    [WITH CHECK [<name>] ( <condition> ) ...]
```

```sql
BEGIN MIGRATION 2;

CREATE TYPE [Shop].[Money] AS (
  [Amount] DECIMAL NOT NULL,
  [Currency] STRING NOT NULL DEFAULT 'SEK'
) WITH CHECK [NonNegative] ([Amount] >= 0);

CREATE TYPE [Shop].[Window] AS (
  [StartsAt] DATETIME NOT NULL,
  [EndsAt] DATETIME,
  [Cron] STRING
);

COMMIT MIGRATION;
```

### Rules

- The field list takes the grammar of `CREATE COLLECTION ... WITH SCHEMA (...)` and every field modifier: `NOT NULL`, `DEFAULT`, computed `AS (...)`, nested `OBJECT` and `ARRAY` fields, subtypes and `REFERENCES` ([field modifiers](ddl.md#field-modifiers)). `AS ()` is valid for a type that adds no fields to its bases.
- A type has no primary key, since the collection that uses it owns its key, so a field of a type that declares `PRIMARY KEY`, `AUTOINCREMENT` or `SEQUENTIAL` is [`INVALID_DEFINITION`](errors.md#invalid_definition).
- A type's name is bracketed in its declaration, a field's type and an `EXTENDS` list: `[Money]` at the top level or `[Shop].[Money]` in a namespace. A type may take a type keyword's letters, `[String]` or `[INT32]`, while a bare keyword names the built-in type ([identifiers](syntax.md#identifiers)).
- A field's default works as a collection field's ([defaults](ddl.md#defaults-at-creation)), and reaches the type's uses through `EXTENDS` and composition, in nested and subtype fields too. `[At] DATETIME NOT NULL DEFAULT NOW` takes the time of each write that leaves the field out, not of the `CREATE TYPE`.
- A computed field of a type works through `EXTENDS` and composition. An inherited one is computed at the collection's top level, and a composed one inside its object, in each element of an `ARRAY` of the type and in an active subtype, and its expression binds to that object.
- A type's CHECKs work through both too. `EXTENDS` adds them to the collection's own, and composition checks them against the field's object on every INSERT, UPDATE, REPLACE and UPSERT. NULL and UNKNOWN pass, as for any CHECK.
- A type holds at most 256 CHECKs, and a collection that extends it at most 256 with its own ([`LIMIT_EXCEEDED`](errors.md#limit_exceeded)).
- `CREATE TYPE` checks its references before it publishes, even when no collection uses it, and in subtype fields too. `SetNull` on a `NOT NULL` field and a pin's standard target are [`INVALID_DEFINITION`](errors.md#invalid_definition), and an existing target whose key type is not the field's type is [`TYPE_MISMATCH`](errors.md#type_mismatch). A target the migration creates later is checked at `COMMIT MIGRATION` ([forward references](ddl.md#pitfall-fk-targets-are-validated-at-commit-migration-not-at-create)).
- A type's computed expressions and CHECKs are bound to its fields when it is created, after every `ALTER` and when the database opens. An unknown field, a parameter or a cycle of computed fields is [`INVALID_DEFINITION`](errors.md#invalid_definition).

### Errors

| Code | When it happens | How to fix it |
|---|---|---|
| [`INVALID_TRANSACTION_STATE`](errors.md#invalid_transaction_state) | The statement runs outside a migration. | Run it between `BEGIN MIGRATION` and `COMMIT MIGRATION`. |
| [`DUPLICATE_NAME`](errors.md#duplicate_name) | A type or an enum already has the name, a field repeats one its bases give, or two unrelated bases give one field or CHECK name. | Choose another name. |
| [`INVALID_DEFINITION`](errors.md#invalid_definition) | A field declares `PRIMARY KEY`, `AUTOINCREMENT` or `SEQUENTIAL`, or a reference breaks a rule above. | Leave the key to the collection, and fix the reference. |
| [`TYPE_MISMATCH`](errors.md#type_mismatch) | A reference's field type is not its existing target's key type. | Give the field the target's key type. |
| [`LIMIT_EXCEEDED`](errors.md#limit_exceeded) | The type has more than 32 direct bases, 64 levels of inheritance, 1,024 resolved fields or 256 resolved CHECKs. | Flatten the inheritance or split the type. |

## Composition — a field whose type is a composite type

A field whose type is a named type is an `OBJECT` whose fields are the type's, and an `ARRAY` of the type a list of such objects. It reads, writes and filters like any nested object:

```sql
BEGIN MIGRATION 3;

CREATE COLLECTION [Shop].[Jobs] WITH SCHEMA (
  [Id] INT32 PRIMARY KEY,
  [Window] [Shop].[Window],
  [History] ARRAY [Shop].[Window]
);

COMMIT MIGRATION;

INSERT INTO [Shop].[Jobs] (
  [Id]: 1,
  [Window]: ([StartsAt]: '2026-01-01T00:00:00Z', [Cron]: '0 0 * * *'),
  [History]: []
);

FROM [Shop].[Jobs] WHERE [Window].[Cron] = '0 0 * * *' SELECT [Id], [Window].[StartsAt] AS [StartsAt];
```

Returns:

| Id | StartsAt |
|---|---|
| 1 | '2026-01-01T00:00:00Z' |

The fields inside `[Window]`, the elements of `[History]` and their CHECKs stay the type's. `ALTER TYPE` changes them in every use at once, and an `ALTER COLLECTION` action that reaches inside the field from one use fails with [`FEATURE_NOT_SUPPORTED`](errors.md#feature_not_supported):

```sql
-- fails with FEATURE_NOT_SUPPORTED
BEGIN MIGRATION 4;
ALTER COLLECTION [Shop].[Jobs] ADD FIELD [Window].[Note] STRING;
```

- The refused actions are every one whose path reaches inside the field: `ADD FIELD [Window].[Note]`, `DROP` or `RENAME FIELD [History][].[Cron]`, `ALTER FIELD [Window].[Cron]` with `SET DEFAULT`, `SET NOT NULL`, `SET TYPE`, `SET COMPUTED` or `SET REFERENCES`, `ALTER FIELD [Window] ADD CHECK` and `MOVE FIELD`, in the base schema or a subtype.
- The use's own field stays the collection's: it can be renamed, dropped, made `NOT NULL` or given a default. `ALTER FIELD [Window] SET TYPE OBJECT`, or `ARRAY OBJECT` for a list, detaches it from the type, and its fields then change with `ALTER COLLECTION` ([SET TYPE](ddl.md#change-a-field-type)).
- An existing collection composes a type in a migration with `ADD FIELD [Next] [Shop].[Window]`, `ADD FIELD [Runs] ARRAY [Shop].[Window]` or `ADD SUBTYPE [S] ([Window] [Shop].[Window])`. Without a `DEFAULT` the documents that exist read NULL, and a composite `DEFAULT (...)` fills them.
- The references a type declares are enforced on every use from the statement that publishes the use's schema, `CREATE COLLECTION`, `ADD FIELD`, `ADD SUBTYPE` or an `ALTER TYPE` that reaches it, as after reopening the database. This covers nested types, `ARRAY` elements, subtype fields and `EXTENDS`. A write whose reference names no document fails with [`FK_VIOLATION`](errors.md#fk_violation), `ON REMOVE` actions apply when a target is removed, and a composite `DEFAULT` whose references do not resolve refuses the `ALTER` with the same code.
- A type may be a field of another type, and a type may hold neither itself nor a type that extends it, at any depth ([`INVALID_DEFINITION`](errors.md#invalid_definition)).

## EXTENDS — type and collection inheritance

`EXTENDS` gives a type or a collection the fields and CHECKs of its bases, before its own. A collection holds them as top-level fields:

```sql
BEGIN MIGRATION 4;

CREATE TYPE [Shop].[Priced] EXTENDS [Shop].[Money] AS ([Sku] STRING NOT NULL);

CREATE COLLECTION [Shop].[Offers] EXTENDS [Shop].[Priced] WITH SCHEMA (
  [Id] INT32 PRIMARY KEY AUTOINCREMENT,
  [Title] STRING NOT NULL
);

COMMIT MIGRATION;

INSERT INTO [Shop].[Offers] ([Amount]: 1290, [Sku]: 'CMP-1101', [Title]: 'Keyboard deal')
RETURNING [Id], [Amount], [Currency], [Sku], [Title];
```

Returns:

| Id | Amount | Currency | Sku | Title |
|---|---|---|---|---|
| 1 | 1290 | 'SEK' | 'CMP-1101' | 'Keyboard deal' |

`[Shop].[Offers]` has `[Amount]` and `[Currency]` from `[Shop].[Money]`, `[Sku]` from `[Shop].[Priced]`, and its own `[Id]` and `[Title]`, and the type's CHECK holds for it:

```sql
-- fails with CHECK_VIOLATION
INSERT INTO [Shop].[Offers] ([Amount]: -1, [Sku]: 'CMP-1102', [Title]: 'Refund');
```

A collection's option list comes before `EXTENDS`, and both come before the `WITH` clauses, so `EXTENDS [Shop].[Money] (Temporal: TRUE)` is a [`SYNTAX_ERROR`](errors.md#syntax_error) ([CREATE COLLECTION](ddl.md#create-collection)). A temporal collection that extends two types writes its options first:

```sql
BEGIN MIGRATION 5;

CREATE COLLECTION [Shop].[PriceWindows] (Temporal: TRUE) EXTENDS [Shop].[Money], [Shop].[Window] WITH SCHEMA (
  [Id] INT32 PRIMARY KEY,
  [Sku] STRING NOT NULL
);

COMMIT MIGRATION;
```

### Rules

- A type or a collection lists up to 32 direct bases, in order. A shared ancestor reached through several bases gives each of its fields and CHECKs once, in the order they are first met.
- Inherited fields and CHECKs come before the type's own. Two unrelated bases that give one field name or CHECK name conflict, even with identical definitions, and a type or collection that declares a field its bases give is refused with [`DUPLICATE_NAME`](errors.md#duplicate_name). Names compare without regard to case.
- Inheritance has no cycles and at most 64 levels of types, and a 65th is [`LIMIT_EXCEEDED`](errors.md#limit_exceeded). A type resolves at most 1,024 fields and 256 CHECKs.
- `EXTENDS` and `WITH SUBTYPE` work together: the inherited fields are the collection's shared base fields.
- An inherited field stays its declaring type's, with its nested fields, elements and CHECKs. `ALTER TYPE` changes it in every collection that extends the type, and every `ALTER COLLECTION` action on it or inside it is [`FEATURE_NOT_SUPPORTED`](errors.md#feature_not_supported), naming the type ([ALTER COLLECTION](ddl.md#alter-collection)).
- An existing collection changes the types it extends with [`ALTER COLLECTION ... SET EXTENDS` and `DROP EXTENDS`](ddl.md#set-extends-and-drop-extends), as a type does with [`ALTER TYPE ... SET EXTENDS`](#change-the-types-a-type-extends). From then on `ALTER TYPE` on a new base reaches the collection, and `DROP TYPE` of it fails with [`DEPENDENT_OBJECTS_EXIST`](errors.md#dependent_objects_exist) while the collection extends it.

<a id="alter-type--evolve-a-type-propagating-to-every-user"></a>

## ALTER TYPE

`ALTER TYPE` changes a type and every use of it in the same migration: types that extend or compose it, collections that extend it, fields composed of it and each element of an `ARRAY` of it. Each statement takes one action:

```
ALTER TYPE <type> ADD FIELD <path> <type> [<modifiers>]
ALTER TYPE <type> DROP FIELD <path>
ALTER TYPE <type> RENAME FIELD <path> TO <name>
ALTER TYPE <type> MOVE FIELD <path> { FIRST | LAST | BEFORE <name> | AFTER <name> }
ALTER TYPE <type> ALTER FIELD <path> { SET NOT NULL | DROP NOT NULL }
ALTER TYPE <type> ALTER FIELD <path> { SET DEFAULT { <literal> | NOW } | DROP DEFAULT }
ALTER TYPE <type> ADD CHECK [<name>] ( <condition> )
ALTER TYPE <type> DROP CHECK { <name> | ( <condition> ) }
ALTER TYPE <type> ALTER FIELD <path> ADD CHECK [<name>] ( <condition> )
ALTER TYPE <type> ALTER FIELD <path> DROP CHECK { <name> | ( <condition> ) }
ALTER TYPE <type> ALTER FIELD <path> SET TYPE <type>
ALTER TYPE <type> ALTER FIELD <path> SET [PINNED] REFERENCES <collection> [ON REMOVE <action>] [MATCH { FULL | SIMPLE }]
ALTER TYPE <type> ALTER FIELD <path> DROP REFERENCES
ALTER TYPE <type> ALTER FIELD <path> SET COMPUTED ( <expression> ) [STORED]
ALTER TYPE <type> ALTER FIELD <path> { SET STORED | DROP STORED | DROP COMPUTED }
ALTER TYPE <type> SET EXTENDS <type> [, ...]
ALTER TYPE <type> DROP EXTENDS
ALTER TYPE <type> ALTER FIELD <path> ADD SUBTYPE <subtype> ( [<field definition> [, ...]] )
ALTER TYPE <type> ALTER FIELD <path> DROP SUBTYPE <subtype>
ALTER TYPE <type> RENAME TO <type>
```

A `<path>` names a field the type declares, a field of an object in it (`[Details].[Count]`) or of each element of an array of objects in it (`[Items][].[Count]`), or a field one subtype of a polymorphic field adds ([a polymorphic field's subtypes](#change-a-polymorphic-fields-subtypes)).

### Rules

- An extending collection takes the change on its top-level fields, a composed field inside its object, and an `ARRAY` of the type in every element. Current and historical versions, indexes and type definitions change together, and a use that refuses the change rolls the whole migration back, including the type's own change.
- A path cannot cross a field composed of another named type ([`FEATURE_NOT_SUPPORTED`](errors.md#feature_not_supported)): alter that type instead. A field or CHECK the type inherits belongs to its declaring base type, so every action of a derived type on it is [`FEATURE_NOT_SUPPORTED`](errors.md#feature_not_supported) (`Type '[Shop].[Priced]' inherits field 'Amount'; alter its declaring base type.`).
- The type's new shape is checked before any use changes, even when the type has no users, and name conflicts in every type and collection it reaches are checked before any rewrite. An added or renamed base field cannot take the name of a subtype's field, in nested objects and arrays too ([`DUPLICATE_NAME`](errors.md#duplicate_name)).
- A `DROP` or `RENAME` of a field a CHECK or computed field reads is [`DEPENDENT_OBJECTS_EXIST`](errors.md#dependent_objects_exist), as in a collection, wherever the declaration sits. It may sit on the type or an object in it, its array elements or a polymorphic field's subtypes, on a type that extends it, on a type with a field composed of one of them, or on a collection that uses them. An `ADD` or another change that leaves a computed expression or CHECK bound to an unknown field is [`INVALID_DEFINITION`](errors.md#invalid_definition).
- A refused change rolls the migration back, including earlier writes, and leaves the database available. It does not mark a valid stored CHECK as corrupt.
- The uses in one collection share one rewrite for `ADD`, `DROP` and `MOVE FIELD`, and `RENAME FIELD` rewrites no document. Subtypes keep their own layouts, and a subtype that does not use the type keeps its values.
- `SET` and `DROP AUTOINCREMENT` and `SEQUENTIAL` are a [`SYNTAX_ERROR`](errors.md#syntax_error), since a type has no primary key.
- [`ALTER ENUM ... SET VALUE` and `SET TYPE`](enums.md#alter-enum) reach named types too: each field of the enum in a type and every use takes the new type, every use's values are converted with the collections', and a default naming a changed member names its new value.

### ADD FIELD

`ADD FIELD` adds a field to the type and every use, and a `DEFAULT` fills the documents that exist:

```
ALTER TYPE <type> ADD FIELD <path> <type> [<modifiers>] [DEFAULT { <literal> | NOW }]
```

```sql
BEGIN MIGRATION 6;

ALTER TYPE [Shop].[Address] ADD FIELD [Zip] STRING;
ALTER TYPE [Shop].[Address] ADD FIELD [Floor] INT16;
ALTER TYPE [Shop].[Money] ADD FIELD [Vat] DECIMAL DEFAULT 0;

COMMIT MIGRATION;

FROM [Shop].[Offers] SELECT [Title], [Amount], [Vat];
```

Returns:

| Title | Amount | Vat |
|---|---|---|
| 'Keyboard deal' | 1290 | 0 |

- Without `DEFAULT` the field is nullable. A `DEFAULT` fills the documents once and later writes do not take it, while the type, its uses and later uses keep the field `NOT NULL`. Use `SET DEFAULT` for a lasting default, or `DROP NOT NULL` to allow NULL.
- A scalar default must fit the field's type or enum even when no collection uses the type, and is checked before the type changes. Non-numeric text, a fraction or an overflow for an integer field is [`INVALID_VALUE`](errors.md#invalid_value) (`Default value 'abc' is not valid for field type INT32.`), and `NOW` for a field that is no `DATETIME` is [`TYPE_MISMATCH`](errors.md#type_mismatch).
- `ADD FIELD` checks a reference as `CREATE TYPE` does, before it publishes, and a target the migration creates later at `COMMIT MIGRATION`. A `DEFAULT` makes the field `NOT NULL`, so `ON REMOVE SetNull` is [`INVALID_DEFINITION`](errors.md#invalid_definition) even when no collection uses the type.

### DROP FIELD

`DROP FIELD` removes a field the type declares from the type and every use, with its values:

```
ALTER TYPE <type> DROP FIELD <path>
```

```sql
BEGIN MIGRATION 7;

ALTER TYPE [Shop].[Money] DROP FIELD [Vat];

COMMIT MIGRATION;
```

The rules of [`DROP FIELD`](ddl.md#drop-field) hold in every use, and a field that a CHECK or computed field reads stays ([rules](#alter-type--evolve-a-type-propagating-to-every-user)).

### RENAME FIELD

`RENAME FIELD` gives a field another name in the type and every use, and rewrites no document:

```
ALTER TYPE <type> RENAME FIELD <path> TO <name>
```

```sql
BEGIN MIGRATION 8;

ALTER TYPE [Shop].[Address] RENAME FIELD [Zip] TO [PostCode];

COMMIT MIGRATION;
```

`TO` takes the new name alone (`TO [Saved]`), and a nested path keeps its parents. The rules of [`RENAME FIELD`](ddl.md#rename-field) hold in every use.

<a id="move-a-field"></a>

### MOVE FIELD

`MOVE FIELD` moves a field the type declares among the fields of its own level, by the rules of [`MOVE FIELD`](ddl.md#move-a-field) on a collection:

```
ALTER TYPE <type> MOVE FIELD <path> { FIRST | LAST | BEFORE <name> | AFTER <name> }
```

```sql
BEGIN MIGRATION 9;

ALTER TYPE [Shop].[Address] MOVE FIELD [Country] FIRST;

COMMIT MIGRATION;
```

- Every use follows in the same migration: a type that extends the type lists its fields in the new order before its own, a collection that extends it lists them first in that order, and a composed field and each element of an `ARRAY` of the type hold them in that order. Every collection the type reaches is rewritten, including history.
- The fields the type inherits keep their place before its own, so `FIRST`, and `AFTER` the last of them, put a field right after them. Moving an inherited field is [`FEATURE_NOT_SUPPORTED`](errors.md#feature_not_supported), and so is a place among them: `BEFORE` any of them, or `AFTER` any but the last.

<a id="change-field-nullability"></a>
<a id="syntax-named-type-field-nullability"></a>

### SET NOT NULL and DROP NOT NULL

`SET NOT NULL` makes a field required in the type and every use, once every retained version of every use holds a value for it, and `DROP NOT NULL` makes it nullable again:

```
ALTER TYPE <type> ALTER FIELD <path> { SET NOT NULL | DROP NOT NULL }
```

```sql
BEGIN MIGRATION 10;

ALTER TYPE [Shop].[Window] ALTER FIELD [Cron] SET NOT NULL;
ALTER TYPE [Shop].[Window] ALTER FIELD [Cron] DROP NOT NULL;

COMMIT MIGRATION;
```

- Neither rewrites a document. `SET NOT NULL` checks every retained non-deleted version of every use, including temporal history, as in a collection, and a missing value fails with [`DOCUMENT_PAYLOAD_INVALID`](errors.md#document_payload_invalid). An absent nullable parent stays allowed, and the change fills no value.
- `SET NOT NULL` on a field whose reference uses `ON REMOVE SetNull` is [`INVALID_DEFINITION`](errors.md#invalid_definition), even when the type has no users.
- The change reaches inherited and composed uses, array elements and composition inside subtypes, and a refused change or an abort keeps every use and the type as they were.

<a id="change-defaults-on-named-type-fields"></a>
<a id="syntax-change-defaults-on-named-type-fields"></a>

### SET DEFAULT and DROP DEFAULT

`SET DEFAULT` gives a field the value later writes take when they leave it out, in the type and every use, and `DROP DEFAULT` takes it away:

```
ALTER TYPE <type> ALTER FIELD <path> { SET DEFAULT { <literal> | NOW } | DROP DEFAULT }
```

```sql
BEGIN MIGRATION 11;

ALTER TYPE [Shop].[Window] ALTER FIELD [Cron] SET DEFAULT '0 0 * * *';

COMMIT MIGRATION;
```

- A default is checked as a collection field's default is, even for a type with no users ([SET DEFAULT](ddl.md#set-default-and-drop-default)).
- Neither rewrites a document: the default fills the field where an inserted document, or an object or list of objects a later write assigns, leaves it out, and where a write assigns it `DEFAULT` ([defaults](dml.md#defaults)). An explicit NULL stays NULL.
- A nested default applies inside an existing parent object or array element.
- Both reach derived types and every collection that uses the type, roll back with the migration and survive reopening the database.

<a id="add-and-drop-type-checks"></a>

### ADD CHECK and DROP CHECK

`ADD CHECK` and `DROP CHECK` change the type's own CHECKs, and with `ALTER FIELD` the CHECKs of an `OBJECT` or `ARRAY OBJECT` field the type declares:

```
ALTER TYPE <type> ADD CHECK [<name>] ( <condition> )
ALTER TYPE <type> DROP CHECK { <name> | ( <condition> ) }
ALTER TYPE <type> ALTER FIELD <path> ADD CHECK [<name>] ( <condition> )
ALTER TYPE <type> ALTER FIELD <path> DROP CHECK { <name> | ( <condition> ) }
```

```sql
BEGIN MIGRATION 12;

ALTER TYPE [Shop].[Window] ADD CHECK [Ordered] ([EndsAt] IS NULL OR [EndsAt] > [StartsAt]);
ALTER TYPE [Shop].[Money] DROP CHECK [NonNegative];
ALTER TYPE [Shop].[Money] ADD CHECK ([Amount] >= 0);

COMMIT MIGRATION;
```

- The rules of the collection forms hold ([ADD CHECK and DROP CHECK](ddl.md#add-and-drop-check-constraints)): the condition binds to the type's fields, and a CHECK is dropped by its name or, unnamed, by a condition that prints the same.
- The change reaches every user in the same migration: each type that extends the type, each collection that extends it, after the collection's own CHECKs, which keep their names and positions, and each field composed of it, directly or through a derived type.
- An added CHECK must hold for every retained version in every such collection before the migration publishes it, or the statement is refused with [`CHECK_VIOLATION`](errors.md#check_violation) and the migration rolls back.
- A name a derived type or extending collection uses already is [`DUPLICATE_NAME`](errors.md#duplicate_name), and an addition that would give one of them a 257th CHECK is [`LIMIT_EXCEEDED`](errors.md#limit_exceeded). A collection cannot drop or change the CHECKs it receives this way ([`FEATURE_NOT_SUPPORTED`](errors.md#feature_not_supported)).

<a id="change-a-fields-type"></a>

### SET TYPE

`SET TYPE` changes the type of a field the type declares and converts its values in every use, by the rules of [`SET TYPE`](ddl.md#change-a-field-type) on a collection:

```
ALTER TYPE <type> ALTER FIELD <path> SET TYPE <type>
ALTER TYPE <type> ALTER FIELD <path> SET TYPE { OBJECT | ARRAY OBJECT }
```

```sql
BEGIN MIGRATION 13;

ALTER TYPE [Shop].[Address] ALTER FIELD [Floor] SET TYPE INT32;

CREATE TYPE [Shop].[Contact] AS ([Name] STRING, [Address] [Shop].[Address]);
ALTER TYPE [Shop].[Contact] ALTER FIELD [Address] SET TYPE OBJECT;

COMMIT MIGRATION;
```

A CHECK that reads the field refuses the change with [`DEPENDENT_OBJECTS_EXIST`](errors.md#dependent_objects_exist):

```sql
-- fails with DEPENDENT_OBJECTS_EXIST
BEGIN MIGRATION 14;
ALTER TYPE [Shop].[Money] ALTER FIELD [Amount] SET TYPE FLOAT64;
```

- The field may become a scalar, an enum, a `VECTOR(n)`, an `ARRAY` or a named type, every use's values converted element by element and field by field, and the new type's `NOT NULL` fields, CHECKs and references proven against every use's retained versions.
- `SET TYPE OBJECT` detaches a field composed of a named type, and `SET TYPE ARRAY OBJECT` the elements of an array of one, in the type and every use, keeping their fields and values without a rewrite.
- A field may not hold the type itself, a type extending it, or a type with such a field at any depth, since the type would contain itself: `SET TYPE` and `ADD FIELD` refuse it ([`INVALID_DEFINITION`](errors.md#invalid_definition)).
- A CHECK or computed field that reads the field refuses the change wherever it is declared, as it refuses a `DROP FIELD` ([`DEPENDENT_OBJECTS_EXIST`](errors.md#dependent_objects_exist)). So does a partial, expiry or vector index of a using collection, or an index on a path the new type does not declare.
- A stored value of any use without a conversion refuses it ([`INVALID_VALUE`](errors.md#invalid_value)) and leaves the type and every use as they were.

<a id="change-a-fields-reference"></a>

### SET REFERENCES and DROP REFERENCES

`SET REFERENCES` and `DROP REFERENCES` change a field's reference on the type and every use, by the rules of [`SET REFERENCES`](ddl.md#change-a-reference) on a collection:

```
ALTER TYPE <type> ALTER FIELD <path> SET [PINNED] REFERENCES <collection> [ON REMOVE { Restrict | Cascade | SetNull }] [MATCH { FULL | SIMPLE }]
ALTER TYPE <type> ALTER FIELD <path> DROP REFERENCES
```

```sql
BEGIN MIGRATION 14;

ALTER TYPE [Shop].[Priced] ALTER FIELD [Sku] SET REFERENCES [Shop].[Products] ON REMOVE Cascade;

COMMIT MIGRATION;
```

- The target must exist now, even when the type has no users ([`COLLECTION_NOT_FOUND`](errors.md#collection_not_found)), and the field's type must be the target's key type ([`TYPE_MISMATCH`](errors.md#type_mismatch)). A computed field or a discriminator takes no reference ([`INVALID_DEFINITION`](errors.md#invalid_definition)), and `PINNED` names the layout the field stores, as on a collection.
- No document is rewritten. Each using collection then proves the new reference against every version it retains, so one dangling value in any use refuses the statement with [`FK_VIOLATION`](errors.md#fk_violation).
- The reference reaches types that extend or compose the type, collections that extend it and fields composed of it, in base schemas, arrays and subtypes.
- Setting the reference the field has, or dropping one it lacks, changes nothing.

<a id="change-a-fields-computed-mode"></a>

### SET COMPUTED, SET STORED, DROP STORED and DROP COMPUTED

`SET COMPUTED`, `SET STORED`, `DROP STORED` and `DROP COMPUTED` move a field between plain, virtual computed and stored computed, on the type and every use, by the rules of [`SET COMPUTED`](ddl.md#change-a-computed-mode) on a collection:

```
ALTER TYPE <type> ALTER FIELD <path> SET COMPUTED ( <expression> ) [STORED]
ALTER TYPE <type> ALTER FIELD <path> { SET STORED | DROP STORED | DROP COMPUTED }
```

```sql
BEGIN MIGRATION 15;

ALTER TYPE [Shop].[Money] ADD FIELD [Gross] DECIMAL AS ([Amount] * 1.25);
ALTER TYPE [Shop].[Money] ALTER FIELD [Gross] SET COMPUTED ([Amount] * 1.25) STORED;
ALTER TYPE [Shop].[Money] ALTER FIELD [Gross] DROP STORED;

COMMIT MIGRATION;

FROM [Shop].[Offers] SELECT [Title], [Gross];
```

Returns:

| Title | Gross |
|---|---|
| 'Keyboard deal' | 1612.50 |

- On a computed field `SET COMPUTED` keeps the field's type and mode unless `STORED` follows the expression. Each collection the change reaches rewrites its stored values in one bounded rewrite, including historical rows, and a virtual change updates only the schema.
- The rules are checked on the type, even when it has no users, and then on each use. A CHECK of the type, of an object in it, of a type extending or composing it or of a using collection that reads the field, and a stored computed field that depends on it, refuse making it virtual ([`INVALID_DEFINITION`](errors.md#invalid_definition)), as an index of a using collection that reads it does ([`DEPENDENT_OBJECTS_EXIST`](errors.md#dependent_objects_exist)).
- The incremental materialized views over the affected collections, and the views maintained from them, are rebuilt once every use has changed, even when only computed values change. A manual one keeps its rows until `REFRESH`.
- A field that has the mode asked for already changes nothing.

<a id="change-the-types-a-type-extends"></a>

### SET EXTENDS and DROP EXTENDS

`SET EXTENDS` replaces the type's direct bases, in order, and `DROP EXTENDS` leaves it extending none. The type keeps its own fields and CHECKs after the new inherited ones, and every user follows in the same migration:

```
ALTER TYPE <type> SET EXTENDS <type> [, ...]
ALTER TYPE <type> DROP EXTENDS
```

```sql
BEGIN MIGRATION 16;

CREATE TYPE [Shop].[Tagged] AS ([Tags] ARRAY STRING);
ALTER TYPE [Shop].[Priced] SET EXTENDS [Shop].[Money], [Shop].[Tagged];

COMMIT MIGRATION;

FROM [Shop].[Offers] SELECT [Title], [Tags];
```

Returns:

| Title | Tags |
|---|---|
| 'Keyboard deal' | NULL |

```sql
BEGIN MIGRATION 17;

ALTER TYPE [Shop].[Priced] SET EXTENDS [Shop].[Money];

COMMIT MIGRATION;
```

- The users are types that extend the type, collections that extend it and fields composed of it, directly or through a derived type. Inherited fields are matched by name.
- An inherited field the new bases still give keeps its values. When they declare it with another type, the values convert as [`SET TYPE`](ddl.md#change-a-field-type) converts them, and a field the old or the new declaration computes, or that only its fields declare, is [`FEATURE_NOT_SUPPORTED`](errors.md#feature_not_supported).
- A field the new bases do not give is dropped from every user with its values and the old bases' CHECKs, under the rules of `DROP FIELD`. A collection's own CHECK, computed field or partial index filter that reads it refuses the change ([`DEPENDENT_OBJECTS_EXIST`](errors.md#dependent_objects_exist)), and a view or trigger that reads it refuses it with the error naming it ([`UNKNOWN_FIELD`](errors.md#unknown_field)).
- A field the new bases newly give is added with its default filled into existing documents, as `ADD FIELD ... DEFAULT` fills them. A required field without a default is refused like `SET NOT NULL` while documents lack it ([`DOCUMENT_PAYLOAD_INVALID`](errors.md#document_payload_invalid)).
- The new inherited CHECKs must hold for every retained version ([`CHECK_VIOLATION`](errors.md#check_violation)), and the type's own CHECKs and computed fields must still bind against the new fields.
- A base that is the type or extends it is [`INVALID_DEFINITION`](errors.md#invalid_definition), an unknown base [`UNKNOWN_OBJECT`](errors.md#unknown_object), and a base that would give the type a field or CHECK name it declares itself [`DUPLICATE_NAME`](errors.md#duplicate_name). A `SET EXTENDS` that would give a type, or a collection or type inheriting it, a CHECK named like one it declares is [`DUPLICATE_NAME`](errors.md#duplicate_name) too, as for `ADD CHECK`.

<a id="change-a-polymorphic-fields-subtypes"></a>

### A polymorphic field's subtypes

A polymorphic field the type declares is reached as in a collection ([a polymorphic field's subtypes](ddl.md#field-subtypes)): a `SUBTYPE <subtype>` segment in a field path changes one subtype's fields, and `ALTER FIELD ... ADD SUBTYPE` and `DROP SUBTYPE` change the field's subtypes, on the type and every use:

```
ALTER TYPE <type> ALTER FIELD <path> ADD SUBTYPE <subtype> ( [<field definition> [, ...]] )
ALTER TYPE <type> ALTER FIELD <path> DROP SUBTYPE <subtype>
```

```sql
BEGIN MIGRATION 18;

CREATE TYPE [Shop].[Part] AS (
  [Detail] OBJECT ([Sku] STRING)
    WITH SUBTYPE [gear] ([Teeth] INT32)
    WITH SUBTYPE [cable] ([LengthCm] INT32)
);

ALTER TYPE [Shop].[Part] ADD FIELD [Detail].SUBTYPE [gear].[Module] DECIMAL DEFAULT 1;
ALTER TYPE [Shop].[Part] RENAME FIELD [Detail].SUBTYPE [gear].[Teeth] TO [Cogs];
ALTER TYPE [Shop].[Part] ALTER FIELD [Detail].SUBTYPE [gear].[Cogs] SET TYPE INT64;
ALTER TYPE [Shop].[Part] ALTER FIELD [Detail] ADD SUBTYPE [spring] ([Rate] DECIMAL);
ALTER TYPE [Shop].[Part] ALTER FIELD [Detail] DROP SUBTYPE [spring];

COMMIT MIGRATION;
```

- The rules and codes of the collection form hold. Each use's stored values of the subtype take an added field's default, which every CHECK of the use that reads the field must accept ([`CHECK_VIOLATION`](errors.md#check_violation)), and a rename leaves them as they are.
- `DROP SUBTYPE` is refused while any use's retained version holds a value of the subtype ([`DEPENDENT_OBJECTS_EXIST`](errors.md#dependent_objects_exist)), and while a CHECK or computed field of the type, of a type composing it or of a use reads a field only the subtype declares ([`INVALID_DEFINITION`](errors.md#invalid_definition)).

<a id="rename-or-move-a-type"></a>

### RENAME TO

`RENAME TO` gives the type a complete new name, and a name in another namespace moves it there:

```
ALTER TYPE <type> RENAME TO <type>
```

```sql
BEGIN MIGRATION 19;

ALTER TYPE [Shop].[Window] RENAME TO [Shop].[Schedule];
ALTER TYPE [Shop].[Schedule] RENAME TO [Planning].[Schedule];
ALTER TYPE [Planning].[Schedule] RENAME TO [Schedule];

COMMIT MIGRATION;

FROM [Mnemic].[Types] WHERE [Name] = '[Schedule]' SELECT [Name], [FieldCount];
```

Returns:

| Name | FieldCount |
|---|---|
| '[Schedule]' | 3 |

- The destination is the complete name: `[Schedule]` moves the type to the top level and does not keep the source's namespace. A namespace needs no creation, and both names are bracketed.
- A type that does not exist is [`UNKNOWN_OBJECT`](errors.md#unknown_object), a destination another type or enum holds [`DUPLICATE_NAME`](errors.md#duplicate_name), and a destination in `[Mnemic]` or a `[Mnemic.*]` namespace [`RESERVED_NAMESPACE`](errors.md#reserved_namespace). The same name changes nothing, and a change of letter case alone respells the type.
- The type keeps its identity, fields, defaults, CHECKs, inheritance and users. The migration can use the new name at once, other sessions see it after commit, and an abort restores the old one.
- The new name shows in `[Mnemic].[Types]`, written as MQL writes it (`[Billing].[Tariff]`, `[Tariff]` at the top level), and in generated schemas. An application's queries use the new name, and migration history keeps its text.
- Stored expressions that name the type keep their bindings through the rename, as they do for an enum ([stored calls](enums.md#stored-enum_value-calls)).
- When structural work that committed meanwhile, such as an online index build, changed the type, one of its dependencies or the destination name, `COMMIT MIGRATION` rolls the migration back with the transient [`MIGRATION_CONFLICT`](errors.md#migration_conflict). Run it again ([concurrent migrations](migrations.md#concurrent-migrations)).

## DROP TYPE

`DROP TYPE` removes a type that no collection, type or stored definition uses:

```
DROP TYPE <type>
```

```sql
BEGIN MIGRATION 20;

DROP TYPE [Shop].[Tagged];

COMMIT MIGRATION;
```

A type a collection or another type uses cannot be dropped:

```sql
-- fails with DEPENDENT_OBJECTS_EXIST
BEGIN MIGRATION 21;
DROP TYPE [Shop].[Money];
```

- While a collection or another named type uses the type, through composition or as an `EXTENDS` base, in an `OBJECT`, an `ARRAY` or a subtype at any depth, `DROP TYPE` fails with [`DEPENDENT_OBJECTS_EXIST`](errors.md#dependent_objects_exist). A derived type protects its base even when no collection uses that derived type. Drop or change the users first.
- A view, materialized view, trigger, CHECK or computed field that names the type refuses the drop the same way, naming that definition.

## Details

- A type's fields are copied into the schema that uses it when the use is declared, so a collection's stored schema needs no lookup of the type to be read.
- `FROM [Mnemic].[Types]` lists each type ([system collections](system-collections.md)):
  - `Name`, written as MQL writes it (`[Shop].[Money]`, or `[Money]` at the top level), as every type name a catalog lists is
  - `FieldCount`, and `BaseTypes`, the direct bases in order, as `ARRAY STRING`
  - `Fields`, the resolved shape, in the field entries `[Mnemic].[Collections]` uses, with each field's default, computed expression and reference
  - `Checks`, the type's CHECKs, the inherited ones first, each with `DeclaredBy`, the base type that declares it, which is NULL for the type's own.
- A collection lists its bases in order in the `BaseTypes` of its `[Mnemic].[Collections]` row, and its inherited fields come first among its `Fields`.

```sql
FROM [Mnemic].[Types] WHERE [Name] = '[Shop].[Priced]' SELECT [Name], [FieldCount], [BaseTypes];
```

Returns:

| Name | FieldCount | BaseTypes |
|---|---|---|
| '[Shop].[Priced]' | 4 | ['[Shop].[Money]'] |

## Common mistakes

<a id="composite-types-create-type-are-pk-less-flattened-and-migration-scoped"></a>
<a id="pitfall-composite-types-create-type-are-pk-less-flattened-and-migration-scoped"></a>

### A composed type's fields are nested, and an inherited type's fields are top-level

A field composed of a type (`[Billing] [Shop].[Address]`) is an object, so its fields read as `[Billing].[City]`, while `EXTENDS` makes the type's fields the collection's own, read as `[Amount]` ([composition](#composition--a-field-whose-type-is-a-composite-type), [EXTENDS](#extends--type-and-collection-inheritance)). A collection field named like an inherited one is therefore [`DUPLICATE_NAME`](errors.md#duplicate_name). Neither form gives the type a key: the collection that uses it declares its own.

<a id="pitfall-type-nullability-changes-validate-retained-rows"></a>

### Type nullability changes validate retained rows

`ALTER TYPE ... SET NOT NULL` fails with [`DOCUMENT_PAYLOAD_INVALID`](errors.md#document_payload_invalid) while any retained version of any use lacks a value, and fills no value ([SET NOT NULL](#change-field-nullability)).

<a id="pitfall-nested-type-evolution-respects-declaring-ownership"></a>

### Nested type evolution respects declaring ownership

`ALTER TYPE` reaches the type's own `OBJECT` and `ARRAY OBJECT` fields with dotted paths and `[]`, but not the fields of another named type the type composes, nor a field it inherits: change those on the type that declares them ([ALTER TYPE](#alter-type--evolve-a-type-propagating-to-every-user)).

<a id="pitfall-named-type-add-defaults-preserve-nullability"></a>

### Named-type ADD defaults preserve nullability

`ALTER TYPE ... ADD FIELD` with a `DEFAULT` leaves the field `NOT NULL` in every use, with no default for later writes ([ADD FIELD](#add-field)).

<a id="pitfall-named-type-default-changes-do-not-backfill"></a>

### Named-type default changes do not backfill

`ALTER TYPE ... ALTER FIELD ... SET DEFAULT` changes no stored document: only later writes that leave the field out take it ([SET DEFAULT](#change-defaults-on-named-type-fields)).

## See also

- [Collections and fields](ddl.md) — `CREATE COLLECTION ... EXTENDS`, `ADD FIELD` of a named type and `SET TYPE OBJECT`
- [Enums](enums.md) — named sets of values, which a type's fields may use
- [Subtypes](polymorphism.md) — subtypes of a collection and of an object field
- [System collections](system-collections.md) — `[Mnemic].[Types]`
- [Migrations](migrations.md) — the wrapper every type change runs in
