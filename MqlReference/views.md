# Views

Name a read query once and query it like a collection, so every caller filters, joins and projects the same way.

## What it is

A view is a named read query stored in the database. A query that reads the view runs the view's query in its place, so the result is what that query would return. A view stores no rows, so what it returns is always current. Views are schema, so you create and change them inside a [migration](migrations.md).

This view lists the products in stock, and the query reads it as it would a collection:

```sql
BEGIN MIGRATION 1;
CREATE VIEW [Shop].[InStock] AS
FROM [Shop].[Products] WHERE [Stock] > 0 SELECT [Sku], [Name], [Price], [Stock];
COMMIT MIGRATION;

FROM [Shop].[InStock] WHERE [Price] < 2000 ORDER BY [Price] SELECT [Sku], [Name], [Price];
```

Returns:

| Sku | Name | Price |
|---|---|---|
| 'CMP-1102' | 'Ergonomic mouse' | 690 |
| 'CMP-1101' | 'Mechanical keyboard' | 1490 |

<a id="create--alter--drop--describe-view"></a>
<a id="syntax-create--alter--drop--describe-view"></a>

## CREATE VIEW

`CREATE VIEW` stores a read query under a name.

```
CREATE [OR REPLACE] VIEW <view> AS <query>
```

A view can read another view, and its query can join, group and use subqueries as any read query does:

```sql
BEGIN MIGRATION 2;
CREATE VIEW [Shop].[Bargains] AS
FROM [Shop].[InStock] WHERE [Price] < 1000;

CREATE VIEW [Shop].[OrderLines] AS
FROM [Shop].[Lines] [l] JOIN [Shop].[Products] [p] ON [l].[Sku] = [p].[Sku]
SELECT [l].[OrderId] AS [OrderId], [p].[Name] AS [Product], [l].[Quantity] AS [Quantity];
COMMIT MIGRATION;

FROM [Shop].[OrderLines] WHERE [OrderId] = '10000000-0000-4000-8000-000000000001'
ORDER BY [Product] SELECT [Product], [Quantity];
```

Returns:

| Product | Quantity |
|---|---|
| 'Aurora headphones' | 1 |
| 'Ergonomic mouse' | 2 |

`CREATE OR REPLACE VIEW` replaces the query of a view that exists, and creates the view when none does:

```sql
BEGIN MIGRATION 3;
CREATE OR REPLACE VIEW [Shop].[Bargains] AS
FROM [Shop].[InStock] WHERE [Price] < 800;
COMMIT MIGRATION;
```

### Rules

- The query is a read query: it starts with `FROM`, `WITH` or a set operation.
- The name is no collection's, view's or materialized view's ([`DUPLICATE_NAME`](errors.md#duplicate_name)), and is outside the `[Mnemic]` and `[Mnemic.*]` namespaces ([`RESERVED_NAMESPACE`](errors.md#reserved_namespace)). Use `CREATE OR REPLACE` to replace a view of that name.
- The query binds when you create the view: every field it names, anywhere in the query, must be one its sources declare. A mistake fails with [`UNKNOWN_FIELD`](errors.md#unknown_field) now, instead of blocking every later change to the view's sources.
- An array element path cannot stand where one value per row is read, such as a column, a grouping, ordering or window key, or an aggregate or function argument. It fails with [`FEATURE_NOT_SUPPORTED`](errors.md#feature_not_supported) ([element paths read no single value](queries.md#array-element-paths-read-no-single-value)).
- A view is created inside a migration ([`INVALID_TRANSACTION_STATE`](errors.md#invalid_transaction_state) outside one). Later statements of the migration read it at once, and other sessions read it once the migration commits ([Rules](#lifecycle-and-write-rules)).

## Query a view

Read a view wherever a query reads a collection: in `FROM`, in a `JOIN`, in `CROSS APPLY` and `OUTER APPLY`, in either branch of a set operation, and in a subquery. A subquery in the `WHERE` of an `UPDATE`, `REPLACE`, `DELETE` or `CANCEL VERSION` can read one too.

```sql
FROM [Shop].[Customers]
WHERE [Id] IN (FROM [Shop].[Orders] [o] JOIN [Shop].[OrderLines] [ol] ON [o].[Id] = [ol].[OrderId]
               WHERE [ol].[Product] = 'Mechanical keyboard' SELECT [o].[CustomerId])
ORDER BY [Id] SELECT [Name];
```

Returns:

| Name |
|---|
| 'Bruno Costa' |
| 'Chen Wei' |

A view is read-only: a write that targets it fails with [`VIEW_READ_ONLY`](errors.md#view_read_only), so write to the collection it reads instead.

```sql
-- fails with VIEW_READ_ONLY
UPDATE [Shop].[InStock] SET ([Stock]: 0) WHERE [Sku] = 'CMP-1102';
```

## DESCRIBE VIEW

`DESCRIBE VIEW` returns the fields a view's query produces, in the row shape [`DESCRIBE COLLECTION`](ddl.md#describe-collection) returns.

```
DESCRIBE VIEW <view>
```

```sql
DESCRIBE VIEW [Shop].[OrderLines];
```

The row's `Fields` holds one document per column of the view, with its name, type, nullability and reference:

| Field | Type | Nullable | References |
|---|---|---|---|
| `OrderId` | `GUID` | No | `[Shop].[Orders]` |
| `Product` | `STRING` | Yes | |
| `Quantity` | `INT32` | No | |

The database stores a view's query, not its columns, so `DESCRIBE VIEW` plans the query against its sources as they are now. A view has no key, so `PrimaryKey` is empty and no field is a key or auto-increment field, even when the query projects its source's key. `Fields` lists data columns only, never the `Meta` and `Envelope` fields a query adds, which a collection's row omits too.

## ALTER VIEW

`ALTER VIEW` replaces a view's query, or renames the view.

```
ALTER VIEW <view> AS <query>
ALTER VIEW <view> RENAME TO <new view>
```

```sql
BEGIN MIGRATION 4;
ALTER VIEW [Shop].[InStock] AS
FROM [Shop].[Products] WHERE [Stock] >= 10 SELECT [Sku], [Name], [Price], [Stock];
ALTER VIEW [Shop].[Bargains] RENAME TO [Shop].[Deals];
COMMIT MIGRATION;

FROM [Mnemic].[Views] ORDER BY [Name] SELECT [Name], [BodyText];
```

Returns:

| Name | BodyText |
|---|---|
| '[Shop].[Deals]' | 'FROM [Shop].[InStock] WHERE [Price] < 800' |
| '[Shop].[InStock]' | 'FROM [Shop].[Products] WHERE [Stock] >= 10 SELECT [Sku], [Name], [Price], [Stock]' |
| '[Shop].[OrderLines]' | 'FROM [Shop].[Lines] [l] JOIN [Shop].[Products] [p] ON [l].[Sku] = [p].[Sku] SELECT [l].[OrderId] AS [OrderId], [p].[Name] AS [Product], [l].[Quantity] AS [Quantity]' |

### Rules

- `ALTER VIEW ... AS` binds the new query as `CREATE VIEW` does, against the other definitions in effect before the change.
- `RENAME TO` takes the complete new name, as `ALTER COLLECTION ... RENAME TO` does. Another namespace moves the view there, and that namespace needs no separate creation.
- A renamed view keeps its ID, query and creation time. The views, materialized views and trigger bodies that read it follow it to the new name without being rewritten.
- The old name stops resolving at once, and is free for another collection or view, even later in the same migration.
- Renaming a view to its own name changes nothing. A change of letter case only updates the stored spelling.

## DROP VIEW

`DROP VIEW` deletes a view.

```
DROP VIEW <view> [CASCADE]
```

A view that another view reads cannot be dropped alone. It fails with [`DEPENDENT_OBJECTS_EXIST`](errors.md#dependent_objects_exist), naming the views that read it:

```sql
-- fails with DEPENDENT_OBJECTS_EXIST
BEGIN MIGRATION 5;
DROP VIEW [Shop].[InStock];
```

`CASCADE` drops the view and every view that reads it, directly or through other views:

```sql
BEGIN MIGRATION 5;
DROP VIEW [Shop].[InStock] CASCADE;
COMMIT MIGRATION;

FROM [Mnemic].[Views] ORDER BY [Name] SELECT [Name];
```

Returns:

| Name |
|---|
| '[Shop].[OrderLines]' |

<a id="lifecycle-and-write-rules"></a>

## Rules

- **Views are read-only.** `INSERT`, `UPDATE`, `REPLACE`, `DELETE`, `SEAL`, `UNSEAL` and `CANCEL VERSION` refuse a view with [`VIEW_READ_ONLY`](errors.md#view_read_only). Write to the underlying collection, or use a [materialized view](materialized-views.md) when the query's result itself must be stored.
- **View statements run in a migration.** `CREATE`, `ALTER` and `DROP VIEW` are schema changes. Later statements of the same migration read the changes at once: in queries, in DML subqueries, in `DESCRIBE VIEW` and when a `MANUAL` materialized view is seeded. Other sessions read the committed definitions until `COMMIT MIGRATION`, and `ABORT MIGRATION` restores them.
- **A dropped object cannot leave a view behind.** `DROP COLLECTION` and `DROP VIEW` refuse an object that a view reads, directly or through other views, with [`DEPENDENT_OBJECTS_EXIST`](errors.md#dependent_objects_exist), and name that view. They also refuse a view that a trigger body reads, naming the trigger. Drop a chain of views from the outside in, in one migration, or drop it with `CASCADE`.
- **A schema change must leave every view able to bind.** `ALTER COLLECTION` succeeds only while every view that reads the collection still binds against the schema the migration produces. A change that removes a field a view reads fails with [`UNKNOWN_FIELD`](errors.md#unknown_field), and the migration ends. The message names the view and the field. The check covers join conditions, orderings, aggregate filters, windows and nested queries, without running the view. A view that selects `*` gains new fields by itself.
- **Renames keep views bound.** A view is bound to the identities of the collections and views it reads, never their names. Renaming a collection, a namespace or a view moves every view that reads it along, and an old name that another object takes later never redirects a view.

### Errors

| Code | When | Fix |
|---|---|---|
| [`VIEW_READ_ONLY`](errors.md#view_read_only) | A write targets a view. | Write to the collection the view reads. |
| [`DUPLICATE_NAME`](errors.md#duplicate_name) | `CREATE VIEW` or `RENAME TO` names a collection, a view or a materialized view that exists. | Pick another name, or use `CREATE OR REPLACE VIEW` for a view. |
| [`UNKNOWN_FIELD`](errors.md#unknown_field) | The query names a field its sources do not declare, or a schema change would remove one a view reads. | Fix the query, or change the view in the same migration first. |
| [`FEATURE_NOT_SUPPORTED`](errors.md#feature_not_supported) | The query reads an array element path where one value per row is read. | Read the array whole, or test its elements in a predicate. |
| [`SYNTAX_ERROR`](errors.md#syntax_error) | The query is not a read query: `CREATE VIEW [Shop].[V] AS DELETE FROM [Shop].[Orders]` reports `CREATE VIEW body must be a read query (FROM, WITH or a set operation), not DELETE.` | Write a query that starts with `FROM`, `WITH` or a set operation. |
| [`UNKNOWN_OBJECT`](errors.md#unknown_object) | `ALTER VIEW` or `DROP VIEW` names no view. | Check the name in `[Mnemic].[Views]`, or use `CREATE VIEW`. |
| [`DEPENDENT_OBJECTS_EXIST`](errors.md#dependent_objects_exist) | A view, a materialized view or a trigger reads the view or collection being dropped. | Drop the dependents first, or use `DROP VIEW ... CASCADE`. |
| [`INVALID_DEFINITION`](errors.md#invalid_definition) | Views read each other in a cycle. | Break the cycle. |
| [`CASCADE_PLAN_STALE`](errors.md#cascade_plan_stale) | A view that `DROP VIEW ... CASCADE` drops changed while it ran. Nothing was dropped. | Run the statement again. |
| [`RESERVED_NAMESPACE`](errors.md#reserved_namespace) | The name is in `[Mnemic]` or `[Mnemic.*]`. | Use a namespace of your own. |
| [`RESERVED_NAME`](errors.md#reserved_name) | The name holds a segment materialized views reserve (`__refresh_`, `__alter_`, `__retired_`). | Pick another name. |
| [`INVALID_TRANSACTION_STATE`](errors.md#invalid_transaction_state) | A view statement runs outside a migration. | Wrap it in `BEGIN MIGRATION` and `COMMIT MIGRATION`. |
| [`MIGRATION_CONFLICT`](errors.md#migration_conflict) | At commit, a collection or view that a view reads was changed outside the migration after the migration checked the view. The migration rolls back. | Run the migration again. |
| [`DDL_CATALOG_BODY_INVALID`](errors.md#engine-faults), [`DDL_CATALOG_DUPLICATE_NAME`](errors.md#engine-faults) | A stored view is no read query, or two stored views share a name ([the catalog](#the-catalog)). | Restore the database from a trusted backup. |

## Details

### How a query reads a view

A query that reads a view runs as if the view's query were a [common table expression](cte.md). The query `FROM [Shop].[OrderLines] WHERE [Quantity] > 1 SELECT [Product], [Quantity]` runs as this one does:

```sql
WITH [OrderLines] AS (
    FROM [Shop].[Lines] [l] JOIN [Shop].[Products] [p] ON [l].[Sku] = [p].[Sku]
    SELECT [l].[OrderId] AS [OrderId], [p].[Name] AS [Product], [l].[Quantity] AS [Quantity]
)
FROM [OrderLines] WHERE [Quantity] > 1 SELECT [Product], [Quantity];
```

Returns:

| Product | Quantity |
|---|---|
| 'Ergonomic mouse' | 2 |

A CTE name is unqualified, so the expansion uses a local name, while the view keeps its qualified name. Views that read views expand in turn, however long the chain: execution, `DESCRIBE VIEW` and [`EXPLAIN`](explain.md) follow it link by link. The views a chain expands do not count toward the 9,362 definitions a `WITH` list accepts. A cycle of views is refused when a query reads it, with [`INVALID_DEFINITION`](errors.md#invalid_definition).

`EXPLAIN` and `EXPLAIN ANALYZE` show the plan of the expanded query. Inside a migration they expand the views as the migration has changed them. Every branch of a set operation, and every scalar subquery, reads the same version of each view.

### The catalog

`[Mnemic].[Views]` holds one row per view:

| Field | Type | Notes |
|---|---|---|
| `Id` | `GUID` | The view's identity, made at `CREATE VIEW`. |
| `Name` | `STRING` | The view's name, unique regardless of letter case. |
| `NamespaceId` | `GUID` | The identity of the view's namespace, which stays the same when the namespace is renamed. |
| `BodyText` | `STRING` | The query, in canonical text with the current names of the objects it reads, not the text as written. |
| `CreatedAt` | `DATETIME` | When the view was created. |
| `LastAlteredAt` | `DATETIME` | When the view was last created, altered or renamed. |

Definitions survive a restart. A stored query that is no read query fails with [`DDL_CATALOG_BODY_INVALID`](errors.md#engine-faults), and two stored views of one name with [`DDL_CATALOG_DUPLICATE_NAME`](errors.md#engine-faults), when the views are first read after the database opens. Mnemic disables no definition and picks neither of two duplicates.

### Materialized views that read a view

An `INCREMENTAL` [materialized view](materialized-views.md#plain-views-as-maintained-sources) can read a view, also through other views, and is kept current from the collections underneath. `ALTER VIEW` and `CREATE OR REPLACE VIEW` rebuild the materialized views that read the view in the same migration, and a `MANUAL` one keeps its rows until it is refreshed. A rename rebuilds nothing. `DROP VIEW`, also with `CASCADE`, refuses a view that a materialized view reads with [`DEPENDENT_OBJECTS_EXIST`](errors.md#dependent_objects_exist), so drop or change the materialized view first.

### Views and CTEs

Both name a query:

| | View | CTE |
|---|---|---|
| Statement | `CREATE VIEW` | `WITH [name] AS (...)` |
| Scope | Every query of the database | One query |
| Lifetime | Until dropped, across restarts | One statement |

Use a view when many queries or callers share one query. Use a [CTE](cte.md) when the named query belongs to one statement.

## Common mistakes

<a id="pitfall-views-are-read-only"></a>

### Writing to a view

Every write to a view fails with [`VIEW_READ_ONLY`](errors.md#view_read_only), including `SEAL`, `UNSEAL` and `CANCEL VERSION`. Write to the collection the view reads. When the stored result matters, use a [materialized view](materialized-views.md).

<a id="pitfall-view-names-cannot-collide-with-collections"></a>

### Giving a view a collection's name

A view cannot take the name of a collection, since a query could not tell which of the two it reads:

```sql
-- fails with DUPLICATE_NAME
BEGIN MIGRATION 6;
CREATE VIEW [Shop].[Orders] AS FROM [Shop].[Lines];
```

<a id="pitfall-referencing-views-restrict-relation-ddl-unless-cascade-is-explicit"></a>
<a id="pitfall-drop-view-restricts-by-default-and-cascade-removes-an-acyclic-closure"></a>

### Dropping what a view reads

`DROP COLLECTION` and `DROP VIEW` refuse an object that a view reads with [`DEPENDENT_OBJECTS_EXIST`](errors.md#dependent_objects_exist), and name the view:

```sql
-- fails with DEPENDENT_OBJECTS_EXIST
BEGIN MIGRATION 6;
DROP COLLECTION [Shop].[Lines];
```

Drop or change the view earlier in the same migration, or drop a chain of views with `DROP VIEW ... CASCADE`. `CASCADE` checks the whole chain first: it refuses a cycle with [`INVALID_DEFINITION`](errors.md#invalid_definition) and changes nothing, and otherwise drops the views that read the target, the most distant first. `CASCADE` on a collection or namespace rename drops no view, since a rename keeps every view bound.

### Removing a field a view reads

`ALTER COLLECTION ... DROP FIELD` of a field that a view reads fails with [`UNKNOWN_FIELD`](errors.md#unknown_field) and ends the migration. The message names the view and the field, starting `ALTER COLLECTION invalidates view '[Shop].[OrderLines]'`:

```sql
-- fails with UNKNOWN_FIELD
BEGIN MIGRATION 6;
ALTER COLLECTION [Shop].[Lines] DROP FIELD [Quantity];
```

Change the view earlier in the same migration so it stops reading the field, then drop the field.

## See also

- [Materialized views](materialized-views.md) — store a query's result and keep it current
- [WITH queries](cte.md) — name a query inside one statement
- [Migrations](migrations.md) — where view statements run
- [System collections](system-collections.md) — `[Mnemic].[Views]` and the other catalogs
