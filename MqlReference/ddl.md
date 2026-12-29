# Collections and fields

Create collections, declare their fields and change them as your application grows, with `CREATE`, `ALTER` and `DROP COLLECTION`.

A collection holds documents that share the fields its `WITH SCHEMA` clause declares, and one of those fields is the primary key that identifies each document. Each field has a [type](#field-types) and [modifiers](#field-modifiers), and a collection may also have [subtypes](polymorphism.md), [CHECK constraints](#check-constraints) and [computed fields](#computed-columns).

Each client's way to read a collection's documents as values of its own types: [.NET](../Clients/DotNet/types.md), [TypeScript](../Clients/TypeScript/types.md), [Python](../Clients/Python/types.md), [Go](../Clients/Go/types.md), [Java](../Clients/Java/types.md), [Rust](../Clients/Rust/types.md) and [PHP](../Clients/PHP/types.md).

> [!IMPORTANT]
> Run `CREATE COLLECTION`, `ALTER COLLECTION`, `DROP COLLECTION` and `ALTER NAMESPACE` inside a migration, between `BEGIN MIGRATION` and `COMMIT MIGRATION` ([migrations](migrations.md)). Outside one, the server refuses them with [`INVALID_TRANSACTION_STATE`](errors.md#invalid_transaction_state).

The examples run in order on the [sample database](sample-database.md), whose schema level is 1. Each `COMMIT MIGRATION` raises the level by one, so each example's `BEGIN MIGRATION` names the level the example before it left. A refused statement ends its migration and leaves the level as it was, so the example after a `-- fails with` block opens the same level again ([a failed statement ends the migration](migrations.md#a-failed-statement-ends-the-migration)). `DESCRIBE COLLECTION` only reads and runs outside a migration.

<a id="syntax-create-collection"></a>

## CREATE COLLECTION

`CREATE COLLECTION` creates a collection with its fields, its primary key and the rules every document follows.

```
CREATE COLLECTION <collection>
    [( <option>: { TRUE | FALSE } [, ...] )]
    [EXTENDS <type> [, ...]]
    WITH SCHEMA ( <field definition> [, ...] )
    [WITH SUBTYPE <subtype> ( [<field definition> [, ...]] ) ...]
    [WITH CHECK [<name>] ( <condition> ) ...]
```

The everyday collection names its fields and marks one of them `PRIMARY KEY`:

```sql
BEGIN MIGRATION 1;

CREATE COLLECTION [Shop].[Suppliers] WITH SCHEMA (
  [Id] INT32 PRIMARY KEY,
  [Name] STRING NOT NULL,
  [Country] STRING NOT NULL
);

COMMIT MIGRATION;
```

Once the migration commits, the collection takes documents:

```sql
INSERT INTO [Shop].[Suppliers] (
  ([Id]: 1, [Name]: 'Nordic Audio', [Country]: 'SE'),
  ([Id]: 2, [Name]: 'Keyworks', [Country]: 'DE')
);
```

The option list after the name turns on a collection's features, a field may reference another collection, and each `WITH CHECK` adds a rule every write must keep:

```sql
BEGIN MIGRATION 2;

CREATE COLLECTION [Shop].[Deliveries] (Temporal: TRUE) WITH SCHEMA (
  [Id] INT64 PRIMARY KEY AUTOINCREMENT,
  [SupplierId] INT32 NOT NULL REFERENCES [Shop].[Suppliers],
  [Sku] STRING NOT NULL REFERENCES [Shop].[Products],
  [Quantity] INT32 NOT NULL
)
WITH CHECK [PositiveQuantity] ([Quantity] > 0);

COMMIT MIGRATION;
```

A write that breaks the rule fails with [`CHECK_VIOLATION`](errors.md#check_violation):

```sql
-- fails with CHECK_VIOLATION
INSERT INTO [Shop].[Deliveries] ([SupplierId]: 1, [Sku]: 'ELE-2001', [Quantity]: 0);
```

`WITH SUBTYPE` gives the collection [subtypes](polymorphism.md), each with fields of its own, and every insert names the subtype of its document:

```sql
BEGIN MIGRATION 3;

CREATE COLLECTION [Shop].[Shipments] WITH SCHEMA (
  [Id] GUID PRIMARY KEY SEQUENTIAL,
  [OrderId] GUID NOT NULL REFERENCES [Shop].[Orders]
)
WITH SUBTYPE [parcel] ([Carrier] STRING NOT NULL, [Tracking] STRING NULLABLE)
WITH SUBTYPE [pickup] ([Store] STRING NOT NULL);

COMMIT MIGRATION;

INSERT INTO [Shop].[Shipments] SUBTYPE [parcel] (
  [OrderId]: '10000000-0000-4000-8000-000000000001', [Carrier]: 'PostNord', [Tracking]: 'PN-1001'
);

INSERT INTO [Shop].[Shipments] SUBTYPE [pickup] (
  [OrderId]: '10000000-0000-4000-8000-000000000002', [Store]: 'Lisbon'
);
```

### Clauses

| Clause | What it declares | When it is left out |
|---|---|---|
| `( <option>: TRUE, ... )` | The collection's options, in the table below | Every option is `FALSE` |
| `EXTENDS <type>, ...` | Named types whose fields and CHECKs the collection inherits, before its own ([inheritance](composite-types.md#extends--type-and-collection-inheritance)) | The collection extends no type |
| `WITH SCHEMA ( ... )` | The fields every document has, one of them the primary key | Required, exactly once |
| `WITH SUBTYPE <subtype> ( ... )` | A subtype and the fields it adds ([subtypes](polymorphism.md)) | The collection has no subtypes |
| `WITH CHECK [<name>] ( <condition> )` | A rule every write must keep ([CHECK constraints](#check-constraints)) | No rule |

| Option | `TRUE` makes the collection | A migration changes it with |
|---|---|---|
| `Temporal` | Keep valid-time versions of each document, which `AS OF` reads ([temporal queries](temporal.md)) | [`SET TEMPORAL`](#change-temporal-mode) |
| `CreatedBy` | Record the actor of each authored write ([attribution](dml.md#createdby-attribution)) | [`SET CREATEDBY`](#set-createdby) |
| `SkipUnchangedUpdates` | Write nothing for an UPDATE or REPLACE that leaves a document as it is ([SKIP IF UNCHANGED](dml.md#skip-if-unchanged)) | [`SET SKIPUNCHANGEDUPDATES`](#set-skipunchangedupdates-and-set-cachecurrentversion) |
| `CacheCurrentVersion` | Keep a temporal collection's current versions in memory | [`SET CACHECURRENTVERSION`](#set-skipunchangedupdates-and-set-cachecurrentversion) |

### Rules

- A collection has one [primary key](#primary-key).
- The option list names each option at most once, in any order and in any letter case.
- The option list comes before `EXTENDS`, and both come before the `WITH` clauses. `WITH SCHEMA`, `WITH SUBTYPE` and `WITH CHECK` may come in any order among themselves.
- `CacheCurrentVersion: TRUE` without `Temporal: TRUE` is [`INVALID_DEFINITION`](errors.md#invalid_definition), since a standard collection has no versions to cache.
- `CreatedBy: TRUE` needs a database attribution policy of `EXTERNAL` or `COLLECTION` ([SET CREATEDBY](maintenance.md#set-createdby)), and without one it fails with [`CREATEDBY_POLICY_REQUIRED`](errors.md#createdby_policy_required). Every authored write then names its actor or copies one.
- A reference may name a collection that a later statement of the same migration creates, so a collection can reference itself and two collections can reference each other. `COMMIT MIGRATION` checks every such target ([forward references](#pitfall-fk-targets-are-validated-at-commit-migration-not-at-create)).
- A temporal collection keeps past and current versions. `DELETE` closes a document's validity and keeps its history, and `CANCEL VERSION` removes only a future version. MQL has no automatic retention policy or general purge of history.

### Errors

| Code | When it happens | How to fix it |
|---|---|---|
| [`INVALID_TRANSACTION_STATE`](errors.md#invalid_transaction_state) | The statement runs outside a migration. | Run it between `BEGIN MIGRATION` and `COMMIT MIGRATION`. |
| [`DUPLICATE_NAME`](errors.md#duplicate_name) | A collection, view or materialized view already has the name, or two fields of one object share a name, compared without regard to case. | Choose another name. |
| [`SYNTAX_ERROR`](errors.md#syntax_error) | No field, or more than one, is marked `PRIMARY KEY`, an option repeats (`Duplicate option 'Temporal' …`), the list is empty, the parts are out of order, as in `CREATE COLLECTION [App].[A] EXTENDS [App].[T] (Temporal: TRUE) WITH SCHEMA (…)`, or `AS` stands beside `PRIMARY KEY`, a generator, `NOT NULL` or `REFERENCES`. | Mark one key, write the options first, and give a computed field none of those modifiers. |
| [`INVALID_DEFINITION`](errors.md#invalid_definition) | The primary key has a type no key can have, a generator does not fit its key, a key has a default, `CacheCurrentVersion` is on without `Temporal`, or a reference breaks a rule of [references](#references) or [ON REMOVE](#on-remove-actions). | Change the declaration as the message says. |
| [`CREATEDBY_POLICY_REQUIRED`](errors.md#createdby_policy_required) | `CreatedBy: TRUE` is set while the database has no `EXTERNAL` or `COLLECTION` policy. | Run [`SET CREATEDBY`](maintenance.md#set-createdby) earlier in the migration. |
| [`LIMIT_EXCEEDED`](errors.md#limit_exceeded) | A field list holds more than 1,024 fields, objects nest more than 16 levels deep, a subtype union holds more than 1,024 subtypes, or the collection has more than 256 CHECKs. | Split the schema, or flatten its nesting. |
| [`RESERVED_NAMESPACE`](errors.md#reserved_namespace) | The collection is in the `[Mnemic]` namespace or a `[Mnemic.*]` one. | Use a namespace of your own. |
| [`RESERVED_NAME`](errors.md#reserved_name) | The name holds a segment the engine reserves, `__refresh_`, `__alter_` or `__retired_` ([reserved names](#reserved-names)). | Choose another name. |
| [`COLLECTION_NOT_FOUND`](errors.md#collection_not_found) | At `COMMIT MIGRATION`, a reference names a collection that does not exist. | Create the target in the same migration, or correct its name. |
| [`TYPE_MISMATCH`](errors.md#type_mismatch) | At `COMMIT MIGRATION`, a reference's type is not its target's key type. | Give the field the target's key type. |

### Details

- `WITH SCHEMA` is the only way a statement gives a collection its schema. The request that carries a statement holds its flags, its MQL text and its parameters, and no schema of its own ([ExecuteMql](../Protocol/requests.md#executemql)).
- Each field list holds at most 1,024 fields: the collection's own, a nested `OBJECT`'s, an `ARRAY OBJECT` element's and a subtype's. A subtype union, of a collection or of a field, holds at most 1,024 subtypes.
- Nested `OBJECT` and `ARRAY` declarations nest at most 100 levels deep in a statement's text, and a stored schema at most 16. A declaration that parses can therefore still exceed the stored schema's depth.
- The server runs one statement per request, and a client splits a script into statements before sending them ([unbalanced parentheses](#pitfall-unbalanced--after-with-schema-)).

<a id="syntax-3-type-system"></a>

## Field types

A field's type follows its name:

```sql
BEGIN MIGRATION 4;

CREATE COLLECTION [Shop].[Warehouses] WITH SCHEMA (
  [Code] STRING PRIMARY KEY,
  [Address] OBJECT ([Street] STRING NOT NULL, [City] STRING NOT NULL),
  [Docks] ARRAY OBJECT ([Number] INT16 NOT NULL, [Covered] BOOL NOT NULL) NOT NULL DEFAULT [],
  [Bays] ARRAY ARRAY OBJECT ([Slot] INT32 NOT NULL) NOT NULL DEFAULT [],
  [Opens] TIMEONLY NOT NULL,
  [Logo] BYTES NULLABLE,
  [Location] VECTOR(2) NULLABLE
);

COMMIT MIGRATION;

INSERT INTO [Shop].[Warehouses] (
  [Code]: 'STO-1', [Address]: ([Street]: 'Hamngatan 1', [City]: 'Stockholm'),
  [Docks]: [([Number]: 1, [Covered]: TRUE), ([Number]: 2, [Covered]: FALSE)],
  [Bays]: [[([Slot]: 1), ([Slot]: 2)], [([Slot]: 3)]], [Opens]: '07:00:00'
);
```

| Type | Aliases | Size | Description |
|------|---------|------|-------------|
| `STRING` | | Variable | UTF-8 text |
| `INT8` | | 1 byte | Signed 8-bit integer |
| `INT16` | | 2 bytes | Signed 16-bit integer |
| `INT32` | `INT` | 4 bytes | Signed 32-bit integer |
| `INT64` | `LONG` | 8 bytes | Signed 64-bit integer |
| `BOOL` | | 1 byte | Boolean |
| `FLOAT32` | `SINGLE` | 4 bytes | 32-bit floating point (IEEE 754 single) |
| `FLOAT64` | `FLOAT`, `DOUBLE` | 8 bytes | 64-bit floating point (IEEE 754 double) |
| `VECTOR(n)` | | Variable, the value `4 × n` bytes | A dense `FLOAT32` vector of fixed dimension `n`, from 1 to 32,768 ([rows](../Protocol/rows.md#variable-width-region)) |
| `DECIMAL` | | 16 bytes | 128-bit decimal |
| `GUID` | | 16 bytes | UUID |
| `DATETIME` | | 10 bytes | An instant with its UTC offset, 100-nanosecond precision ([date and time](../Protocol/values.md#date-and-time)) |
| `DATEONLY` | | 4 bytes | Date only (day number) |
| `TIMEONLY` | | 8 bytes | Time only (ticks since midnight) |
| `BYTES` | | Variable | Raw binary data |
| `OBJECT (...)` | | Variable | Nested object with sub-fields |
| `ARRAY type` | | Variable | Array of scalar type |
| `ARRAY OBJECT (...)` | | Variable | Array of objects |
| `ARRAY ARRAY type` | | Variable | Nested arrays, one element level per `ARRAY` |

An [enum](enums.md) and a [named composite type](composite-types.md#composition--a-field-whose-type-is-a-composite-type) are field types too, and so is an `ARRAY` of either. `VECTOR` values, literals and nearest-neighbour indexes are on [vector search](vectors.md).

### Rules

- MQL has no `STRING(50)`, `VARCHAR(50)` or `CHAR(2)` type, so a field declared with one is a [`SYNTAX_ERROR`](errors.md#syntax_error). Hold a string's length with a CHECK ([string length](#string-length)).
- An empty nested schema keeps its parentheses, `OBJECT ()` or `ARRAY OBJECT ()`, and so does its printed form, which therefore parses again. An empty `OBJECT` value is `()`, a present value distinct from NULL, and it keeps its position inside flat and nested arrays.
- `ADD FIELD [F] OBJECT () DEFAULT ()` backfills a present empty `OBJECT`. A child added to an empty `OBJECT` takes its default in present parents, and NULL parents stay NULL. Unrelated field changes keep empty `OBJECT` values.
- Each `ARRAY` keyword declares one element level with a schema of its own. Nested literals keep empty arrays, scalar types, `OBJECT` fields and `OBJECT` subtypes, and field membership, enum membership and required fields are checked in every `OBJECT` element. An array element is never NULL, at any level, and a NULL element fails with [`INVALID_VALUE`](errors.md#invalid_value) (`NULL is not allowed as an array element.`).
- A `BYTES` literal is Base64 text. The empty literal `''` is a present, zero-length value distinct from NULL: equality, indexes, joins, grouping, `COUNT([field])` and `COUNT(DISTINCT [field])` treat it as a value ([JOIN](joins.md#join)).
- A `VECTOR(n)` holds exactly `n` finite `FLOAT32` components. Write it as a `VECTOR[1, -0.5, 2]` literal. A value of another dimension, or one holding NaN or an infinity, fails with [`INVALID_VALUE`](errors.md#invalid_value) (`VECTOR value for field 'V' has 3 components; the field declares VECTOR(2).`).

## Field modifiers

A field's modifiers follow its type, in this order:

```
<name> <type> [NOT NULL | NULLABLE] [PRIMARY KEY [AUTOINCREMENT | SEQUENTIAL]]
    [AS ( <expression> ) [STORED]]
    [[PINNED] REFERENCES <collection> [ON REMOVE { Restrict | Cascade | SetNull }] [MATCH { FULL | SIMPLE }] | PINNED]
    [DEFAULT { <literal> | NOW }]
```

```sql
BEGIN MIGRATION 5;

CREATE COLLECTION [Shop].[Coupons] WITH SCHEMA (
  [Code] STRING PRIMARY KEY,
  [Percent] INT32 NOT NULL,
  [Note] STRING NULLABLE,
  [Sku] STRING NULLABLE REFERENCES [Shop].[Products] ON REMOVE SetNull,
  [CreatedAt] DATETIME NOT NULL DEFAULT NOW
);

COMMIT MIGRATION;

INSERT INTO [Shop].[Coupons] ([Code]: 'SPRING10', [Percent]: 10, [Sku]: 'CMP-1102');
```

| Modifier | Declares |
|---|---|
| `NOT NULL` | The field always holds a value ([nullability](#nullability)). |
| `NULLABLE` | The field may hold NULL, as every field but the key may by default. |
| `PRIMARY KEY` | The field identifies the documents ([primary key](#primary-key)). |
| `AUTOINCREMENT` | The server numbers an `INT32` or `INT64` key an insert leaves out. |
| `SEQUENTIAL` | The server generates a UUIDv7 for a `GUID` key an insert leaves out ([SEQUENTIAL](#sequential--timestamp-local-guid-keys)). |
| `AS ( <expression> ) [STORED]` | The field is computed from the document's other fields ([computed columns](#computed-columns)). |
| `REFERENCES <collection>` | The field holds keys of another collection ([references](#references)). |
| `PINNED REFERENCES <collection>` | The field holds a key and a revision of a temporal collection's document ([pinned references](#pinned-references-pinned-references)). |
| `PINNED` | The field holds such pins and references nothing. |
| `DEFAULT { <literal> \| NOW }` | The value a write that leaves the field out gives it ([defaults](#defaults-at-creation)). |

### Nullability

A field may hold NULL unless it is `NOT NULL`, and `NULLABLE` says so explicitly. The primary key is never NULL, and `NULLABLE PRIMARY KEY` is [`INVALID_DEFINITION`](errors.md#invalid_definition). An insert that leaves out a `NOT NULL` field without a default is refused with [`NOT_NULL_VIOLATION`](errors.md#not_null_violation), at every nesting level ([every NOT NULL field needs a value](#pitfall-every-not-null-field-needs-a-value-at-every-nesting-level)).

### Primary key

Every collection has exactly one primary key, a top-level stored field of type `INT8`, `INT16`, `INT32`, `INT64`, `GUID`, `STRING` or `BYTES`. `AUTOINCREMENT` numbers an `INT32` or `INT64` key an insert leaves out, and `SEQUENTIAL` generates a `GUID` key:

```sql
BEGIN MIGRATION 6;

CREATE COLLECTION [Shop].[Notes] WITH SCHEMA (
  [Id] INT64 PRIMARY KEY AUTOINCREMENT,
  [Text] STRING NOT NULL
);

COMMIT MIGRATION;

INSERT INTO [Shop].[Notes] (([Text]: 'Restock the mugs'), ([Text]: 'Call Keyworks'))
RETURNING [Id], [Text];
```

Returns:

| Id | Text |
|---|---|
| 1 | 'Restock the mugs' |
| 2 | 'Call Keyworks' |

- An integer key keeps its native width of one, two, four or eight bytes.
- A `STRING` key compares by Unicode 16.0's simple lowercase mapping, without normalization: the stored value keeps its spelling, while lookups, uniqueness, joins, references and subscriptions compare its folded identity ([string case-sensitivity](queries.md#string-case-sensitivity)). A `BYTES` key compares by its exact bytes.
- `''` is a present empty `STRING` key, and the Base64 spelling of a present empty `BYTES` key. Neither is NULL, so `WHERE [Id] IS NULL` matches no document, in a query, a temporal read or a write.
- A `STRING` or `BYTES` key stays on the document's home data page even when the document's body spills to other pages. A key too long to fit there fails with [`LIMIT_EXCEEDED`](errors.md#limit_exceeded) before the write changes anything: on a page of 8,192 bytes a key holds at most 7,952 (`Primary key (20000 bytes) exceeds the inline cap (7952 bytes) for page size 8192.`).
- A key may also declare `REFERENCES`, a one-to-one relationship, but never `PINNED REFERENCES`: a key is the identifier itself, so `[Id] INT32 PRIMARY KEY PINNED REFERENCES [App].[Owners]` is [`INVALID_DEFINITION`](errors.md#invalid_definition).
- A key takes no default ([`INVALID_DEFINITION`](errors.md#invalid_definition)) and is never computed: `AS` beside `PRIMARY KEY` is a [`SYNTAX_ERROR`](errors.md#syntax_error).
- An insert that leaves out an `AUTOINCREMENT` key, or gives it `0`, gets the next number. Another key fails with [`INVALID_VALUE`](errors.md#invalid_value) unless the insert says `FORCE ID`, which stores the key it gives ([an explicit key needs FORCE ID](#pitfall-implicit-auto-increment-vs-explicit-pk)).
- A migration changes the key with [`SET PRIMARY KEY`](#change-the-primary-key) and its generator with [`SET` and `DROP AUTOINCREMENT` or `SEQUENTIAL`](#change-the-key-generator).

### Defaults at creation

Declare a default at the end of a field definition, after its nullability and any `REFERENCES` modifiers. A write that leaves the field out gets the default, at any depth:

```sql
BEGIN MIGRATION 7;

CREATE COLLECTION [Shop].[Carts] WITH SCHEMA (
  [Id] INT32 PRIMARY KEY AUTOINCREMENT,
  [OpenedAt] DATETIME NOT NULL DEFAULT NOW,
  [Currency] STRING NOT NULL DEFAULT 'SEK',
  [Items] ARRAY OBJECT (
    [Sku] STRING NOT NULL,
    [Quantity] INT32 NOT NULL DEFAULT 1
  ) NOT NULL DEFAULT []
);

COMMIT MIGRATION;

INSERT INTO [Shop].[Carts] ([Items]: [([Sku]: 'CMP-1102')])
RETURNING [Id], [Currency], [Items];
```

Returns:

| Id | Currency | Items |
|---|---|---|
| 1 | 'SEK' | [([Sku]: 'CMP-1102', [Quantity]: 1)] |

- `DEFAULT <literal>` and `DEFAULT NOW` work in `CREATE COLLECTION` and `CREATE TYPE`, including nested `OBJECT` fields, the objects of `ARRAY OBJECT` fields and of arrays of arrays at every level (`ARRAY ARRAY OBJECT (...)`), and subtype fields. They store the same default `ALTER FIELD ... SET DEFAULT` stores.
- An omitted field gets its default, and an explicit value, including NULL, wins. An explicit NULL on a `NOT NULL` field still fails with [`NOT_NULL_VIOLATION`](errors.md#not_null_violation), and a default never changes a field's nullability.
- `NOW` is valid for a `DATETIME` field and reads the clock of each statement that takes the default, not the clock of the creating statement.
- Every object, or list of objects, a write assigns as a field's value takes the defaults of the fields it leaves out, at any depth, as an insert does ([defaults](dml.md#defaults)). A field a write assigns `DEFAULT` takes it too. The top-level fields a REPLACE leaves out do not.
- A default is a literal, including an object, an array, an enum member and a vector literal, or `NOW`. An expression is a [`SYNTAX_ERROR`](errors.md#syntax_error). A parameter, a `PIN` value and `DEFAULT NULL` fail with [`FEATURE_NOT_SUPPORTED`](errors.md#feature_not_supported): a value given per call means nothing to the later writes that take the default, and a field without a default reads NULL.
- The primary key, a computed field, a discriminator and a pinned reference take no default ([`INVALID_DEFINITION`](errors.md#invalid_definition)): their values are an identity, a derived value, a subtype or an explicit `PIN(<key>, <revision>)`.
- A child's default applies inside a present parent and never creates a missing one. A default on the parent may supply it with its omitted children: `OBJECT ([Code] INT32 NOT NULL DEFAULT 7) DEFAULT ()`.
- `[Meta].[CreatedAt]` is revision metadata the server keeps, and needs no field ([Meta fields](system-collections.md#meta-fields)).
- An `ADD FIELD`'s `DEFAULT` differs: it fills the documents that exist once ([ADD FIELD](#add-field)).

### CHECK constraints

`WITH CHECK [<name>] ( <condition> )` after `WITH SCHEMA` declares a rule every INSERT, UPDATE, REPLACE and UPSERT must keep. Repeat the clause for more rules. A name is optional, and the refusal's message shows it:

```sql
BEGIN MIGRATION 8;

CREATE COLLECTION [Shop].[Labels] WITH SCHEMA (
  [Id] INT32 PRIMARY KEY,
  [Country] STRING NOT NULL,
  [Name] STRING NOT NULL
)
WITH CHECK [CountryLength] (LENGTH([Country]) = 2)
WITH CHECK [NameLength] (LENGTH([Name]) <= 50);

COMMIT MIGRATION;

INSERT INTO [Shop].[Labels] (([Id]: 1, [Country]: 'SE', [Name]: 'Sweden'), ([Id]: 2, [Country]: 'PT', [Name]: 'Portugal'));
```

```sql
-- fails with CHECK_VIOLATION
INSERT INTO [Shop].[Labels] ([Id]: 3, [Country]: 'SWE', [Name]: 'Sweden');
```

A write fails a CHECK only when its condition is FALSE, and TRUE and UNKNOWN (NULL) pass. A NULL input can still give FALSE, as `[F] IS NOT NULL` does, and `COALESCE` and conditional expressions apply their own NULL rules. A condition uses the expressions and functions `WHERE` uses ([functions](functions.md)). `NOW` in a CHECK is the instant of the statement whose write it checks, so `WITH CHECK ([Stamp] = NOW)` holds for a row the statement writes with `[Stamp]: NOW`.

<a id="string-length"></a>

A CHECK holds a string's length, since MQL has no `STRING(50)`. `LENGTH` counts UTF-16 code units, including trailing spaces, so `[CountryLength]` above needs exactly two and `[NameLength]` allows zero to fifty. `NOT NULL` refuses NULL by itself, with [`NOT_NULL_VIOLATION`](errors.md#not_null_violation), and allows the empty string.

`WITH CHECK` right after an inline `OBJECT (...)` belongs to that object, and after an `ARRAY OBJECT (...)` to each of its elements. Its field names bind to that object only, never to an enclosing one. Write an object's checks before its field's modifiers, such as `NOT NULL` and `DEFAULT`:

```sql
BEGIN MIGRATION 9;

CREATE COLLECTION [Shop].[Newsletters] WITH SCHEMA (
  [Id] INT32 PRIMARY KEY,
  [Recipients] ARRAY OBJECT (
    [Email] STRING NOT NULL,
    [Delivery] OBJECT (
      [Label] STRING,
      [Tags] ARRAY OBJECT ([Name] STRING NOT NULL)
        WITH CHECK [NameLength] (LENGTH([Name]) <= 30)
    ) WITH CHECK [LabelLength] (LENGTH([Label]) <= 50)
  ) WITH CHECK [EmailLength] (LENGTH([Email]) <= 100) NOT NULL DEFAULT []
) WITH CHECK [PositiveId] ([Id] > 0);

COMMIT MIGRATION;
```

Here `EmailLength` checks each recipient, `LabelLength` that recipient's `[Delivery]` object and `NameLength` each element of `[Delivery].[Tags]`, while `PositiveId` checks the document. An object's CHECKs keep their scope through `CREATE TYPE`, `ADD FIELD`, printing and reopening the database. Different objects, and the collection, may reuse a CHECK name, and the names within one object differ without regard to case.

The CHECKs of an object with [subtypes](polymorphism.md#field-level-polymorphism-polymorphic-sub-documents) check each value by its own subtype. They test it with `SUBTYPE IS [Name]`, `SUBTYPE IS NOT [Name]` and `SUBTYPE [NOT] IN ([A], [B])`, and read the fields its subtypes add. A field the value's subtype lacks reads NULL, so a rule for some subtypes names them:

```sql
BEGIN MIGRATION 10;

CREATE COLLECTION [Shop].[Fees] WITH SCHEMA (
  [Id] INT32 PRIMARY KEY,
  [Components] ARRAY OBJECT ([Amount] DECIMAL NOT NULL)
    WITH CHECK [Payer] (SUBTYPE NOT IN ([subscription], [station])
      OR ([PayerMode] = 1 AND [PayerId] IS NOT NULL)
      OR ([PayerMode] = 2 AND [PayerId] IS NULL))
    WITH SUBTYPE [usage] ()
    WITH SUBTYPE [subscription] ([PayerMode] INT16 NOT NULL, [PayerId] INT32)
    WITH SUBTYPE [station] ([PayerMode] INT16 NOT NULL DEFAULT 2, [PayerId] INT32)
    NOT NULL DEFAULT []
);

COMMIT MIGRATION;
```

`[Payer]` checks each `[subscription]` and `[station]` element by its own payer fields and passes every `[usage]` element, which has none.

A field of type `GUID` or `DATETIME` compares with a string literal as a value of its own type, so a CHECK can name a sentinel value directly:

```sql
BEGIN MIGRATION 11;

CREATE COLLECTION [Shop].[Refunds] WITH SCHEMA (
  [Id] INT32 PRIMARY KEY,
  [OrderId] GUID NOT NULL,
  [RefundedAt] DATETIME NOT NULL
)
WITH CHECK [OrderSet] ([OrderId] != '00000000-0000-0000-0000-000000000000')
WITH CHECK [AfterLaunch] ([RefundedAt] >= '2020-01-01T00:00:00Z');

COMMIT MIGRATION;
```

#### Rules

- A collection CHECK reads the collection's fields and the fields its subtypes add, and an object's CHECK the fields of its object. A field name that does not resolve there is [`INVALID_DEFINITION`](errors.md#invalid_definition).
- A CHECK reads no parameter, since a stored rule needs no value per call, and no virtual computed field, since it runs before a read computes that field. Both are [`INVALID_DEFINITION`](errors.md#invalid_definition). A stored computed field holds its value and may be read.
- A collection's CHECK names, its own and those its `EXTENDS` bases give it, differ without regard to case, so `DROP CHECK [<name>]` names one CHECK. A repeated name is [`DUPLICATE_NAME`](errors.md#duplicate_name).
- A collection holds at most 256 CHECKs, its own and those it inherits together, and each object at most 256 ([`LIMIT_EXCEEDED`](errors.md#limit_exceeded)).
- A subtype test names only subtypes the object declares. Another name is [`INVALID_DEFINITION`](errors.md#invalid_definition) (`Unknown subtype 'X'. Known subtypes: …`) when the CHECK is declared.
- A string literal that is no value of the field's type, such as `'not-a-guid'` against a `GUID` field, refuses the definition with [`INVALID_VALUE`](errors.md#invalid_value) ([comparison values](queries.md#comparison-value-notes)).
- An absent or NULL object and an empty array hold no object to check, while the fields' nullability still applies.
- CHECKs are stored in the catalog and survive a restart. `DROP COLLECTION` removes them with the collection.
- A migration adds and drops the CHECKs of an existing collection, of its object fields and of a named type ([ADD CHECK and DROP CHECK](#add-and-drop-check-constraints)). While a CHECK names one of a field's subtypes, or reads a field only that subtype declares, [`ALTER FIELD ... DROP SUBTYPE`](#alter-field--add-subtype-and-drop-subtype) of it is [`INVALID_DEFINITION`](errors.md#invalid_definition).
- A stored CHECK that cannot be read is a structural corruption, `CHECK_EXPRESSION_INVALID`, and never reads as NULL. It stops the database before its first statement and quarantines the catalog ([engine health](health.md)).

### References

`REFERENCES <collection>` makes a field hold keys of another collection. A write whose key names no document of the target fails with [`FK_VIOLATION`](errors.md#fk_violation), and `ON REMOVE` decides what removing a referenced document does ([ON REMOVE actions](#on-remove-actions)). An array of keys references each element:

```sql
BEGIN MIGRATION 12;

CREATE COLLECTION [Shop].[Wishlists] WITH SCHEMA (
  [Id] INT32 PRIMARY KEY,
  [CustomerId] INT32 NOT NULL REFERENCES [Shop].[Customers] ON REMOVE Cascade,
  [Skus] ARRAY STRING NOT NULL REFERENCES [Shop].[Products] ON REMOVE Cascade DEFAULT []
);

COMMIT MIGRATION;

INSERT INTO [Shop].[Wishlists] ([Id]: 1, [CustomerId]: 2, [Skus]: ['ELE-2001', 'HOM-3002']);
```

```sql
-- fails with FK_VIOLATION
INSERT INTO [Shop].[Wishlists] ([Id]: 2, [CustomerId]: 2, [Skus]: ['XYZ-0000']);
```

- A reference's type is its target's key type, of any of the seven key types, in a scalar field, an array of keys and a field repeated inside an array of objects, inside nested objects and subtypes too.
- A `STRING` reference compares without regard to case, as the key does ([string case-sensitivity](queries.md#string-case-sensitivity)), and a `BYTES` reference by its exact bytes. An empty `STRING` or `BYTES` value is a present reference that needs an empty key in the target ([empty references](#pitfall-empty-string-and-bytes-array-references-are-not-null)). A NULL field of an array's object is no reference.
- A reference binds to its target's identity, not its name. Renaming or moving either collection keeps the relationship and rewrites nothing, and the target's former name does not redirect it. Metadata shows the target's current name.
- A reference needs its target when it is written. When the target's collection is temporal, that is a version valid now. A temporal document written with `VALID FROM` is checked at that instant instead, so one dated to when its target was there may refer to a target that has ended since.
- Dropping a target needs its referencing fields or collections removed in the same migration. `COMMIT MIGRATION` fails with [`DEPENDENT_OBJECTS_EXIST`](errors.md#dependent_objects_exist) while a reference to a dropped target is left, even when no document holds one, and a target recreated under its former name needs a new reference.
- `Cascade` on an array of keys removes each matching element and keeps the others. `SetNull` on a field of an array's objects clears the matching fields and keeps the objects. An array-element index can serve membership reads over an array of keys.
- A stored array of `STRING` keys whose framing or UTF-8 is malformed fails with `ARRAY_PAYLOAD_CORRUPT`, a structural corruption, before the target is read ([engine health](health.md)).
- A reference and a concurrent removal of its target never both commit: the second fails with the transient [`TX_CONFLICT_FWW`](errors.md#tx_conflict_fww) ([concurrent removal](#pitfall-a-reference-and-a-concurrent-removal-cannot-both-commit)).

A reference belongs to the field that declares it. Sibling subtypes may give one path different targets, key types, array dimensions, removal actions or pin modes, or leave it unconstrained in one of them. Validation, reverse lookup, sealing and removal follow each document's own declaration, and two subtypes that declare the same reference at one path count as one reference, for `MATCH FULL` too. Renames, added and dropped subtypes, a rolled-back migration and reopening the database keep each declaration that remains.

<a id="match-full"></a>

`MATCH FULL` and `MATCH SIMPLE` apply to a reference that can be partly NULL, which is a nullable reference field inside an `ARRAY OBJECT`. Under `MATCH SIMPLE`, the default, each element is checked by itself and a NULL field is skipped. Under `MATCH FULL` one array value references in every element or in none:

```sql
BEGIN MIGRATION 13;

CREATE COLLECTION [Shop].[Bundles] WITH SCHEMA (
  [Id] INT32 PRIMARY KEY,
  [Items] ARRAY OBJECT (
    [Sku] STRING NULLABLE REFERENCES [Shop].[Products] MATCH FULL,
    [Label] STRING
  )
);

COMMIT MIGRATION;
```

```sql
-- fails with FK_VIOLATION
INSERT INTO [Shop].[Bundles] ([Id]: 1, [Items]: [([Sku]: 'ELE-2001'), ([Label]: 'gift wrap')]);
```

- A mix of NULL and present fields in one value fails with [`FK_VIOLATION`](errors.md#fk_violation) (`FK MATCH FULL violation: '[Shop].[Bundles].Items.Sku' has 1 of 2 array elements referencing a value and the rest null.`), and an empty or all-NULL array is clean.
- Under `MATCH FULL`, `ON REMOVE SetNull` treats the value as one reference, as SQL's `ON DELETE SET NULL` treats a `MATCH FULL` key. When any element names the removed target, or for a pin the cancelled revision, it clears the field in every element of the value, so a document never references in part.
- `MATCH FULL` looks at the field in every element of the value, through nested arrays, objects and each element's subtype, among the fields that declare the same reference. An empty inner array adds nothing. A `DELETE`, the end of a temporal version, `CANCEL VERSION`, a statement removing several targets of one value and wall-clock expiry settle each document this way.
- To keep the other references, repoint them before the removal, or declare `MATCH SIMPLE`, under which `SetNull` clears only the matching elements.
- A single-column reference is NULL or not, and an array element is never NULL, so the two modes differ only for a field of an array's objects. `CREATE COLLECTION` and `ADD FIELD` declare the mode, and [`SET REFERENCES`](#change-a-reference) changes it.

### Pinned references (`PINNED REFERENCES`)

A pinned reference records the target document's key and its revision, so it keeps naming the exact version it was written against after the target's version ends or a newer one replaces it. Write one with `PIN(<key>, <revision>)`:

```sql
BEGIN MIGRATION 14;

CREATE COLLECTION [Shop].[Quotes] WITH SCHEMA (
  [Id] GUID PRIMARY KEY SEQUENTIAL,
  [Price] STRING PINNED REFERENCES [Shop].[Prices] ON REMOVE Restrict,
  [Alternatives] ARRAY STRING PINNED REFERENCES [Shop].[Prices]
);

COMMIT MIGRATION;

INSERT INTO [Shop].[Quotes] (
  [Price]: PIN('ELE-2001', 2),
  [Alternatives]: [PIN('CMP-1101', 1), PIN('CMP-1102', 2)]
);

FROM [Shop].[Quotes] SELECT [Price].[Id] AS [Sku], [Price].[Revision] AS [Revision];
```

Returns:

| Sku | Revision |
|---|---|
| 'ELE-2001' | 2 |

- The target must be temporal, since a standard collection keeps no earlier version a revision could name ([pinned FK requires a temporal target](#pitfall-pinned-fk-requires-a-temporal-target)). Another target is [`INVALID_DEFINITION`](errors.md#invalid_definition) at `COMMIT MIGRATION`.
- `ON REMOVE Cascade` is [`INVALID_DEFINITION`](errors.md#invalid_definition), since a pin is meant to keep its version and would be deleted with it. `Restrict`, the default, refuses `CANCEL VERSION` of a pinned revision with [`FK_VIOLATION`](errors.md#fk_violation) (`CANCEL VERSION AT blocked: pinned FK … still references revision 2 …`), and `SetNull`, on a nullable field, clears the pin.
- An array of pins takes a `PIN` per element, and a bare key fails with [`TYPE_MISMATCH`](errors.md#type_mismatch) ([every element needs a PIN](#pitfall-pinned-array-fk-every-element-needs-an-explicit-pin)). `Restrict` blocks `CANCEL VERSION` when any element binds the revision, and `SetNull` drops each element that matches both the key and the revision.
- The removal actions also apply when `REPLACE`, a covering temporal INSERT or `CANCEL VERSION ... UPDATE PREVIOUS SET` removes the last retained part of the bound revision. A surviving front or tail keeps the revision a `PIN` names. Every change to the references commits or rolls back with the write that causes it.
- A pinned reference supports the seven key types, in a scalar field, an array and a field of an array's objects. An empty key is valid, NULL is an absent scalar reference, and a cancellation matches the key and the exact revision.
- In an expression a scalar pin is its key: comparison, ordering, grouping, joins and `PARTITION BY` read the key and do not split by revision ([scalar pinned expressions](#pitfall-scalar-pinned-expressions-use-the-id-half)). `[Price].[Id]` reads the key and `[Price].[Revision]` the revision as an `INT64`, and projecting `[Price]` returns the complete pin ([nested field access](queries.md#nested-field-access)).
- A collection's subtype and a polymorphic object's subtype may declare a pinned reference among their fields ([subtypes](polymorphism.md)).
- `PINNED REFERENCES` declares a scalar pin or an array of pins, never an array of arrays of them: `[Lists] ARRAY ARRAY GUID PINNED REFERENCES [App].[Tariffs]` is [`TYPE_MISMATCH`](errors.md#type_mismatch). A query may compute such a value, as `COLLECT_ARRAY` over a pinned array does ([supported aggregates](aggregation.md#supported-aggregates)), or a wildcard `REPLACE` such as `SELECT * REPLACE ([Pins] AS [Groups][])` ([wildcard projection](queries.md#wildcard-projection-exclude-replace-and-rename)).

`PINNED` alone declares a field stored pinned that references nothing. It holds `PIN(<key>, <revision>)` values, and nothing checks the document or the revision a pin names:

```sql
BEGIN MIGRATION 15;

CREATE COLLECTION [Shop].[Snapshots] WITH SCHEMA (
  [Id] GUID PRIMARY KEY SEQUENTIAL,
  [Price] STRING PINNED
);

COMMIT MIGRATION;

INSERT INTO [Shop].[Snapshots] ([Price]: PIN('HOM-3002', 9));
```

`CREATE COLLECTION` and `ADD FIELD` declare one, a scalar or an array of pins of the seven key types, which reads NULL until a pin is written. `ON REMOVE` and `MATCH` belong to `REFERENCES` and cannot follow `PINNED` alone ([`SYNTAX_ERROR`](errors.md#syntax_error)). A field stored pinned takes no `DEFAULT` or `AS` and is never the primary key ([`INVALID_DEFINITION`](errors.md#invalid_definition)). A migration gives it a reference, changes the reference or drops it with [`SET PINNED REFERENCES` and `DROP REFERENCES`](#change-a-reference), and the field stays stored pinned throughout.

### `SEQUENTIAL` — timestamp-local GUID keys

`SEQUENTIAL` makes the server generate an RFC 9562 UUIDv7 for a `GUID` key an insert leaves out, as `AUTOINCREMENT` numbers an integer key. The sample database's keys are `SEQUENTIAL`:

```sql
INSERT INTO [Shop].[Reviews] ([Sku]: 'HOM-3002', [Stars]: 4)
RETURNING [Id], [Sku], [Stars];
```

Returns:

| Id | Sku | Stars |
|---|---|---|
| <uuid> | 'HOM-3002' | 4 |

A UUIDv7's first 48 bits hold a millisecond timestamp, and a `GUID` index key orders by RFC network byte order. With a normally advancing clock new keys therefore cluster at the right end of the key range, where random UUIDv4 keys would scatter.

- `SEQUENTIAL` is valid only on a `GUID` primary key, and on another field or key type it is [`INVALID_DEFINITION`](errors.md#invalid_definition) (`SEQUENTIAL requires a GUID PRIMARY KEY.`). Use `AUTOINCREMENT` for an `INT32` or `INT64` key.
- `SEQUENTIAL` beside `AUTOINCREMENT` or `AS ( <expression> )` is a [`SYNTAX_ERROR`](errors.md#syntax_error) (`Field 'Id' cannot be both AUTOINCREMENT and SEQUENTIAL.`).
- A key the insert gives wins: `SEQUENTIAL` fills only a key the insert leaves out.
- A UUIDv7 is no gap-free or strictly increasing sequence. Its remaining bits are random, so keys of one millisecond have no guaranteed order, and a clock set back or a key the insert gives can land in an earlier range. Use `AUTOINCREMENT` when the application needs ascending numbers.
- The key is a 16-byte `GUID` like any other.
- A migration adds or drops it with [`ALTER FIELD <key> SET SEQUENTIAL` and `DROP SEQUENTIAL`](#change-the-key-generator).

## Computed columns

`AS ( <expression> )` makes a field computed from the document's other fields. A virtual computed field is evaluated on every read and holds no stored value, and `STORED` after the expression keeps the value with the document:

```sql
BEGIN MIGRATION 16;

ALTER COLLECTION [Shop].[Lines] ADD FIELD [Total] DECIMAL AS ([Quantity] * [UnitPrice]);

COMMIT MIGRATION;

FROM [Shop].[Lines]
WHERE [OrderId] = '10000000-0000-4000-8000-000000000001'
ORDER BY [Sku]
SELECT [Sku], [Quantity], [UnitPrice], [Total];
```

Returns:

| Sku | Quantity | UnitPrice | Total |
|---|---|---|---|
| 'CMP-1102' | 2 | 690 | 1380 |
| 'ELE-2001' | 1 | 2490 | 2490 |

An expression binds to the object that holds the field, and a subtype's expression reads the base fields and the fields of its own subtype:

```sql
BEGIN MIGRATION 17;

CREATE COLLECTION [Shop].[Kits] WITH SCHEMA (
  [Id] INT32 PRIMARY KEY,
  [Price] OBJECT (
    [Net] DECIMAL,
    [Gross] DECIMAL AS ([Net] * 1.25)
  ),
  [Parts] ARRAY OBJECT (
    [Sku] STRING NOT NULL,
    [Quantity] INT32 NOT NULL,
    [Each] DECIMAL NOT NULL,
    [LineTotal] DECIMAL AS ([Quantity] * [Each])
  )
    WITH SUBTYPE [standard] ()
    WITH SUBTYPE [discounted] (
      [Discount] DECIMAL NOT NULL,
      [Payable] DECIMAL AS ([Each] - [Discount])
    )
);

COMMIT MIGRATION;

INSERT INTO [Shop].[Kits] (
  [Id]: 1,
  [Price]: ([Net]: 2000),
  [Parts]: [
    SUBTYPE [standard] ([Sku]: 'CMP-1101', [Quantity]: 1, [Each]: 1490),
    SUBTYPE [discounted] ([Sku]: 'CMP-1102', [Quantity]: 2, [Each]: 690, [Discount]: 90)
  ]
);

FROM [Shop].[Kits] SELECT [Id], [Price].[Gross] AS [Gross];
```

Returns:

| Id | Gross |
|---|---|
| 1 | 2500.00 |

### Rules

- A write never gives a computed field a value, at any depth: an INSERT, UPDATE, REPLACE or UPSERT that does fails with [`INVALID_STATEMENT`](errors.md#invalid_statement). The server computes the value for reads, `RETURNING` and change events.
- A stored expression calls only immutable built-in functions and reads plain or stored fields. A clock function such as `NOW`, a custom function, an enum lookup function such as `ENUM_LABEL` and a virtual computed field are [`INVALID_DEFINITION`](errors.md#invalid_definition). Declare a virtual field it reads `STORED` instead.
- A stored field supports ordinary indexes, `INCLUDE` payloads, partial indexes and CHECKs, and `ADD FIELD ... AS (...) STORED` fills the documents that exist.
- A computed field may sit in the collection's base, a nested `OBJECT`, an `ARRAY OBJECT` element, a collection's or a field's subtype, or a named type used through composition or `EXTENDS`.
- A computed field may read other computed fields of its scope, which are computed first, whatever their declaration order. A field that reads itself, or a cycle, is [`INVALID_DEFINITION`](errors.md#invalid_definition) when it is declared.
- A computed field is nullable, even where `COALESCE`, `IFNULL` or `CASE` never give NULL. It is never the primary key, `AUTOINCREMENT` or a reference, pinned or not, since its value has no identity a key or a reference could anchor to. `AS` beside `NOT NULL`, `PRIMARY KEY`, `AUTOINCREMENT` or `REFERENCES` is a [`SYNTAX_ERROR`](errors.md#syntax_error), and `SET NOT NULL` on a computed field is [`INVALID_DEFINITION`](errors.md#invalid_definition).
- A computed field is one value per document, so an array element path is neither the value nor an operand of it (`AS ([Tags][])`, `AS (UPPER([Tags][]))`), and a CHECK operand such as `UPPER([Tags][])` is refused too, all with [`FEATURE_NOT_SUPPORTED`](errors.md#feature_not_supported). An element predicate keeps its meaning in both: `[Urgent] BOOL AS ([Tags][] = 'urgent')` and `WITH CHECK ([Tags][] != 'bad' ALL)` ([element paths](queries.md#array-element-paths-read-no-single-value)).
- A CHECK reads a stored computed field, never a virtual one ([CHECK constraints](#check-constraints)).
- A migration replaces an expression, or moves a field between plain, virtual and stored, with [`SET COMPUTED`](#change-a-computed-mode).

### Details

- A computed result may be a scalar, an `OBJECT`, an `ARRAY` or a `VECTOR(n)`. A structured result keeps its declared shape in every arm that gives a value: field order, names, child types and nullability, vector width, named type and enum, reference targets, subtype layouts and nested computed definitions. An arm of another shape is [`INVALID_DEFINITION`](errors.md#invalid_definition) when the field is declared.
- On a polymorphic path the expression reads the value's own subtype, and a field the subtype lacks reads NULL. A field absent from a document's subtype reads a typed NULL when another subtype declares it, and never another document's data.
- Reading a child of a virtual computed object computes the parent before filtering or projecting.
- A value that does not fit the field's type fails the read with [`INVALID_VALUE`](errors.md#invalid_value) (`Computed result cannot be represented as INT32.`), so one such document fails every read that computes the field, including `SELECT *`. Wrap the expression in `TRY(...)` to read NULL instead ([integer arithmetic](#pitfall-integer-arithmetic-uses-int64-and-explicit-recovery)).
- A declaration that narrows a number clearly out of range is [`INVALID_DEFINITION`](errors.md#invalid_definition): a field of the same family wider than the declared type (`INT8 AS ([Int64Field])`, which `CAST([Int64Field] AS INT8)` accepts), and a part whose integer range lies wholly outside the type (`INT8 AS (1000)`, `INT8 AS (CASE WHEN ... THEN 1000 ELSE -1 END)`). Arithmetic at the edge of the type (`INT32 AS ([X] + 1)` over an `INT32` `[X]`) is accepted, and so is a mix of integer, `DECIMAL` and floating point, which the read narrows or refuses.
- `MOD` and `%` over integers bound the remainder by the divisor's largest magnitude, so a varying divisor makes no remainder a declaration error. Each computed value is still checked when it is read.
- `WHERE`, `ORDER BY` and `GROUP BY` over a virtual computed field compute it for each document first, and no index holds it. Declare the field `STORED` and index it when a filter on it must be selective ([virtual fields need read-time evaluation](#pitfall-virtual-computed-fields-require-read-time-evaluation-stored-fields-can-use-indexes)).
- A write's `WHERE` (UPDATE, REPLACE, DELETE, SEAL, UNSEAL, CANCEL VERSION) over a virtual computed field matches the documents the same read finds, and `EXPLAIN` reports `DeferredPredicate` ([EXPLAIN](explain.md)).
- A join, a window, an aggregate's argument, `FILTER` and `ORDER BY`, and a correlated subquery see computed values on either side ([JOIN enriches what consumers observe](#pitfall-join-enriches-only-computed-bearing-sides-that-consumers-observe)).
- An expression is bound to the schema of each query. A collection dropped and created again under its name uses its new expressions at once, without reconnecting.
- A stored computed expression that cannot be read is the structural corruption `COMPUTED_EXPRESSION_INVALID`, and fails as an unreadable CHECK does ([CHECK constraints](#check-constraints)).
- A query over one source without `LAST PER` filters on stored fields, with their index access, before it computes the virtual ones. Each `AND` term over stored fields moves ahead on its own, and an `OR` only when both of its branches read stored fields. A query that reads no computed field computes none.

## ON REMOVE actions

`ON REMOVE` decides what removing a referenced document does to the documents that reference it. `Restrict`, the default, refuses the removal with [`FK_VIOLATION`](errors.md#fk_violation):

```sql
-- fails with FK_VIOLATION
DELETE FROM [Shop].[Customers] WHERE [Id] = 3;
```

| Source relationship shape | `Restrict` | `Cascade` | `SetNull` |
|---|---|---|---|
| Scalar field | Blocks an explicit removal while referenced | Deletes or ends the containing source document | Clears the nullable source field |
| `ARRAY <key> REFERENCES` | Blocks if any element references the target | Removes matching target ids from the array | [`INVALID_DEFINITION`](errors.md#invalid_definition), since an array element is never NULL |
| FK field inside `ARRAY OBJECT` | Blocks if any element references the target | Deletes or ends the containing source document | Clears the matching nested field in each affected element, and under `MATCH FULL` the field in every element of that value |
| Scalar `PINNED REFERENCES` | Blocks physical cancellation of the exact target revision | [`INVALID_DEFINITION`](errors.md#invalid_definition) | Clears the complete nullable pin |
| `ARRAY <key> PINNED REFERENCES` | Blocks physical cancellation if any exact pair matches | [`INVALID_DEFINITION`](errors.md#invalid_definition) | Removes elements matching the exact id and revision |
| Scalar `PINNED REFERENCES` inside array objects | Blocks physical cancellation if any exact pair matches | [`INVALID_DEFINITION`](errors.md#invalid_definition) | Clears only matching nullable slots and preserves array boundaries and other revisions, and under `MATCH FULL` clears every slot of that value |

- Every `SetNull` declaration needs a nullable field, including a pinned array, even though its effect removes elements. On a `NOT NULL` field it is [`INVALID_DEFINITION`](errors.md#invalid_definition) (`SetNull is only valid on nullable FK fields.`). A migration changes a field's action with [`SET REFERENCES ... ON REMOVE`](#change-a-reference).
- An ordinary temporal end keeps its target version, so a pinned action fires only when `CANCEL VERSION` removes the bound revision. For an ordinary reference, an explicit temporal end applies the action across the target's resulting absence, including future source versions.
- Wall-clock expiry cannot wait. When a version's end arrives on the clock, `Cascade` and `SetNull` run, while `Restrict` is reported and cannot postpone the end. A transaction may have referred to the version before it ended and commit afterwards: `Cascade` and `SetNull` then run for its rows too, within a moment of the `COMMIT`. The writes that cleanup makes maintain the incremental materialized views over their collection like any other write.
- A bounded temporal INSERT keeps the coverage of the existing front and tail, and a version's end alone is no removal, so it vetoes no valid overlay through a reverse `Restrict`. UPDATE inherits the current end or clears it.
- A materialized view can be a reference target. A key that leaves the view when `REFRESH`, `ALTER MATERIALIZED VIEW` or a source rebuild publishes a new generation is a removal, whose action runs in that migration, and `Restrict` refuses the replacement with [`FK_VIOLATION`](errors.md#fk_violation) ([references to a materialized view](materialized-views.md#references-to-a-materialized-view)).
- A `DELETE` that `Restrict` blocks fails with [`FK_VIOLATION`](errors.md#fk_violation) ([Restrict blocks DELETE](#pitfall-fk-references--on-remove-restrict-blocks-delete)).

<a id="syntax-alter-collection"></a>

## ALTER COLLECTION

`ALTER COLLECTION` changes a collection's fields, rules, subtypes, options or name. Each statement takes one action:

```
ALTER COLLECTION <collection> ADD FIELD <path> <type> [<modifiers>]
ALTER COLLECTION <collection> DROP FIELD [SUBTYPE <subtype>] <path>
ALTER COLLECTION <collection> RENAME FIELD [SUBTYPE <subtype>] <path> TO <name>
ALTER COLLECTION <collection> MOVE FIELD [SUBTYPE <subtype>] <path> { FIRST | LAST | BEFORE <name> | AFTER <name> }
ALTER COLLECTION <collection> ALTER FIELD [SUBTYPE <subtype>] <path> { SET DEFAULT { <literal> | NOW } | DROP DEFAULT }
ALTER COLLECTION <collection> ALTER FIELD [SUBTYPE <subtype>] <path> { SET NOT NULL | DROP NOT NULL }
ALTER COLLECTION <collection> ALTER FIELD [SUBTYPE <subtype>] <path> SET TYPE <type>
ALTER COLLECTION <collection> ALTER FIELD [SUBTYPE <subtype>] <path> SET [PINNED] REFERENCES <collection> [ON REMOVE <action>] [MATCH { FULL | SIMPLE }]
ALTER COLLECTION <collection> ALTER FIELD [SUBTYPE <subtype>] <path> DROP REFERENCES
ALTER COLLECTION <collection> ALTER FIELD [SUBTYPE <subtype>] <path> SET COMPUTED ( <expression> ) [STORED]
ALTER COLLECTION <collection> ALTER FIELD [SUBTYPE <subtype>] <path> { SET STORED | DROP STORED | DROP COMPUTED }
ALTER COLLECTION <collection> ALTER FIELD <key> { SET | DROP } { AUTOINCREMENT | SEQUENTIAL }
ALTER COLLECTION <collection> SET PRIMARY KEY <name>
ALTER COLLECTION <collection> SET { TEMPORAL | CREATEDBY | SKIPUNCHANGEDUPDATES | CACHECURRENTVERSION } { TRUE | FALSE }
ALTER COLLECTION <collection> ADD CHECK [<name>] ( <condition> )
ALTER COLLECTION <collection> DROP CHECK { <name> | ( <condition> ) }
ALTER COLLECTION <collection> ALTER FIELD [SUBTYPE <subtype>] <path> ADD CHECK [<name>] ( <condition> )
ALTER COLLECTION <collection> ALTER FIELD [SUBTYPE <subtype>] <path> DROP CHECK { <name> | ( <condition> ) }
ALTER COLLECTION <collection> ADD SUBTYPE <subtype> ( [<field definition> [, ...]] ) [FOR EXISTING DOCUMENTS]
ALTER COLLECTION <collection> RENAME SUBTYPE <subtype> TO <subtype>
ALTER COLLECTION <collection> DROP SUBTYPE <subtype>
ALTER COLLECTION <collection> ALTER FIELD [SUBTYPE <subtype>] <path> ADD SUBTYPE <subtype> ( [<field definition> [, ...]] )
ALTER COLLECTION <collection> ALTER FIELD [SUBTYPE <subtype>] <path> DROP SUBTYPE <subtype>
ALTER COLLECTION <collection> SET EXTENDS <type> [, ...]
ALTER COLLECTION <collection> DROP EXTENDS
ALTER COLLECTION <collection> RENAME TO <collection>
```

A `<path>` names a top-level field (`[Phone]`), a field of an object (`[Dimensions].[Weight]`), a field of each element of an array of objects, with one `[]` per array level (`[Docks][].[Covered]`, `[Bays][][].[Label]`), or a field one subtype of a polymorphic field adds ([a polymorphic field's subtypes](#field-subtypes)). `SUBTYPE <subtype>` before the path scopes the action to the fields one of the collection's subtypes adds.

### Rules

- A change is checked against every view, trigger and materialized view that reads the collection, as the migration leaves the schema, and the check repeats at `COMMIT MIGRATION`. A change that breaks one of them, directly or through another view, fails with the error the broken query reports, and the migration ends ([views](views.md#lifecycle-and-write-rules), [triggers](triggers.md), [materialized views](materialized-views.md#source-schema-changes)). A field the query reads that the change removes is [`UNKNOWN_FIELD`](errors.md#unknown_field), and set-operation columns the change puts out of line are [`TYPE_MISMATCH`](errors.md#type_mismatch).
- A field composed of a named type, or an `ARRAY` of one, holds the type's fields and CHECKs, which `ALTER TYPE` changes in every use. An action whose path reaches inside such a field (`[Ship].[Zip]`, `[Stops][].[Zip]`, or a CHECK of `[Ship]` itself) is [`FEATURE_NOT_SUPPORTED`](errors.md#feature_not_supported). The field itself stays the collection's, and [`SET TYPE OBJECT`](#change-a-field-type) detaches it from its type ([composition](composite-types.md#composition--a-field-whose-type-is-a-composite-type)).
- A field the collection inherits through `EXTENDS` belongs to its declaring type, with its nested fields, elements and CHECKs. Every action on it or inside it is [`FEATURE_NOT_SUPPORTED`](errors.md#feature_not_supported), naming the type. Change it with [`ALTER TYPE`](composite-types.md#alter-type--evolve-a-type-propagating-to-every-user) on that type ([inheritance](composite-types.md#extends--type-and-collection-inheritance)).
- An action on a path that ends in `[]`, and so names an array's elements (`[Tags][]`, `[Matrix][][]`), is [`INVALID_STATEMENT`](errors.md#invalid_statement). An element has no slot, name, default or nullability of its own. Name the array itself (`[Tags]`), or a field of its objects (`[Lines][].[Qty]`).
- An unknown field is [`UNKNOWN_FIELD`](errors.md#unknown_field), and a subtype the collection does not have [`UNKNOWN_OBJECT`](errors.md#unknown_object).
- The migration's own later statements see a change at once, and other sessions see it once the migration commits. An aborted migration leaves the collection as it was.

### Details

- A database runs one migration at a time ([concurrent migrations](migrations.md#concurrent-migrations)). When an online index build changes what a migration depends on before the migration commits, `COMMIT MIGRATION` rolls it back with the transient [`MIGRATION_CONFLICT`](errors.md#migration_conflict). Run the migration again.
- The actions that rewrite documents (`ADD FIELD`, `DROP FIELD`, `MOVE FIELD`, `SET TYPE`, `ADD SUBTYPE` with fields, `ADD SUBTYPE ... FOR EXISTING DOCUMENTS`, `RENAME SUBTYPE`, `DROP SUBTYPE`, `SET EXTENDS`, `DROP EXTENDS`) read the migration's earlier writes and rows it appended. They may follow DML or an earlier rewrite of the same collection in one migration ([multi-step migration](migrations.md#multi-step-migration)).
- Once a migration changes a field or a subtype that queries see, it owns the collection's schema, documents and indexes until it commits or rolls back. Its own later statements read the new schema, while other writers retry after it settles and other readers see the committed one. Changes to other collections stay concurrent.
- A numeric default reads by MQL's invariant spelling, so the ASCII `-` in `DEFAULT -1` means the same whatever the server's culture.

### ADD FIELD

`ADD FIELD` adds a field to every document. Without `DEFAULT` the field is nullable and the documents that exist read NULL. With `DEFAULT` each of them takes the value, and the field is `NOT NULL`. A [field modifier](#field-modifiers) after the type says otherwise: `NULLABLE DEFAULT 'retail'` gives every document the value and keeps the field nullable, and `NOT NULL` without a default makes the field required:

```
ALTER COLLECTION <collection> ADD FIELD <path> <type> [<modifiers>] [DEFAULT { <literal> | NOW }]
```

```sql
BEGIN MIGRATION 18;

ALTER COLLECTION [Shop].[Customers] ADD FIELD [Phone] STRING;
ALTER COLLECTION [Shop].[Customers] ADD FIELD [Segment] STRING DEFAULT 'retail';

COMMIT MIGRATION;

FROM [Shop].[Customers] ORDER BY [Id] SELECT [Id], [Phone], [Segment];
```

Returns:

| Id | Phone | Segment |
|---|---|---|
| 1 | NULL | 'retail' |
| 2 | NULL | 'retail' |
| 3 | NULL | 'retail' |

A field may go into an object or the objects of an array, reference another collection, or be an array:

```sql
BEGIN MIGRATION 19;

ALTER COLLECTION [Shop].[Products] ADD FIELD [Dimensions].[Weight] INT32;
ALTER COLLECTION [Shop].[Products] ADD FIELD [SupplierId] INT32 REFERENCES [Shop].[Suppliers] ON REMOVE SetNull;
ALTER COLLECTION [Shop].[Products] ADD FIELD [Badges] ARRAY STRING DEFAULT ['new'];
ALTER COLLECTION [Shop].[Reviews] ADD FIELD [ReviewedAt] DATETIME DEFAULT NOW;
ALTER COLLECTION [Shop].[Warehouses] ADD FIELD [Bays][][].[Label] STRING DEFAULT 'none';
ALTER COLLECTION [Shop].[Orders] ADD FIELD [Notes]
  ARRAY OBJECT ([At] DATETIME)
  WITH SUBTYPE [text] ([Body] STRING)
  WITH SUBTYPE [image] ([Url] STRING, [Width] INT32);

COMMIT MIGRATION;
```

A field may also compose a [named type](composite-types.md#composition--a-field-whose-type-is-a-composite-type), or an `ARRAY` of one:

```sql
BEGIN MIGRATION 20;

CREATE TYPE [Shop].[Address] AS ([Street] STRING NOT NULL, [City] STRING NOT NULL);
ALTER COLLECTION [Shop].[Customers] ADD FIELD [Billing] [Shop].[Address];

COMMIT MIGRATION;
```

#### Rules

- A `DEFAULT` fills the documents that exist once, and later writes do not take it: an insert that leaves the field out afterwards fails with [`NOT_NULL_VIOLATION`](errors.md#not_null_violation) while the field is `NOT NULL`. Pair it with [`SET DEFAULT`](#set-default-and-drop-default) for a lasting default.
- `DEFAULT NOW` is valid for a `DATETIME` field and fills every document with the time of the `ALTER`.
- `NOT NULL` without a `DEFAULT` holds every retained version to a value, as [`SET NOT NULL`](#set-not-null-and-drop-not-null) does, so it succeeds only on a collection without documents. On one with a document it fails with [`DOCUMENT_PAYLOAD_INVALID`](errors.md#document_payload_invalid), and the migration rolls back. A computed field takes no `NOT NULL` ([`INVALID_DEFINITION`](errors.md#invalid_definition)). `ALTER TYPE … ADD FIELD` reads the same modifiers in every collection that uses the type.
- A default is a literal or `NOW`, and `PIN(<key>, <revision>)` only for a pinned reference, where it fills the documents once and later writes must give their own `PIN`. A field reference, a subquery and every other expression are a [`SYNTAX_ERROR`](errors.md#syntax_error), and a parameter (`@p`) is [`FEATURE_NOT_SUPPORTED`](errors.md#feature_not_supported), as at creation, before the schema changes.
- A field added inside an object or the objects of an array reaches every existing object and element, and keeps the order of the others. Its `DEFAULT` fills each of them.
- A reference's target must exist when the `ALTER` runs ([`COLLECTION_NOT_FOUND`](errors.md#collection_not_found)), unlike a `CREATE COLLECTION`'s, which `COMMIT MIGRATION` checks. A `DEFAULT` that names no document of the target is [`FK_VIOLATION`](errors.md#fk_violation). `SetNull` needs a nullable field without a `DEFAULT` that is no plain array of keys, and on another field it is [`INVALID_DEFINITION`](errors.md#invalid_definition). The other rules of a declared reference apply ([references](#references), [pinned references](#pinned-references-pinned-references)).
- The references a named type declares are enforced from the same `ALTER`, and a composite `DEFAULT` that leaves one of them unresolved is [`FK_VIOLATION`](errors.md#fk_violation).
- `ADD FIELD` takes `MATCH FULL` and `MATCH SIMPLE`, including on a field of an existing array's objects. The match mode survives later nullability changes and reopening the database ([MATCH FULL on added fields](#pitfall-match-full-on-added-foreign-key-fields)).
- An `ARRAY OBJECT` field with `WITH SUBTYPE` clauses is a polymorphic field whose discriminator is `_type` ([subtypes](polymorphism.md#field-level-polymorphism-polymorphic-sub-documents)).
- A base field added to a collection with subtypes reaches every current and historical version, and each keeps its subtype's fields. Its name may not be one a subtype's field has ([`DUPLICATE_NAME`](errors.md#duplicate_name)), and a field a subtype's computed field reads cannot be dropped or renamed ([`DEPENDENT_OBJECTS_EXIST`](errors.md#dependent_objects_exist), [polymorphic base fields](polymorphism.md#polymorphic-base-fields-can-evolve)).
- A collection's subtype gets fields through [`ADD SUBTYPE`](#add-subtype), and a polymorphic field's subtype through a [path](#field-subtypes).
- A CHECK declared with an added object, at any depth, must hold for the value every retained version takes, or the statement fails with [`CHECK_VIOLATION`](errors.md#check_violation).

### DROP FIELD

`DROP FIELD` removes a field and its values from every retained version, including history:

```
ALTER COLLECTION <collection> DROP FIELD [SUBTYPE <subtype>] <path>
```

```sql
BEGIN MIGRATION 21;

ALTER COLLECTION [Shop].[Customers] DROP FIELD [Phone];
ALTER COLLECTION [Shop].[Warehouses] DROP FIELD [Docks][].[Covered];
ALTER COLLECTION [Shop].[Shipments] DROP FIELD SUBTYPE [parcel] [Tracking];

COMMIT MIGRATION;
```

`[CountryLength]` reads `[Country]`, so the field stays:

```sql
-- fails with DEPENDENT_OBJECTS_EXIST
BEGIN MIGRATION 22;
ALTER COLLECTION [Shop].[Labels] DROP FIELD [Country];
```

#### Rules

- A field inside an object, or in each element of an array of objects, leaves every one of them, and the others keep their values and order.
- `SUBTYPE <subtype>` drops a field, or a field of one of its objects, from one subtype only. The other subtypes keep a field of the same name, and an array index on the path keeps serving them.
- The collection's own CHECK or computed field that reads the field refuses the drop with [`DEPENDENT_OBJECTS_EXIST`](errors.md#dependent_objects_exist), wherever it is declared: on the collection, an object, an array's objects or a subtype. The rewrite does not change the expression's text, so the expression would read NULL and a CHECK would pass every row. Drop the CHECK or computed field first ([CHECK or computed field reads the field](#pitfall-alter-rename--drop-field-is-rejected-when-the-collections-own-check-or-computed-column-references-the-field)).
- Dropping a computed field itself, or the object that declares a CHECK, is allowed, and takes the CHECK with it.
- A partial index whose filter reads the field refuses the drop with [`DEPENDENT_OBJECTS_EXIST`](errors.md#dependent_objects_exist). Drop that index first ([indexes](indexes.md)). An index whose keys or `INCLUDE` paths name the field or a field inside it is dropped with it, including a `UNIQUE` one. To keep an index whose `INCLUDE` names the field, remove that entry with `ALTER INDEX` first.
- A reference the field declares is removed with it in the same migration.
- A field the [CreatedBy display](maintenance.md#createdby-display) reads in its actor collection refuses the drop with [`DEPENDENT_OBJECTS_EXIST`](errors.md#dependent_objects_exist) until the migration restates the policy without `DISPLAY`.
- Dropping the discriminator is [`FEATURE_NOT_SUPPORTED`](errors.md#feature_not_supported), and dropping the primary key [`INVALID_DEFINITION`](errors.md#invalid_definition).
- A change scoped to a subtype checks the base's expressions and that subtype's, and another subtype's field of the same name is a binding of its own. An object's CHECKs protect the fields of their object in the same way, with [`DEPENDENT_OBJECTS_EXIST`](errors.md#dependent_objects_exist).

### RENAME FIELD

`RENAME FIELD` gives a field another name. The stored documents keep their values:

```
ALTER COLLECTION <collection> RENAME FIELD [SUBTYPE <subtype>] <path> TO <name>
```

```sql
BEGIN MIGRATION 22;

ALTER COLLECTION [Shop].[Reviews] RENAME FIELD [Text] TO [Comment];
ALTER COLLECTION [Shop].[Shipments] RENAME FIELD SUBTYPE [pickup] [Store] TO [StoreCode];
ALTER COLLECTION [Shop].[Warehouses] RENAME FIELD [Bays][][].[Label] TO [Tag];

COMMIT MIGRATION;
```

#### Rules

- `TO` takes the new name alone, and a path keeps its parents. A name another field of the same object already has is [`DUPLICATE_NAME`](errors.md#duplicate_name), before anything else changes.
- Names compare without regard to letter case, and the field's own name never counts against it: `RENAME FIELD [Note] TO [NOTE]` respells the field, its index paths, partial-index filters and reference, and the spelling survives reopening the database. A rename to the spelling the field has changes nothing.
- A field of a collection's subtype is renamed only with `SUBTYPE <subtype>`, which keeps the documents' pages and rebuilds the array indexes on the path. An unscoped `RENAME FIELD` of it is [`FEATURE_NOT_SUPPORTED`](errors.md#feature_not_supported), and its message names the scoped form.
- Every partial index filter that reads the field is rewritten to the new name, and index key paths follow the rename.
- A rename is refused as [`DROP FIELD`](#drop-field) is refused when a CHECK or computed field reads the field ([`DEPENDENT_OBJECTS_EXIST`](errors.md#dependent_objects_exist)), unless it changes only letter case, since references resolve without regard to case.
- A field's default and the parent defaults that name it follow the rename.

### MOVE FIELD

<a id="move-a-field"></a>

`MOVE FIELD` moves a field among the fields of its own level: `FIRST` and `LAST` put it at an end, and `BEFORE` and `AFTER` beside a sibling named by its bare name:

```
ALTER COLLECTION <collection> MOVE FIELD [SUBTYPE <subtype>] <path> { FIRST | LAST | BEFORE <name> | AFTER <name> }
```

```sql
BEGIN MIGRATION 23;

ALTER COLLECTION [Shop].[Customers] MOVE FIELD [Country] AFTER [Name];
ALTER COLLECTION [Shop].[Products] MOVE FIELD [Dimensions].[Weight] FIRST;
ALTER COLLECTION [Shop].[Kits] MOVE FIELD [Parts][].[Each] BEFORE [Quantity];

COMMIT MIGRATION;
```

The order is the one `SELECT *`, `DESCRIBE`, `[Mnemic].[Collections]` and result schemas list, and the one set operations match columns by. Fields are still found by name, so the primary key, indexes, references, CHECKs and computed fields keep working. Every retained version, including history, is rewritten in the new order, and a move to the field's own place changes nothing.

#### Rules

- A level is the document's top level, one subtype's own fields (`MOVE FIELD SUBTYPE <subtype>`), the fields of an object, or those of each element of an `ARRAY OBJECT`.
- The discriminator and the fields the collection inherits through `EXTENDS` stay first, so `FIRST`, and `AFTER` the last of them, put a field right after them. Moving one of them is [`FEATURE_NOT_SUPPORTED`](errors.md#feature_not_supported), and so is a place among them: `BEFORE` any of them, or `AFTER` any but the last.
- Moving a field inside a field of a named type is [`FEATURE_NOT_SUPPORTED`](errors.md#feature_not_supported) too. Move it on its type with [`ALTER TYPE ... MOVE FIELD`](composite-types.md#move-a-field).
- An unknown field or sibling is [`UNKNOWN_FIELD`](errors.md#unknown_field), and a field placed before or after itself [`INVALID_DEFINITION`](errors.md#invalid_definition). A sibling written as a path is a [`SYNTAX_ERROR`](errors.md#syntax_error).
- A view, trigger or materialized view that the new order breaks refuses the move. A `UNION` of `SELECT *` over collections whose fields the move puts out of line fails with [`TYPE_MISMATCH`](errors.md#type_mismatch), in a message that starts `ALTER COLLECTION invalidates view`.
- A remote typed client whose registration declares the fields in another order fails closed until it declares the new one ([mapping classes](../Clients/DotNet/types.md#new-and-existing-collections)).

<a id="syntax-object-and-array-defaults"></a>

### SET DEFAULT and DROP DEFAULT

`SET DEFAULT` gives a field the value later writes take when they leave it out, and `DROP DEFAULT` takes the default away. Neither rewrites a document:

```
ALTER COLLECTION <collection> ALTER FIELD [SUBTYPE <subtype>] <path> SET DEFAULT { <literal> | NOW }
ALTER COLLECTION <collection> ALTER FIELD [SUBTYPE <subtype>] <path> DROP DEFAULT
```

```sql
BEGIN MIGRATION 24;

ALTER COLLECTION [Shop].[Products] ALTER FIELD [Stock] SET DEFAULT 0;
ALTER COLLECTION [Shop].[Products] ALTER FIELD [Badges] SET DEFAULT [];
ALTER COLLECTION [Shop].[Products] ALTER FIELD [Dimensions] SET DEFAULT ([Width]: 0, [Height]: 0, [Depth]: 0);

COMMIT MIGRATION;

INSERT INTO [Shop].[Products] ([Sku]: 'HOM-3003', [Name]: 'Tea towel', [Price]: 90)
RETURNING [Sku], [Stock], [Badges], [Dimensions];
```

Returns:

| Sku | Stock | Badges | Dimensions |
|---|---|---|---|
| 'HOM-3003' | 0 | [] | ([Width]: 0, [Height]: 0, [Depth]: 0) |

```sql
BEGIN MIGRATION 25;

ALTER COLLECTION [Shop].[Products] ALTER FIELD [Stock] DROP DEFAULT;

COMMIT MIGRATION;
```

#### Rules

- Later writes take the default as they take one declared at creation ([defaults at creation](#defaults-at-creation)).
- `SET DEFAULT` takes and refuses what a default at creation does, with the same codes, including [`INVALID_DEFINITION`](errors.md#invalid_definition) on a field that takes no default. The message for `DEFAULT NULL` names `DROP DEFAULT` as the way to clear one.
- An `OBJECT` default is written `([Field]: value)` and an `ARRAY` default `[value, ...]`, nested arrays, objects and `SUBTYPE [Name] (...)` keeping their literal forms. The value is checked against the field's whole schema: field names, subtypes, dimensions, nullability and enum members. A `VECTOR` default is a `VECTOR[...]` literal of the declared dimension with finite components ([composite defaults](#pitfall-composite-defaults-are-schema-bound-literals)).
- A default applies inside present parents, through the base schema, a document's subtype, nested objects and each present element of an array of objects, and never creates a missing parent ([defaults at creation](#defaults-at-creation)).
- A named type's defaults reach every collection that uses the type ([named-type defaults](composite-types.md#change-defaults-on-named-type-fields)).
- A change that makes a parent's default invalid fails with [`NOT_NULL_VIOLATION`](errors.md#not_null_violation) (`Field 'A' is NOT NULL and cannot be omitted on 'DEFAULT.O'.`) and rolls back. Before dropping a required child's default, replace or remove a parent default that relies on it, and before `SET NOT NULL`, one that gives that child NULL.
- A parent's default follows its fields in the same migration: a rename keeps each value under the new name, a drop removes the field from it, and an `ADD FIELD` with a `DEFAULT` adds the field to it. An `ADD FIELD`'s `DEFAULT NOW` is stored there as the time of the `ALTER`, while a `NOW` that `SET DEFAULT` declared reads the clock of each write.

### SET NOT NULL and DROP NOT NULL

<a id="pitfall-set-not-null"></a>

`SET NOT NULL` makes a field required once every retained version, including expired temporal versions, holds a value for it, and `DROP NOT NULL` makes it nullable again. A version without a value refuses the change with [`DOCUMENT_PAYLOAD_INVALID`](errors.md#document_payload_invalid):

```
ALTER COLLECTION <collection> ALTER FIELD [SUBTYPE <subtype>] <path> { SET NOT NULL | DROP NOT NULL }
```

```sql
-- fails with DOCUMENT_PAYLOAD_INVALID
BEGIN MIGRATION 26;
ALTER COLLECTION [Shop].[Customers] ALTER FIELD [Email] SET NOT NULL;
```

Fill the missing values first, in the same migration:

```sql
BEGIN MIGRATION 26;

UPDATE [Shop].[Customers] SET ([Email]: 'chen@example.com') WHERE [Email] IS NULL;
ALTER COLLECTION [Shop].[Customers] ALTER FIELD [Email] SET NOT NULL;

COMMIT MIGRATION;
```

#### Rules

- The message names the field: `Invalid document payload for collection '[App].[N]': NOT NULL field row.A has no value.` ([`SET NOT NULL` validates every retained row](#pitfall-set-not-null-validates-every-retained-row)).
- A nullable parent that is absent needs no children, while a present object, array element or subtype must hold its required fields. Defaults, generated values and merged updates are checked as complete documents.
- `SET NOT NULL` is [`INVALID_DEFINITION`](errors.md#invalid_definition) while the field's reference uses `ON REMOVE SetNull`, which must be able to store NULL there.
- A computed field is nullable, so `SET NOT NULL` on it is [`INVALID_DEFINITION`](errors.md#invalid_definition).
- `DROP NOT NULL` rewrites nothing. On the primary key or a discriminator it is [`INVALID_DEFINITION`](errors.md#invalid_definition) (`Cannot make primary-key field 'Id' nullable.`), since neither is ever NULL.
- A named type's change checks every collection that uses the type ([named-type nullability](composite-types.md#change-field-nullability)).

### SET TYPE

<a id="change-a-field-type"></a>

`SET TYPE` changes a field's type and converts the value of every retained version, including history, as `CAST(value AS type)` converts it:

```
ALTER COLLECTION <collection> ALTER FIELD [SUBTYPE <subtype>] <path> SET TYPE <type>
ALTER COLLECTION <collection> ALTER FIELD [SUBTYPE <subtype>] <path> SET TYPE { OBJECT | ARRAY OBJECT }
```

```sql
BEGIN MIGRATION 27;

ALTER COLLECTION [Shop].[Reviews] ALTER FIELD [Stars] SET TYPE INT16;
ALTER COLLECTION [Shop].[Customers] ALTER FIELD [Billing] SET TYPE OBJECT;

COMMIT MIGRATION;
```

A value with no conversion refuses the statement with [`INVALID_VALUE`](errors.md#invalid_value), and the collection stays as it was:

```sql
-- fails with INVALID_VALUE
BEGIN MIGRATION 28;
ALTER COLLECTION [Shop].[Customers] ALTER FIELD [Country] SET TYPE INT32;
```

#### Rules

- The field may be any [`<path>`](#alter-collection), and with `SUBTYPE <subtype>` a field of one subtype.
- Conversions follow `CAST`: `'5'` becomes `5`, `5` becomes `'5'`, a `DECIMAL` becomes an integer truncated toward zero when it fits the target, and `'2024-05-01T10:00:00Z'` becomes a `DATETIME`. The first value without a conversion refuses the statement with [`INVALID_VALUE`](errors.md#invalid_value), naming it.
- Into an enum, a text value that names a member's label takes that member's value, and any other value must `CAST` to a member's value. Out of an enum, the stored value converts as a value of the enum's underlying type. An enum of the field's own underlying type, or back, keeps the values and rewrites nothing, and the values are still checked to be members.
- An `ARRAY` converts element by element, so `['1', '2']` in an `ARRAY STRING` becomes `[1, 2]` in an `ARRAY INT32`. An element without a conversion refuses the statement with [`INVALID_VALUE`](errors.md#invalid_value), since an array holds no NULL element.
- An object becomes a named composite type, and an `ARRAY OBJECT` an `ARRAY` of one, field by field by name. A field the type declares takes the stored field of its name, converted, or the type's default, or NULL. A stored field the type does not declare must be NULL in every version, or the statement is refused with [`INVALID_VALUE`](errors.md#invalid_value), so no value is dropped.
- The type's `NOT NULL` fields ([`DOCUMENT_PAYLOAD_INVALID`](errors.md#document_payload_invalid)), CHECKs ([`CHECK_VIOLATION`](errors.md#check_violation)) and references ([`FK_VIOLATION`](errors.md#fk_violation)) must hold for every converted version. The field's own CHECKs leave with its old shape, and `ALTER TYPE` reaches the field afterwards. A polymorphic object, or a stored computed field the type declares and the object lacks, converts into no named type ([`FEATURE_NOT_SUPPORTED`](errors.md#feature_not_supported)).
- A `VECTOR(n)` becomes a `VECTOR(m)` only while every version holds NULL, since a vector is neither cut nor padded, and the first present vector refuses the change with [`INVALID_VALUE`](errors.md#invalid_value). The same holds between a single value, an object, an array and a vector, such as `STRING` to `ARRAY STRING`.
- `SET TYPE OBJECT` detaches a field of a named type from its type, and `SET TYPE ARRAY OBJECT` the elements of an `ARRAY` of one. The field keeps its fields, CHECKs, references and values, no version is rewritten, and `ALTER TYPE` does not reach it afterwards. On an inline object or `ARRAY OBJECT` it changes nothing, and on another field it is [`FEATURE_NOT_SUPPORTED`](errors.md#feature_not_supported).
- The target is a scalar type, an enum, a named type, `VECTOR(n)`, an `ARRAY` of a scalar, an enum or a named type, `OBJECT` or `ARRAY OBJECT`. An inline object shape and an `ARRAY` of arrays or vectors are a [`SYNTAX_ERROR`](errors.md#syntax_error). Change an inline object's fields one by one.
- A field whose type another declaration owns is refused: the primary key and a generated key ([`FEATURE_NOT_SUPPORTED`](errors.md#feature_not_supported)), a computed field, a reference and a field stored pinned or an array of them ([`INVALID_DEFINITION`](errors.md#invalid_definition)), and the discriminator, an inherited field and a field inside a field of a named type, which `ALTER TYPE` changes ([`FEATURE_NOT_SUPPORTED`](errors.md#feature_not_supported)).
- What reads the field refuses the change with [`DEPENDENT_OBJECTS_EXIST`](errors.md#dependent_objects_exist): a CHECK or computed field of the collection, the [CreatedBy display](maintenance.md#createdby-display) of its actor collection and a [vector index](vectors.md#optional-vamana-index). So do a partial index that filters on it, an expiry index that keys on it, and an index on a path inside it that the new type lacks or turns into an array, object or vector. A default that is no value of the new type refuses it with [`INVALID_DEFINITION`](errors.md#invalid_definition). Drop or change them first, in the same migration, a vector index before the change.
- Indexes on the field are rebuilt from the converted values. A `UNIQUE` index whose converted keys collide refuses the change with [`UNIQUE_VIOLATION`](errors.md#unique_violation). On a temporal collection keys collide only between different documents whose versions overlap in valid time ([UNIQUE on a temporal collection](indexes.md#unique-on-a-temporal-collection)).

### SET REFERENCES and DROP REFERENCES

<a id="change-a-reference"></a>

`SET REFERENCES` gives an existing field a reference, or replaces the target, removal action and match mode of the one it has. `DROP REFERENCES` takes it away. No document is rewritten:

```
ALTER COLLECTION <collection> ALTER FIELD [SUBTYPE <subtype>] <path> SET [PINNED] REFERENCES <collection> [ON REMOVE { Restrict | Cascade | SetNull }] [MATCH { FULL | SIMPLE }]
ALTER COLLECTION <collection> ALTER FIELD [SUBTYPE <subtype>] <path> DROP REFERENCES
```

```sql
BEGIN MIGRATION 28;

ALTER COLLECTION [Shop].[Carts] ALTER FIELD [Items][].[Sku] SET REFERENCES [Shop].[Products];
ALTER COLLECTION [Shop].[Coupons] ALTER FIELD [Sku] SET REFERENCES [Shop].[Products] ON REMOVE Cascade;

COMMIT MIGRATION;
```

Every retained version must resolve in the target before the reference takes effect:

```sql
-- fails with FK_VIOLATION
BEGIN MIGRATION 29;
ALTER COLLECTION [Shop].[Snapshots] ALTER FIELD [Price] SET PINNED REFERENCES [Shop].[Prices];
```

```sql
BEGIN MIGRATION 29;

ALTER COLLECTION [Shop].[Coupons] ALTER FIELD [Sku] DROP REFERENCES;

COMMIT MIGRATION;
```

#### Rules

- The field may be any [`<path>`](#alter-collection), with `SUBTYPE <subtype>` a field of one subtype, or an array of keys (`[TagIds]`), whose element type is the key type.
- On a field with a reference, `SET REFERENCES` replaces its target, removal action and match mode together, which is how `ON REMOVE` and `MATCH FULL` change. A left-out `ON REMOVE` is `Restrict`, and setting the reference the field has already changes nothing.
- The reference is admitted the way a declared one is. The target must exist now ([`COLLECTION_NOT_FOUND`](errors.md#collection_not_found)), and the field's type, or an array's element type, must be the target's key type ([`TYPE_MISMATCH`](errors.md#type_mismatch)).
- `SetNull` needs a nullable field that is no plain array of keys, and a pin needs a temporal target and no `Cascade` ([`INVALID_DEFINITION`](errors.md#invalid_definition)). A computed field and a discriminator take no reference, with the same code (`Cannot give computed field '<field>' in collection '<collection>' a reference: …`).
- The primary key takes the one-to-one reference `CREATE COLLECTION` lets it declare, never `PINNED` and never `SetNull` ([`INVALID_DEFINITION`](errors.md#invalid_definition)). With `Cascade`, removing the target removes the document.
- Every retained version must resolve in the target, `MATCH FULL` must hold for every array value, and a `Cascade` or `SetNull` must not be able to reach a sealed document. The first value that fails refuses the statement with [`FK_VIOLATION`](errors.md#fk_violation), and the migration rolls back to the reference the field had.
- `PINNED` names how the field stores its values, which a reference change neither creates nor strips. `SET PINNED REFERENCES` is valid only on a field stored pinned, which `DROP REFERENCES` leaves pinned, and plain `SET REFERENCES` only on another field. The other combination is [`FEATURE_NOT_SUPPORTED`](errors.md#feature_not_supported).
- `DROP REFERENCES` checks no document, whatever the target's documents rely on, and on a field without a reference it changes nothing.
- A field a type the collection extends declares, and a field inside a field of a named type, change with [`ALTER TYPE ... ALTER FIELD ... SET REFERENCES`](composite-types.md#change-a-fields-reference) ([`FEATURE_NOT_SUPPORTED`](errors.md#feature_not_supported) here).

### SET COMPUTED, SET STORED, DROP STORED and DROP COMPUTED

<a id="change-a-computed-expression-or-mode"></a>
<a id="change-a-computed-mode"></a>

`SET COMPUTED` replaces a computed field's expression, or makes a plain field computed. `SET STORED` and `DROP STORED` switch a computed field between stored and virtual, and `DROP COMPUTED` makes it plain, keeping its values:

```
ALTER COLLECTION <collection> ALTER FIELD [SUBTYPE <subtype>] <path> SET COMPUTED ( <expression> ) [STORED]
ALTER COLLECTION <collection> ALTER FIELD [SUBTYPE <subtype>] <path> { SET STORED | DROP STORED | DROP COMPUTED }
```

```sql
BEGIN MIGRATION 30;

ALTER COLLECTION [Shop].[Lines] ALTER FIELD [Total] SET COMPUTED ([Quantity] * [UnitPrice]) STORED;
ALTER COLLECTION [Shop].[Kits] ALTER FIELD [Parts][].[LineTotal] SET COMPUTED ([Quantity] * [Each] * 1.0);

COMMIT MIGRATION;
```

```sql
BEGIN MIGRATION 31;

ALTER COLLECTION [Shop].[Lines] ALTER FIELD [Total] DROP STORED;
ALTER COLLECTION [Shop].[Lines] ALTER FIELD [Total] SET STORED;
ALTER COLLECTION [Shop].[Lines] ALTER FIELD [Total] DROP COMPUTED;

COMMIT MIGRATION;

FROM [Shop].[Lines]
WHERE [OrderId] = '10000000-0000-4000-8000-000000000001'
ORDER BY [Sku]
SELECT [Sku], [Total];
```

Returns:

| Sku | Total |
|---|---|
| 'CMP-1102' | 1380 |
| 'ELE-2001' | 2490 |

Every retained version, including history, ends with the value the field's new mode gives it:

| Statement | Field before | Field after | Stored values |
|---|---|---|---|
| `SET COMPUTED (<expr>)` | plain | virtual | cleared in every version, and reads derive the value |
| `SET COMPUTED (<expr>) STORED` | plain or virtual | stored | every version stores the expression's value, and indexes on the field are rebuilt from it |
| `SET STORED` | virtual | stored | every version stores the expression's value |
| `DROP STORED` | stored | virtual | cleared in every version, and reads derive the value |
| `DROP COMPUTED` | stored | plain | kept as stored, and only the schema changes |
| `DROP COMPUTED` | virtual | plain | every version stores the value a read of it presents at the statement |

#### Rules

- On a computed field `SET COMPUTED` keeps the field's type, nullability and mode, unless `STORED` follows the expression, which makes a virtual field stored. Make a stored field virtual with `DROP STORED`.
- The paths take dotted objects, `[]` for an `ARRAY OBJECT`'s elements and `SUBTYPE <subtype>` for a collection's subtype. The whole dependency graph and the result's shape are checked before the change publishes.
- The result follows every rule a declared computed field follows ([computed columns](#computed-columns)), and a change that breaks one is refused with that rule's code.
- The primary key, a discriminator, a reference or a field stored pinned, a field with a `DEFAULT` (`DROP DEFAULT` first) and a `NOT NULL` field (`DROP NOT NULL` first) cannot become computed ([`INVALID_DEFINITION`](errors.md#invalid_definition)).
- A field cannot become virtual while a CHECK reads it or a stored computed field depends on it ([`INVALID_DEFINITION`](errors.md#invalid_definition)), nor while an index keys on it, includes it, filters on it or expires by it, or a [vector index](vectors.md#optional-vamana-index) reads it ([`DEPENDENT_OBJECTS_EXIST`](errors.md#dependent_objects_exist), until the index is dropped).
- `SET STORED` and `DROP STORED` on a plain field are [`INVALID_DEFINITION`](errors.md#invalid_definition). A field that has the mode asked for already changes nothing.
- A change of stored values drops the collection's statistics and rebuilds the incremental materialized views over it, as any data change does. A failed expression, CHECK or rewrite rolls back the schema, the documents and the indexes.
- A field a type the collection extends declares, or one inside a field of a named type, changes with [`ALTER TYPE`](composite-types.md#change-a-fields-computed-mode) ([`FEATURE_NOT_SUPPORTED`](errors.md#feature_not_supported) here), which changes every use of the type at once.
- A computed field's dependencies bind to its object's scope: `Details.Total AS ([Rate] * 2)` protects `Details.Rate`, in each element of an `ARRAY OBJECT` too, and not a top-level `Rate`. Dropping an object removes the expressions it holds, and renaming it keeps their sibling bindings.

### SET and DROP AUTOINCREMENT or SEQUENTIAL

<a id="change-the-key-generator"></a>

`SET AUTOINCREMENT` and `SET SEQUENTIAL` give the primary key the generator those modifiers declare at creation, and `DROP AUTOINCREMENT` and `DROP SEQUENTIAL` take it away. No document is rewritten:

```
ALTER COLLECTION <collection> ALTER FIELD <key> { SET | DROP } { AUTOINCREMENT | SEQUENTIAL }
```

```sql
BEGIN MIGRATION 32;

ALTER COLLECTION [Shop].[Suppliers] ALTER FIELD [Id] SET AUTOINCREMENT;

COMMIT MIGRATION;

INSERT INTO [Shop].[Suppliers] ([Name]: 'Mug Makers', [Country]: 'PT') RETURNING [Id], [Name];
```

Returns:

| Id | Name |
|---|---|
| 3 | 'Mug Makers' |

```sql
BEGIN MIGRATION 33;

ALTER COLLECTION [Shop].[Notes] ALTER FIELD [Id] DROP AUTOINCREMENT;
ALTER COLLECTION [Shop].[Shipments] ALTER FIELD [Id] DROP SEQUENTIAL;

COMMIT MIGRATION;
```

#### Rules

- The rules of creation hold: only the primary key takes a generator, `AUTOINCREMENT` an `INT32` or `INT64` key and `SEQUENTIAL` a `GUID` key, and a key has one at most. Another field, a key of another type and a second generator are [`INVALID_DEFINITION`](errors.md#invalid_definition). Drop the other generator first.
- A subtype scope and a path (`ALTER FIELD [Ship].[No]`) name no primary key and are [`INVALID_DEFINITION`](errors.md#invalid_definition). `ALTER TYPE ... ALTER FIELD` refuses the four forms as a [`SYNTAX_ERROR`](errors.md#syntax_error), since a type has no primary key.
- An added `AUTOINCREMENT` starts after the highest key the collection retains, in current, deleted and historical versions and in the rows the migration inserted before the statement, and never below the counter the key had before. After keys 1, 3 and 7 the next insert that leaves out the key gets 8.
- From then on an insert gives the key only with [`FORCE ID`](dml.md#insert), as for a key declared `AUTOINCREMENT`. `SET SEQUENTIAL` generates a UUIDv7 for an insert that leaves out the key ([SEQUENTIAL](#sequential--timestamp-local-guid-keys)).
- Without a generator, inserts give the key, checked for uniqueness like any key. `DROP AUTOINCREMENT` keeps the counter's highest value, so a later `SET AUTOINCREMENT` never hands out a key the counter already did.
- Setting the generator the key has, or dropping one it lacks, changes nothing.

### SET PRIMARY KEY

<a id="change-the-primary-key"></a>

`SET PRIMARY KEY` makes another field the identity of every document:

```
ALTER COLLECTION <collection> SET PRIMARY KEY <name>
```

```sql
BEGIN MIGRATION 34;

ALTER COLLECTION [Shop].[Labels] SET PRIMARY KEY [Country];

COMMIT MIGRATION;
```

The values must identify the documents one to one, compared as keys compare (`STRING` keys without regard to case):

```sql
-- fails with UNIQUE_VIOLATION
BEGIN MIGRATION 35;
ALTER COLLECTION [Shop].[Lines] SET PRIMARY KEY [Sku];
```

#### Rules

- The field is a top-level field of every document, stored and `NOT NULL`, without a default (`DROP DEFAULT` first), of a [key type](#primary-key). A nested path, an element path or a subtype's field (`[Address].[Zip]`) is [`INVALID_STATEMENT`](errors.md#invalid_statement), another top-level field [`INVALID_DEFINITION`](errors.md#invalid_definition), and a name the base schema lacks [`UNKNOWN_FIELD`](errors.md#unknown_field).
- Every retained version, including history, is keyed again by its own value of the field, and every index is rebuilt, a temporal unique index by its valid-time rule ([UNIQUE on a temporal collection](indexes.md#unique-on-a-temporal-collection)). Revisions, creation times, attribution and seals stay with their documents.
- The former key stays a required field without its generator.
- Two documents with one value refuse the change with [`UNIQUE_VIOLATION`](errors.md#unique_violation), and one document whose versions hold different values with [`OBJECT_NOT_IN_PREREQUISITE_STATE`](errors.md#object_not_in_prerequisite_state).
- What holds the old identities refuses the change with [`DEPENDENT_OBJECTS_EXIST`](errors.md#dependent_objects_exist) until it is dropped: a reference from any collection, a CreatedBy policy whose actors are this collection's documents, and a vector index. The current-version cache refuses it with [`INVALID_DEFINITION`](errors.md#invalid_definition).
- A subscription to a single document by its old key stops matching.
- Setting the key the collection has already changes nothing.

### SET TEMPORAL

<a id="change-temporal-mode"></a>

`SET TEMPORAL` changes whether the collection keeps valid-time versions:

```
ALTER COLLECTION <collection> SET TEMPORAL { TRUE | FALSE }
```

```sql
BEGIN MIGRATION 35;

ALTER COLLECTION [Shop].[Reviews] SET TEMPORAL TRUE;

COMMIT MIGRATION;
```

With `TRUE` each document's state becomes a version valid from the statement's time without an end, keeping its revision, creation time, attribution and seal. There is no earlier history, so `AS OF` an earlier instant finds nothing. With `FALSE` each document keeps the version current at the statement's time without validity, and every closed version, and every document without a current version, is removed. `[Shop].[Quotes]` pins versions of `[Shop].[Prices]`, which `FALSE` would remove:

```sql
-- fails with DEPENDENT_OBJECTS_EXIST
BEGIN MIGRATION 36;
ALTER COLLECTION [Shop].[Prices] SET TEMPORAL FALSE;
```

#### Rules

- Both directions rewrite every retained row and rebuild every index in the migration. Other sessions wait for the collection until the migration commits.
- `FALSE` is refused while a version or an end is scheduled after now, which a standard collection cannot hold ([`OBJECT_NOT_IN_PREREQUISITE_STATE`](errors.md#object_not_in_prerequisite_state): cancel or end it first).
- `FALSE` is refused while a pinned reference targets the collection, or a temporal collection references it, since their history may name the versions it removes ([`DEPENDENT_OBJECTS_EXIST`](errors.md#dependent_objects_exist)).
- `FALSE` is refused while the current-version cache is on ([`INVALID_DEFINITION`](errors.md#invalid_definition): `SET CACHECURRENTVERSION FALSE` first, in the same migration), and while a view, trigger or materialized view reads the collection `AS OF` or `IN BETWEEN` ([`WRONG_OBJECT_TYPE`](errors.md#wrong_object_type)).
- A `UNIQUE` index takes the rule of the new mode: valid-time uniqueness once temporal, where each document's later versions share its keys ([UNIQUE on a temporal collection](indexes.md#unique-on-a-temporal-collection)), and one owner per key once standard. Neither direction can create a duplicate, since each document keeps exactly one version.
- Setting the mode the collection has changes nothing.

### SET CREATEDBY

`SET CREATEDBY` turns the recording of each authored write's actor on or off ([attribution](dml.md#createdby-attribution)). `TRUE` needs a database policy, as `CreatedBy: TRUE` does at creation ([`CREATEDBY_POLICY_REQUIRED`](errors.md#createdby_policy_required)), and `SET CREATEDBY` sets one in the same migration ([SET CREATEDBY](maintenance.md#set-createdby)):

```
ALTER COLLECTION <collection> SET CREATEDBY { TRUE | FALSE }
```

```sql
BEGIN MIGRATION 36;

SET CREATEDBY EXTERNAL 64;
ALTER COLLECTION [Shop].[Notes] SET CREATEDBY TRUE;

COMMIT MIGRATION;
```

A write must then name its actor, or it fails with [`CREATEDBY_REQUIRED`](errors.md#createdby_required). `[Shop].[Notes]` has had no key generator since [`DROP AUTOINCREMENT`](#change-the-key-generator), so the insert gives its key:

```sql
-- fails with CREATEDBY_REQUIRED
INSERT INTO [Shop].[Notes] ([Id]: 3, [Text]: 'Count the mugs');
```

`CREATEDBY` names the actor, here a text the `EXTERNAL` policy admits:

```sql
INSERT INTO [Shop].[Notes] ([Id]: 3, [Text]: 'Count the mugs') CREATEDBY 'ada';
```

```sql
BEGIN MIGRATION 37;

ALTER COLLECTION [Shop].[Notes] SET CREATEDBY FALSE;

COMMIT MIGRATION;
```

- Turning it on allows the documents that exist to have no actor.
- Turning it off keeps the actors already recorded, and later authored writes record none.
- The collection's setting and the policy stay private to the migration until it commits.

### SET SKIPUNCHANGEDUPDATES and SET CACHECURRENTVERSION

`SET SKIPUNCHANGEDUPDATES` decides whether an UPDATE or REPLACE that leaves a document as it is writes nothing, unless it says `FORCE WRITE` ([SKIP IF UNCHANGED](dml.md#skip-if-unchanged)). `SET CACHECURRENTVERSION` turns the in-memory cache of a temporal collection's current versions on or off. Neither rewrites a document:

```
ALTER COLLECTION <collection> SET { SKIPUNCHANGEDUPDATES | CACHECURRENTVERSION } { TRUE | FALSE }
```

```sql
BEGIN MIGRATION 38;

ALTER COLLECTION [Shop].[Products] SET SKIPUNCHANGEDUPDATES TRUE;
ALTER COLLECTION [Shop].[Prices] SET CACHECURRENTVERSION TRUE;

COMMIT MIGRATION;
```

A standard collection has no versions to cache:

```sql
-- fails with INVALID_DEFINITION
BEGIN MIGRATION 39;
ALTER COLLECTION [Shop].[Products] SET CACHECURRENTVERSION TRUE;
```

- The migration's own writes follow `SET SKIPUNCHANGEDUPDATES` at once, and other sessions after it commits.
- `SET CACHECURRENTVERSION` takes effect once the migration commits, since the cache serves every session, and an aborted migration leaves it as it was.

### ADD CHECK and DROP CHECK

<a id="add-and-drop-check-constraints"></a>

`ADD CHECK` adds a CHECK to an existing collection, or with `ALTER FIELD` to one of its object fields, and `DROP CHECK` drops one by its name or, when it has none, by its condition:

```
ALTER COLLECTION <collection> ADD CHECK [<name>] ( <condition> )
ALTER COLLECTION <collection> DROP CHECK { <name> | ( <condition> ) }
ALTER COLLECTION <collection> ALTER FIELD [SUBTYPE <subtype>] <path> ADD CHECK [<name>] ( <condition> )
ALTER COLLECTION <collection> ALTER FIELD [SUBTYPE <subtype>] <path> DROP CHECK { <name> | ( <condition> ) }
```

```sql
BEGIN MIGRATION 39;

ALTER COLLECTION [Shop].[Products] ADD CHECK [PositivePrice] ([Price] > 0);
ALTER COLLECTION [Shop].[Products] ADD CHECK (LENGTH([Name]) > 0);
ALTER COLLECTION [Shop].[Products] ALTER FIELD [Dimensions] ADD CHECK [Positive] ([Width] >= 0 AND [Height] >= 0);
ALTER COLLECTION [Shop].[Carts] ALTER FIELD [Items] ADD CHECK ([Quantity] > 0);

COMMIT MIGRATION;
```

```sql
BEGIN MIGRATION 40;

ALTER COLLECTION [Shop].[Products] DROP CHECK (LENGTH([Name]) > 0);
ALTER COLLECTION [Shop].[Products] ALTER FIELD [Dimensions] DROP CHECK [Positive];

COMMIT MIGRATION;
```

Every retained version must keep an added CHECK first:

```sql
-- fails with CHECK_VIOLATION
BEGIN MIGRATION 41;
ALTER COLLECTION [Shop].[Products] ADD CHECK [InStock] ([Stock] > 0);
```

#### Rules

- `ADD CHECK` follows the rules of `WITH CHECK` at creation ([CHECK constraints](#check-constraints)): the condition reads the collection's fields and its subtypes' fields, a parameter or a virtual computed field is [`INVALID_DEFINITION`](errors.md#invalid_definition), a name another CHECK of the collection has is [`DUPLICATE_NAME`](errors.md#duplicate_name), and a 257th CHECK is [`LIMIT_EXCEEDED`](errors.md#limit_exceeded).
- With `ALTER FIELD <path>` the CHECK belongs to that `OBJECT` field and reads its fields. On an `ARRAY OBJECT` field it checks each element, and `SUBTYPE <subtype>` selects an object field of one subtype. A field that is no `OBJECT` or `ARRAY OBJECT` is [`TYPE_MISMATCH`](errors.md#type_mismatch).
- Before the migration publishes an added CHECK, every retained version of every document, including temporal history and the migration's own earlier writes, must keep it. One stored version that fails it refuses the statement with [`CHECK_VIOLATION`](errors.md#check_violation) and rolls the migration back. Only the added CHECK is evaluated, so existing CHECKs that read `NOW` do not judge older versions again.
- From then on the CHECK applies to every write and survives reopening the database. A collection-level CHECK appears in `[Mnemic].[Constraints]`. An object field's CHECK is enforced but listed only in the `Checks` of its field's entry in `[Mnemic].[Collections]`, or `[Mnemic].[Types]` for a type's ([system collections](system-collections.md)).
- `DROP CHECK <name>` drops a CHECK by its name, compared without regard to case. `DROP CHECK ( <condition> )` drops the unnamed CHECKs whose condition prints the same: spacing, the case of keywords and function names, and redundant parentheses do not matter, while field names and literals must match. A named CHECK is dropped only by its name.
- A name or condition no CHECK of the collection, or of the object field, has is [`UNKNOWN_OBJECT`](errors.md#unknown_object).
- Dropping a CHECK leaves the documents as they are and frees the fields it read for `RENAME FIELD` and `DROP FIELD`.
- A CHECK inherited through `EXTENDS`, which `[Mnemic].[Constraints]` lists with its declaring type in `DeclaredBy`, a CHECK of a field composed of a named type and an object CHECK of an inherited field belong to the type: dropping them on the collection, or changing a composed field's CHECKs, is [`FEATURE_NOT_SUPPORTED`](errors.md#feature_not_supported). Change them with [`ALTER TYPE ... ADD CHECK` and `DROP CHECK`](composite-types.md#add-and-drop-type-checks), which updates every user in the same migration.
- A CHECK constrains later writes and leaves stored values as they are, so the collection's statistics survive the change.

### ADD SUBTYPE

`ADD SUBTYPE` gives a collection with subtypes another one, or adds fields to a subtype it has:

```
ALTER COLLECTION <collection> ADD SUBTYPE <subtype> ( [<field definition> [, ...]] )
```

```sql
BEGIN MIGRATION 41;

ALTER COLLECTION [Shop].[Payments] ADD SUBTYPE [voucher] ([Code] STRING NOT NULL);
ALTER COLLECTION [Shop].[Payments] ADD SUBTYPE [card] ([Brand] STRING NOT NULL DEFAULT 'unknown');

COMMIT MIGRATION;

FROM [Shop].[Payments] WHERE SUBTYPE IS [card] ORDER BY [Amount] SELECT [Amount], [Last4], [Brand];
```

Returns:

| Amount | Last4 | Brand |
|---|---|---|
| 690 | '1881' | 'unknown' |
| 3870 | '4242' | 'unknown' |

A field every document of the subtype must hold needs a default while documents of it exist:

```sql
-- fails with DOCUMENT_PAYLOAD_INVALID
BEGIN MIGRATION 42;
ALTER COLLECTION [Shop].[Payments] ADD SUBTYPE [invoice] ([Reference] STRING NOT NULL);
```

#### Rules

- A new subtype changes only the catalog, since no document has it yet, and inserts name it once the migration commits.
- Naming a subtype the collection has merges the fields into it, which is the way to add a field to a collection's subtype: `ADD FIELD SUBTYPE <subtype>` is a [`SYNTAX_ERROR`](errors.md#syntax_error). A field the subtype already has is [`DUPLICATE_NAME`](errors.md#duplicate_name), since `ADD SUBTYPE` adds fields and never redefines one.
- Merged fields reach the documents that exist. Every retained version of the subtype, including history, holds what an insert naming none of them stores, each field's default or NULL, and every index is rebuilt. Stored computed values are computed again, including base fields that read a subtype field which read NULL before. Documents keep their subtype.
- A `NOT NULL` field without a default is [`DOCUMENT_PAYLOAD_INVALID`](errors.md#document_payload_invalid) while a retained version of the subtype exists. A reference among the merged fields must resolve for every version ([`FK_VIOLATION`](errors.md#fk_violation)), and every CHECK that reads a merged field must hold for every version ([`CHECK_VIOLATION`](errors.md#check_violation)).
- The fields follow the rules of `WITH SUBTYPE` at creation: reserved names, distinct field names and the computed field rules. A reference is checked as `ADD FIELD` checks one ([ADD FIELD](#add-field)): a missing target is [`COLLECTION_NOT_FOUND`](errors.md#collection_not_found), a key of another type [`TYPE_MISMATCH`](errors.md#type_mismatch), and a pin's standard target or `Cascade`, or `SetNull` on a `NOT NULL` field or an array of keys, [`INVALID_DEFINITION`](errors.md#invalid_definition).
- A field a subtype adds keeps its `DEFAULT` as the field's default, as at creation, and every retained version of the subtype takes it too.
- On a collection without subtypes a plain `ADD SUBTYPE` is [`WRONG_OBJECT_TYPE`](errors.md#wrong_object_type), since its documents have no subtype to keep. [`FOR EXISTING DOCUMENTS`](#make-a-collection-polymorphic) makes it polymorphic.
- An aborted migration restores the subtype list.

### ADD SUBTYPE ... FOR EXISTING DOCUMENTS

<a id="make-a-collection-polymorphic"></a>

`ADD SUBTYPE ... FOR EXISTING DOCUMENTS` makes a collection without subtypes polymorphic: every document it holds takes the subtype the statement names, and later `ADD SUBTYPE` statements add more:

```
ALTER COLLECTION <collection> ADD SUBTYPE <subtype> ( [<field definition> [, ...]] ) FOR EXISTING DOCUMENTS
```

```sql
BEGIN MIGRATION 42;

ALTER COLLECTION [Shop].[Customers] ADD SUBTYPE [person] () FOR EXISTING DOCUMENTS;
ALTER COLLECTION [Shop].[Customers] ADD SUBTYPE [company] ([VatNumber] STRING NOT NULL);

COMMIT MIGRATION;

FROM [Shop].[Customers] ORDER BY [Id] SELECT SUBTYPE, [Name];
```

Returns:

| _type | Name |
|---|---|
| 'person' | 'Ada Lindqvist' |
| 'person' | 'Bruno Costa' |
| 'person' | 'Chen Wei' |

#### Rules

- The discriminator `_type`, a required `STRING`, becomes the collection's first field, before any field it inherits through `EXTENDS`. Nothing gives documents a subtype by convention: the clause names it.
- Every retained version, including history, is rewritten into the subtype in the migration. Its subtype fields hold what an insert naming none of them stores: each field's default, NULL elsewhere. The field list may be empty, `()`.
- A required subtype field without a default is [`DOCUMENT_PAYLOAD_INVALID`](errors.md#document_payload_invalid) while the collection holds any version, and an empty collection becomes polymorphic all the same. A CHECK of a subtype field's object must hold for the value every version takes ([`CHECK_VIOLATION`](errors.md#check_violation)).
- A subtype field named like a base field, or a base field already named `_type`, is [`DUPLICATE_NAME`](errors.md#duplicate_name), and a reference among the subtype's fields must resolve for every version ([`FK_VIOLATION`](errors.md#fk_violation)).
- Every index is rebuilt and the collection's statistics are dropped. From the statement on, an insert names a subtype and `SELECT *` carries the `_type` column ([querying by subtype](polymorphism.md#querying-by-subtype)). Views, materialized views and triggers over the collection are checked against it as after any `ALTER COLLECTION`.
- On a collection that is polymorphic already the clause is [`WRONG_OBJECT_TYPE`](errors.md#wrong_object_type), since its documents have their subtypes. An aborted migration leaves the collection without subtypes, with its documents and indexes.

### RENAME SUBTYPE

<a id="rename-a-subtype"></a>

`RENAME SUBTYPE` gives a subtype another name. It keeps its fields, and every retained version of it, including history, stores the new name:

```
ALTER COLLECTION <collection> RENAME SUBTYPE <subtype> TO <subtype>
```

```sql
BEGIN MIGRATION 43;

ALTER COLLECTION [Shop].[Shipments] RENAME SUBTYPE [pickup] TO [collect];

COMMIT MIGRATION;

FROM [Shop].[Shipments] ORDER BY SUBTYPE SELECT SUBTYPE;
```

Returns:

| _type |
|---|
| 'collect' |
| 'parcel' |

#### Rules

- `SUBTYPE IS [new]`, `SELECT SUBTYPE`, `AS OF` reads and an index on `[_type]` find the documents by the new name, and the old one is unknown from the statement on ([`UNKNOWN_OBJECT`](errors.md#unknown_object)). The migration's later statements name the subtype by its new name.
- As for [`FOR EXISTING DOCUMENTS`](#make-a-collection-polymorphic), every index is rebuilt and the collection's statistics are dropped.
- Names compare without regard to letter case: the name the subtype has changes nothing, and a change of letter case alone respells the subtype and the name its documents store.
- A collection without subtypes is [`WRONG_OBJECT_TYPE`](errors.md#wrong_object_type), a subtype it does not have [`UNKNOWN_OBJECT`](errors.md#unknown_object), and the name of another of its subtypes [`DUPLICATE_NAME`](errors.md#duplicate_name).
- The rename does not rewrite a stored definition's text. A definition that names the subtype refuses it with [`DEPENDENT_OBJECTS_EXIST`](errors.md#dependent_objects_exist): the collection's CHECK or computed field (`SUBTYPE IS [old]`), a partial index's filter, the [CreatedBy display](maintenance.md#createdby-display) of the collection as actor collection, and a view, materialized view or trigger that tests the subtype, compares `[_type]` with its name or inserts `SUBTYPE [old]`. Drop or replace the definition first.
- An aborted migration restores the old name in the catalog and in every version.

### DROP SUBTYPE

`DROP SUBTYPE` removes a subtype and deletes its documents:

```
ALTER COLLECTION <collection> DROP SUBTYPE <subtype>
```

```sql
BEGIN MIGRATION 44;

ALTER COLLECTION [Shop].[Shipments] DROP SUBTYPE [collect];

COMMIT MIGRATION;

FROM [Shop].[Shipments] SELECT SUBTYPE;
```

Returns:

| _type |
|---|
| 'parcel' |

#### Rules

- The deletes keep the references' rules: a `Restrict` reference to one of the documents refuses the statement with [`FK_VIOLATION`](errors.md#fk_violation).
- The smaller subtype list publishes only after every document of the subtype is deleted in the same transaction. A document an earlier `Cascade` of the transaction removed is skipped, and any other failure aborts the statement and keeps both the subtype and its documents.
- A subtype the collection does not have is [`UNKNOWN_OBJECT`](errors.md#unknown_object). A collection with subtypes keeps at least one, so dropping its last subtype is [`INVALID_DEFINITION`](errors.md#invalid_definition). Drop the collection instead.
- The statement makes both checks against the schema as it is when the statement is admitted, including changes committed while it waited. Subtypes added meanwhile keep their documents.
- Dropping the subtype that alone declares a field a computed field or CHECK reads is [`INVALID_DEFINITION`](errors.md#invalid_definition).

### A polymorphic field's subtypes

<a id="field-subtypes"></a>

A polymorphic `OBJECT` field, or the elements of a polymorphic `ARRAY OBJECT`, holds each value's own subtype ([field-level polymorphism](polymorphism.md#field-level-polymorphism-polymorphic-sub-documents)). A field path steps into the fields one subtype adds with a `SUBTYPE <subtype>` segment after the field:

```
<field>.SUBTYPE <subtype>.<name>
<array>[].SUBTYPE <subtype>.<name>
```

```sql
BEGIN MIGRATION 45;

ALTER COLLECTION [Shop].[Kits] ADD FIELD [Parts][].SUBTYPE [discounted].[Reason] STRING DEFAULT 'bundle';
ALTER COLLECTION [Shop].[Kits] RENAME FIELD [Parts][].SUBTYPE [discounted].[Reason] TO [Note];
ALTER COLLECTION [Shop].[Kits] ALTER FIELD [Parts][].SUBTYPE [discounted].[Note] SET DEFAULT 'kit';

COMMIT MIGRATION;
```

#### Rules

- The path goes deeper as the fields nest (`[A].SUBTYPE [x].[B][].SUBTYPE [y].[C]`), and inside a collection subtype's scope too (`ALTER FIELD SUBTYPE [Car] [Engine].SUBTYPE [diesel].[Cc]`).
- `ADD FIELD`, `DROP FIELD`, `RENAME FIELD`, `MOVE FIELD` and every `ALTER FIELD` form take such a path, in `ALTER COLLECTION` and in `ALTER TYPE` for a type's polymorphic field. `SET PRIMARY KEY` and the key generators do not, since the key is a top-level field.
- The change reaches the subtype's fields and the values of that subtype only, under the rules of the same action on any other field. `ADD FIELD` gives every stored value of the subtype the field's default, or NULL, which every CHECK reading the field must accept in every version ([`CHECK_VIOLATION`](errors.md#check_violation)). `DROP FIELD` removes it from those values, and both rewrite every retained version.
- `RENAME FIELD` changes only the name, and the stored values still read after reopening the database. An array index on the path keeps it while another subtype declares it and follows the rename of its last declaration.
- `MOVE FIELD` orders the subtype's own fields, and its `BEFORE` or `AFTER` sibling is one of them. `SET TYPE` converts that subtype's values only, so another subtype may keep a field of the same name and another type.
- A name stays distinct from the subtype's other fields and from the fields every value of the field has ([`DUPLICATE_NAME`](errors.md#duplicate_name)), while another subtype of the same field may share it.
- A subtype the field does not have is [`UNKNOWN_OBJECT`](errors.md#unknown_object), a `SUBTYPE` segment after a field without subtypes [`WRONG_OBJECT_TYPE`](errors.md#wrong_object_type), and one after an array without its element marker (`[Components].SUBTYPE …`) [`TYPE_MISMATCH`](errors.md#type_mismatch). A subtype named in a path holds no `[` or `]` ([`SYNTAX_ERROR`](errors.md#syntax_error)), and the segment never ends a path.
- A path through an inherited field or a field composed of a named type is refused as any path into one is ([`FEATURE_NOT_SUPPORTED`](errors.md#feature_not_supported)). A B-tree index, and a partial index filter, on a polymorphic field's subtype field are [`FEATURE_NOT_SUPPORTED`](errors.md#feature_not_supported), while an [array index](indexes.md#array-element-gin-indexes) orders by one inside a list.

### ALTER FIELD ... ADD SUBTYPE and DROP SUBTYPE

`ALTER FIELD ... ADD SUBTYPE` gives a polymorphic field another subtype, or adds fields to one it has, and `ALTER FIELD ... DROP SUBTYPE` removes a subtype no retained version holds a value of:

```
ALTER COLLECTION <collection> ALTER FIELD [SUBTYPE <subtype>] <path> ADD SUBTYPE <subtype> ( [<field definition> [, ...]] )
ALTER COLLECTION <collection> ALTER FIELD [SUBTYPE <subtype>] <path> DROP SUBTYPE <subtype>
```

```sql
BEGIN MIGRATION 46;

ALTER COLLECTION [Shop].[Kits] ALTER FIELD [Parts] ADD SUBTYPE [gift] ([Wrapping] STRING);
ALTER COLLECTION [Shop].[Kits] ALTER FIELD [Parts] DROP SUBTYPE [gift];

COMMIT MIGRATION;
```

`DROP SUBTYPE` never removes data:

```sql
-- fails with DEPENDENT_OBJECTS_EXIST
BEGIN MIGRATION 47;
ALTER COLLECTION [Shop].[Kits] ALTER FIELD [Parts] DROP SUBTYPE [standard];
```

#### Rules

- A new subtype is one no stored value has yet, so no version is rewritten. Naming a subtype the field has adds the fields to it, as the collection's `ADD SUBTYPE` merges, and every stored value of the subtype takes each added field's default, or NULL.
- The added fields are checked as the collection's [`ADD SUBTYPE`](#add-subtype) checks merged fields, against every stored value of the subtype. A field the subtype, or every value of the field, already has is [`DUPLICATE_NAME`](errors.md#duplicate_name).
- While any retained version, including history, holds a value or element of the subtype, `DROP SUBTYPE` is [`DEPENDENT_OBJECTS_EXIST`](errors.md#dependent_objects_exist), since those values depend on it as a field depends on its enum. Change them to another subtype first with an `UPDATE` earlier in the same migration. A temporal collection's history keeps them, so there the subtype stays.
- The field's last subtype is [`INVALID_DEFINITION`](errors.md#invalid_definition), since every value has one. Drop the field instead. So is a subtype that alone declares a field a CHECK or computed field reads, or that a CHECK's subtype test names.
- Both take the polymorphic field's path, the `ARRAY OBJECT` field for its elements. A field without subtypes is [`WRONG_OBJECT_TYPE`](errors.md#wrong_object_type) and a subtype the field does not have [`UNKNOWN_OBJECT`](errors.md#unknown_object). `FOR EXISTING DOCUMENTS` belongs to a collection's `ADD SUBTYPE` only ([`SYNTAX_ERROR`](errors.md#syntax_error)).
- An aborted migration restores the field's subtypes and every value.

### SET EXTENDS and DROP EXTENDS

`SET EXTENDS` replaces the named types the collection extends with the listed ones, in order, and `DROP EXTENDS` leaves it extending none:

```
ALTER COLLECTION <collection> SET EXTENDS <type> [, ...]
ALTER COLLECTION <collection> DROP EXTENDS
```

```sql
BEGIN MIGRATION 47;

CREATE TYPE [Shop].[Contact] AS ([Phone] STRING, [Email] STRING);
ALTER COLLECTION [Shop].[Suppliers] SET EXTENDS [Shop].[Contact];

COMMIT MIGRATION;

FROM [Shop].[Suppliers] ORDER BY [Id] SELECT [Id], [Name], [Phone];
```

Returns:

| Id | Name | Phone |
|---|---|---|
| 1 | 'Nordic Audio' | NULL |
| 2 | 'Keyworks' | NULL |
| 3 | 'Mug Makers' | NULL |

```sql
BEGIN MIGRATION 48;

ALTER COLLECTION [Shop].[Suppliers] DROP EXTENDS;

COMMIT MIGRATION;
```

#### Rules

- The collection changes as one extending a type does when [`ALTER TYPE ... SET EXTENDS`](composite-types.md#change-the-types-a-type-extends) changes that type's bases. Its fields become its discriminator, the fields the new bases give in their resolved order, then its own fields, and its CHECKs its own followed by the new bases'.
- Inherited fields are matched by name. A field the new bases still give keeps its values. When they declare it with another type, its values convert as [`SET TYPE`](#change-a-field-type) converts them, and a field the old or the new declaration computes, or that only its own fields declare, has no such conversion ([`FEATURE_NOT_SUPPORTED`](errors.md#feature_not_supported)).
- A field the new bases do not give is dropped from every retained version, including history, under the rules of `DROP FIELD`. The collection's own CHECK or computed field and a partial index filter that read it refuse the change ([`DEPENDENT_OBJECTS_EXIST`](errors.md#dependent_objects_exist)), and a view or trigger that reads it refuses it with the error naming it ([`UNKNOWN_FIELD`](errors.md#unknown_field)).
- A field the new bases newly give is added with its default filled into the documents that exist. A required field without a default is [`DOCUMENT_PAYLOAD_INVALID`](errors.md#document_payload_invalid) while documents lack it.
- Every retained version must keep the new bases' CHECKs ([`CHECK_VIOLATION`](errors.md#check_violation)) and resolve their references ([`FK_VIOLATION`](errors.md#fk_violation)), which hold from the statement on.
- The collection then extends the new bases: `ALTER TYPE` on one of them reaches it, `DROP TYPE` of one fails with [`DEPENDENT_OBJECTS_EXIST`](errors.md#dependent_objects_exist) while it extends it, and its inherited fields change only through `ALTER TYPE`. The bases it extends already, in the same order, change nothing.
- A base that does not exist is [`UNKNOWN_OBJECT`](errors.md#unknown_object), and a base listed twice [`INVALID_STATEMENT`](errors.md#invalid_statement). A field or CHECK name the new bases share with the collection's own fields, a subtype's fields or its own CHECKs, or that two unrelated bases give, is [`DUPLICATE_NAME`](errors.md#duplicate_name), as at `CREATE COLLECTION`. More than 1,024 fields or 256 CHECKs is [`LIMIT_EXCEEDED`](errors.md#limit_exceeded).
- The new bases publish with the schema they give, survive reopening the database and roll back with an aborted migration, together with the fields and values.

### RENAME TO

`RENAME TO` gives the collection a complete new name, and a name in another namespace moves it there:

```
ALTER COLLECTION <collection> RENAME TO <collection>
```

```sql
BEGIN MIGRATION 49;

ALTER COLLECTION [Shop].[Labels] RENAME TO [Archive].[Labels];

COMMIT MIGRATION;
```

#### Rules

- The collection keeps its identity, documents, indexes and CHECKs, and every view, materialized view, trigger and reference that reads it, all bound to its identity.
- Names compare without regard to letter case. A name that differs only in case respells the collection, and the catalog, the migration's later statements and other sessions after `COMMIT` read the new spelling. A rename to the name it has, spelled the same, is [`INVALID_STATEMENT`](errors.md#invalid_statement) (`Cannot rename collection '[Shop].[Reviews]' to the same name.`), and so is one that differs only in the namespace's letter case. The namespace keeps its own spelling, which [`ALTER NAMESPACE`](#alter-namespace) changes.
- A name another collection, view or materialized view holds is [`DUPLICATE_NAME`](errors.md#duplicate_name), and a collection that does not exist [`COLLECTION_NOT_FOUND`](errors.md#collection_not_found).
- The migration's later statements name the collection by its new name, including a `REFRESH`, `ALTER MATERIALIZED VIEW` or `DROP MATERIALIZED VIEW` of the materialized view whose backing it is. The name it leaves, like the name of a dropped relation, is free for another relation in the same migration: each statement acts on the relation the name holds at that point, and every definition keeps reading the relation it is bound to.
- A system collection cannot be renamed, and no collection moves into `[Mnemic]` or a `[Mnemic.*]` namespace ([`RESERVED_NAMESPACE`](errors.md#reserved_namespace), [reserved names](#reserved-names)).

<a id="syntax-drop-collection"></a>

## DROP COLLECTION

`DROP COLLECTION` removes a collection with its documents, indexes and CHECKs:

```
DROP COLLECTION <collection>
```

```sql
BEGIN MIGRATION 50;

DROP COLLECTION [Shop].[Snapshots];

COMMIT MIGRATION;
```

A collection that another collection's field references cannot leave while the reference stays, and `COMMIT MIGRATION` fails with [`DEPENDENT_OBJECTS_EXIST`](errors.md#dependent_objects_exist):

```sql
-- fails with DEPENDENT_OBJECTS_EXIST
BEGIN MIGRATION 51;
DROP COLLECTION [Shop].[Suppliers];
COMMIT MIGRATION;
```

### Rules

- The references to the collection keep their rules: a `Restrict` reference to one of its documents refuses the drop with [`FK_VIOLATION`](errors.md#fk_violation), and `Cascade` and `SetNull` act on the documents that reference it. Neither removes a reference's declaration.
- Before committing the drop of a target, remove the fields or collections that reference it, so that no schema keeps the dropped collection's identity. Otherwise `COMMIT MIGRATION` fails with [`DEPENDENT_OBJECTS_EXIST`](errors.md#dependent_objects_exist).
- Dropping a collection that does not exist is [`COLLECTION_NOT_FOUND`](errors.md#collection_not_found), and dropping a system collection [`RESERVED_NAMESPACE`](errors.md#reserved_namespace) ([reserved names](#reserved-names)).
- The collection's statistics, column-group statistics and CHECKs go with it ([statistics](analyze.md)).
- While a staged online index build of the collection runs, the drop fails at once with [`INDEX_BUILD_IN_PROGRESS`](errors.md#index_build_in_progress), as does any `ALTER COLLECTION` of it but `RENAME TO` ([staged builds](indexes.md#staged-builds)).

<a id="syntax-describe-collection"></a>

## DESCRIBE COLLECTION

`DESCRIBE COLLECTION` returns the collection's row of `[Mnemic].[Collections]`, and runs outside a migration:

```
DESCRIBE COLLECTION <collection>
```

A collection of one field shows the whole row:

```sql
BEGIN MIGRATION 51;

CREATE COLLECTION [Shop].[Tags] WITH SCHEMA ([Name] STRING PRIMARY KEY);

COMMIT MIGRATION;

DESCRIBE COLLECTION [Shop].[Tags];
```

Returns:

| Name | CollectionId | PrimaryKey | IsTemporal | CreatedByEnabled | SkipUnchangedUpdates | IsAutoIncrement | NextAutoIncrementId | SchemaVersion | DocumentCount | Discriminator | CacheCurrentVersion | BaseTypes | Fields | SubTypes |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| '[Shop].[Tags]' | <n> | 'Name' | FALSE | FALSE | FALSE | FALSE | 0 | 1 | 0 | NULL | FALSE | [] | [([FieldPath]: 'Name', [FieldName]: 'Name', [FieldType]: 'STRING', [IsNullable]: FALSE, [IsPrimaryKey]: TRUE, [IsAutoIncrement]: FALSE, [IsPolymorphic]: FALSE, [SubTypes]: [], [IsPinned]: FALSE, [IsMatchFull]: FALSE, [IsComputed]: FALSE, [IsStoredComputed]: FALSE, [Checks]: [])] | NULL |

`Fields` holds an entry for each field, with its type, nullability, default, computed expression and reference, and leaves out the attributes a field does not have ([system collections](system-collections.md)). Read a few of the columns from `[Mnemic].[Collections]` directly:

```sql
FROM [Mnemic].[Collections]
WHERE [Name] = '[Shop].[Suppliers]'
SELECT [Name], [PrimaryKey], [IsTemporal], [IsAutoIncrement];
```

Returns:

| Name | PrimaryKey | IsTemporal | IsAutoIncrement |
|---|---|---|---|
| '[Shop].[Suppliers]' | 'Id' | FALSE | TRUE |

Indexes and CHECKs are not on the row. Read them from `[Mnemic].[Indexes]` and `[Mnemic].[Constraints]`.

<a id="syntax-rename-namespace"></a>

## ALTER NAMESPACE

`ALTER NAMESPACE ... RENAME TO` gives a namespace another name, and every collection, type, enum, view and materialized view in it follows:

```
ALTER NAMESPACE <namespace> RENAME TO <namespace>
```

```sql
BEGIN MIGRATION 52;

ALTER NAMESPACE [Archive] RENAME TO [Attic];

COMMIT MIGRATION;

FROM [Mnemic].[Collections] WHERE [Name] STARTSWITH '[Attic]' SELECT [Name];
```

Returns:

| Name |
|---|
| '[Attic].[Labels]' |

### Rules

- The namespace's members keep their identities, schema generations, stored definitions and documents, and every dependency keeps pointing at the same objects. The migration sees the new name at once and other sessions after it commits.
- When the destination exists, the members of the source merge into it in the migration, and a name both hold is [`DUPLICATE_NAME`](errors.md#duplicate_name). Every incremental materialized view, among the members or reading one, keeps maintaining from its sources.
- A source namespace with no members is [`UNKNOWN_OBJECT`](errors.md#unknown_object). A namespace needs no creation: naming it creates it.
- Trigger names are global, so a rename leaves them as they are, and their target collections follow their identities.
- A type or an enum moves between namespaces on its own with `ALTER TYPE` or `ALTER ENUM ... RENAME TO` ([type renames](composite-types.md#rename-or-move-a-type), [enum renames](enums.md#rename-or-move-an-enum)).

## Reserved names

- The `[Mnemic]` namespace, and every `[Mnemic.*]` namespace, holds the server's own collections. These statements fail with [`RESERVED_NAMESPACE`](errors.md#reserved_namespace):
  - `CREATE COLLECTION` in such a namespace, and `ALTER COLLECTION ... RENAME TO` into one
  - `ALTER COLLECTION ... RENAME TO` and `DROP COLLECTION` of a system collection (`Cannot drop System collection '[Mnemic].[Collections]'.`)
  - `ALTER NAMESPACE [Mnemic] RENAME TO ...` (`Cannot rename Mnemic namespace.`), and renaming another namespace to `[Mnemic]` or `[Mnemic.*]` (`Cannot rename namespace to Mnemic.`).
- A name holding `__refresh_`, `__alter_` or `__retired_` is reserved for the backings of [materialized views](materialized-views.md). `CREATE COLLECTION`, `CREATE VIEW`, `CREATE MATERIALIZED VIEW`, `ALTER COLLECTION ... RENAME TO`, `ALTER VIEW ... RENAME TO` and `ALTER NAMESPACE ... RENAME TO`, whose namespace becomes part of every relation name it holds, refuse it with [`RESERVED_NAME`](errors.md#reserved_name).

## Common mistakes

<a id="pitfall-unbalanced--after-with-schema-"></a>

### Unbalanced `)` after `WITH SCHEMA (...)`

The server runs one statement per request, and a client that runs a script splits it only at a semicolon outside strings, brackets, parentheses, comments and a trigger body ([multi-statement execution](syntax.md#multi-statement-execution)). A line break never ends a statement. A stray or missing `)` keeps the parentheses open across the statements that follow, so the client refuses the whole script before sending any of it (the .NET client reports `Unterminated parenthesis, array or trigger body.`). Close every `(` and end every statement with `;`:

```sql
BEGIN MIGRATION 53;

CREATE COLLECTION [Shop].[Drafts] WITH SCHEMA (
  [Id] INT32 PRIMARY KEY
);

COMMIT MIGRATION;
```

<a id="pitfall-add-field-default-backfills-set-default-applies-at-insert"></a>
<a id="add-field-default-backfills-set-default-applies-to-later-writes"></a>

### `ADD FIELD DEFAULT` fills existing documents, and `SET DEFAULT` later writes

`ADD FIELD [F] T DEFAULT v` keeps no default for later inserts ([ADD FIELD](#add-field)), so run `ALTER FIELD [F] SET DEFAULT v` as well, as [`SET DEFAULT`](#set-default-and-drop-default) does for `[Badges]`.

<a id="pitfall-set-not-null-validates-every-retained-row"></a>

### `SET NOT NULL` validates every retained row

`SET NOT NULL` fails with [`DOCUMENT_PAYLOAD_INVALID`](errors.md#document_payload_invalid) while any retained version, including an expired temporal version, has no value for the field. Fill the missing values with an `UPDATE` earlier in the same migration ([SET NOT NULL](#set-not-null-and-drop-not-null)).

<a id="implicit-auto-increment-vs-explicit-pk"></a>
<a id="pitfall-implicit-auto-increment-vs-explicit-pk"></a>

### An `AUTOINCREMENT` key takes a given value only with `FORCE ID`

An insert into an `AUTOINCREMENT` collection leaves the key out, or gives `0`, and the server assigns the next number. Any other key fails with [`INVALID_VALUE`](errors.md#invalid_value) (`ID must be 0 on insert. Got non-zero value.`), so an import that brings its own keys writes `FORCE ID`, which stores them, including zero ([INSERT](dml.md#insert)). A forced key moves the counter forward and stays reserved while the process runs, even when its transaction rolls back, so a failed import can leave a gap. An unclean restart may forget a reservation that neither its row nor a saved highest value made durable.

<a id="pitfall-empty-string-and-bytes-array-references-are-not-null"></a>

### Empty STRING and BYTES array references are not null

Every `''` element of an `ARRAY STRING REFERENCES` or `ARRAY BYTES REFERENCES` field, and every `''` value of such a field inside an `ARRAY OBJECT`, is a present key that needs an empty key in the target. A NULL field of an array's object references nothing, and an empty or NULL array of keys has no references. Write `PIN('', <revision>)` to pin an empty key.

<a id="pitfall-string-and-bytes-primary-keys-stay-on-the-home-page"></a>

### STRING and BYTES primary keys stay on the home page

A `STRING` or `BYTES` key longer than its home page holds fails with [`LIMIT_EXCEEDED`](errors.md#limit_exceeded), even when the document's body could spill to other pages ([primary key](#primary-key)).

<a id="pitfall-integer-arithmetic-uses-int64-and-explicit-recovery"></a>

### Integer arithmetic uses INT64 and explicit recovery

Integer arithmetic gives an `INT64`, so two `INT32` values of 2000000000 add up to 4000000000. A result beyond `INT64` fails with [`INVALID_VALUE`](errors.md#invalid_value) (`Arithmetic operation resulted in an overflow.`), and so do a computed field and an explicit `CAST` whose result does not fit their type. Use `TRY` or `TRY_CAST` to read NULL instead ([expressions](functions.md)).

<a id="pitfall-alter-add-field-adds-array-of-scalar-array-object-and-fks"></a>

### `ALTER ADD FIELD` adds ARRAY-of-scalar, ARRAY OBJECT, and FKs

`ADD FIELD` declares every field `CREATE COLLECTION` declares, and checks a reference's target when the `ALTER` runs ([ADD FIELD](#add-field)). Arrays of arrays keep a schema per level and take one `[]` per level in a path: `LENGTH([Matrix])` counts the outer arrays, while `LENGTH([Matrix][][] > 0)` counts the matching values.

<a id="pitfall-fk-targets-are-validated-at-commit-migration-not-at-create"></a>

### FK targets are validated at `COMMIT MIGRATION`, not at `CREATE`

A `CREATE COLLECTION` may reference a collection a later statement of the migration creates, which a self-referencing or cyclic pair needs. `COMMIT MIGRATION` then checks each target, and a bad one rolls the whole migration back, including the collections it created, with an error that names the collection and the field: [`COLLECTION_NOT_FOUND`](errors.md#collection_not_found) for a missing target, [`TYPE_MISMATCH`](errors.md#type_mismatch) for a key of another type and [`INVALID_DEFINITION`](errors.md#invalid_definition) for a pin's standard target.

<a id="drop-field-cascades-to-indexes--fks"></a>
<a id="pitfall-drop-field-cascades-to-indexes--fks"></a>

### `DROP FIELD` drops the indexes on the field

`DROP FIELD` also drops every index whose keys or `INCLUDE` paths name the field ([DROP FIELD](#drop-field)).

<a id="pitfall-fk-references--on-remove-restrict-blocks-delete"></a>

### FK `REFERENCES ... ON REMOVE Restrict` blocks DELETE

A `DELETE` of a document a `Restrict` reference names fails with [`FK_VIOLATION`](errors.md#fk_violation) and leaves it in place. Declare `Cascade` to delete the referencing documents, or `SetNull` on a nullable field to clear their references ([ON REMOVE actions](#on-remove-actions)).

<a id="pitfall-a-reference-and-a-concurrent-removal-cannot-both-commit"></a>

### A reference and a concurrent removal of its target cannot both commit

A write that references a target and a statement that deletes, ends or cancels that target never both commit when their transactions cannot see each other. The one that claims the target second fails with the transient [`TX_CONFLICT_FWW`](errors.md#tx_conflict_fww), at that statement or at `COMMIT`. Retry the whole transaction: the retry sees the other's outcome, and succeeds or fails with the ordinary reference error. This holds under snapshot isolation, for a transaction whose snapshot is older than the other's commit, and under the default snapshot conflict mode, which otherwise allows write skew ([transactions](transactions.md#what-a-server-transaction-gets)).

<a id="pitfall-pinned-fk-requires-a-temporal-target"></a>

### Pinned FK requires a temporal target

Only a collection declared `(Temporal: TRUE)` can be the target of `PINNED REFERENCES`, and another target is [`INVALID_DEFINITION`](errors.md#invalid_definition). A standard collection can advance a document's revision, but keeps no earlier version a key and a revision could name.

<a id="pitfall-scalar-pinned-expressions-use-the-id-half"></a>

### Scalar pinned expressions use the id half

Pins of two revisions of one key compare, group and partition together, since an expression reads a scalar pin's key alone ([pinned references](#pinned-references-pinned-references)). Read `[F].[Revision]` to tell them apart.

<a id="pitfall-pinned-array-fk-every-element-needs-an-explicit-pin"></a>

### Pinned-array FK: every element needs an explicit `PIN(...)`

An `ARRAY <type> PINNED REFERENCES` field takes `[PIN(<key>, <revision>), ...]`, and a bare key fails with [`TYPE_MISMATCH`](errors.md#type_mismatch) ([pinned references](#pinned-references-pinned-references)). An array index of such a field keys by the key alone, so membership ignores the revision. `MATCH ([Id] = value AND [Revision] = revision)` needs both values on one element, and `LENGTH([Pins][].[Revision] = revision)` counts the elements of that revision.

<a id="pitfall-compound-array-payloads-and-schema-changes"></a>

### Compound-array payloads and schema changes

A compound array index keeps its ordered key list through subtype changes. A path shared by several subtypes keeps its name, and its last declaration follows a scoped rename. Removing any key's last declaration drops the whole index, and a rollback restores its definition, identity and generation ([array indexes](indexes.md#array-element-gin-indexes)).

<a id="computed-columns-cannot-be-pk--autoincrement--fk--not-null"></a>
<a id="pitfall-computed-columns-cannot-be-pk--autoincrement--fk--not-null"></a>

### A computed field is never a key, a reference or `NOT NULL`

`AS ( <expression> )` beside `PRIMARY KEY`, `AUTOINCREMENT`, `REFERENCES` or `NOT NULL` is a [`SYNTAX_ERROR`](errors.md#syntax_error), and beside `DEFAULT` [`INVALID_DEFINITION`](errors.md#invalid_definition) ([computed columns](#computed-columns)). `SET COMPUTED` on a key, a reference, or a field with a `DEFAULT` or `NOT NULL` is [`INVALID_DEFINITION`](errors.md#invalid_definition) until the default or the `NOT NULL` is dropped ([SET COMPUTED](#change-a-computed-mode)).

<a id="pitfall-structured-computed-results-preserve-the-complete-field-shape"></a>

### Structured computed results preserve the complete field shape

A computed `OBJECT`, `ARRAY` or `VECTOR(n)` keeps its declared shape in every arm of its expression ([computed columns](#computed-columns)). A plugin that replaces a built-in function cannot change that shape, and a virtual field it breaks fails its reads without quarantining the rest of the schema.

<a id="pitfall-virtual-computed-fields-require-read-time-evaluation-stored-fields-can-use-indexes"></a>
<a id="virtual-computed-fields-require-read-time-evaluation-stored-fields-can-use-indexes"></a>

### An index holds a stored computed field, never a virtual one

`CREATE INDEX` with a virtual computed field as a key or in `INCLUDE` fails with [`FEATURE_NOT_SUPPORTED`](errors.md#feature_not_supported), since the field holds no value to index. Declare it `STORED` to index it ([computed columns](#computed-columns)).

<a id="pitfall-join-enriches-only-computed-bearing-sides-that-consumers-observe"></a>

### JOIN enriches only computed-bearing sides that consumers observe

A join computes the computed fields of a side only where its `ON` keys, filters, ordering, grouping, aggregates or projection read them, and that side is replayed from bounded, spill-capable storage. A side whose computed fields nothing reads keeps its ordinary scan and index access. A window's arguments, `PARTITION BY`, `ORDER BY` and `FILTER` read computed fields too.

<a id="pitfall-computed-columns-reject-clearly-overflowing-numeric-assignments"></a>

### Computed columns reject clearly-overflowing numeric assignments

`[Y] INT8 AS ([Int64Field])` is [`INVALID_DEFINITION`](errors.md#invalid_definition), naming the wider field, and so is `[Y] INT8 AS (1000)` ([computed columns](#computed-columns)). Write `CAST([Int64Field] AS INT8)` to accept the narrowing and have each value checked when it is read.

<a id="pitfall-check-constraints-cannot-use-unknown-fields-parameters-or-virtual-computed-columns"></a>

### CHECK constraints cannot use unknown fields, parameters, or virtual computed columns

A CHECK that reads an unknown field, a parameter or a virtual computed field is [`INVALID_DEFINITION`](errors.md#invalid_definition) ([CHECK constraints](#check-constraints)). Write the field's expression instead: `WITH CHECK ([Total] >= 0)` over a computed `[Total]` becomes `WITH CHECK (([Price] * [Qty]) >= 0)`, or declare the field `STORED`.

<a id="pitfall-every-not-null-field-needs-a-value-at-every-nesting-level"></a>

### Every NOT NULL field needs a value, at every nesting level

An insert that leaves out a `NOT NULL` field fails with [`NOT_NULL_VIOLATION`](errors.md#not_null_violation) (`Field 'B' is NOT NULL and cannot be omitted on '[App].[N]'.`) unless a default or a generator gives it a value. The same holds inside every `OBJECT` and `ARRAY OBJECT` element that an insert gives or that an UPDATE, REPLACE or `ON CONFLICT DO UPDATE` assigns (`Field 'E' is NOT NULL and cannot be omitted on '[App].[N].D'.`). A field's own default fills it inside a present parent, and a nullable parent the insert leaves out is never created to hold a child's default.

The generated values are an `AUTOINCREMENT` or `SEQUENTIAL` key and computed fields. A subtype element's required fields are its base fields and its subtype's fields, and only the discriminator, which `SUBTYPE` gives, is exempt. `SUBTYPE [x] ()` passes only when every other `NOT NULL` field of the element has a default, and otherwise fails with [`NOT_NULL_VIOLATION`](errors.md#not_null_violation).

<a id="pitfall-explain-validates-projection-schemas-without-evaluating-query-functions"></a>

### EXPLAIN validates projection schemas without evaluating query functions

[EXPLAIN](explain.md) checks a projection's schema without running it, so a missing wildcard target ([`UNKNOWN_FIELD`](errors.md#unknown_field)), a repeated output name ([`DUPLICATE_NAME`](errors.md#duplicate_name)) or a `NEAREST` vector of the wrong dimension ([`INVALID_VALUE`](errors.md#invalid_value)) fails even over an empty collection. Its plan notes name the computed fields a query computes and the storage access that runs before it.

<a id="pitfall-primary-key-must-name-a-field-present-in-the-projection"></a>

### `PRIMARY KEY` must name a field present in the projection

A materialized view's `PRIMARY KEY` must name a field its query selects, and another name is [`INVALID_DEFINITION`](errors.md#invalid_definition) (`PRIMARY KEY field 'Nope' is not present in the SELECT projection.`). The server never derives a key from the query ([materialized views](materialized-views.md)).

<a id="pitfall-set-computed-preserves-storage-mode-and-validates-all-dependants"></a>

### SET COMPUTED preserves storage mode and validates all dependants

`SET COMPUTED ( <expression> )` on a stored computed field replaces only the expression, and the field stays stored ([SET COMPUTED](#change-a-computed-mode)).

<a id="pitfall-stored-computed-conflict-keys-are-derived-before-upsert-probes"></a>

### Stored computed conflict keys are derived before UPSERT probes

A stored computed field backed by a `UNIQUE` index can be an UPSERT's conflict target: the probe uses the key the proposed document computes, though the insert cannot give the field a value. A NULL key part takes the insert path, as `UNIQUE` reads NULL, for `DO NOTHING` and `DO UPDATE`. A `SET` expression reads the current document's virtual fields at each attempt, and `EXCLUDED` reads the proposed one ([ON CONFLICT](dml.md)).

<a id="pitfall-engine-slow-query-defaults-and-session-overrides-have-separate-scope"></a>

### Engine slow-query defaults and session overrides have separate scope

[Engine health](health.md#pitfall-engine-slow-query-defaults-and-session-overrides-have-separate-scope) describes how the engine's slow-query defaults and a session's override apply.

<a id="pitfall-match-full-on-added-foreign-key-fields"></a>

### MATCH FULL on added foreign-key fields

`ADD FIELD` keeps `MATCH FULL` on a field of an existing array's objects, and the NULL fields that exist satisfy it ([MATCH FULL](#match-full)). With a `DEFAULT` the added field is `NOT NULL`, so no element can leave it NULL. Drop that with `ALTER FIELD ... DROP NOT NULL` when a value may reference nothing.

<a id="pitfall-composite-defaults-are-schema-bound-literals"></a>

### Composite defaults are schema-bound literals

An `OBJECT` or `ARRAY` default is a literal checked against the field's whole schema, so a field name the schema lacks fails with [`UNKNOWN_FIELD`](errors.md#unknown_field) ([SET DEFAULT](#set-default-and-drop-default)). A child's default alone creates no missing parent, and an explicit NULL stays NULL.

<a id="pitfall-cascade-is-rejected-for-pinned-references"></a>

### `Cascade` is rejected for `PINNED REFERENCES`

`ON REMOVE Cascade` on a pinned reference is [`INVALID_DEFINITION`](errors.md#invalid_definition), since deleting the documents that pin a revision when it is removed would defeat the pin. Use `Restrict` or `SetNull` ([pinned references](#pinned-references-pinned-references)).

<a id="alter-rename--drop-field-is-rejected-when-the-collections-own-check-or-computed-column-references-the-field"></a>
<a id="pitfall-alter-rename--drop-field-is-rejected-when-the-collections-own-check-or-computed-column-references-the-field"></a>

### A CHECK or computed field that reads a field blocks renaming or dropping it

`RENAME FIELD` and `DROP FIELD` of a field that a CHECK or computed field reads fail with [`DEPENDENT_OBJECTS_EXIST`](errors.md#dependent_objects_exist) ([DROP FIELD](#drop-field)). Drop that definition first, change the field, and add the definition again with the new name. A stored expression that cannot be read refuses the change with `CHECK_EXPRESSION_INVALID` or `COMPUTED_EXPRESSION_INVALID`, structural corruptions ([engine health](health.md)).

## See also

- [Subtypes](polymorphism.md) — collection and field subtypes, and `SUBTYPE` in queries
- [Enums](enums.md) — enum types as field types
- [Composite types](composite-types.md) — named types, composition and `EXTENDS`
- [Indexes](indexes.md) — indexes on a collection's fields
- [Migrations](migrations.md) — the wrapper every schema change runs in
- [System collections](system-collections.md) — `[Mnemic].[Collections]` and `[Mnemic].[Constraints]`
