# Database diagrams

Save a layout of your collections in the database, so Studio and every other client draws the same diagram.

## What it is

A diagram is a named layout stored in the database: a box for each collection or materialized view it draws, placed at integer coordinates, and how much of each relation's schema the boxes show. The engine stores the layout and names each box's relation as the catalog names it now. A client such as [Studio](../studio.md) draws the boxes and the references between them, which it reads from [`[Mnemic].[Collections]`](system-collections.md#virtual-collections).

This diagram draws the sample database's orders beside their customers, showing the keys and the references:

```sql
CREATE DIAGRAM [Order flow] ([Shop].[Orders] AT (40, 60), [Shop].[Customers] AT (360, -20))
WITH (FIELDS = KEYS);
```

## CREATE DIAGRAM

`CREATE DIAGRAM` stores a new diagram and its boxes.

```
CREATE DIAGRAM <name> ( [<relation> AT (<x>, <y>) [, ...]] )
  [WITH (FIELDS = { ALL | KEYS | NONE })]
```

```sql
CREATE DIAGRAM [Catalog] ([Shop].[Products] AT (0, 0), [Shop].[Reviews] AT (320, 0));
CREATE DIAGRAM [Scratch] ();
```

### Clauses

| Clause | Meaning | Default |
|---|---|---|
| `<name>` | One bracketed name, unique in the database regardless of letter case, as a [trigger](triggers.md)'s is. | Required |
| `<relation> AT (<x>, <y>)` | A box: a collection or a [materialized view](materialized-views.md), with its top-left corner at two signed `INT32` literals. The boxes keep the order the list gives them. | No boxes |
| `WITH (FIELDS = …)` | What the boxes show: `ALL`, every field, `KEYS`, the primary key and the fields that reference another relation, or `NONE`, the relation's name alone. | `ALL` |

### Rules

- A diagram holds at most 1,024 boxes ([`LIMIT_EXCEEDED`](errors.md#limit_exceeded)), and names each relation in one box at most ([`DUPLICATE_NAME`](errors.md#duplicate_name)).
- A box cannot draw a relation of the reserved `[Mnemic]` or `[Mnemic.*]` namespaces ([`RESERVED_NAMESPACE`](errors.md#reserved_namespace)), or a plain [view](views.md), which has no stored schema of its own to draw ([`WRONG_OBJECT_TYPE`](errors.md#wrong_object_type)).
- A coordinate is a whole number that `INT32` holds. A fraction, or a number outside `INT32`, fails with [`INVALID_VALUE`](errors.md#invalid_value).
- A new diagram is at revision 1.

## Read a diagram

`[Mnemic].[Diagrams]` holds one row per diagram ([system collections](system-collections.md#virtual-collections)):

```sql
FROM [Mnemic].[Diagrams] WHERE [Name] = 'Order flow' SELECT [Name], [Revision], [Fields], [Boxes];
```

Returns:

| Name | Revision | Fields | Boxes |
|---|---|---|---|
| 'Order flow' | 1 | 'Keys' | [([Collection]: '[Shop].[Orders]', [CollectionId]: 7, [MaterializedViewId]: '00000000-0000-0000-0000-000000000000', [X]: 40, [Y]: 60), ([Collection]: '[Shop].[Customers]', [CollectionId]: 6, [MaterializedViewId]: '00000000-0000-0000-0000-000000000000', [X]: 360, [Y]: -20)] |

A row holds `Id` (`GUID`), `Name`, `Revision` (`INT64`), `Fields` (`All`, `Keys` or `None`), `Boxes`, `CreatedAt` and `LastAlteredAt`. `Boxes` lists the boxes in their stored order. Each box holds `Collection`, the name its relation has now, and its position `X` and `Y` (`INT32`). It also holds the identity it is bound to: `CollectionId` (`INT32`) for a collection or `MaterializedViewId` (`GUID`) for a materialized view, with the other zero or empty.

Before the first `CREATE DIAGRAM`, the database holds no catalog of diagrams, and the read returns no rows with the same columns.

<a id="changing-a-diagram"></a>

## ALTER DIAGRAM

`ALTER DIAGRAM` replaces a diagram's boxes, changes what they show, or renames it.

```
ALTER DIAGRAM <name> ( [<relation> AT (<x>, <y>) [, ...]] )
  [WITH (FIELDS = { ALL | KEYS | NONE })]
  [EXPECTED REVISION { <n> | @<parameter> }]
ALTER DIAGRAM <name> WITH (FIELDS = { ALL | KEYS | NONE })
  [EXPECTED REVISION { <n> | @<parameter> }]
ALTER DIAGRAM <name> RENAME TO <new name>
  [EXPECTED REVISION { <n> | @<parameter> }]
```

```sql
ALTER DIAGRAM [Order flow] (
  [Shop].[Orders] AT (40, 80),
  [Shop].[Customers] AT (360, -20),
  [Shop].[Lines] AT (40, 300)
)
EXPECTED REVISION 1;

ALTER DIAGRAM [Order flow] WITH (FIELDS = ALL);

ALTER DIAGRAM [Order flow] RENAME TO [Orders] EXPECTED REVISION 3;
```

Each change raises the revision by one:

```sql
FROM [Mnemic].[Diagrams] WHERE [Name] = 'Orders' SELECT [Name], [Revision], [Fields];
```

Returns:

| Name | Revision | Fields |
|---|---|---|
| 'Orders' | 4 | 'All' |

A change made against a revision the diagram has left fails with [`REVISION_MISMATCH`](errors.md#revision_mismatch) and changes nothing:

```sql
-- fails with REVISION_MISMATCH
ALTER DIAGRAM [Orders] () EXPECTED REVISION 1;
```

### Rules

- A box list replaces the diagram's boxes, and `()` clears them. `WITH (FIELDS = …)` replaces what they show. A statement changes either or both, and one that names neither fails with [`SYNTAX_ERROR`](errors.md#syntax_error). The boxes are checked as `CREATE DIAGRAM` checks them.
- `RENAME TO` gives the diagram a name no other diagram holds, or fails with [`DUPLICATE_NAME`](errors.md#duplicate_name). A name that differs from its own only in letter case respells it.
- A diagram keeps its `Id` and its `CreatedAt` through every change.
- `EXPECTED REVISION`, a non-negative literal or an `@parameter`, applies the change only while the diagram is at that revision. So a client that read the diagram at one revision cannot overwrite a change made since.
- Without `EXPECTED REVISION`, concurrent changes apply one after the other on the stored diagram. None is lost, and the revision rises by one for each.
- A parameter that holds no revision is refused as for [DML](dml.md#concurrency-control): with [`UNKNOWN_PARAMETER`](errors.md#unknown_parameter) when it is absent, and [`INVALID_VALUE`](errors.md#invalid_value) otherwise.

## DROP DIAGRAM

`DROP DIAGRAM` deletes a diagram.

```
DROP DIAGRAM <name>
```

```sql
DROP DIAGRAM [Scratch];
```

A name no diagram holds fails with [`UNKNOWN_OBJECT`](errors.md#unknown_object), as it does for `ALTER DIAGRAM`:

```sql
-- fails with UNKNOWN_OBJECT
DROP DIAGRAM [Scratch];
```

<a id="diagram-statements-stand-alone"></a>

## Rules

- **Each diagram statement commits on its own.** It fails with [`INVALID_TRANSACTION_STATE`](errors.md#invalid_transaction_state) inside an explicit transaction and inside a migration, as [`ANALYZE`](analyze.md) does, since neither could roll it back. A diagram is no schema change: it records no [migration history](migrations.md), `SCRIPT MIGRATION` never replays it, and the schema level stays as it is.
- **Boxes follow their relations.** A box is bound to its relation's identity, never its name. Renaming a collection, a materialized view or a namespace moves no box and changes no revision. The diagram reads the new name at once in the renaming [migration](migrations.md), and in every other session once that migration commits.
- **Dropping a relation removes its boxes.** `DROP COLLECTION` and `DROP MATERIALIZED VIEW` remove the dropped relation's boxes from every diagram in the dropping migration, and raise each changed diagram's revision. `ABORT MIGRATION` restores the boxes and the revisions with the relation.
- **A view's box stays on the view.** `REFRESH MATERIALIZED VIEW` and `ALTER MATERIALIZED VIEW` replace a view's rows, and its box goes on drawing the view.
- **Permissions.** The statements require the `DDL` permission, as view definitions do. Reading `[Mnemic].[Diagrams]` requires `READ` ([permissions](auth-admin.md)).

### Errors

| Code | When | Fix |
|---|---|---|
| [`SYNTAX_ERROR`](errors.md#syntax_error) | `ALTER DIAGRAM` names no box list, no `WITH (FIELDS = …)` and no `RENAME TO`: `Expected a box list, WITH (FIELDS = ...) or RENAME TO after ALTER DIAGRAM`. | Give the boxes, what they show, or a new name. |
| [`DUPLICATE_NAME`](errors.md#duplicate_name) | The name, or a `RENAME TO` name, belongs to another diagram, or a box list names a relation twice. | Pick another name, or remove the second box. |
| [`UNKNOWN_OBJECT`](errors.md#unknown_object) | `ALTER DIAGRAM` or `DROP DIAGRAM` names no diagram. | Check the name in `[Mnemic].[Diagrams]`. |
| [`REVISION_MISMATCH`](errors.md#revision_mismatch) | The diagram is at another revision than `EXPECTED REVISION` names. | Read the diagram again and reapply the change. |
| [`RESERVED_NAMESPACE`](errors.md#reserved_namespace) | A box names a `[Mnemic]` or `[Mnemic.*]` relation. | Draw your own collections only. |
| [`WRONG_OBJECT_TYPE`](errors.md#wrong_object_type) | A box names a plain view. | Draw the collections the view reads. |
| [`COLLECTION_NOT_FOUND`](errors.md#collection_not_found) | A box names no collection or materialized view. | Check the name in `[Mnemic].[Collections]`. |
| [`INVALID_VALUE`](errors.md#invalid_value) | A coordinate is outside `INT32` or a fraction, or an `EXPECTED REVISION` parameter holds no revision. | Use whole numbers in range. |
| [`UNKNOWN_PARAMETER`](errors.md#unknown_parameter) | `EXPECTED REVISION` names a parameter the statement was not given. | Pass the parameter with the statement. |
| [`LIMIT_EXCEEDED`](errors.md#limit_exceeded) | A box list holds more than 1,024 boxes. | Split the layout into several diagrams. |
| [`INVALID_TRANSACTION_STATE`](errors.md#invalid_transaction_state) | The statement runs inside an explicit transaction or a migration. | Run it on its own. |
| [`CATALOG_PUBLICATION_RETRY`](errors.md#catalog_publication_retry) | The statement ran while a migration committed, or while the first `CREATE DIAGRAM` created the catalog, and changed nothing. | Run it again. |

## Details

- The WAL, backups and point-in-time recovery carry diagrams as they carry rows.
- A statement that runs while a migration commits, or while the first `CREATE DIAGRAM` creates the catalog, can be asked to yield with the transient [`CATALOG_PUBLICATION_RETRY`](errors.md#catalog_publication_retry). It changed nothing, and running it again applies it.
- When two statements meet a transient conflict in the catalog, such as two first `CREATE DIAGRAM` statements building it, each runs that work again itself. It tries up to eight times, with a jittered pause, and each retry counts in the server-side retry totals of [`[Mnemic].[Metrics]`](system-collections.md#virtual-collections).
- A box can name a relation while another session's migration is dropping it. Once that migration commits, the diagram leaves the box out. The identity a box is bound to is never reused, so a box never draws another relation.

## Common mistakes

<a id="pitfall-a-diagram-statement-inside-a-migration"></a>

### A diagram statement inside a migration

A diagram statement inside `BEGIN MIGRATION` fails with [`INVALID_TRANSACTION_STATE`](errors.md#invalid_transaction_state), and the refusal ends the migration ([a failed statement ends the migration](migrations.md#a-failed-statement-ends-the-migration)):

```sql
-- fails with INVALID_TRANSACTION_STATE
BEGIN MIGRATION 1;
CREATE DIAGRAM [Inside] ();
```

Run the diagram statement on its own, before or after the migration.

<a id="pitfall-there-is-no-if-exists"></a>

### There is no `IF EXISTS`

`DROP DIAGRAM` of a name no diagram holds fails with [`UNKNOWN_OBJECT`](errors.md#unknown_object). A client that only needs the diagram gone treats `UNKNOWN_OBJECT` as done.

## See also

- [System collections](system-collections.md#virtual-collections) — `[Mnemic].[Diagrams]` and `[Mnemic].[Collections]`
- [Studio](../studio.md) — draws and edits the diagrams
- [Materialized views](materialized-views.md) — the other relation a box can draw
