# Insert, update and delete

Add, change and remove documents with `INSERT`, `UPDATE`, `REPLACE` and `DELETE`, and guard each write with a revision check.

A write names its collection and its documents as [document literals](document-literals.md), `[Field]: value` pairs, and answers with the number of documents it changed, or with the rows `RETURNING` names. The examples run in order on the [sample database](sample-database.md). If you know SQL:

- There is no `VALUES` list and no `INSERT … SELECT`, and both fail with [`SYNTAX_ERROR`](errors.md#syntax_error). An `INSERT` lists its documents, up to 1,000, and to copy rows you read them and insert them.
- `REPLACE` is not MySQL's `REPLACE INTO`: it overwrites documents a `WHERE` matches and never inserts. Insert or update with [`INSERT … ON CONFLICT`](#insert--on-conflict-upsert).
- `UPDATE` and `DELETE` need a `WHERE`, or `CONFIRM UPDATE ALL` and `CONFIRM DELETE ALL` to change every document.

This page's examples also need:

```sql
BEGIN MIGRATION 1;

SET CREATEDBY EXTERNAL 64;
ALTER COLLECTION [Shop].[Reviews] SET CREATEDBY TRUE;

CREATE COLLECTION [Shop].[Tickets] WITH SCHEMA (
  [Id] INT32 PRIMARY KEY AUTOINCREMENT,
  [Subject] STRING NOT NULL,
  [Status] STRING NOT NULL DEFAULT 'open'
);

CREATE UNIQUE INDEX ON [Shop].[Customers] ([Email]);

COMMIT MIGRATION;
```

Each client's way to run a write and read its count or its rows: [.NET](../Clients/DotNet/documents.md), [TypeScript](../Clients/TypeScript/queries.md), [Python](../Clients/Python/queries.md), [Go](../Clients/Go/queries.md), [Java](../Clients/Java/queries.md), [Rust](../Clients/Rust/queries.md), [PHP](../Clients/PHP/queries.md).

<a id="syntax-insert"></a>

## INSERT

`INSERT` adds documents to a collection:

```
INSERT INTO <collection>
  [SUBTYPE <subtype>]
  { ( <document> ) | ( ( <document> ) [<row clauses>], ... ) }
  [FORCE ID]
  [VALID FROM <instant> [TO <instant>]]
  [ON CONFLICT [( <field>, ... )] { DO NOTHING | DO UPDATE SET ( <assignment>, ... ) }]
  [CREATEDAT <instant>]
  [CREATEDBY { <actor> | COPY [OR <actor>] }]
  [RETURNING { * | <field>, ... }]
```

```sql
INSERT INTO [Shop].[Customers] (
  [Id]: 4, [Name]: 'Dana Ek', [Email]: 'dana@example.com', [Country]: 'SE',
  [Since]: '2026-04-01'
);

FROM [Shop].[Customers] WHERE [Id] = 4 SELECT [Name], [Email], [Country];
```

Returns:

| Name | Email | Country |
|---|---|---|
| 'Dana Ek' | 'dana@example.com' | 'SE' |

A document holds nested objects and arrays, and `RETURNING` reads back what was stored:

```sql
INSERT INTO [Shop].[Products] (
  [Sku]: 'HOM-3003', [Name]: 'Linen apron', [Price]: 390, [Stock]: 20,
  [Tags]: ['kitchen', 'cotton'],
  [Dimensions]: ([Width]: 60, [Height]: 80, [Depth]: 1)
)
RETURNING [Sku], [Tags], [Dimensions];
```

Returns:

| Sku | Tags | Dimensions |
|---|---|---|
| 'HOM-3003' | ['kitchen', 'cotton'] | ([Width]: 60, [Height]: 80, [Depth]: 1) |

A field the document leaves out takes its default, and a key the server generates comes back through `RETURNING`:

```sql
INSERT INTO [Shop].[Orders] ([CustomerId]: 4)
RETURNING [Id], [Status], [PlacedAt];
```

Returns:

| Id | Status | PlacedAt |
|---|---|---|
| <uuid> | 1 | <instant> |

On a collection with subtypes, `SUBTYPE` names the document's subtype, whose fields it may hold ([subtypes](polymorphism.md)):

```sql
INSERT INTO [Shop].[Payments] SUBTYPE [invoice] (
  [OrderId]: '10000000-0000-4000-8000-000000000004', [Amount]: 3980, [DueDays]: 14
);
```

On a temporal collection, `VALID FROM` and `TO` give the version's validity, `NOW` without them ([temporal writes](temporal.md#temporal-mutations)):

```sql
INSERT INTO [Shop].[Prices] ([Sku]: 'HOM-3003', [Price]: 390)
VALID FROM '2026-04-01T00:00:00Z';
```

A value is a literal, a parameter, `NOW` or any expression that reads no field, evaluated once when the document is inserted:

```sql
INSERT INTO [Shop].[Tickets] ([Subject]: 'Refund for ' || UPPER('cmp-1101'))
RETURNING [Id], [Subject], [Status];
```

Returns:

| Id | Subject | Status |
|---|---|---|
| 1 | 'Refund for CMP-1101' | 'open' |

### Rules

- **The clauses keep the order of the outline.** Each is optional, and those present follow `SUBTYPE`, the document or the row list, `FORCE ID`, `VALID`, `ON CONFLICT`, `CREATEDAT`, `CREATEDBY` and `RETURNING`. Any other order, such as `VALID FROM` before `FORCE ID`, fails with [`SYNTAX_ERROR`](errors.md#syntax_error).
- **Every `NOW` of a statement is one instant**, as SQL's `CURRENT_TIMESTAMP` is: each field of one `INSERT`, and each document a write changes, gets the same timestamp.
- **`NOW` never goes backwards.** A statement that writes takes an instant later than every instant the database took before it, also after the host's clock stepped back, so the `[Meta].[CreatedAt]` and `[Meta].[ValidFrom]` of successive statements increase ([the database's time](temporal.md#the-databases-time-never-goes-backwards)). An explicit `CREATEDAT` or `VALID FROM` is used as given.
- **A value reads no field**, since there is no row yet: `[Subject]: [Status] || '!'` fails with [`INVALID_STATEMENT`](errors.md#invalid_statement). Compute a value from the row with `UPDATE … SET`.
- **Every field is checked against the schema before anything is written.** An unknown field fails with [`UNKNOWN_FIELD`](errors.md#unknown_field), a value of the wrong type with [`TYPE_MISMATCH`](errors.md#type_mismatch), and NULL in a `NOT NULL` field, also from a parameter or an expression, with [`NOT_NULL_VIOLATION`](errors.md#not_null_violation).
- **A field left out takes its default** at every depth ([defaults](#defaults)), and a `NOT NULL` field left out needs a default or a generated value. The check covers the whole document: nested objects, each array element and the subtype's fields. The children of a nullable object left out are not checked.
- **An `AUTOINCREMENT` key left out, or given as 0, is numbered by the server.** Another key value fails with [`INVALID_VALUE`](errors.md#invalid_value) unless the statement says `FORCE ID`, as below, also with `ON CONFLICT`.
- **A collection with subtypes needs `SUBTYPE`**, and an `INSERT` without it fails with `INVALID_STATEMENT`. One statement inserts one subtype.
- **A temporal collection splices the new version into the document's timeline**, so no two versions overlap. A version it partly covers is cut short or split, and the part left keeps its body and revision. A version it covers whole is replaced, and without `VALID TO` the new version is open-ended, so it replaces every version that starts after it. An `INSERT` onto a document with a timeline is an `UPDATE` to [triggers](triggers.md#temporal-collections).
- **`VALID FROM` and `TO` on a standard collection** fail with [`WRONG_OBJECT_TYPE`](errors.md#wrong_object_type), and a bound at `0001-01-01T00:00:00Z` with `INVALID_VALUE`, since that tick marks an open bound.

### Errors

| Code | When it happens | How to fix it |
|---|---|---|
| [`UNIQUE_VIOLATION`](errors.md#unique_violation) | Another document holds the primary key or a unique index's key. | Use another key, or [`ON CONFLICT`](#insert--on-conflict-upsert). |
| [`NOT_NULL_VIOLATION`](errors.md#not_null_violation) | A `NOT NULL` field without a default is left out or NULL. | Give the field a value. |
| [`UNKNOWN_FIELD`](errors.md#unknown_field) | The document names a field the collection does not declare. | Fix the name, or add the field in a migration. |
| [`TYPE_MISMATCH`](errors.md#type_mismatch) | A value has a type the field cannot hold, such as an object for a scalar. | Give a value of the field's type. |
| [`FK_VIOLATION`](errors.md#fk_violation) | A reference names a document that does not exist. | Insert the referenced document first. |
| [`CHECK_VIOLATION`](errors.md#check_violation) | A `CHECK` of the collection is false for the document. | Fix the value. |
| [`INVALID_STATEMENT`](errors.md#invalid_statement) | A value reads a field, a computed field is given a value, `SUBTYPE` is missing, or `FORCE ID` has no key. | Write the statement as the rules say. |
| [`INVALID_VALUE`](errors.md#invalid_value) | An `AUTOINCREMENT` key is given without `FORCE ID`, the generator is at the key type's ceiling, or a bound is tick zero. | Leave the key out, or add `FORCE ID`. |
| [`WRONG_OBJECT_TYPE`](errors.md#wrong_object_type) | `VALID` names a standard collection, `FORCE ID` a collection whose key is not `AUTOINCREMENT`, or `SUBTYPE` a collection without subtypes. | Drop the clause. |
| [`SYNTAX_ERROR`](errors.md#syntax_error) | A `VALUES` list, `INSERT … SELECT` or `INSERT … FROM`, documents not in a parenthesized list, or clauses out of order. | List the documents, in parentheses, with the clauses in order. |
| [`LIMIT_EXCEEDED`](errors.md#limit_exceeded) | More than 1,000 documents, more than 16 MiB of them, or an array or nesting past its limit. | Split the statement. |
| [`DOCUMENT_SEALED`](errors.md#document_sealed) | The write would change a sealed document, as a temporal version of one does. | `UNSEAL` it first ([SEAL and UNSEAL](#seal-and-unseal)). |
| [`TX_CONFLICT_FWW`](errors.md#tx_conflict_fww) | In a transaction, another open transaction wrote the data page the insert needs ([what a server transaction gets](transactions.md#what-a-server-transaction-gets)). | `ROLLBACK`, then run the whole transaction again. |

### Details

- A document or array literal nests at most 100 levels, and an array literal holds at most 32,767 elements. Each element and comma is a token of the statement, under its 65,536-token limit ([syntax](syntax.md#strings)).
- A `CHECK` that reads an `AUTOINCREMENT` key runs after the server numbers the key, so it sees the stored value.
- An assignment may start with a literal or a parameter without parentheses, as `[Stock]: 1 + @delta`, in every SET list too.
- A parameter carries a value, never `DEFAULT`, so write `DEFAULT` in the statement ([DEFAULT](#default)).

### FORCE ID

`FORCE ID` stores the key a document gives on an `AUTOINCREMENT` collection, as a data import needs:

```sql
INSERT INTO [Shop].[Tickets] ([Id]: 100, [Subject]: 'Imported') FORCE ID;

INSERT INTO [Shop].[Tickets] ([Subject]: 'After the import') RETURNING [Id];
```

Returns:

| Id |
|---|
| 101 |

- The key is required, and a `FORCE ID` without one fails with [`INVALID_STATEMENT`](errors.md#invalid_statement). 0 and negative values are valid forced keys. A forced 0 does not conflict with an insert that leaves the key out, while `ON CONFLICT` with `FORCE ID` handles a conflict on that exact key.
- The generator moves past a forced key and never goes back below its highest value. A forced key at the type's ceiling uses up the generator, so a later generated insert fails with `INVALID_VALUE` and the counter keeps its value, as a PostgreSQL sequence at its limit does.
- One key names one row, forced or generated. On a standard collection, forcing a number that the generator has given to a row of an open transaction fails with [`UNIQUE_VIOLATION`](errors.md#unique_violation), also when that transaction rolls back later. An insert that leaves the key out fails the same way when another session forces its number at that moment. Send it again, in a transaction after `ROLLBACK`, and it gets the next number.
- On a temporal collection, a forced number that a row already has writes that row's next version, as any insert of an existing key does, also when the generator gave the number to another session's insert a moment before. While that session's transaction is open, the forced insert fails with [`TX_CONFLICT_FWW`](errors.md#tx_conflict_fww) inside a transaction. Outside one it waits, and fails with [`LOCK_TIMEOUT`](errors.md#lock_timeout) when the wait gets too long. Import into a temporal collection while no other session inserts into it.
- Numbers the generator handed out are never given back, so a failed insert or a rollback leaves a gap. After a crash, a number that left no durable trace may be handed out again.
- `EXPLAIN INSERT … FORCE ID` notes the forced key and the generator's move past it.

### Multi-row INSERT

One `INSERT` writes several documents: a list of them in parentheses, separated by commas. The statement's clauses apply to every row, and the whole list commits once:

```sql
INSERT INTO [Shop].[Customers] (
  ([Id]: 5, [Name]: 'Eli Berg', [Country]: 'NO', [Since]: '2026-04-02'),
  ([Id]: 6, [Name]: 'Femi Ade', [Country]: 'NG', [Since]: '2026-04-03')
)
RETURNING [Id], [Name];
```

Returns:

| Id | Name |
|---|---|
| 5 | 'Eli Berg' |
| 6 | 'Femi Ade' |

A row may give its own validity, `CREATEDAT` and `CREATEDBY` after its document, in place of the statement's, as imported versions need:

```sql
INSERT INTO [Shop].[Prices] (
  ([Sku]: 'HOM-3004', [Price]: 190)
    VALID FROM '2026-01-01T00:00:00Z' TO '2026-04-01T00:00:00Z',
  ([Sku]: 'HOM-3004', [Price]: 170) VALID FROM '2026-04-01T00:00:00Z'
);
```

A refused row refuses the whole statement, and the message names the row by its place in the list:

```sql
-- fails with NOT_NULL_VIOLATION
INSERT INTO [Shop].[Customers] (
  ([Id]: 8, [Name]: 'Hana Ito', [Country]: 'JP', [Since]: '2026-04-05'),
  ([Id]: 9, [Name]: 'Ivo Rus', [Since]: '2026-04-05')
);
```

- **The bare list is no list.** `INSERT INTO [Shop].[Tickets] ([Subject]: 'a'), ([Subject]: 'b')` fails with `SYNTAX_ERROR`: put the documents in parentheses. A list of one document is allowed.
- **The statement's clauses cover every row.** One `SUBTYPE`, one `FORCE ID`, one `ON CONFLICT` action and one `RETURNING` list, and the statement's validity, `CREATEDAT` and `CREATEDBY` are each row's defaults. `NOW`, the default `CREATEDAT` and the default `VALID FROM` are the statement's one instant.
- **A row's own clauses** follow its document, spelled and ordered as the statement's: `VALID FROM <instant> [TO <instant>]`, `CREATEDAT <instant>` and `CREATEDBY …`. A row's validity replaces the statement's whole, so a row with `VALID FROM` alone is open-ended whatever the statement's `TO`. On a collection with attribution, a statement whose rows all name `CREATEDBY` needs none of its own.
- **Rows are written in list order, and each sees the rows before it.** A later document may reference an earlier one. A later document that repeats an earlier one's key fails with `UNIQUE_VIOLATION`, or with `ON CONFLICT` conflicts with it: `DO NOTHING` skips it, and `DO UPDATE` updates the row the earlier document wrote. On a temporal collection a later version of a key splices the timeline the earlier one started.
- **Triggers and maintenance run row by row.** Each row's `BEFORE` triggers, its write, its materialized views' maintenance and its `AFTER` triggers complete before the next row starts ([triggers](triggers.md#timing-and-validation)).
- **`RETURNING` gives one row per document, in list order**: the inserted row, or for a conflict the row `DO NOTHING` found or `DO UPDATE` produced. Without `RETURNING` the count is the rows written, and a `DO NOTHING` row counts 0.
- **All or nothing.** Every document is checked before the first is written: defaults, generated `SEQUENTIAL` keys, expressions, fields, `NOT NULL`, enums and `CHECK`s. A refused row rolls back every row, with its triggers' work, and inside a transaction it aborts the transaction ([a failed statement aborts the transaction](transactions.md#a-failed-statement-aborts-the-transaction)). The error keeps the single statement's code, and its message starts with `INSERT row <n>: `, counting from 1 ([errors](errors.md#multi-row-insert-refusals-name-their-row)).
- **A row's clauses are checked when its document is**: a missing parameter, a value that names no instant, tick zero, a reversed window, a window on a standard collection, `VALID TO` beside `DO UPDATE`, or an actor the collection refuses. Their refusal starts with `INSERT row <n>: ` too, and an instant that reads a field is `INVALID_STATEMENT`.
- **Outside a transaction the list is one transaction**, which commits once after its last row ([statements outside a transaction](transactions.md#statements-outside-a-transaction)). A transient conflict before the commit runs the whole list again. A row of an `ON CONFLICT` list that loses its insert to a document another session committed fails the statement with `UNIQUE_VIOLATION`, as an upsert in a transaction does.
- **Limits.** A list holds at most 1,000 documents, which `LIMIT_EXCEEDED` refuses when the statement is parsed. The documents' bodies total at most 16 MiB, refused before any row is written. A statement binds at most 65,535 parameters and holds at most 65,536 tokens, so a row's `CREATEDAT @c0` costs it one parameter and two tokens. `EXPLAIN INSERT` checks every row and reports their count.

<a id="pitfall-on-conflict-validates-and-probes-the-effective-insert-candidate"></a>

## INSERT … ON CONFLICT (UPSERT)

`ON CONFLICT` turns a collision on the primary key, or on a unique index, into an action instead of a failure. The statement first looks up the stored document the proposed one collides with, which this page calls the probe. `DO NOTHING` keeps the stored document it finds, and `DO UPDATE` changes it:

```
INSERT INTO <collection> ( <document> )
  ON CONFLICT [( <field>, ... )] { DO NOTHING | DO UPDATE SET ( <assignment>, ... ) }
  [CREATEDAT <instant>] [CREATEDBY { <actor> | COPY [OR <actor>] }] [RETURNING { * | <field>, ... }]
```

Add stock to a product that exists, or insert it when it does not:

```sql
INSERT INTO [Shop].[Products] (
  [Sku]: 'HOM-3002', [Name]: 'Ceramic mug set', [Price]: 290, [Stock]: 24
)
ON CONFLICT DO UPDATE SET ([Stock]: [Stock] + EXCLUDED.[Stock])
RETURNING [Sku], [Stock];
```

Returns:

| Sku | Stock |
|---|---|
| 'HOM-3002' | 24 |

`DO NOTHING` leaves the stored document as it is, and its `RETURNING` reads that document:

```sql
INSERT INTO [Shop].[Customers] (
  [Id]: 1, [Name]: 'Ada Lindqvist', [Country]: 'SE', [Since]: '2024-03-14'
)
ON CONFLICT DO NOTHING
RETURNING [Id], [Name], [Email];
```

Returns:

| Id | Name | Email |
|---|---|---|
| 1 | 'Ada Lindqvist' | 'ada@example.com' |

A target names the fields of a unique index, so the conflict is on that key rather than the primary key:

```sql
INSERT INTO [Shop].[Customers] (
  [Id]: 10, [Name]: 'Ada L.', [Email]: 'ada@example.com', [Country]: 'SE',
  [Since]: '2026-04-06'
)
ON CONFLICT ([Email]) DO UPDATE SET ([Name]: EXCLUDED.[Name])
RETURNING [Id], [Name];
```

Returns:

| Id | Name |
|---|---|
| 1 | 'Ada L.' |

Documents of one list that share a key take effect in list order, so the second one updates what the first one wrote:

```sql
INSERT INTO [Shop].[Products] (
  ([Sku]: 'HOM-3010', [Name]: 'Tea towel', [Price]: 60, [Stock]: 5),
  ([Sku]: 'HOM-3010', [Name]: 'Tea towel', [Price]: 60, [Stock]: 7)
)
ON CONFLICT DO UPDATE SET ([Stock]: [Stock] + EXCLUDED.[Stock])
RETURNING [Sku], [Stock];
```

Returns:

| Sku | Stock |
|---|---|
| 'HOM-3010' | 5 |
| 'HOM-3010' | 12 |

### Rules

- **`EXCLUDED.[Field]` reads the value the `INSERT` proposed**, after its defaults and expressions. A plain `[Field]` reads the stored document, so `[Stock] + EXCLUDED.[Stock]` adds the two. A nested path, as `EXCLUDED.[Dimensions].[Width]`, and a function of the field, as `ENUM_LABEL(EXCLUDED.[Status])`, keep the field's type.
- **Without a target, the conflict is on the primary key.** A target lists the fields of one unique index exactly, in one or several fields, nested scalar fields among them (`ON CONFLICT ([Address].[Email])`). A target that matches a non-unique index, or no index, could match several documents, so it fails with [`INVALID_STATEMENT`](errors.md#invalid_statement): `ON CONFLICT ([Country]): no index covers the target. ON CONFLICT requires a UNIQUE index on the target field(s).`, or `…: the index on this target is not UNIQUE.`
- **A list that repeats a key conflicts with itself.** A document with the primary key of an earlier one in the list, or with its value under the target, meets that one as if it had been stored before the statement. `DO NOTHING` keeps the earlier one. `DO UPDATE` updates it, and counts 1 for each document. This holds inside a transaction too, and the list's order decides the result ([multi-row INSERT](#multi-row-insert)).
- **`DO NOTHING` counts 0, and `DO UPDATE` counts 1.** The `SET` list of `DO UPDATE` follows [UPDATE](#update)'s rules, and it changes the fields it names.
- **The proposed document is checked whole, also when a conflict wins**: unknown fields, `NOT NULL`, enums, `CHECK`s and validity, for `DO NOTHING` too. An unknown `EXCLUDED` path fails before the probe with [`UNKNOWN_FIELD`](errors.md#unknown_field) (`EXCLUDED field 'Nope' does not exist in the proposed row's schema.`).
- **The probe uses the value the insert would store.** Defaults, generated keys, expressions and `NOW` are evaluated once before the probe, and an insert after a miss stores that same document. A NULL key part is no conflict.
- **A key is checked against the key's type before the probe.** `[Id]: 1.5` on an integer key, or `[Id]: 5000000000` on an `INT32` key, fails the statement with `INVALID_VALUE`, as an `INSERT` does, rather than probe a value cut to fit.
- **A partial unique index conflicts only when both the proposed and the stored document satisfy its `WHERE`.** A proposed document outside it is inserted.
- **An array element path is no target or assigned value.** `ON CONFLICT ([Tags][])`, and a `SET` that assigns one, fail with [`FEATURE_NOT_SUPPORTED`](errors.md#feature_not_supported) before any row is read ([array element paths](queries.md#array-element-paths-read-no-single-value)).
- **A stored computed field can be the target** when a unique index covers it, and the probe uses its computed value. A virtual computed field has no stored value to probe, so as a target it fails with `FEATURE_NOT_SUPPORTED`.

### Errors

| Code | When it happens | How to fix it |
|---|---|---|
| [`INVALID_STATEMENT`](errors.md#invalid_statement) | No index covers the target, or the index that does is not unique. | Name the fields of a unique index, or create one in a migration. |
| [`UNIQUE_VIOLATION`](errors.md#unique_violation) | Another unique index than the target refuses the document, or, outside a transaction, the insert lost to a document another session committed after every probe the statement may make. | Choose the target that collides. After a lost insert, run the statement again. |
| [`UNKNOWN_FIELD`](errors.md#unknown_field) | A field, or an `EXCLUDED` path, is not declared, or `DO UPDATE` assigns a field the stored document's subtype lacks. | Fix the name. |
| [`FEATURE_NOT_SUPPORTED`](errors.md#feature_not_supported) | The target or an assignment is an array element path, the target is a virtual computed field, or `VALID TO` comes with `DO UPDATE`. | Name stored scalar fields, and drop `VALID TO`. |
| [`INVALID_VALUE`](errors.md#invalid_value) | A key value does not fit the key's type. | Give a key of the key's type. |
| [`DOCUMENT_SEALED`](errors.md#document_sealed) | `DO UPDATE` would change a sealed document. | `UNSEAL` it first, or use `DO NOTHING`. |
| [`TX_CONFLICT_FWW`](errors.md#tx_conflict_fww) | In a transaction, another transaction changed or removed the stored document after `BEGIN`, inserted the key the target names after `BEGIN`, or an open one wrote its data page ([what a server transaction gets](transactions.md#what-a-server-transaction-gets)). | `ROLLBACK`, then run the whole transaction again. |

### Details

- **A document that changes before the update.** Another session can give the conflicting document another value under a unique index's target, or take it out of a partial index, before `DO UPDATE` reaches it. Outside a transaction the statement then leaves that document as it is and probes again: it inserts its own when nothing conflicts any more, or updates the document that holds the value by now. These attempts count among the nine of the next point, and the last one fails with [`WRITE_CONTENTION`](errors.md#write_contention). On a temporal collection the statement can fail so at once, because the other document held the value at the instant the statement writes at. Run it again then. In a transaction the change is a conflict, [`TX_CONFLICT_FWW`](errors.md#tx_conflict_fww).
- **Concurrent inserts outside a transaction.** An insert that loses its race to a document another session committed between the probe and the insert probes again and applies its action to that document. The statement makes nine attempts in all, as every write outside a transaction does ([statements outside a transaction](transactions.md#statements-outside-a-transaction)), and then fails with the last lost insert's `UNIQUE_VIOLATION`. A transient conflict on a unique index during the probe spends an attempt too, and each attempt after the first counts in [`[Mnemic].[Metrics]`](system-collections.md#virtual-collections).
- **A document deleted before the update.** Another session can delete the document between the probe and the update. Outside a transaction the statement then probes again and inserts its document. These attempts count with those above, and the last one fails with [`WRITE_CONTENTION`](errors.md#write_contention). It also fails that way on a temporal collection when the target is a unique index, since the deleted document held the key until its `DELETE`. Run the statement again. In a transaction the statement fails with [`TX_CONFLICT_FWW`](errors.md#tx_conflict_fww).
- **Concurrent inserts in a transaction.** The statement probes once, at the transaction's snapshot ([what a server transaction gets](transactions.md#what-a-server-transaction-gets)). When the target's key is one another transaction inserted after `BEGIN`, committed or not, the insert fails the statement with `TX_CONFLICT_FWW` and aborts the transaction, so run the whole transaction again ([a failed statement aborts the transaction](transactions.md#a-failed-statement-aborts-the-transaction)). Its next run reads the document and takes the conflict's action. A standard collection checks the primary key first. When the target is a unique index and the other document has the same primary key too, the statement fails with [`UNIQUE_VIOLATION`](errors.md#unique_violation) instead.
- **Concurrent inserts and a list of documents.** A list is written in one piece, so a document in it that loses its race cannot be probed again. The statement fails with [`UNIQUE_VIOLATION`](errors.md#unique_violation) and writes none of its documents. Run it again.
- **`DO UPDATE` reads the stored document at each attempt**, so its `SET` expressions see the document it changes.
- **Subtypes.** The proposed document needs `SUBTYPE`. A miss inserts that subtype, and `DO UPDATE` keeps the stored document's subtype and changes its base and subtype fields, while `EXCLUDED` reads the proposed subtype's values. An assignment to a field the stored subtype lacks fails the statement with `UNKNOWN_FIELD`. `DO NOTHING`'s `RETURNING` reads the stored document's subtype fields.
- **Temporal collections.** The conflict is a version valid at the proposed `VALID FROM`, or `NOW` without one, for both target kinds. `DO UPDATE` then acts as `UPDATE … VALID FROM` that instant: it supersedes that version, keeps its end, and leaves the versions before and after it. With no version valid then, the `INSERT` runs and splices the timeline. `VALID TO` with `DO UPDATE` fails with `FEATURE_NOT_SUPPORTED`, whichever way the probe would go, since the updated version ends where the superseded one ends.
- A standard collection refuses `VALID` clauses in an upsert with [`WRONG_OBJECT_TYPE`](errors.md#wrong_object_type), even on a conflict. `DO NOTHING` neither resolves an actor nor changes metadata.
- A cancelled statement is checked again after the probe and before the action, so a cancellation that arrives in between never applies `DO UPDATE`.
- A target holds at most 1,024 fields, the widest a schema is.

<a id="syntax-update"></a>

## UPDATE

`UPDATE` changes the fields its `SET` list names in each document its `WHERE` matches, and keeps every other field:

```
UPDATE <collection>
  SET ( <assignment>, ... )
  { WHERE <condition> | CONFIRM UPDATE ALL }
  [VALID FROM <instant>] [CLEAR VALID TO]
  [EXPECTED REVISION { <n> | @<parameter> }]
  [SKIP IF UNCHANGED | FORCE WRITE]
  [CREATEDBY { <actor> | COPY [OR <actor>] }]
  [RETURNING { * | <field>, ... }]
```

```sql
UPDATE [Shop].[Products] SET ([Price]: 2390) WHERE [Sku] = 'ELE-2001';

FROM [Shop].[Products] WHERE [Sku] = 'ELE-2001' SELECT [Name], [Price], [Stock];
```

Returns:

| Name | Price | Stock |
|---|---|---|
| 'Aurora headphones' | 2390 | 12 |

A value may read the document before the update, and `RETURNING` reads it after:

```sql
UPDATE [Shop].[Products] SET ([Stock]: [Stock] - 2) WHERE [Sku] = 'CMP-1102'
RETURNING [Sku], [Stock];
```

Returns:

| Sku | Stock |
|---|---|
| 'CMP-1102' | 43 |

An assignment may name a nested field, and an object it assigns is the field's whole new value:

```sql
UPDATE [Shop].[Products] SET ([Dimensions].[Depth]: 90) WHERE [Sku] = 'ELE-2001';
UPDATE [Shop].[Products]
SET ([Dimensions]: ([Width]: 440, [Height]: 40, [Depth]: 130))
WHERE [Sku] = 'CMP-1101';
```

`CONFIRM UPDATE ALL` changes every document, and an `UPDATE` with neither it nor a `WHERE` fails with [`SYNTAX_ERROR`](errors.md#syntax_error):

```sql
UPDATE [Shop].[Tickets] SET ([Status]: 'closed') CONFIRM UPDATE ALL;
```

```sql
-- fails with SYNTAX_ERROR
UPDATE [Shop].[Tickets] SET ([Status]: 'open');
```

On a temporal collection, an `UPDATE` authors a new version from its `VALID FROM`, or from `NOW` without one:

```sql
UPDATE [Shop].[Prices] SET ([Price]: 1390)
WHERE [Sku] = 'CMP-1101'
VALID FROM '2026-05-01T00:00:00Z';

FROM [Shop].[Prices] IN BETWEEN '2026-01-01T00:00:00Z' AND '2027-01-01T00:00:00Z'
WHERE [Sku] = 'CMP-1101'
ORDER BY [Meta].[ValidFrom]
SELECT [Price], [Meta].[ValidFrom] AS [From], [Meta].[ValidTo] AS [To];
```

Returns:

| Price | From | To |
|---|---|---|
| 1490 | '2026-01-01T00:00:00Z' | '2026-05-01T00:00:00Z' |
| 1390 | '2026-05-01T00:00:00Z' | NULL |

### Rules

- **The fields `SET` leaves out keep their values**, and so does the difference between NULL and an empty object (`()`). An object, or a list of objects, that `SET` assigns is built whole, with the [defaults](#defaults) of the fields it leaves out.
- **The `SET` list is checked before any document is read**, whether or not the `WHERE` matches one: a field the collection does not declare fails with [`UNKNOWN_FIELD`](errors.md#unknown_field), the primary key or a subtype's discriminator with [`FEATURE_NOT_SUPPORTED`](errors.md#feature_not_supported), NULL for a `NOT NULL` field with [`NOT_NULL_VIOLATION`](errors.md#not_null_violation), and an enum label the enum lacks with [`INVALID_VALUE`](errors.md#invalid_value). Static `EXPLAIN UPDATE` reports the same.
- **A value reads the document as it was before the update.** Every assignment reads the same document, so their order changes nothing, and a field another subtype declares reads NULL in a document of this one. A field no declaration names fails with `UNKNOWN_FIELD` (`Unknown field 'Nope' in expression.`), also when nothing matches.
- **The update reads the document when it writes it**, and again when a transient conflict makes it run again. So two updates outside a transaction that run at once both keep their change, also of different fields, and two `[Stock] - 1` updates subtract twice. Inside a transaction, a document another transaction changed after `BEGIN` fails the update with `TX_CONFLICT_FWW` instead ([what a server transaction gets](transactions.md#what-a-server-transaction-gets)).
- **`CHECK`s, foreign keys, `EXPECTED REVISION` and `SKIP IF UNCHANGED` judge the document the update produces.**
- **An `UPDATE` that matches many documents is one transaction**: a failure at one of them, such as a foreign key checked again, rolls back the documents changed before it.
- **A `WHERE` that matches nothing changes nothing** and counts 0, without evaluating the `SET` list. Outside a transaction, a document that another session deletes while the statement runs is not matched either: the statement passes over it and counts the others.
- **A subtype's object is assigned with `SUBTYPE`**: `SET ([Part]: SUBTYPE [Solar] ([Power]: 300))`. A list of such objects is replaced whole, and [array edits](arrays.md#editing-arrays) change elements in place, under the same rules.
- **A collection with subtypes checks each document under its own subtype.** A value is admitted when one subtype declares its path and accepts it, and each document then takes it under the subtype it holds, with that subtype's type, nullability and default. A matched document whose subtype lacks the field fails the statement with `UNKNOWN_FIELD` (`Cannot SET field 'DueDays' on document with subtype 'card': the field is defined on a different subtype. …`), so narrow the `WHERE` to that subtype's documents.

### Temporal collections

An `UPDATE` authors one new version and keeps the rest of the history. Its target instant is `VALID FROM`, or the statement's `NOW` without it. The `WHERE` matches each document by its version valid at that instant, and that is the version the update supersedes: `SET` expressions, `CHECK`s, `EXPECTED REVISION`, `SKIP IF UNCHANGED`, `CREATEDBY COPY` and a trigger's `OLD` read it. The new version runs from the target instant to that version's end, which is cut to end at the target instant. With `VALID FROM` at instant `t`:

| `t` lies | Result |
|---|---|
| Before the first version | No match, 0 documents. |
| Inside a past version `[p, q)` | That version becomes `[p, t)`, and the new version `[t, q)` is built from it. Later versions stay. |
| At a version's start | The new version replaces that version over its whole interval, and pinned references to the replaced revision apply their removal action. |
| Inside the current version | The current version ends at `t`, and the new version runs to its end. |
| Inside a scheduled version `[s, e)` | That version becomes `[s, t)`, and the new version `[t, e)` is built from it. |
| In a gap that `DELETE … AT` or `CANCEL VERSION` left | No match, 0 documents. Start the timeline again with `INSERT … VALID FROM`. |

- `CLEAR VALID TO` makes the new version `[t, ∞)`, open-ended, and so replaces every later version.
- An `UPDATE` without `VALID FROM` is dated to its `NOW`. Outside a transaction, when another statement's version took effect while it ran, as a concurrent update's does, the update supersedes that version at its own start, so the current state keeps both changes. In a transaction, which reads at a snapshot ([what a server transaction gets](transactions.md#what-a-server-transaction-gets)), that version is a commit after `BEGIN`, so the update fails with [`TX_CONFLICT_FWW`](errors.md#tx_conflict_fww). Two scheduled updates therefore give the same timeline in either order ([scheduled pricing](examples.md#scheduled-pricing)).
- With `SKIP IF UNCHANGED`, an update that changes nothing authors no version. `CLEAR VALID TO` and an explicit `VALID FROM` always author one, since they change the validity.
- An exact primary-key update finds the document and its version within each attempt, so a concurrent re-indexing never turns it into a false 0.

### Errors

| Code | When it happens | How to fix it |
|---|---|---|
| [`SYNTAX_ERROR`](errors.md#syntax_error) | The statement has neither `WHERE` nor `CONFIRM UPDATE ALL`. | Add the `WHERE`, or `CONFIRM UPDATE ALL` to change every document. |
| [`UNKNOWN_FIELD`](errors.md#unknown_field) | `SET` names a field the collection does not declare, a value reads one, or a matched document's subtype lacks a field `SET` names. | Fix the name, or narrow the `WHERE`. |
| [`FEATURE_NOT_SUPPORTED`](errors.md#feature_not_supported) | `SET` assigns the primary key, a discriminator or an array element path. | Insert the document under its new key and delete the old one. |
| [`NOT_NULL_VIOLATION`](errors.md#not_null_violation) | `SET` gives a `NOT NULL` field NULL. | Give it a value. |
| [`INVALID_STATEMENT`](errors.md#invalid_statement) | `SET` assigns a computed field. | Change the fields it is computed from. |
| [`REVISION_MISMATCH`](errors.md#revision_mismatch) | `EXPECTED REVISION` is not the document's revision ([EXPECTED REVISION](#expected-revision)). | Read the document again and decide again. |
| [`DOCUMENT_SEALED`](errors.md#document_sealed) | The document is sealed. | `UNSEAL` it first. |
| [`TX_CONFLICT_FWW`](errors.md#tx_conflict_fww) | In a transaction, another transaction changed or removed the document after `BEGIN`, or an open one wrote its data page ([what a server transaction gets](transactions.md#what-a-server-transaction-gets)). | `ROLLBACK`, then run the whole transaction again. |

## Partial array mutations

`UPDATE … SET` and `ON CONFLICT DO UPDATE SET` take `ALTER [<field>] (…)` entries that append to an array, insert, remove or replace elements by position or by a condition, update an object element and edit a nested array ([editing arrays](arrays.md#editing-arrays)). They follow the validity, conflict, transaction and `RETURNING` rules of every assignment.

<a id="syntax-replace"></a>

## REPLACE

`REPLACE` overwrites each document its `WHERE` matches with the fields its `SET` list names, so every top-level field it leaves out becomes NULL:

```
REPLACE <collection>
  SET ( <assignment>, ... )
  WHERE <condition>
  [EXPECTED REVISION { <n> | @<parameter> }]
  [SKIP IF UNCHANGED | FORCE WRITE]
  [CREATEDBY { <actor> | COPY [OR <actor>] }]
  [RETURNING { * | <field>, ... }]
```

```sql
REPLACE [Shop].[Customers]
SET ([Name]: 'Bruno Costa', [Country]: 'PT', [Since]: '2025-01-09')
WHERE [Id] = 2;

FROM [Shop].[Customers] WHERE [Id] = 2 SELECT [Name], [Email], [Country];
```

Returns:

| Name | Email | Country |
|---|---|---|
| 'Bruno Costa' | NULL | 'PT' |

A `NOT NULL` field left out fails with [`NOT_NULL_VIOLATION`](errors.md#not_null_violation), also when it declares a default, since the default is given only on request:

```sql
-- fails with NOT_NULL_VIOLATION
REPLACE [Shop].[Customers] SET ([Name]: 'Bruno Costa') WHERE [Id] = 2;
```

The message is `Field 'Country' is NOT NULL and cannot be omitted on '[Shop].[Customers]'.` `[Field]: DEFAULT` gives a field its default:

```sql
REPLACE [Shop].[Tickets] SET ([Subject]: 'Refund for CMP-1101', [Status]: DEFAULT)
WHERE [Id] = 1
RETURNING [Subject], [Status];
```

Returns:

| Subject | Status |
|---|---|
| 'Refund for CMP-1101' | 'open' |

### Rules

- **`REPLACE` needs a `WHERE`**: there is no `CONFIRM REPLACE ALL`, and a `REPLACE` without a `WHERE` fails with [`SYNTAX_ERROR`](errors.md#syntax_error) (`REPLACE requires a WHERE clause at position <n>. …`).
- **The primary key is kept** from the stored document, and an object the list assigns is built with its [defaults](#defaults).
- **A temporal version is replaced in place**, keeping its validity: `REPLACE` authors no new version. Its new revision is above every revision of the document's timeline, including scheduled versions and writes earlier in the transaction.
- **A revision with no fragment left applies its pinned references' `ON REMOVE` action**: `Restrict` refuses the replacement with [`FK_VIOLATION`](errors.md#fk_violation), and `SetNull` clears only the pins to that exact revision, in the same transaction. A replacement that pins a revision it removes fails with [`FK_VIOLATION`](errors.md#fk_violation), and the pins a `BEFORE UPDATE` trigger writes get the same action. `SKIP IF UNCHANGED` retires no revision.
- **A `REPLACE` that matches many documents is one transaction**: a subtype field one document's subtype refuses leaves no document replaced.
- **A collection with subtypes** checks the base fields' `NOT NULL` before any document is read, and each subtype's fields against the document's own subtype.

| | `UPDATE` | `REPLACE` |
|---|---|---|
| Fields the list leaves out | Keep their values. | Become NULL, without their defaults. |
| On a temporal collection | Authors a new version. | Rewrites the version in place. |
| Without `WHERE` | `CONFIRM UPDATE ALL` | Not allowed. |

### Errors

| Code | When it happens | How to fix it |
|---|---|---|
| [`NOT_NULL_VIOLATION`](errors.md#not_null_violation) | A `NOT NULL` field is left out or NULL. | Give it a value, or `DEFAULT`. |
| [`UNKNOWN_FIELD`](errors.md#unknown_field) | `SET` names a field the collection does not declare. | Fix the name. |
| [`SYNTAX_ERROR`](errors.md#syntax_error) | The statement has no `WHERE`. | Add one. |
| [`FK_VIOLATION`](errors.md#fk_violation) | A `Restrict` pinned reference names the revision the replacement removes, or the replacement pins that revision itself. | Remove the pin first. |
| [`REVISION_MISMATCH`](errors.md#revision_mismatch) | `EXPECTED REVISION` is not the document's revision. | Read the document again and decide again. |
| [`DOCUMENT_SEALED`](errors.md#document_sealed) | The document is sealed. | `UNSEAL` it first. |
| [`TX_CONFLICT_FWW`](errors.md#tx_conflict_fww) | In a transaction, another transaction changed or removed the document after `BEGIN`, or an open one wrote its data page ([what a server transaction gets](transactions.md#what-a-server-transaction-gets)). | `ROLLBACK`, then run the whole transaction again. |

<a id="syntax-delete"></a>

## DELETE

`DELETE` removes each document its `WHERE` matches:

```
DELETE FROM <collection>
  { WHERE <condition> | CONFIRM DELETE ALL }
  [AT <instant>]
  [RETURNING { * | <field>, ... }]
```

```sql
DELETE FROM [Shop].[Tickets] WHERE [Id] = 100;
```

`RETURNING` reads each document as it was before its removal:

```sql
DELETE FROM [Shop].[Tickets] WHERE [Status] = 'closed' RETURNING [Id], [Subject];
```

Returns:

| Id | Subject |
|---|---|
| 101 | 'After the import' |

Deleting a document that a reference with `ON REMOVE Restrict`, the default, names fails with [`FK_VIOLATION`](errors.md#fk_violation):

```sql
-- fails with FK_VIOLATION
DELETE FROM [Shop].[Products] WHERE [Sku] = 'CMP-1101';
```

On a temporal collection, `DELETE` ends the document at `AT`, or at `NOW` without it, and keeps its history:

```sql
DELETE FROM [Shop].[Prices] WHERE [Sku] = 'HOM-3004' AT '2099-01-01T00:00:00Z';
```

### Rules

- **`DELETE` needs a `WHERE`**, or `CONFIRM DELETE ALL` to delete every document. `DELETE FROM [Shop].[Tickets]` alone fails with [`SYNTAX_ERROR`](errors.md#syntax_error).
- **Removal actions run for each removed document**: `Restrict` refuses with [`FK_VIOLATION`](errors.md#fk_violation), `Cascade` removes the referencing documents, and `SetNull` clears their reference, with or without an index on the referencing field ([ON REMOVE actions](ddl.md#on-remove-actions)). Keys compare whole, and a `STRING` key compares without regard to case.
- **A `DELETE` that matches many documents is one transaction**: a refusal at one of them, such as a `Restrict` on the tenth, leaves none deleted. A matched document that a cascade of the same statement already removed is skipped.
- **On a temporal collection**, the `WHERE` matches documents by their current version. The version valid at the end instant is closed there, and every version scheduled to start at or after it is cancelled, as `CANCEL VERSION` cancels it. Pinned references to a cancelled revision apply their removal action, and referential actions run once, for the absence that starts at the end.
- **A temporal `DELETE` only shortens a lifetime.** An `AT` at or before a matched document's current `ValidFrom`, or after its last version ended, fails with [`INVALID_VALUE`](errors.md#invalid_value) before anything changes. Extend a lifetime with `INSERT … VALID FROM`, or `UPDATE … VALID FROM … CLEAR VALID TO`.
- **`AT` on a standard collection** fails with [`WRONG_OBJECT_TYPE`](errors.md#wrong_object_type).

### Errors

| Code | When it happens | How to fix it |
|---|---|---|
| [`SYNTAX_ERROR`](errors.md#syntax_error) | The statement has neither `WHERE` nor `CONFIRM DELETE ALL`. | Add the `WHERE`, or `CONFIRM DELETE ALL`. |
| [`FK_VIOLATION`](errors.md#fk_violation) | A `Restrict` reference names the document. | Delete or change the referencing documents first. |
| [`CREATEDBY_ACTOR_REFERENCED`](errors.md#createdby_actor_referenced) | Under a `COLLECTION` attribution policy, a stored write names the document as its actor ([CREATEDBY attribution](#createdby-attribution)). | Reassign or remove the writes that name the actor first. |
| [`INVALID_VALUE`](errors.md#invalid_value) | A temporal `AT` is at or before the current version's start, or after the document ended. | Choose an instant inside the current version. |
| [`WRONG_OBJECT_TYPE`](errors.md#wrong_object_type) | `AT` names a standard collection. | Drop `AT`. |
| [`DOCUMENT_SEALED`](errors.md#document_sealed) | The document is sealed. | `UNSEAL` it first. |
| [`TX_CONFLICT_FWW`](errors.md#tx_conflict_fww) | In a transaction, another transaction changed or removed the document after `BEGIN`, or an open one wrote its data page ([what a server transaction gets](transactions.md#what-a-server-transaction-gets)). | `ROLLBACK`, then run the whole transaction again. |

## Subqueries in DML predicates

The `WHERE` of `UPDATE`, `REPLACE`, `DELETE`, `SEAL`, `UNSEAL` and `CANCEL VERSION` takes the subqueries a query's does: `IN (FROM …)`, scalar subqueries, `EXISTS` and `NOT EXISTS`. A correlated subquery refers to the written document by its collection's qualified name:

```sql
UPDATE [Shop].[Products] SET ([Stock]: [Stock] + 1)
WHERE [Sku] IN (FROM [Shop].[Reviews] WHERE [Stars] >= 4 SELECT [Sku]);

DELETE FROM [Shop].[Customers]
WHERE [Id] >= 5
  AND NOT EXISTS (FROM [Shop].[Orders] WHERE [CustomerId] = [Shop].[Customers].[Id]);
```

- A subquery that does not refer to the written document runs once per statement. A correlated one first selects the documents, as a query with the same `WHERE` would, and the write then changes exactly those documents. One that selects no document writes nothing, never every document.
- The `WHERE` reads fields by a query's rules: `[Body].[Code]` names a declared `Body` field when the collection or a subtype declares one, and otherwise `Body` is the optional document prefix.
- A view the subquery reads is expanded, also a view of a view. A plugin's read gate sees the views and their collections before anything is written, and its write gate sees the write.
- When the schema changes after the statement prepared its values or documents, the write fails with the transient [`STRUCTURAL_WRITE_UNAVAILABLE`](errors.md#structural_write_unavailable) before it writes anything. Run it again.
- Static `EXPLAIN` checks the statement's clauses and its subqueries' schemas without running them, and `EXPLAIN ANALYZE` runs the write and reports its count ([EXPLAIN](explain.md#explain--query-plan-introspection)).

<a id="syntax-returning"></a>

## RETURNING

`RETURNING` answers a write with the rows it changed instead of their count: `*` for every field, or the fields it lists:

```sql
UPDATE [Shop].[Products] SET ([Stock]: [Stock] + 10) WHERE [Sku] = 'HOM-3002'
RETURNING [Sku], [Stock], [Meta].[Revision];
```

Returns:

| Sku | Stock | Meta |
|---|---|---|
| 'HOM-3002' | 34 | ([Revision]: 3, [Sealed]: FALSE, [CreatedAt]: <instant>, [SchemaVersion]: 1) |

| Write | `RETURNING` reads |
|---|---|
| `INSERT`, `UPDATE`, `REPLACE`, `ON CONFLICT DO UPDATE` | The document as written, with the key the server assigned. |
| `ON CONFLICT DO NOTHING` | The stored document the probe found. |
| `DELETE` | The document before its removal. |
| `SEAL`, `UNSEAL` | The document's body, with its seal state after the statement. |

- **A write with `RETURNING` always answers with rows.** When the `WHERE` matches nothing, or every match changes nothing, such as a `SEAL` of a sealed document, the rows are none, so the kind of answer never depends on the data.
- **Each name is a path of the written document.** A collection qualifier is part of the path, so `RETURNING [Customers].[Name]` names a field `Customers`, and `[Body]` is an optional prefix unless the collection declares a `Body` field. A field the collection does not declare fails with [`UNKNOWN_FIELD`](errors.md#unknown_field) before anything is written, and an array element path with [`FEATURE_NOT_SUPPORTED`](errors.md#feature_not_supported).
- **A nested path returns its top-level field whole**, as a `SELECT` without an alias does: `[Meta].[Revision]` returns the `Meta` object, which holds the revision the write assigned for the next write's `EXPECTED REVISION`. Its other fields are the written document's too: the validity, `CreatedAt`, `CreatedBy` and `Sealed`.
- **The result schema is the one a `SELECT` of the same paths has**, with the written collection's schema version. A reference column names its target collection by identity, which `[Mnemic].[Collections]` names as it is called now, also after a rename.
- **A collection with subtypes returns one flat schema.** A subtype field it returns must have one schema in every subtype that declares it, or the statement fails with [`TYPE_MISMATCH`](errors.md#type_mismatch) before it writes anything. A field the document's subtype lacks is NULL.
- **A list holds at most 1,024 fields**, the widest a result is, and `*` is one token. A longer list fails with [`LIMIT_EXCEEDED`](errors.md#limit_exceeded).

### Errors

| Code | When it happens | How to fix it |
|---|---|---|
| [`UNKNOWN_FIELD`](errors.md#unknown_field) | A name is no field the collection declares. Nothing is written. | Fix the name. |
| [`FEATURE_NOT_SUPPORTED`](errors.md#feature_not_supported) | A name is an array element path (`Array element path '[Tags][]' cannot be projected: …`). | Return the array whole. |
| [`TYPE_MISMATCH`](errors.md#type_mismatch) | On a collection with subtypes, a returned field has another schema in another subtype that declares it. Nothing is written. | Return only fields that have one schema in every subtype that declares them, or read the others with a query. |
| [`LIMIT_EXCEEDED`](errors.md#limit_exceeded) | The list names more than 1,024 fields (`RETURNING accepts at most 1024 explicit fields at position <n>.`). | Name fewer fields, or write `*`. |

### Details

- A write reads its collection under one schema throughout: checking, matching, writing and capturing what `RETURNING` reads. A concurrent `ALTER` that rewrites the collection waits for it, so rows read later, even after that `ALTER`, have the statement's schema.
- `RETURNING` captures each document at the moment it is written, with its `Meta` values, and never reads the key again afterwards. A concurrent writer therefore never changes or removes a row the write reports.

## Defaults

A field's default, `DEFAULT <literal>` or `DEFAULT NOW` ([declared with the field](ddl.md#defaults-at-creation)), is the value a write gives the field when it builds a value whole and leaves the field out:

```sql
INSERT INTO [Shop].[Tickets] ([Subject]: 'Wrong colour') RETURNING [Status];
```

Returns:

| Status |
|---|
| 'open' |

- **An `INSERT` builds its document whole**, and every write builds whole each object, or list of objects, it assigns. That covers an `INSERT`'s document, the `SET` lists of `UPDATE`, `ON CONFLICT DO UPDATE`, `REPLACE` and `CANCEL VERSION … UPDATE PREVIOUS`, and the elements an [array edit](arrays.md#editing-arrays) adds or updates.
- **A field left out takes its default at every depth**: in nested objects, in the objects of a list and of a list of lists, and among the fields a subtype's `SUBTYPE` value adds. A document whose subtype declares the object otherwise is built by its own subtype's declaration.
- **A nullable object left out is not built**, so its children take no default. A value given, NULL too, wins over a default, and a `NOT NULL` field left out fails with `NOT_NULL_VIOLATION` only when it declares none.
- **`NOW` in a default is the statement's one instant.**
- **A default belongs to the document the statement checks**, so static `EXPLAIN`, a trigger's check at `CREATE TRIGGER` and execution judge the same document, and a trigger's `NEW` holds the default.

A `SET` list itself is not built whole. An `UPDATE` merges into the stored document, so the fields its list leaves out keep their values. A `REPLACE` overwrites the document and keeps no earlier version, so the top-level fields it leaves out become NULL without their defaults: a default given there would hide a value you forgot, with no history to find it in, and a `NOW` default would restamp its field at every replacement.

### DEFAULT

`[Field]: DEFAULT` gives a field its default as the value a write assigns, at the top level of a document or `SET` list and at any depth of its object literals:

```sql
UPDATE [Shop].[Tickets] SET ([Status]: 'closed') WHERE [Subject] = 'Wrong colour';
UPDATE [Shop].[Tickets] SET ([Status]: DEFAULT) WHERE [Subject] = 'Wrong colour'
RETURNING [Status];
```

Returns:

| Status |
|---|
| 'open' |

- **A field without a default takes NULL**, so `DEFAULT` for a `NOT NULL` field without one fails with `NOT_NULL_VIOLATION`.
- **A path takes the default its declaration holds**: `[Dimensions].[Depth]: DEFAULT`, and in a collection with subtypes, each document's own subtype's.
- **A generated key's `DEFAULT` asks for the generator**, on an `INSERT` of an `AUTOINCREMENT` or `SEQUENTIAL` key, as leaving the key out does. `FORCE ID`, which needs an explicit key, refuses it with [`INVALID_STATEMENT`](errors.md#invalid_statement).
- **`DEFAULT` is resolved when the write builds its value.** `EXPLAIN` checks it as execution does, `EXCLUDED.[Field]` reads the default a proposed `DEFAULT` gave, `SKIP IF UNCHANGED` skips a `DEFAULT` that gives a field its stored value, and a trigger's `NEW` holds it. A trigger's stored body keeps the keyword, which resolves each time the body runs.
- **`DEFAULT` is a field's whole value and nothing else.** In a `SET` list, for the primary key or a discriminator it fails with [`FEATURE_NOT_SUPPORTED`](errors.md#feature_not_supported), as any value for them does there, and for a computed field it fails with `INVALID_STATEMENT`.
- **Anywhere else it fails with `FEATURE_NOT_SUPPORTED`** at its position: as an operand (`DEFAULT + 1`), in parentheses, as a function argument, a `CASE` result, an array element, in a condition or an `IN` list, a projection, `CREATEDBY`, an instant, half of a `PIN`, or a declared default. The message is `DEFAULT is valid only as a field's whole value in a written document or SET list ([Field]: DEFAULT); it is not a value inside an expression, an array, a predicate or a declared default.`
- **`[DEFAULT]` after a field's colon is an array holding `DEFAULT`**, refused as such. Copy a field named `DEFAULT` with `([DEFAULT])`.

#### Errors

| Code | When it happens | How to fix it |
|---|---|---|
| [`NOT_NULL_VIOLATION`](errors.md#not_null_violation) | `DEFAULT` gives NULL to a `NOT NULL` field that declares no default, such as a primary key no generator fills (`Field 'Id' is NOT NULL and cannot be set to NULL in INSERT on '[Shop].[Customers]'.`). | Give the field a value, or declare a default in a migration. |
| [`FEATURE_NOT_SUPPORTED`](errors.md#feature_not_supported) | `DEFAULT` stands anywhere but as a field's whole value, or a `SET` list gives it to the primary key or a discriminator. | Write `[Field]: DEFAULT`, for a field you may assign. |
| [`INVALID_STATEMENT`](errors.md#invalid_statement) | `DEFAULT` is given to a computed field, or to the key of an `INSERT … FORCE ID`. | Leave the computed field out, and give `FORCE ID` its key. |

<a id="syntax-concurrency-control"></a>

## Concurrency control

Three checks guard an `UPDATE` or a `REPLACE`, after its `WHERE`: `EXPECTED REVISION` first, then at most one of `SKIP IF UNCHANGED` and `FORCE WRITE`. `SEAL` and `UNSEAL` take `EXPECTED REVISION` too. `UPDATE PREVIOUS` inside `CANCEL VERSION` takes none, and each there is a `SYNTAX_ERROR`.

### Rows that change meanwhile

A write finds its documents first and then changes them one after the other. Another session can change one in between:

- **Outside a transaction, the write looks at that document again.** It changes only a document its `WHERE` still matches, by the values the document has now. One that has stopped matching stays as the other session left it, and is neither counted nor returned. This holds for `UPDATE`, `REPLACE`, `DELETE`, `SEAL`, `UNSEAL` and `CANCEL VERSION`, and for the statements of a trigger.
- **A document that has come to match in the meantime is not looked for**, so run the statement again to reach it.
- **In a transaction the document is a conflict**, and the write fails with [`TX_CONFLICT_FWW`](errors.md#tx_conflict_fww) ([what a server transaction gets](transactions.md#what-a-server-transaction-gets)).
- **What the statement changes itself**, by a removal action or a trigger, takes no document out of it. The statement changes each of its documents once, also when the change makes the `WHERE` match again.
- **On a temporal collection** the version that is current by then is looked at, or the one valid at the instant the statement names.

This `DELETE` therefore never removes an order that another session marks as paid while the statement runs:

```sql
DELETE FROM [Shop].[Orders] WHERE [Status] = 1 AND [PlacedAt] < '2020-01-01T00:00:00Z';
```

### EXPECTED REVISION

`EXPECTED REVISION` writes the document only while its revision is the one you read, so two writers cannot overwrite each other unseen:

```sql
FROM [Shop].[Customers] WHERE [Id] = 4 SELECT [Name], [Meta].[Revision] AS [Revision];
```

Returns:

| Name | Revision |
|---|---|
| 'Dana Ek' | 1 |

```sql
UPDATE [Shop].[Customers] SET ([Email]: 'dana.ek@example.com')
WHERE [Id] = 4
EXPECTED REVISION 1;
```

The update raised the revision to 2, so the same check fails now:

```sql
-- fails with REVISION_MISMATCH
UPDATE [Shop].[Customers] SET ([Email]: 'dana@example.com')
WHERE [Id] = 4
EXPECTED REVISION 1;
```

- **A mismatch fails with [`REVISION_MISMATCH`](errors.md#revision_mismatch)**, class `User`, as does a matched document whose current version is gone by the time the write reaches it.
- **A `WHERE` that matches nothing writes nothing** and counts 0, rather than a mismatch. With `FORCE WRITE`, which writes an unchanged document too, a count of 0 means the document was not there.
- **The check is per document.** A `WHERE` that matches several documents fails with [`CARDINALITY_VIOLATION`](errors.md#cardinality_violation) before anything is written, since one revision cannot stand for several documents. Match the primary key.
- **The revision is a literal, 0 or more, or a parameter** that holds an integer of any width, a `DECIMAL`, `FLOAT64` or `FLOAT32` that is whole and finite, such as `1.0`, or integer text. A fraction, NaN, an infinity, a negative value and any other type fail with `INVALID_VALUE`, and a parameter not bound with [`UNKNOWN_PARAMETER`](errors.md#unknown_parameter).

### SKIP IF UNCHANGED

`SKIP IF UNCHANGED` writes nothing, and raises no revision, when the new document is byte for byte the stored one:

```sql
UPDATE [Shop].[Customers] SET ([Country]: 'SE') WHERE [Id] = 4 SKIP IF UNCHANGED;

FROM [Shop].[Customers] WHERE [Id] = 4 SELECT [Meta].[Revision] AS [Revision];
```

Returns:

| Revision |
|---|
| 2 |

On a temporal collection it authors no version when the data equals the version the update supersedes. Without it, a temporal `UPDATE` always authors one, unless the collection skips unchanged updates by default.

### FORCE WRITE

`FORCE WRITE` writes the document even when it is unchanged and the collection skips unchanged updates by default, which raises the revision and stamps `CreatedAt`:

```sql
UPDATE [Shop].[Customers] SET ([Country]: 'SE') WHERE [Id] = 4 FORCE WRITE;
```

`SKIP IF UNCHANGED` and `FORCE WRITE` exclude each other, so a statement with both fails with [`SYNTAX_ERROR`](errors.md#syntax_error). Both work on standard and temporal `UPDATE`s and on `REPLACE`.

### Errors

| Code | When it happens | How to fix it |
|---|---|---|
| [`REVISION_MISMATCH`](errors.md#revision_mismatch) | The document's revision is not the one `EXPECTED REVISION` names, or its current version is gone by the time the write reaches it. | Read the document again and decide again. |
| [`CARDINALITY_VIOLATION`](errors.md#cardinality_violation) | `EXPECTED REVISION` comes with a `WHERE` that matches several documents. | Match the primary key. |
| [`INVALID_VALUE`](errors.md#invalid_value) | The revision is negative, a fraction, NaN, an infinity or of a type that holds no number (`EXPECTED REVISION must be a non-negative INT64 revision number; got 1.5 at position <n>.`). | Give a whole number, 0 or more. |
| [`UNKNOWN_PARAMETER`](errors.md#unknown_parameter) | The revision's parameter is not bound. | Bind it. |
| [`SYNTAX_ERROR`](errors.md#syntax_error) | `SKIP IF UNCHANGED` and `FORCE WRITE` come together, or `UPDATE PREVIOUS` takes one of the three checks. | Keep one of the two, and give `UPDATE PREVIOUS` none. |

## Instant expressions in writes

Every timestamp a write takes is an instant: `VALID FROM` and `TO`, `CREATEDAT`, `DELETE … AT`, `CANCEL VERSION AT`, `UPDATE PREVIOUS VALID TO`, and `SEAL` and `UNSEAL … AS OF`. An instant is a timestamp string, `NOW`, a parameter, or an expression of them, such as a version that starts tomorrow at midnight UTC and lasts a week:

```sql
INSERT INTO [Shop].[Prices] ([Sku]: 'HOM-3005', [Price]: 150)
VALID FROM DATE_TRUNC('DAY', DATEADD('DAY', 1, NOW))
TO DATE_TRUNC('DAY', DATEADD('DAY', 8, NOW));
```

- The expression is evaluated once per execution, with the statement's one `NOW`, and its value is admitted as a timestamp parameter's is ([instant expressions](temporal.md#instant-expressions)): NULL and text that names no instant fail with `INVALID_VALUE`, and another type with `TYPE_MISMATCH`.
- A write has no enclosing row, so an instant reads no field and fails with `INVALID_STATEMENT` when it names one.
- A validity bound at `0001-01-01T00:00:00Z` fails with `INVALID_VALUE` however it is written.

### Errors

| Code | When it happens | How to fix it |
|---|---|---|
| [`INVALID_VALUE`](errors.md#invalid_value) | The instant is NULL, text that names no instant, or a validity bound at tick zero (`CREATEDAT expression cannot be null.`). | Give an instant. |
| [`TYPE_MISMATCH`](errors.md#type_mismatch) | The instant is a value of another type, such as a number (`CREATEDAT expression of type INT64 cannot be converted to a DATETIME.`). | Give a `DATETIME` or a timestamp string. |
| [`INVALID_STATEMENT`](errors.md#invalid_statement) | The instant reads a field (`VALID FROM cannot read the field [Price] of the rows it selects: …`). | Compute the instant from literals, parameters and `NOW`. |
| [`UNKNOWN_PARAMETER`](errors.md#unknown_parameter) | The instant's parameter is not bound. | Bind it. |

## CREATEDAT creation timestamps

`[Meta].[CreatedAt]` is the UTC instant each authored revision was written, on every collection. `INSERT`, `UPDATE` and `REPLACE` stamp the statement's `NOW`, and `CREATEDAT` on an `INSERT` keeps an imported one:

```sql
INSERT INTO [Shop].[Tickets] ([Subject]: 'Imported complaint')
CREATEDAT '2025-12-01T08:00:00Z';

FROM [Shop].[Tickets] WHERE [Subject] = 'Imported complaint'
SELECT [Subject], [Meta].[CreatedAt] AS [CreatedAt];
```

Returns:

| Subject | CreatedAt |
|---|---|
| 'Imported complaint' | '2025-12-01T08:00:00Z' |

- `CREATEDAT` comes after the validity and `ON CONFLICT` clauses and before `CREATEDBY` and `RETURNING`, and stamps every row of the statement. A row of a [multi-row INSERT](#multi-row-insert) may give its own. Only an `INSERT` takes it, so `UPDATE … CREATEDAT` fails with [`SYNTAX_ERROR`](errors.md#syntax_error).
- Its instant is a timestamp string, `NOW`, a parameter or an [instant expression](#instant-expressions-in-writes), kept in UTC. NULL, text that names no instant and tick zero fail with [`INVALID_VALUE`](errors.md#invalid_value), a parameter not bound with [`UNKNOWN_PARAMETER`](errors.md#unknown_parameter), and a second `CREATEDAT` with [`SYNTAX_ERROR`](errors.md#syntax_error).
- Both arms of an upsert use it: an insert stores it, and `DO UPDATE` writes a revision with it even when only the timestamp differs. `DO NOTHING` keeps the stored one.
- Every document of one statement gets the same instant, so `CreatedAt` is no commit order. Use revisions to order writes.
- `FORCE WRITE` stamps an unchanged `UPDATE` or `REPLACE` again, while a skipped write keeps the stamp. Timeline fragments, validity changes, restoring a predecessor, sealing, schema rewrites, moved rows, backups and recovery keep the authored stamp.
- A `SET` list that assigns `[Meta].[CreatedAt]` fails with [`UNKNOWN_FIELD`](errors.md#unknown_field). Keep a document's own creation date in a field of its own.

### Errors

| Code | When it happens | How to fix it |
|---|---|---|
| [`INVALID_VALUE`](errors.md#invalid_value) | The instant is NULL, text that names no instant, or tick zero. | Give an instant ([instant expressions in writes](#instant-expressions-in-writes)). |
| [`TYPE_MISMATCH`](errors.md#type_mismatch) | The instant is a value of another type, such as a number. | Give a `DATETIME` or a timestamp string. |
| [`UNKNOWN_PARAMETER`](errors.md#unknown_parameter) | The instant's parameter is not bound. | Bind it. |
| [`SYNTAX_ERROR`](errors.md#syntax_error) | A second `CREATEDAT`, the clause out of its place, or `CREATEDAT` on a statement other than `INSERT`. | Write one `CREATEDAT` on the `INSERT`, after its validity and `ON CONFLICT`. |
| [`UNKNOWN_FIELD`](errors.md#unknown_field) | A `SET` list assigns `[Meta].[CreatedAt]`. | Keep the date in a field of its own. |

<a id="syntax-statement-attribution"></a>

## CREATEDBY attribution

`CREATEDBY` records who wrote each revision in `[Meta].[CreatedBy]`, on a collection that opts in with `(CreatedBy: TRUE)` or `ALTER COLLECTION … SET CREATEDBY TRUE` in a migration. The database's policy, set with [`SET CREATEDBY`](maintenance.md#set-createdby), decides what an actor is, and here it takes text:

```sql
INSERT INTO [Shop].[Reviews] ([Sku]: 'HOM-3002', [Stars]: 4, [Text]: 'Sturdy mugs.')
CREATEDBY 'ada';

FROM [Shop].[Reviews] WHERE [Sku] = 'HOM-3002'
SELECT [Stars], [Meta].[CreatedBy] AS [CreatedBy];
```

Returns:

| Stars | CreatedBy |
|---|---|
| 4 | 'YWRh' |

The actor reads back as its bytes, `'YWRh'` being Base64 for `ada`, unless the policy says how actors display. On a collection that opts in, every authored write names its actor:

```sql
-- fails with CREATEDBY_REQUIRED
INSERT INTO [Shop].[Reviews] ([Sku]: 'HOM-3002', [Stars]: 2);
```

`COPY` keeps the actor of the document the write changes, and `COPY OR` names one for a document that has none:

```sql
UPDATE [Shop].[Reviews] SET ([Stars]: 5) WHERE [Sku] = 'HOM-3002' CREATEDBY COPY;

UPDATE [Shop].[Reviews] SET ([Text]: 'Solid, but loud keys.')
WHERE [Id] = '40000000-0000-4000-8000-000000000003'
CREATEDBY COPY OR 'support';
```

### Rules

- **Every authored write on a collection that opts in names an intent:** `INSERT`, `UPDATE`, `REPLACE`, both arms of an upsert, a temporal version and `CANCEL VERSION … UPDATE PREVIOUS SET`. `CREATEDBY <actor>` names one, `COPY` copies the actor of the exact document or predecessor the write changes, and `COPY OR <actor>` falls back to the actor named when that document has none.
- **The clause comes after the write's other clauses and before `RETURNING`.** A row of a [multi-row INSERT](#multi-row-insert) may name its own, and a list whose statement names none needs one on each row.
- **A missing, NULL or empty actor fails with [`CREATEDBY_REQUIRED`](errors.md#createdby_required)**, also when the `WHERE` matches nothing, and a `CREATEDBY` on a collection that has not opted in fails with [`CREATEDBY_DISABLED`](errors.md#createdby_disabled).
- **The policy decides what an actor is.** Under `EXTERNAL <size>` an actor is text or bytes of at most `<size>` bytes, 64 on this page. Another type fails with `TYPE_MISMATCH`, and a longer actor with [`CREATEDBY_ACTOR_TOO_LARGE`](errors.md#createdby_actor_too_large). Under `COLLECTION` an actor is a key of the target collection that exists now. A value that is no key of its type fails with `INVALID_VALUE`, and a key no document has with [`CREATEDBY_ACTOR_INVALID`](errors.md#createdby_actor_invalid).
- **`COPY` reads the document the write changes, at each attempt**, never an earlier read or another version. Strict `COPY` fails with [`CREATEDBY_COPY_SOURCE_MISSING`](errors.md#createdby_copy_source_missing) when there is no actor to copy, and `COPY OR` never falls back from a copied actor the policy refuses: both pass the policy's checks.
- **A change of actor is a change**, also when the body is unchanged. `DO NOTHING` resolves no actor and changes no metadata.
- **`DELETE`, sealing, a plain cancellation, restoring a validity, cascades and maintenance keep the stored attribution.** A trigger's writes name their own intent.

### Errors

| Code | When it happens | How to fix it |
|---|---|---|
| [`CREATEDBY_REQUIRED`](errors.md#createdby_required) | A write to a collection that opts in names no actor, or a NULL or empty one. | Add `CREATEDBY <actor>`, `COPY` or `COPY OR <actor>`. |
| [`CREATEDBY_DISABLED`](errors.md#createdby_disabled) | The write names an actor for a collection that has not opted in (`CreatedBy is disabled for collection '[Shop].[Customers]'.`). | Drop the clause, or turn attribution on in a migration. |
| [`CREATEDBY_COPY_SOURCE_MISSING`](errors.md#createdby_copy_source_missing) | Strict `COPY` finds no actor on the document the write changes (`CREATEDBY COPY requires an existing attributed source row.`). | Use `COPY OR <actor>`. |
| [`CREATEDBY_ACTOR_TOO_LARGE`](errors.md#createdby_actor_too_large) | Under `EXTERNAL`, the actor is longer than the policy's size. | Name a shorter actor. |
| [`CREATEDBY_ACTOR_INVALID`](errors.md#createdby_actor_invalid) | Under `COLLECTION`, no document of the target collection has the actor's key now. | Insert the actor's document first, or name one that exists. |
| [`TYPE_MISMATCH`](errors.md#type_mismatch) | Under `EXTERNAL`, the actor is neither text nor bytes, such as a number. | Give text or bytes. |
| [`INVALID_VALUE`](errors.md#invalid_value) | Under `COLLECTION`, the actor is no key of the target's key type, such as `'x'` for an `INT32` key. | Give a key of the target's type. |
| [`CREATEDBY_ACTOR_REFERENCED`](errors.md#createdby_actor_referenced) | Under `COLLECTION`, a `DELETE` removes an actor's document while a stored write still names it. | Reassign or remove the writes that name the actor first. |

### Details

- `[Meta].[CreatedBy]` is a nullable `BYTES` value. The result schema marks it, and every column that passes it through unchanged, as attribution, so a client shows it by the database's policy rather than as Base64 ([attribution columns](queries.md#createdby-attribution-columns)). A value an expression computes is not marked.
- A filter compares it as bytes: a parameter holds the bytes, and a literal is Base64. `ORDER BY` and the range operators compare unsigned bytes, NULL never matches, and text operators need a `STRING`.
- A revision without an actor reads NULL. Turning attribution off leaves the stored actors, and new writes have none.
- The actors live with their documents through every change: a rollback of an `INSERT` removes its row's actor, an `UPDATE` or `REPLACE` moves it with the row, and a rollback restores the earlier one. Versions keep theirs, split fragments keep theirs, and a cancelled version's goes with it.
- Under `COLLECTION`, a `DELETE` of a document that a stored write names as its actor fails with [`CREATEDBY_ACTOR_REFERENCED`](errors.md#createdby_actor_referenced), as a `Restrict` foreign key refuses it. The message names the collection that holds the write: `Cannot delete document from '[Shop].[Customers]': it is referenced as CreatedBy in collection '[Shop].[Reviews]'. Remove or reassign all CreatedBy references first.` Every version and every attributed collection counts, also under a policy the migration has not committed yet.
- Dropping an attributed collection releases the actors its documents named, so their documents can then be deleted, and aborting the migration holds them again.

<a id="syntax-cancel-version-temporal-only"></a>

## CANCEL VERSION

`CANCEL VERSION` removes a temporal version scheduled for the future, the one whose `ValidFrom` is the `AT` instant, and can restore the version before it:

```
CANCEL VERSION AT <instant> FROM <collection>
  WHERE <condition>
  [UPDATE PREVIOUS [SET ( <assignment>, ... )] [VALID TO { <instant> | NULL }]]
  [CREATEDBY { <actor> | COPY [OR <actor>] }]
```

A scheduled price cut the current price short. Cancel it, and make the current price open-ended again:

```sql
INSERT INTO [Shop].[Prices] ([Sku]: 'HOM-3002', [Price]: 320)
VALID FROM '2099-01-01T00:00:00Z';

CANCEL VERSION AT '2099-01-01T00:00:00Z' FROM [Shop].[Prices]
WHERE [Sku] = 'HOM-3002'
UPDATE PREVIOUS VALID TO NULL;

FROM [Shop].[Prices] IN BETWEEN '2026-01-01T00:00:00Z' AND '2100-01-01T00:00:00Z'
WHERE [Sku] = 'HOM-3002'
SELECT [Price], [Meta].[ValidTo] AS [To];
```

Returns:

| Price | To |
|---|---|
| 290 | NULL |

Cancelling a version that has taken effect fails with [`INVALID_VALUE`](errors.md#invalid_value). End it with `DELETE … AT` instead:

```sql
-- fails with INVALID_VALUE
CANCEL VERSION AT '2026-01-01T00:00:00Z' FROM [Shop].[Prices] WHERE [Sku] = 'HOM-3002';
```

### Rules

- **Only a future version can be removed**, one whose `ValidFrom` is after `NOW` when the statement runs, since no `AS OF` read has seen it current. It is the one statement that removes temporal data. Past and current versions stay, and `DELETE … AT` ends them.
- **Cancelling leaves the version before it cut short.** `UPDATE PREVIOUS VALID TO NULL` makes it open-ended again, `VALID TO <instant>` gives it another end, and `SET` changes its data as an `UPDATE` would. `UPDATE PREVIOUS` with neither `SET` nor `VALID TO` fails with `SYNTAX_ERROR`.
- **`UPDATE PREVIOUS` needs a version that ends where the cancelled one starts.** With none, because the cancelled version is the first or a gap precedes it, the statement fails with [`OBJECT_NOT_IN_PREREQUISITE_STATE`](errors.md#object_not_in_prerequisite_state) and cancels nothing. Cancel without `UPDATE PREVIOUS` instead.
- **A restored end must fit the timeline.** It must be after the version's `ValidFrom`, and no later than the start of a version that follows the cancelled one, where `VALID TO NULL` fails since it would overlap it. Both fail with `INVALID_VALUE`. An end that widens the version into another document's unique key fails with [`UNIQUE_VIOLATION`](errors.md#unique_violation) ([UNIQUE on a temporal collection](indexes.md#unique-on-a-temporal-collection)).
- **The `WHERE` is required**, and there is no `CONFIRM CANCEL ALL`: a `CANCEL VERSION` without it fails with [`SYNTAX_ERROR`](errors.md#syntax_error).
- **Cancellation and its `UPDATE PREVIOUS` are one transaction**, so no read sees the version gone before its predecessor is restored. The collection's incremental materialized views follow in the same transaction, while triggers do not fire ([materialized views](materialized-views.md#maintenance-execution-classes)).
- **A pinned reference to the cancelled revision applies its `ON REMOVE` action**: `Restrict` refuses the cancellation with [`FK_VIOLATION`](errors.md#fk_violation) (`pinned FK still references revision …`), in a scalar pin and in any element of a pinned array. `SetNull` clears a scalar pin, and drops only the array elements that name the exact key and revision. A pinned field inside the objects of an array is cleared in the elements that name them, or under `MATCH FULL` in every element ([ON REMOVE actions](ddl.md#on-remove-actions)).
- **On a standard collection** the statement fails with [`WRONG_OBJECT_TYPE`](errors.md#wrong_object_type).

### Errors

| Code | When it happens | How to fix it |
|---|---|---|
| [`INVALID_VALUE`](errors.md#invalid_value) | The version at `AT` has taken effect, or a restored end is not after the predecessor's `ValidFrom` or passes the start of the version that follows. | End a version that took effect with `DELETE … AT`, and give an end inside the gap. |
| [`OBJECT_NOT_IN_PREREQUISITE_STATE`](errors.md#object_not_in_prerequisite_state) | `UPDATE PREVIOUS` finds no version that ends where the cancelled one starts. | Cancel without `UPDATE PREVIOUS`. |
| [`SYNTAX_ERROR`](errors.md#syntax_error) | The `WHERE` is missing, `UPDATE PREVIOUS` has neither `SET` nor `VALID TO`, or it takes `EXPECTED REVISION`, `SKIP IF UNCHANGED` or `FORCE WRITE`. | Write the statement as the outline shows. |
| [`WRONG_OBJECT_TYPE`](errors.md#wrong_object_type) | The collection is not temporal. | End a standard document with `DELETE`. |
| [`FK_VIOLATION`](errors.md#fk_violation) | A `Restrict` pinned reference names the cancelled revision. | Remove the pin first. |
| [`UNIQUE_VIOLATION`](errors.md#unique_violation) | The restored end widens the predecessor into another document's unique key. | Give an earlier end. |
| [`DOCUMENT_SEALED`](errors.md#document_sealed) | The document is sealed. | `UNSEAL` it first. |
| [`TX_CONFLICT_FWW`](errors.md#tx_conflict_fww) | In a transaction, another open transaction wrote the data page the cancellation needs ([what a server transaction gets](transactions.md#what-a-server-transaction-gets)). | `ROLLBACK`, then run the whole transaction again. |

### Details

- A predecessor that `SET` rewrites takes a new revision above every revision of the document's timeline when the cancellation starts, never the cancelled version's or a later one's. When its rewrite removes the predecessor's last fragment, its pinned references apply their action with the cancelled version's.
- `SET` reads the predecessor as the write finds it, at each attempt, with the statement's one clock, and gets the checks of an `UPDATE`: fields, types, enums, required values, stored computed fields, `CHECK`s, and foreign keys at the predecessor's `ValidFrom`.
- With `SET`, the statement takes the `CREATEDBY` of an `UPDATE`, and `COPY` copies the predecessor's actor. A cancellation that only restores the validity takes no `CREATEDBY`.
- A pin check compares the whole key and the cancelled revision, with the same result through an index or a scan. A `BYTES` key that starts with another is a different key, and a `STRING` key compares without regard to case.

<a id="syntax-seal--unseal"></a>

## SEAL and UNSEAL

`SEAL` marks documents as finished, so no write changes them until `UNSEAL`:

```
{ SEAL | UNSEAL } <collection>
  [AS OF <instant>]
  { WHERE <condition> | CONFIRM { SEAL | UNSEAL } ALL }
  [EXPECTED REVISION { <n> | @<parameter> }]
  [RETURNING { * | <field>, ... }]
```

```sql
SEAL [Shop].[Orders] WHERE [Id] = '10000000-0000-4000-8000-000000000001';

FROM [Shop].[Orders] WHERE [Id] = '10000000-0000-4000-8000-000000000001'
SELECT [Status], [Meta].[Sealed] AS [Sealed];
```

Returns:

| Status | Sealed |
|---|---|
| 4 | TRUE |

A write to the sealed order fails with [`DOCUMENT_SEALED`](errors.md#document_sealed), and `UNSEAL` lets writes change it again:

```sql
-- fails with DOCUMENT_SEALED
UPDATE [Shop].[Orders] SET ([Status]: 5)
WHERE [Id] = '10000000-0000-4000-8000-000000000001';
```

```sql
UNSEAL [Shop].[Orders] WHERE [Id] = '10000000-0000-4000-8000-000000000001';
```

### Rules

- **A seal guards a workflow. It is no lock and no write-once storage:** a user with `Write` can `UNSEAL`, and a migration can still alter or drop the collection.
- **A sealed document refuses every change with [`DOCUMENT_SEALED`](errors.md#document_sealed)**: an `UPDATE` or `REPLACE` that changes nothing, a `DELETE`, a temporal version or validity change, a cancellation, an upsert's update, and the writes of triggers, materialized views, plugins, recovery and `Cascade` or `SetNull` actions. `ON CONFLICT DO NOTHING` changes nothing, so it runs, and `UNSEAL` is the one write that does.
- **A seal applies to the whole document.** On a temporal collection it applies to every past, current and future version at once, and `AS OF` chooses the version the `WHERE` matches, while without it the `WHERE` matches at the statement's time.
- **A read reports the current seal state as `[Meta].[Sealed]`**, also at an earlier `AS OF`, while a transaction keeps the state it saw at `BEGIN`. A seal never pauses a version's activation or expiry.
- **A seal written earlier in a transaction guards there too**, also for a version the transaction created.
- **A document already in the requested state counts 0, returns no row and sends no notification.** Without `WHERE`, write `CONFIRM SEAL ALL` or `CONFIRM UNSEAL ALL` exactly, or the statement fails with [`SYNTAX_ERROR`](errors.md#syntax_error). A statement over many documents is one transaction.
- **`EXPECTED REVISION` allows one document**, so a `WHERE` that matches several fails with [`CARDINALITY_VIOLATION`](errors.md#cardinality_violation). The revision is checked before the state is compared, and sealing raises no revision.
- **Sealing needs a temporal collection's references to be safe.** It fails with [`OBJECT_NOT_IN_PREREQUISITE_STATE`](errors.md#object_not_in_prerequisite_state) when a `Cascade` or `SetNull` foreign key's target timeline has a gap that would later change the sealed document. A migration that adds such a key to sealed documents fails with it too, and rolls back.
- **A view takes no `SEAL`**, as it takes no write, and fails with [`VIEW_READ_ONLY`](errors.md#view_read_only): seal its collection. `SEAL` and `UNSEAL` need `Write`, may run in a trigger, fire no `INSERT`, `UPDATE` or `DELETE` trigger, and keep materialized views that read `[Meta].[Sealed]` up to date ([materialized views](materialized-views.md#lifecycle-and-dependency-rules)).
- `seal` and `unseal` remain names you can use for fields and collections.

### Errors

| Code | When it happens | How to fix it |
|---|---|---|
| [`DOCUMENT_SEALED`](errors.md#document_sealed) | A write would change a sealed document (`Document in collection '[Shop].[Orders]' is sealed. UNSEAL it before applying row mutations.`). | `UNSEAL` it first. |
| [`SYNTAX_ERROR`](errors.md#syntax_error) | The statement has neither `WHERE` nor `CONFIRM SEAL ALL` or `CONFIRM UNSEAL ALL`. | Add the `WHERE`, or the `CONFIRM` clause. |
| [`CARDINALITY_VIOLATION`](errors.md#cardinality_violation) | `EXPECTED REVISION` comes with a `WHERE` that matches several documents. | Match the primary key. |
| [`REVISION_MISMATCH`](errors.md#revision_mismatch) | `EXPECTED REVISION` is not the document's revision. | Read the document again and decide again. |
| [`WRONG_OBJECT_TYPE`](errors.md#wrong_object_type) | `AS OF` names a standard collection. | Drop `AS OF`. |
| [`VIEW_READ_ONLY`](errors.md#view_read_only) | The statement names a view. | Seal the view's collection. |
| [`OBJECT_NOT_IN_PREREQUISITE_STATE`](errors.md#object_not_in_prerequisite_state) | A `Cascade` or `SetNull` reference's temporal target has a gap that would change the sealed document. | Close the gap in the target's timeline, or change the reference's removal action. |
| [`TX_CONFLICT_FWW`](errors.md#tx_conflict_fww) | In a transaction, another open transaction wrote the data page the statement needs ([what a server transaction gets](transactions.md#what-a-server-transaction-gets)). | `ROLLBACK`, then run the whole transaction again. |

## Common mistakes

<a id="pitfall-when-a-update-silently-affects-more-than-expected"></a>

### An UPDATE that changes more documents than you meant

1. Run the same `WHERE` as a query first, and count what it matches.
2. Check for a `CONFIRM UPDATE ALL` typed by reflex.
3. Check that you meant `UPDATE`, which keeps the fields it leaves out, and not `REPLACE`, which clears them.

<a id="pitfall-update--delete-without-where-refuses-to-run"></a>

### An UPDATE or DELETE without a WHERE

`UPDATE [Shop].[Tickets] SET (…)` and `DELETE FROM [Shop].[Tickets]` fail with `SYNTAX_ERROR`, so a forgotten `WHERE` never changes every document. Write `CONFIRM UPDATE ALL` or `CONFIRM DELETE ALL` when you mean every document.

<a id="pitfall-expected-revision-mismatch-throws"></a>

### Running a write again after REVISION_MISMATCH

The statement carries the revision it expected, so running it again unchanged fails again. Read the document again, or take `RETURNING [Meta].[Revision]` from the last write, and decide whether the change still applies at the new revision ([EXPECTED REVISION](#expected-revision)).

<a id="pitfall-insert--update--replace-on-a-computed-field-is-rejected"></a>

### Giving a computed field a value

A computed field's value comes from its `AS` expression, so an `INSERT`, `UPDATE`, `REPLACE` or upsert that assigns it fails with [`INVALID_STATEMENT`](errors.md#invalid_statement) (`Cannot assign to computed field 'Total' …`). Change the fields it is computed from. A collection created again under its name uses its new `AS` expressions at once, with no new session needed.

<a id="pitfall-on-conflict-rejects-fractional--out-of-range-pk-values-up-front"></a>

### A key that does not fit its type in an upsert

The server never rounds `[Id]: 1.5` or cuts `[Id]: 5000000000` to fit an `INT32` key, since a value cut to fit could match and update another document. The upsert fails with [`INVALID_VALUE`](errors.md#invalid_value) before its probe ([upsert](#insert--on-conflict-upsert)).

<a id="pitfall-seal-is-reversible-workflow-protection-not-a-lock-or-worm-policy"></a>

### Using a seal as a lock or as write-once storage

Any user with `Write` can `UNSEAL` a document, and a migration can change its collection. Use a seal to stop the ordinary writes of a workflow, and permissions for who may change what ([auth administration](auth-admin.md)).

## See also

- [Document literals](document-literals.md) — how a document, an object and an array are written
- [Temporal queries](temporal.md) — reading versions with `AS OF` and `IN BETWEEN`
- [Transactions](transactions.md) — several writes as one, and what a write in a transaction sees
- [Subtypes](polymorphism.md) — `SUBTYPE` on `INSERT` and in a `SET` list
- [Editing arrays](arrays.md#editing-arrays) — changing elements in place
