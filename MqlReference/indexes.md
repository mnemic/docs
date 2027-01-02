# Indexes

Make the queries that filter, sort or join on a field fast by indexing it, and keep a field's values unique.

Every collection has an index on its primary key, named `pk`, and a [temporal](temporal.md) collection also has its `temporal` and `revision` indexes. Add a secondary index for each field your queries filter, sort or join on, and check with [`EXPLAIN`](explain.md) which index a query uses. Indexes for nearest-neighbour search are [vector indexes](vectors.md), with a statement of their own.

The examples run on the [sample database](sample-database.md), whose `[Shop].[Orders]` has an index on `[PlacedAt]`. This page's examples also need:

```sql
BEGIN MIGRATION 1;
CREATE COLLECTION [Shop].[Carts] WITH SCHEMA (
  [Id] GUID PRIMARY KEY SEQUENTIAL,
  [CustomerId] INT32 NOT NULL REFERENCES [Shop].[Customers],
  [UpdatedAt] DATETIME NOT NULL DEFAULT NOW,
  [ExpiresAt] DATETIME NULLABLE
);
COMMIT MIGRATION;

INSERT INTO [Shop].[Carts] (([CustomerId]: 1), ([CustomerId]: 2));
```

<a id="syntax-create-index"></a>

## CREATE INDEX

`CREATE INDEX` builds an index on one or more fields of a collection.

```
CREATE [UNIQUE] INDEX ON <collection> (<field> [, ...])
  [INCLUDE (<field> [, ...])]
  [WHERE <condition>]
  [WITH TTL '<duration>' | WITH EXPIRY]
  [WITH (ONLINE = { ON | OFF })]
```

An index on the country lets a query by country seek it instead of reading every customer:

```sql
BEGIN MIGRATION 2;
CREATE INDEX ON [Shop].[Customers] ([Country]);
COMMIT MIGRATION;

EXPLAIN FROM [Shop].[Customers] WHERE [Country] = 'SE' SELECT [Name];
```

Returns:

| Operation | Strategy | Index | Direction | EarlyExit | FilterCount | Notes | EstimatedRows | Collection |
|---|---|---|---|---|---|---|---|---|
| 'Select' | 'SecondaryEquality' | 'Country' | 'None' | FALSE | 1 | NULL | NULL | '[Shop].[Customers]' |

An `IN` list on the field seeks once for each distinct value:

```sql
EXPLAIN FROM [Shop].[Customers] WHERE [Country] IN ('SE', 'PT') SELECT [Name];
```

Returns:

| Operation | Strategy | Index | Direction | EarlyExit | FilterCount | Notes | EstimatedRows | Collection |
|---|---|---|---|---|---|---|---|---|
| 'Select' | 'SecondaryInList' | 'Country' | 'None' | FALSE | 1 | 'Union of 2 exact index seek(s), one per distinct IN member, with full predicate recheck.' | NULL | '[Shop].[Customers]' |

### Clauses

| Clause | Meaning | Default |
|---|---|---|
| `UNIQUE` | Refuses two rows with equal keys ([unique indexes](#unique-indexes)). | Not unique |
| `(<field> [, ...])` | The key: one field, or several for a [compound index](#compound-index-matching-rules). A field is a path such as `[Dimensions].[Width]`, or the elements of an array such as `[Tags][]` ([array-element indexes](#array-element-gin-indexes)). | Required |
| `INCLUDE (<field> [, ...])` | Fields stored in the index beside the key, so a query can read them from the index ([covering indexes](#covering-indexes)). | None |
| `WHERE <condition>` | Indexes only the rows the condition holds for ([partial indexes](#partial--filtered-indexes)). | Every row |
| `WITH TTL '<duration>'`, `WITH EXPIRY` | Deletes each row once its key's timestamp is that old, or reached ([expiry indexes](#expiry-indexes)). | No expiry |
| `WITH (ONLINE = ON)` | Builds the index while writes go on, outside a migration ([online builds](#online-index-build--with-online--on)). | `OFF` |

`INCLUDE` and `WHERE` come before the `WITH` options. The expiry option and the online option can stand in either order, each at most once.

<a id="create-index-rejects"></a>

### Rules

- An index built offline, the default, is a schema change and runs inside a migration. An online build runs outside any migration. Either one in the other place fails with [`INVALID_TRANSACTION_STATE`](errors.md#invalid_transaction_state).
- Every key and `INCLUDE` field is a stored field the collection declares, of a scalar type:
  - A whole `OBJECT` or `ARRAY` fails with [`TYPE_MISMATCH`](errors.md#type_mismatch). Index a scalar field inside it, such as `[Dimensions].[Width]`, or the elements of an array, such as `[Tags][]`.
  - A path into an array's elements is accepted only in the [array-element forms](#array-element-gin-indexes). Elsewhere, such as in `INCLUDE`, it fails with [`FEATURE_NOT_SUPPORTED`](errors.md#feature_not_supported).
  - A field of a subtype's own extension fails with [`FEATURE_NOT_SUPPORTED`](errors.md#feature_not_supported), while a base field inside a polymorphic `OBJECT` is accepted.
  - A virtual computed field fails with [`FEATURE_NOT_SUPPORTED`](errors.md#feature_not_supported), since it has no stored value, while a stored computed field is accepted.
- A key names each field once. A field list that another index of the collection has, with or without `UNIQUE`, fails with [`DUPLICATE_NAME`](errors.md#duplicate_name): drop that index first to build it again.
- A key or `INCLUDE` list holds at most 1,024 fields, the widest a schema can be. A longer list fails with [`LIMIT_EXCEEDED`](errors.md#limit_exceeded).
- Commas separate fields only outside brackets. `[Last, First]` is one field, so `([A,B], [C])` and `([A], [B,C])` are two different indexes.
- A `PINNED REFERENCES` field is indexed by the identifier it refers to, so rows pinned to different revisions of one document share a key. An index that includes such a field returns the whole stored pin.

<a id="pitfall-drop-field-is-rejected-while-a-partial-indexs-filter-references-the-field"></a>

- **A partial index's filter keeps its fields.** `ALTER COLLECTION ... DROP FIELD` fails with [`DEPENDENT_OBJECTS_EXIST`](errors.md#dependent_objects_exist) while a partial index's `WHERE` reads the field, even when the index is keyed on another field ([example](#filters-and-field-changes)). Drop the index first, or build it again with a filter that does not read the field. The same rule holds when `ALTER TYPE` removes a field from a collection's named type.
- **Keys and payloads go with their fields.** Dropping a field drops every index keyed on it or including it, unique indexes too. To keep an index whose only dependency is an included field, run `ALTER INDEX ... DROP INCLUDE` first. `ABORT MIGRATION` restores every dropped index.
- **Renames follow.** `RENAME FIELD` renames the field in every key, `INCLUDE` list and partial filter, so the index goes on working.

### Errors

| Code | When | Fix |
|---|---|---|
| [`UNKNOWN_FIELD`](errors.md#unknown_field) | A key or `INCLUDE` field is not one the collection declares. | Check the field's name and path. |
| [`TYPE_MISMATCH`](errors.md#type_mismatch) | A key is a whole `OBJECT` or `ARRAY`, or a filter's `STARTSWITH`, `CONTAINS` or `LIKE` reads a field that is not a `STRING`. | Index a scalar field inside it, or the array's elements with `[Field][]`. |
| [`FEATURE_NOT_SUPPORTED`](errors.md#feature_not_supported) | A key or `INCLUDE` field is a virtual computed field, a subtype's own field or an array path outside the array-element forms, or a filter uses `MATCH` or an array path. | Index stored scalar fields, and write the filter in the [`WHERE` grammar](#partial-index-where-grammar). |
| [`DUPLICATE_NAME`](errors.md#duplicate_name) | The collection has an index on the same field list. | Change the existing index with `ALTER INDEX`, or drop it first. |
| [`UNIQUE_VIOLATION`](errors.md#unique_violation) | A unique index finds two rows with one key, when it is built or when a write adds one. | Remove the duplicates, or index another field. |
| [`INVALID_DEFINITION`](errors.md#invalid_definition) | The `WHERE` filter reads `NOW` or a parameter, or an expiry key is not one stored `DATETIME` field. | Write the filter with literals ([partial indexes](#partial-index-where-grammar)), and expire rows by one `DATETIME` field. |
| [`INVALID_VALUE`](errors.md#invalid_value) | An expiry lifetime is negative, in months or years, or not a number and a unit. | Give the lifetime in `ticks`, `ms`, `s`, `m`, `h` or `d` ([expiry indexes](#expiry-indexes)). |
| [`LIMIT_EXCEEDED`](errors.md#limit_exceeded) | A key or `INCLUDE` list holds more than 1,024 fields, or a filter nests deeper than 64 levels or its text passes 4,096 bytes ([`WHERE` grammar](#partial-index-where-grammar)). | Index fewer fields, or write a shorter filter. |
| [`INVALID_TRANSACTION_STATE`](errors.md#invalid_transaction_state) | An offline build runs outside a migration, or an online build inside one. | Wrap an offline build in a migration, and run an online one on its own. |
| [`DEPENDENT_OBJECTS_EXIST`](errors.md#dependent_objects_exist) | A field change would remove a field a partial index's filter reads. | Drop the index first. |
| [`STRUCTURAL_WRITE_UNAVAILABLE`](errors.md#structural_write_unavailable), [`CATALOG_PUBLICATION_RETRY`](errors.md#catalog_publication_retry) | Another session wrote to the collection while a migration changed its indexes. | Run the write again once the migration has ended. |
| [`LOCK_TIMEOUT`](errors.md#lock_timeout) | An online build, or a write of a unique key, waited for another transaction for 30 seconds, the engine's lock timeout. | Run the statement again. |
| [`DEADLOCK`](errors.md#deadlock) | Two explicit transactions each waited for the other's removal of a unique key. | Run the transaction that failed again. |
| [`ONLINE_BUILD_CAPACITY_EXCEEDED`](errors.md#online_build_capacity_exceeded) | An online build tracked more changed rows than the engine's streaming-state budget holds. | Write less during the build, or build offline ([online builds](#online-index-build--with-online--on)). |
| [`COVERED_STATE_LIMIT`](errors.md#covered_state_limit) | A covered range read gathered more candidates than the engine's streaming-state budget holds. | Narrow the range ([covering indexes](#covering-indexes)). |
| [`COVERED_KEY_CORRUPT`](errors.md#engine-faults), [`COVERED_COMPOUND_KEY_CORRUPT`](errors.md#engine-faults), [`COMPOUND_KEY_CORRUPT`](errors.md#engine-faults), [`ARRAY_KEY_CORRUPT`](errors.md#engine-faults) | A read met an index key the engine cannot read. The index is recorded in [`[Mnemic].[Health]`](health.md), and ordinary statements stop. | Rebuild the index, or restore a verified backup. |
| [`INDEX_ROW_PREDICATE_MISMATCH`](errors.md#engine-faults), [`INDEX_POINTER_INVALID`](errors.md#engine-faults) | A row disagrees with its index entry, or an entry names no row. | Restore or rebuild from a known-good source. |
| [`ARRAY_INDEX_FORMAT_UNSUPPORTED`](errors.md#engine-faults) | The database holds an array-element index in a key format the engine does not read, so it does not open. | Build the database again in the current format. |

### Details

<a id="offline-index-statements-hold-writes"></a><a id="indexes-out-of-use"></a>

- An offline index statement waits for the transactions that have already written the collection, which go on writing it until they end, and fails with [`LOCK_TIMEOUT`](errors.md#lock_timeout) when they take longer than the engine's lock timeout. It holds other sessions' writes to the collection until its migration commits or aborts. A held write then fails with the transient [`CATALOG_PUBLICATION_RETRY`](errors.md#catalog_publication_retry) or [`STRUCTURAL_WRITE_UNAVAILABLE`](errors.md#structural_write_unavailable), so run it again. It also fails with [`STRUCTURAL_WRITE_UNAVAILABLE`](errors.md#structural_write_unavailable) once it has waited 30 seconds, the engine's lock timeout ([limits and background work](../configuration.md#limits-and-background-work)). Reads go on. Build a large index [online](#online-index-build--with-online--on) to let writes go on.
- When the database opens, every index is checked against its collection's schema. An index that does not fit it, because the catalog was changed outside MQL, is taken out of use: writes stop updating it, and queries read the collection instead. [`[Mnemic].[IndexesOutOfUse]`](system-collections.md#mnemicindexesoutofuse) lists it with what to do. `CREATE INDEX` on the same fields replaces it, `DROP INDEX` removes it, and `ALTER INDEX` builds it from the rows with the `INCLUDE` fields it then has. An index whose `WHERE` filter does not fit needs the first two, since `ALTER INDEX` keeps the filter.
- An array-element index of a key format the engine does not read refuses the database's open with [`ARRAY_INDEX_FORMAT_UNSUPPORTED`](errors.md#engine-faults), keeping its constraints. Build the database again in the current format.

<a id="pitfall-index-pointers-never-override-where-truth"></a>

- An index only proposes rows. The engine checks every row it reads through one against the query's whole predicate, and a covering read checks the stored row too. A row that disagrees with its index fails the query with [`INDEX_ROW_PREDICATE_MISMATCH`](errors.md#engine-faults), and an entry that names no row with [`INDEX_POINTER_INVALID`](errors.md#engine-faults). Both take the index or collection out of use. Neither is an empty result to retry: restore or rebuild from a known-good source.

<a id="pitfall-rewrites-and-indexes-share-the-migrations-rows"></a>

#### Build an index after writes in the same migration

An offline `CREATE INDEX` or `ALTER INDEX` can follow writes and field changes on the same collection in one migration, and indexes the migration's own rows. Later statements of the migration use the new index at once, and `COMMIT MIGRATION` or `ABORT MIGRATION` settles everything together:

```sql
BEGIN MIGRATION 3;
INSERT INTO [Shop].[Reviews] ([Sku]: 'HOM-3002', [Stars]: 4);
ALTER COLLECTION [Shop].[Reviews] ADD FIELD [Helpful] INT32 DEFAULT 0;
UPDATE [Shop].[Reviews] SET ([Helpful]: 2) WHERE [Sku] = 'HOM-3002';
CREATE INDEX ON [Shop].[Reviews] ([Helpful]);
COMMIT MIGRATION;
```

Until the migration settles, other sessions' writes to the collection are held, as for [any offline index statement](#offline-index-statements-hold-writes). Their reads wait too, since the migration changes the collection's fields, and fail with [`LOCK_TIMEOUT`](errors.md#lock_timeout) after 30 seconds. No other session reads the migration's own rows.

<a id="compound-index-matching-rules"></a>

## Compound indexes

A compound index keys on several fields, in order. A query uses it when it constrains a leading run of those fields:

```sql
BEGIN MIGRATION 4;
CREATE INDEX ON [Shop].[Orders] ([CustomerId], [PlacedAt]);
COMMIT MIGRATION;

EXPLAIN FROM [Shop].[Orders]
WHERE [CustomerId] = 1 AND [PlacedAt] > '2026-03-10T00:00:00Z'
SELECT [Id];
```

Returns:

| Operation | Strategy | Index | Direction | EarlyExit | FilterCount | Notes | EstimatedRows | Collection |
|---|---|---|---|---|---|---|---|---|
| 'Select' | 'CompoundRange' | 'CustomerId, PlacedAt' | 'None' | FALSE | 2 | 'Prefix match on 1 of 2 index fields.' | NULL | '[Shop].[Orders]' |

- Equality on every field, such as `WHERE [A] = x AND [B] = y` on `([A], [B])`, is one seek: `CompoundEquality`.
- Equality on leading fields, such as `WHERE [A] = x`, scans that prefix: `CompoundRange`.
- Equality on leading fields and a range on the next, such as `WHERE [A] = x AND [B] > y`, scans the range within the prefix: `CompoundRange`.
- The order of the predicates in `WHERE` does not matter. Of several bounds on the range field, the tightest one applies.
- A row with a `NULL` or missing key field is not in the index. So a query that leaves a trailing field unconstrained can use the index only when that field, and every object above it, is `NOT NULL`.

<a id="syntax-compound-skip-scans"></a>

### Compound skip scans

A compound index can also serve a selective later field when earlier fields have no equality. For an index on `([Tenant], [Kind], [Score])`, both `WHERE [Score] = 277` and `WHERE [Tenant] = 1 AND [Score] = 277` can use `CompoundSkipScan`, which searches each distinct prefix in turn.

- The planner considers it after [`ANALYZE`](analyze.md), which tells it how many prefixes there are, and compares it with the other indexes and a full scan.
- Every field of the index must be non-null for the rows it returns: a field the query leaves unconstrained needs a `NOT NULL` path, or an explicit `IS NOT NULL`.
- `EXPLAIN` names the whole index, and its `Notes` give the estimated searches and the budget: the number of searches that together cost as much as reading the collection. A scan that would need more searches than its budget, or more memory for its candidates than the engine allows, reads the collection instead, before it returns a row.
- The candidates come in page order, so they satisfy no `ORDER BY`, and are read from the collection even when the index has `INCLUDE` fields.
- A malformed key the scan meets fails the query with [`COMPOUND_KEY_CORRUPT`](errors.md#engine-faults) before any row is returned. The index is recorded in [`[Mnemic].[Health]`](health.md), and ordinary statements stop.

## Covering indexes

`INCLUDE` stores more fields in the index, so a query that reads only the key and those fields reads them from the index:

```sql
BEGIN MIGRATION 5;
CREATE INDEX ON [Shop].[Lines] ([OrderId]) INCLUDE ([Sku], [Quantity]);
COMMIT MIGRATION;

EXPLAIN FROM [Shop].[Lines]
WHERE [OrderId] = '10000000-0000-4000-8000-000000000001'
SELECT [Sku], [Quantity];
```

Returns:

| Operation | Strategy | Index | Direction | EarlyExit | FilterCount | Notes | EstimatedRows | Collection |
|---|---|---|---|---|---|---|---|---|
| 'Select' | 'SecondaryEquality' | 'OrderId' | 'None' | FALSE | 1 | 'Covered (slot-validated).' | NULL | '[Shop].[Lines]' |

- A read is covered when every field it projects or filters on is in the key or the `INCLUDE` list, and its strategy is equality on a single-field key or a whole compound key. A range or an ordered scan on a single-field key qualifies too, for key types whose order the index keeps.
- `JOIN`, grouping and aggregates, `OR` groups, `Meta` fields, `AS OF` and `IN BETWEEN`, and equality on part of a compound key read the rows instead.
- Before it returns a row, the engine checks the index's key and every included value against the stored row. So `Covered (slot-validated).` means the row's values come from the index, not that the row was not read.
- A covered read returns the values as stored, never the form the index compares: `WHERE [Name] = 'BOB' SELECT [Name]` returns `Bob` as stored, whichever plan served it. That holds for letter case, a `DATETIME` offset, a `DECIMAL` scale and the sign of a floating-point zero.
- `[Mnemic].[Metrics]` counts covered reads in `CoveredIndexSeeks`, beside all index reads in `IndexSeeks`. A flat count against rising `IndexSeeks` means the reads project fields the index does not include.

A covered range read gathers its candidates before it returns rows, within the engine's streaming-state budget of 64 MiB ([limits and background work](../configuration.md#limits-and-background-work)). Past it, the read fails with [`COVERED_STATE_LIMIT`](errors.md#covered_state_limit), so narrow the range.

A malformed key in a covered read fails with [`COVERED_KEY_CORRUPT`](errors.md#engine-faults), or [`COVERED_COMPOUND_KEY_CORRUPT`](errors.md#engine-faults) for a compound key, records the index in [`[Mnemic].[Health]`](health.md), and stops ordinary statements. Rebuild the index, or restore a verified backup, before going on.

<a id="partial--filtered-indexes"></a>

## Partial indexes

`WHERE` indexes only the rows its filter holds for, which keeps an index on a sparse field small:

```sql
BEGIN MIGRATION 6;
CREATE INDEX ON [Shop].[Orders] ([DeliverOn]) WHERE [DeliverOn] != NULL;
COMMIT MIGRATION;

EXPLAIN FROM [Shop].[Orders] WHERE [DeliverOn] >= '2026-03-14' SELECT [Id];
```

Returns:

| Operation | Strategy | Index | Direction | EarlyExit | FilterCount | Notes | EstimatedRows | Collection |
|---|---|---|---|---|---|---|---|---|
| 'Select' | 'SecondaryRange' | 'DeliverOn' | 'None' | FALSE | 1 | 'PartialIndex: WHERE [DeliverOn] != NULL' | NULL | '[Shop].[Orders]' |

A query uses a partial index only when its own `WHERE` implies the index's filter, so the index holds every row the query can return. A query that does not imply it reads the collection, and so does a query with only an `ORDER BY` ([Common mistakes](#pitfall-an-order-by-alone-never-uses-a-partial-index)). `EXPLAIN` applies the same test, and names the filter in `Notes`.

| Index filter | Query predicates that imply it |
|---|---|
| `F = x` | `F = x` |
| `F > x` | `F = v` (v > x), `F > v` (v ≥ x), `F >= v` (v > x) |
| `F >= x` | `F = v` (v ≥ x), `F > v` (v ≥ x), `F >= v` (v ≥ x) |
| `F < x`, `F <= x` | The mirror of the two rows above |
| `F IN (S)` | `F = v` (v ∈ S), `F IN (T)` with T ⊆ S |
| `F != x` (x not `NULL`) | `F IS NULL`, equality or `IN` excluding x, the same inequality, `NOT IN` containing x, or a range or text pattern excluding x |
| `F NOT IN (S)` | Equality or `IN` disjoint from S, `NOT IN` with a superset of S, or a range or text pattern excluding every member. `IS NULL` only when S holds no `NULL`. |
| `F STARTSWITH p` | Equality or `IN` values, and longer prefixes, that start with p |
| `F CONTAINS p` | Equality or `IN` values, prefixes or required substrings that contain p |
| `F [NOT] LIKE p` | Equality or `IN` values that satisfy p, and contained prefixes, substrings or `LIKE` and `NOT LIKE` patterns, including `ESCAPE` |
| `F IS NULL` | `F IS NULL`, `F IN (NULL)` |
| `F IS NOT NULL`, `F NOT IN (NULL)` | `F IS NOT NULL`, and every predicate on F that rejects `NULL`: ranges, text predicates, equality or `IN` without `NULL`, `NOT IN` containing `NULL` |

- The last row is the strictness rule: a predicate that no `NULL` satisfies implies `IS NOT NULL`. `!=` and `NOT IN` are not such predicates, since in MQL `NULL != 'x'` and `NULL NOT IN (S)` are true, so they do not imply `IS NOT NULL`.
- So a filter `[State] != 20` includes rows whose `[State]` is `NULL` or missing, and a unique index with that filter constrains them too.
- Values compare by the field's type: `'10'` and `'10.0'` are one `FLOAT64` value, `'Open'` and `'OPEN'` one `STRING` value. On an `INT32`, `20.0` is 20, never text that sorts after `100`.
- A literal that does not convert to the field's type proves nothing, so the query reads the collection.
- Every branch of an `OR` in the query must imply the filter. An equality all branches share can drive the seek, with the whole `OR` checked on each row.
- `STARTSWITH`, `CONTAINS` and `LIKE` compare with the case folding of every `STRING` comparison. A `LIKE` query can imply a `STARTSWITH` or `CONTAINS` filter, and the reverse.
- The proof reads the declared literals, never the rows. A pattern longer than 1,024 UTF-8 bytes or 256 characters, where a run of `%` counts as one, proves nothing. Neither do two patterns too intricate to compare within the work the proof allows. The query then reads the collection: these limits choose a query's plan, never the rows an index holds.

<a id="partial-index-where-grammar"></a>

### WHERE grammar

- `NOT`, `AND`, `OR` and parentheses combine conditions, `NOT` binding tighter than `AND`, and `AND` tighter than `OR`.
- A filter nests `NOT` and parenthesized groups of `AND` and `OR` at most 64 levels deep. Its text, as `FilterText` shows it, is at most 4,096 UTF-8 bytes. Past either limit, `CREATE INDEX` fails with [`LIMIT_EXCEEDED`](errors.md#limit_exceeded).
- A comparison is `<field> <op> <literal>`, with `=`, `!=`, `<`, `<=`, `>` or `>=`, or `<field> [NOT] IN (<literal>, ...)`, or `<field> IS [NOT] NULL`.
- The range operators need a field whose type has an order: a number, a date or time, or text. The other comparisons work on every scalar type.
- `STARTSWITH`, `CONTAINS` and `[NOT] LIKE <pattern> [ESCAPE '<c>']` need a `STRING` field and a pattern that is not `NULL`, or fail with [`TYPE_MISMATCH`](errors.md#type_mismatch). They reject `NULL` fields, and `NOT LIKE` holds only for strings that are not `NULL`.
- The fields are stored scalar fields of the base schema: no array paths, composite fields, virtual computed fields or fields of a subtype's own extension. An array path fails with [`FEATURE_NOT_SUPPORTED`](errors.md#feature_not_supported).
- The right-hand sides are literals. A parameter and `NOW` fail with [`INVALID_DEFINITION`](errors.md#invalid_definition), since the filter is stored and evaluated again on every write ([Common mistakes](#pitfall-partial-index-predicates-must-be-pure-and-time-invariant)). A bare number follows the [exact `DECIMAL` literal rules](syntax.md#numbers).
- `MATCH` fails with [`FEATURE_NOT_SUPPORTED`](errors.md#feature_not_supported).

A row is in the index when its filter is `TRUE`. Equality is two-valued in MQL, so `NOT ([State] = 20)` and `NOT ([State] IN (20))` include rows whose `[State]` is `NULL`, as `[State] NOT IN (20)` does. An ordered comparison with `NULL` stays unknown under `NOT`, so `NOT ([State] > 20)` excludes them. `NOT IN (NULL, 'Closed')` holds for every present value but `Closed`, and without its `NULL` member also for `NULL` rows. An empty string is a value like any other, never `NULL`.

### Filters and field changes

A filter stays in step with the schema. `RENAME FIELD` renames the field in every filter, and fails with [`LIMIT_EXCEEDED`](errors.md#limit_exceeded) when the new name would take a filter's text past 4,096 bytes. Dropping a field a filter reads fails with [`DEPENDENT_OBJECTS_EXIST`](errors.md#dependent_objects_exist):

```sql
-- fails with DEPENDENT_OBJECTS_EXIST
BEGIN MIGRATION 7;
ALTER COLLECTION [Shop].[Orders] DROP FIELD [DeliverOn];
```

The refusal says `Cannot drop field 'DeliverOn' on collection '[Shop].[Orders]': partial index 'secondary_DeliverOn' references it in its WHERE filter.` Drop the index first, in the same migration.

## Unique indexes

`CREATE UNIQUE INDEX` refuses a row whose key another row holds with [`UNIQUE_VIOLATION`](errors.md#unique_violation):

```sql
BEGIN MIGRATION 7;
CREATE UNIQUE INDEX ON [Shop].[Customers] ([Email]);
COMMIT MIGRATION;
```

```sql
-- fails with UNIQUE_VIOLATION
INSERT INTO [Shop].[Customers] (
  [Id]: 4, [Name]: 'Dana Berg', [Email]: 'ada@example.com',
  [Country]: 'NO', [Since]: '2026-11-01'
);
```

The build checks the rows already there, and refuses duplicates with [`UNIQUE_VIOLATION`](errors.md#unique_violation) before the index exists. Customer 1 has two orders, so:

```sql
-- fails with UNIQUE_VIOLATION
BEGIN MIGRATION 8;
CREATE UNIQUE INDEX ON [Shop].[Orders] ([CustomerId]);
```

### Rules

- Rows whose key is `NULL` or missing are not in the index, so any number of them can exist.
- A compound unique index refuses only a whole repeated tuple: `(TenantId: 1, UserName: 'alice')` does not block `(TenantId: 2, UserName: 'alice')`.
- A partial unique index holds only among the rows its filter holds for.
- `UNIQUE` combines with `INCLUDE`, `WHERE` and the online build as an ordinary index does.
- A row that keeps its own key in an update never conflicts with itself, but does with any other row that holds the key.
- A unique array-element index keeps each element value to one document ([array-element indexes](#array-element-gin-indexes)).

### UNIQUE on a temporal collection

On a temporal collection a unique index holds at every instant of valid time, like SQL:2011 `UNIQUE (..., period WITHOUT OVERLAPS)`. Two different documents may not hold equal keys in versions whose half-open `[ValidFrom, ValidTo)` intervals overlap, and an open end overlaps every later start. The versions of one document never overlap one another, so they always share their keys.

| Statement | Outcome |
|---|---|
| `UPDATE` keeping the value, at `NOW` or `VALID FROM` a past instant | Accepted: the new version and the one it ends belong to one document. |
| `UPDATE` to a value another document holds over part of `[ValidFrom, end)` | [`UNIQUE_VIOLATION`](errors.md#unique_violation). A version dated in the past is checked over its whole interval, including history. |
| A value another document holds only before or after the new interval | Accepted. After `DELETE ... AT T`, the value is free from `VALID FROM T` on, and any earlier start fails with [`UNIQUE_VIOLATION`](errors.md#unique_violation). |
| A scheduled future version | Checked now, both ways: neither it nor a current version may overlap another document's version of the key. |
| `INSERT` on an existing primary key, a bounded version that splits one, `REPLACE` | Accepted for the document's own history, and checked against other documents over the written interval. |
| `CANCEL VERSION ... UPDATE PREVIOUS [SET (...)] VALID TO` widening the version before | [`UNIQUE_VIOLATION`](errors.md#unique_violation) when the widened interval overlaps another document's version of the key ([CANCEL VERSION](dml.md#cancel-version)). |

- A compound key applies the rule to its whole tuple, and a unique array index to each element.
- Building or rebuilding the index checks every retained version, and fails with [`UNIQUE_VIOLATION`](errors.md#unique_violation) only when two documents overlap. That covers `CREATE`, `ALTER INDEX ... INCLUDE`, `ALTER FIELD ... SET TYPE` and `SET PRIMARY KEY`.
- `SET TEMPORAL FALSE` keeps one current version per document, and `SET TEMPORAL TRUE` turns each document into one open version, so neither can add a duplicate.
- A read at one instant finds at most one row for a key, `AS OF` any time. A history read, `IN BETWEEN` or all versions, can return several versions with one key.

### Details

- An `UPDATE` or `REPLACE` that keeps a row's key moves the row's entry to its new version in one step, and checks nothing for it. A concurrent write of that key by another row fails with [`UNIQUE_VIOLATION`](errors.md#unique_violation) at once, without waiting for the update's outcome.
- A key that an uncommitted transaction writes is that transaction's until it ends, so another document's write of it fails with [`UNIQUE_VIOLATION`](errors.md#unique_violation) at once. On a temporal collection that holds over the uncommitted version's interval.
- A write that meets another transaction's pending removal of its key waits for that transaction. That covers a `DELETE`, an `UPDATE` or `REPLACE` that moves the value away, and a temporal write that ends the version holding it. The write succeeds when the removal commits, and fails with [`UNIQUE_VIOLATION`](errors.md#unique_violation) when it rolls back.
- That wait ends after 30 seconds, the engine's lock timeout, with [`LOCK_TIMEOUT`](errors.md#lock_timeout). Two explicit transactions that each wait for the other's removal end with [`DEADLOCK`](errors.md#deadlock) for one of them.

<a id="array-element-gin-indexes"></a>

## Array-element indexes

An index on `[Field][]` holds each element of an array, so a query that asks whether an array holds a value seeks the index:

```sql
BEGIN MIGRATION 8;
CREATE INDEX ON [Shop].[Products] ([Tags][]);
COMMIT MIGRATION;

FROM [Shop].[Products] WHERE [Tags][] = 'wireless' ORDER BY [Sku] SELECT [Sku], [Tags];
```

Returns:

| Sku | Tags |
|---|---|
| 'CMP-1102' | ['wireless', 'usb-c'] |
| 'ELE-2001' | ['wireless'] |

```sql
EXPLAIN FROM [Shop].[Products] WHERE [Tags][] IN ('usb-c', 'wireless') SELECT [Sku];
```

Returns:

| Operation | Strategy | Index | Direction | EarlyExit | FilterCount | Notes | EstimatedRows | Collection |
|---|---|---|---|---|---|---|---|---|
| 'Select' | 'ArrayMembership' | 'Tags[]' | 'None' | FALSE | 1 | 'Array-element inverted-index membership union (IN-list of values).' | NULL | '[Shop].[Products]' |

- **Forms.** `([Field][])` indexes the elements of a scalar array, and `([Items][].[Sku])` a stored scalar field of each element of an `ARRAY OBJECT`. Either array can sit inside objects, such as `([Profile].[Tags][])`, and arrays can nest, such as `([Matrix][][])` or `([Groups][].[Values][])`.
- **Entries.** A document adds one entry per distinct element value. An array that is `NULL`, missing or empty adds none, and a `NULL` element is distinct from a missing array.
- **Queries.** Equality, `IN` and ranges on `[Field][]` seek the index (`Strategy = ArrayMembership`), and so do `!=`, `NOT IN`, `= NULL`, `!= NULL` and the `ALL` quantifier, with the whole predicate checked on each row. Each matching document is returned once.
- **Separate comparisons are separate.** `[Vals][] > 5 AND [Vals][] < 10` can hold through two different elements. Use [`MATCH`](arrays.md) when the comparisons must hold for one element.
- **Values.** `STRING` elements compare without regard to letter case, as every `STRING` key does, and the empty string is an element like any other. A `BYTES` element is written in base64, and `''` is an empty byte sequence. A listed value the element type cannot read, such as `'banana'` for `ARRAY INT64`, makes the whole query read the collection.
- **References.** An array of foreign keys is indexable, and a pinned reference is indexed by its identifier, so a seek finds every document that pins it at any revision.
- **Subtypes.** A polymorphic element, or an array a subtype's extension owns, is indexable when every subtype that declares the path stores a scalar there. A subtype that omits the path adds no entry.

### Unique, partial and compound array indexes

`CREATE UNIQUE INDEX ON <collection> ([Tags][])` gives each element value to one document. A document may repeat its own values, but another document holding any of them fails with [`UNIQUE_VIOLATION`](errors.md#unique_violation). `NULL`, missing and empty arrays claim no value, while empty strings and byte sequences do. An array index cannot be an `ON CONFLICT` target, since different elements could name different documents, so naming one fails with [`FEATURE_NOT_SUPPORTED`](errors.md#feature_not_supported). An upsert on the primary key or on an ordinary unique index still checks the array index.

A `WHERE` filter on a non-array field limits which documents add their elements, and a query uses the index only when it implies the filter, as for any [partial index](#partial--filtered-indexes). This replaces the index with one for the products in stock:

```sql
BEGIN MIGRATION 9;
DROP INDEX ON [Shop].[Products] ([Tags][]);
CREATE INDEX ON [Shop].[Products] ([Tags][]) WHERE [Stock] > 0;
COMMIT MIGRATION;
```

A compound array index keys on several stored scalar fields and array paths, without multiplying the arrays together. A unique one conflicts only when every component shares a value. Array indexes take stored scalar `INCLUDE` fields, and an equality on one element can be covered when every projected field is included.

A key in an array index that the engine cannot read fails the query with [`ARRAY_KEY_CORRUPT`](errors.md#engine-faults), records the index in [`[Mnemic].[Health]`](health.md), and stops ordinary statements.

<a id="online-index-build--with-online--on"></a>

## Online builds

`WITH (ONLINE = ON)` builds an index while writes to the collection go on. Writes keep the new index current while a scan adds the rows that were there, and the finished index then takes effect at once:

```sql
CREATE INDEX ON [Shop].[Reviews] ([Stars]) WITH (ONLINE = ON);
```

- **An online build runs on its own.** It commits by itself, as PostgreSQL's `CREATE INDEX CONCURRENTLY` does. So it fails inside a migration with [`INVALID_TRANSACTION_STATE`](errors.md#invalid_transaction_state), and the refusal ends the migration ([Common mistakes](#pitfall-online-index-ddl-is-standalone--do-not-wrap-it-in-a-migration)).
- **It builds every kind of index:** single-field, compound, unique, partial, covering and array-element indexes, and `ALTER INDEX ... INCLUDE ... WITH (ONLINE = ON)`.
- **The result is the same as offline.** A unique online build fails on duplicates in the data. Writes during the build are checked against the index being built, so one can fail with [`UNIQUE_VIOLATION`](errors.md#unique_violation) before any query can use the index.
- **Writers can pause briefly** when the build starts and when it takes effect.
- **The build waits for open transactions.** Before it begins, it waits for every transaction that has written the collection, and lets other writes through meanwhile. Inside a transaction that has itself written the collection, the statement fails at once with [`INVALID_TRANSACTION_STATE`](errors.md#invalid_transaction_state): commit or roll back first. When its scan reaches rows that an open transaction is writing, or a unique key that an open transaction is removing, it waits for that transaction to end. After 30 seconds, the engine's lock timeout, the build fails with [`LOCK_TIMEOUT`](errors.md#lock_timeout) and can run again. Nothing of a build that failed is used or kept up to date, and its pages are free a few seconds after that transaction has ended. `[Mnemic].[IndexBuilds]` counts the waits in `OwnershipWaits` and their time in `OwnershipWaitMs` ([system collections](system-collections.md)).
- **The changes a build tracks are bounded** by the engine's streaming-state budget of 64 MiB, at about 256 bytes per changed row ([limits and background work](../configuration.md#limits-and-background-work)). Past it, the build and the write that crossed it fail with [`ONLINE_BUILD_CAPACITY_EXCEEDED`](errors.md#online_build_capacity_exceeded): write less during the build, or build offline.
- **On a temporal collection** the build checks each retained version against the versions already in the new index, and fails with [`UNIQUE_VIOLATION`](errors.md#unique_violation) when two documents overlap, as [above](#unique-on-a-temporal-collection).
- **Once it takes effect, the new index stands.** A failure in freeing the old index's pages after that does not undo it, so do not run the statement again: check [`[Mnemic].[Health]`](health.md) for the fault.
- **`CANCEL INDEX BUILD` ends a build** by the `BuildId` that `[Mnemic].[IndexBuilds]` shows, and its statement fails with [`CANCELLED`](errors.md#cancelled) ([CANCEL INDEX BUILD](cancellation.md#cancel-index-build)).
- An online build is slower than an offline one, which loads the index in bulk. The counter `mnemic.index.online_builds` counts the online builds that committed, and the server's `/metrics` shows it as `mnemic_index_online_builds_total` ([health and metrics](../operations.md#health-and-metrics)).

### Staged builds

A plugin that takes part in the database's commits may run an online build in steps. The statement then commits twice instead of once: a first commit once the build is registered with the collection's writers, and a last commit once the plugin lets the index take effect. The build runs beside the writes in between. Until that last commit the index is not used, and the statement waits for it. `[Mnemic].[StagedIndexBuilds]` holds one row per build in between ([system collections](system-collections.md#mnemicstagedindexbuilds)).

- **A build that fails is tried again** after a pause of one second, doubling to one minute. A duplicate key in a unique build drops the build at once, and any other failure that stays drops it at the third. The statement then fails with that failure.
- **A build waits for a transaction or a cursor that is in its way**, however long that stays open, and keeps the index it has built. It asks for the collection for up to 6 seconds at a time, never for longer than a quarter of a lock timeout, and then leaves it alone for ten times as long. `RefusedSince` in [`[Mnemic].[IndexBuildStates]`](system-collections.md#mnemicindexbuildstates) says since when it waits, and the server's log warns of it.
- **Writes are never refused for the build's bookkeeping.** Once its scan is done, the build waits as an index that writes keep current but no query uses, so the wait tracks no rows, however long it is. `[Mnemic].[IndexBuilds]` lists the build until then. Before that, writes past the 64 MiB bound fail the build's run, which runs again, instead of the write. An `ALTER INDEX ... INCLUDE` keeps tracking rows while it waits, and runs again when the writes pass the bound.
- **An index of a plugin's own kind**, such as a vector index, may be built in steps too, when its plugin has the database run the build. The rules here hold for it, except that its build does not hold the collection's definition: schema changes and other index builds go on beside it, and so do several such builds of one collection. `DROP COLLECTION`, and a refresh or change of a materialized view that would replace it, fail with [`INDEX_BUILD_IN_PROGRESS`](errors.md#index_build_in_progress) until the build ends, and so does the `COMMIT MIGRATION` of one that ran before the build began. When the index took effect in between, the commit fails with [`MIGRATION_CONFLICT`](errors.md#migration_conflict).
- **The plugin can drop the build** instead of letting it take effect. The statement then fails with the plugin's own error code.
- **After its first commit the build goes on without its statement.** A statement whose connection is lost, whose deadline passes or that `CANCEL QUERY` cancels fails with [`CANCELLED`](errors.md#cancelled), and its message names the build and says it goes on ([cancellation](cancellation.md#why-a-statement-was-cancelled)). Only `CANCEL INDEX BUILD` with the build's id ends it before it takes effect: the build is dropped by its last commit, and every statement waiting for it fails with `CANCELLED` ([CANCEL INDEX BUILD](cancellation.md#cancel-index-build)).
- **The build holds its collection's definition** from its first commit to its last. A schema change of the collection (`ALTER COLLECTION`, except `RENAME TO`), another index's `CREATE INDEX` or `ALTER INDEX`, a `DROP INDEX` and `DROP COLLECTION` fail at once with [`INDEX_BUILD_IN_PROGRESS`](errors.md#index_build_in_progress), naming the build, and hold up no read or write. Renaming the collection is allowed, and the build takes effect under the new name. The server's own rebuild of a quarantined index of the collection waits for a later open.
- **Running the same statement again joins the build** instead of starting another: it waits for the same outcome and gets it. So does any statement that would build the same index, with the same fields, `INCLUDE`, `WHERE`, `UNIQUE` and expiry, or the same `INCLUDE` change. Its own cancellation ends only its wait.
- **While the database is read-only, draining or fenced**, the build waits and nothing of it commits ([engine roles](health.md#read-only-draining-and-fenced-databases)). A statement waiting for it fails with the error a write gets then, such as [`ENGINE_READ_ONLY`](errors.md#engine_read_only), naming the build, which goes on once the database is writable again.
- **A restart keeps the build.** A build waiting to take effect when the database closes, or when the process stops, opens ready with the index it had. A build still scanning, or of a unique index, starts its scan again at the next open and includes the writes made since. The open continues every build `[Mnemic].[StagedIndexBuilds]` holds, and so does an open of a copy restored or installed from a snapshot taken in between. A database opened without such a plugin lets the build take effect at once.
- **Nothing leaks.** A build's index that no row of `[Mnemic].[StagedIndexBuilds]` holds, which only a defect or a damaged file leaves, is freed as the database opens. One the open cannot load is dropped, its build starts again, and [`RECLAIM ORPHAN PAGES`](maintenance.md#reclaim-orphan-pages) frees its pages.
- **A database without such a plugin** builds every online index in one commit, as above.

<a id="syntax-17-expiry-policies"></a>

## Expiry indexes

`WITH TTL` deletes each row once its key, a `DATETIME`, is a given age, and `WITH EXPIRY` once the key's own time arrives.

```
CREATE [UNIQUE] INDEX ON <collection> (<field>)
  [INCLUDE (<field> [, ...])]
  [WHERE <condition>]
  { WITH TTL '<duration>' | WITH EXPIRY }
  [WITH (ONLINE = { ON | OFF })]
```

These carts are deleted 30 days after their last update:

```sql
BEGIN MIGRATION 10;
CREATE INDEX ON [Shop].[Carts] ([UpdatedAt]) WITH TTL '30 DAYS';
COMMIT MIGRATION;

FROM [Mnemic].[Indexes] WHERE [CollectionName] = '[Shop].[Carts]' AND [IndexName] != 'pk'
SELECT [IndexName], [KeyFields], [ExpireAfterTicks];
```

Returns:

| IndexName | KeyFields | ExpireAfterTicks |
|---|---|---|
| 'secondary_UpdatedAt' | 'UpdatedAt' | 25920000000000 |

`ExpireAfterTicks` holds the lifetime in 100-nanosecond ticks, and is `NULL` on an index without expiry. `WITH EXPIRY`, a lifetime of zero, makes the key the deadline itself, and an online build can carry it:

```sql
CREATE INDEX ON [Shop].[Carts] ([ExpiresAt]) WITH EXPIRY WITH (ONLINE = ON);
```

- **The key** is one stored scalar `DATETIME` field, also a stored computed one. A compound key, a virtual field and an array element cannot expire rows, and a compound key or a key of another type fails with [`INVALID_DEFINITION`](errors.md#invalid_definition). `INCLUDE`, `WHERE` and `UNIQUE` keep their meaning.
- **A lifetime** is a non-negative decimal number and a unit: `ticks`, `ms`, `s`, `m`, `h` or `d`, or the English word for one, singular or plural. `m` is minutes, never months. Units ignore letter case and may follow the number with or without spaces, so `'30d'`, `'30 days'` and `'30 DAYS'` are one lifetime.
- The lifetime fits signed 64-bit ticks exactly, without rounding, and its text is at most 128 characters. Months, years, negative values and fractions of a tick fail with [`INVALID_VALUE`](errors.md#invalid_value).
- **A row whose key is `NULL` never expires.**
- **Deletion is eventual.** A background worker runs once per second by default, and tries up to 128 rows per index each time. It checks each row's current key, filter and the index again before it deletes. A row whose key was moved forward, or whose index was dropped, stays, and a row it cannot delete holds back no other.
- **An expired row is deleted as `DELETE` would delete it**, firing its triggers and applying foreign keys, seals and materialized views. On a temporal collection expiry ends the current version and keeps the history.
- **The policy lasts.** It survives reopening, renames and `INCLUDE` rebuilds, and `ABORT MIGRATION` restores it, also for an index a field drop removed. `DROP INDEX` removes it. To change a lifetime, drop the index and create it again.
- **Expiry gives way to your transactions.** A transaction that needs a row being deleted, or its data page, does not fail because of it: the server deletes the row later. If your transaction gives the row a new time first, or a new reference that holds it, the row stays. A [`SERIALIZABLE`](transactions.md#serializable) transaction that read the collection can still fail at `COMMIT` with [`TX_CONFLICT_SERIALIZABLE`](errors.md#tx_conflict_serializable), as beside any other `DELETE`.
- **A row on a page that is written all the time can expire late.** The metric `mnemic_expiry_rows_behind` counts the expired rows the server had to leave for later ([metrics to alert on](../operations.md#metrics-to-alert-on)). When transactions have kept a row from expiring for five minutes, the server logs a warning, at most one per collection in five minutes: `Expiry of [Shop].[Carts] is behind`. Keep the transactions that write the collection short.
- **Expiry runs every second** on the standalone server ([limits and background work](../configuration.md#limits-and-background-work)). Shutting down cancels pending expiry work and waits for it.
- `EXPIRY` and `TTL` are keywords, so a field of that name is always written in brackets, as `[Expiry]`.

## DROP INDEX

`DROP INDEX` deletes the secondary index on a field list.

```
DROP INDEX ON <collection> (<field> [, ...])
```

```sql
BEGIN MIGRATION 11;
DROP INDEX ON [Shop].[Products] ([Tags][]);
COMMIT MIGRATION;
```

### Rules

- The field list names the index exactly: the same fields, in the same order. Another order names no index and fails with [`UNKNOWN_OBJECT`](errors.md#unknown_object), so a typo never drops another one ([Common mistakes](#pitfall-dropping-an-index-by-its-fields-in-another-order)).
- `DROP INDEX` drops secondary indexes only. The primary-key index and a temporal collection's own indexes stay, so naming the primary key's fields fails with [`UNKNOWN_OBJECT`](errors.md#unknown_object) too.
- `DROP INDEX` is a schema change and runs inside a migration. Dropping an expiry index removes its policy.

### Errors

| Code | When | Fix |
|---|---|---|
| [`UNKNOWN_OBJECT`](errors.md#unknown_object) | No secondary index has the field list, in that order. | Check the order in the index's `KeyFields` in `[Mnemic].[Indexes]`. |
| [`INVALID_TRANSACTION_STATE`](errors.md#invalid_transaction_state) | `DROP INDEX` runs outside a migration. | Wrap it in `BEGIN MIGRATION` and `COMMIT MIGRATION`. |

<a id="alter-index-add--drop-include"></a>
<a id="syntax-drop--alter-index"></a>

## ALTER INDEX

`ALTER INDEX` adds fields to an index's `INCLUDE` list or removes them, without dropping the index.

```
ALTER INDEX ON <collection> (<field> [, ...])
  { ADD | DROP } INCLUDE (<field> [, ...])
  [WITH (ONLINE = { ON | OFF })]
```

```sql
BEGIN MIGRATION 12;
ALTER INDEX ON [Shop].[Lines] ([OrderId]) ADD INCLUDE ([UnitPrice]);
ALTER INDEX ON [Shop].[Lines] ([OrderId]) DROP INCLUDE ([Sku]);
COMMIT MIGRATION;

FROM [Mnemic].[Indexes] WHERE [CollectionName] = '[Shop].[Lines]' AND [IndexName] != 'pk'
SELECT [IndexName], [KeyFields], [IncludeFields];
```

Returns:

| IndexName | KeyFields | IncludeFields |
|---|---|---|
| 'secondary_OrderId' | 'OrderId' | 'Quantity, UnitPrice' |

### Rules

- The key list names an existing secondary index exactly, as for `DROP INDEX`, or the statement fails with [`UNKNOWN_OBJECT`](errors.md#unknown_object).
- `ADD INCLUDE` refuses a field already included and a field of a single-field key with [`DUPLICATE_NAME`](errors.md#duplicate_name), and every field `CREATE INDEX ... INCLUDE` refuses with that statement's code. In a compound array index, a scalar key field may also be included.
- `DROP INCLUDE` refuses a field that is not included with [`UNKNOWN_FIELD`](errors.md#unknown_field). Dropping every included field leaves an index that covers nothing.
- The key, `UNIQUE`, the filter and an expiry policy stay as they are.
- A new index is built beside the old one and replaces it only when complete, so a failed build leaves the old index in use. `ADD INCLUDE` reads the collection for the new values, and an offline `DROP INCLUDE` can take the kept values from the old index.
- An offline `ALTER INDEX` runs in a migration, also after writes to the collection in it ([above](#pitfall-rewrites-and-indexes-share-the-migrations-rows)), and takes effect at `COMMIT MIGRATION`. An online one runs on its own.
- After the new index takes effect, a failure in freeing the old one's pages does not undo it. Check [`[Mnemic].[Health]`](health.md) for the fault.

### Errors

| Code | When | Fix |
|---|---|---|
| [`UNKNOWN_OBJECT`](errors.md#unknown_object) | No secondary index has the key list, in that order. | Check the index's `KeyFields` in `[Mnemic].[Indexes]`. |
| [`DUPLICATE_NAME`](errors.md#duplicate_name) | `ADD INCLUDE` names a field the index includes already, or a field of a single-field key. | Leave the field out. |
| [`UNKNOWN_FIELD`](errors.md#unknown_field) | `DROP INCLUDE` names a field the index does not include. | Check the index's `IncludeFields` in `[Mnemic].[Indexes]`. |
| [`INVALID_TRANSACTION_STATE`](errors.md#invalid_transaction_state) | An offline `ALTER INDEX` runs outside a migration, or an online one inside one. | Wrap an offline change in a migration, and run an online one on its own. |

An online `ALTER INDEX` can also fail as an online build does ([online builds](#online-index-build--with-online--on)).

## Read the indexes

`[Mnemic].[Indexes]` holds one row per index, including the primary keys, with its key, its `INCLUDE` list, its filter and its expiry ([system collections](system-collections.md)):

```sql
FROM [Mnemic].[Indexes] WHERE [CollectionName] = '[Shop].[Orders]' ORDER BY [IndexName]
SELECT [IndexName], [Kind], [KeyFields], [IsUnique], [FilterText];
```

Returns:

| IndexName | Kind | KeyFields | IsUnique | FilterText |
|---|---|---|---|---|
| 'compound1_10:CustomerId8:PlacedAt' | 'Secondary' | 'CustomerId, PlacedAt' | FALSE | NULL |
| 'pk' | 'PrimaryKey' | 'Id' | TRUE | NULL |
| 'secondary_DeliverOn' | 'Secondary' | 'DeliverOn' | FALSE | '[DeliverOn] != NULL' |
| 'secondary_PlacedAt' | 'Secondary' | 'PlacedAt' | FALSE | NULL |

The names are local to the collection, and renaming or moving a collection keeps its indexes as they are.

## Common mistakes

<a id="pitfall-online-index-ddl-is-standalone--do-not-wrap-it-in-a-migration"></a>

### Wrapping an online build in a migration

An offline build needs a migration, and an online build refuses one with [`INVALID_TRANSACTION_STATE`](errors.md#invalid_transaction_state):

```sql
-- fails with INVALID_TRANSACTION_STATE
BEGIN MIGRATION 13;
CREATE INDEX ON [Shop].[Reviews] ([Sku]) WITH (ONLINE = ON);
```

Run the online build on its own, and wrap only offline index statements in `BEGIN MIGRATION` and `COMMIT MIGRATION`.

<a id="pitfall-partial-index-predicates-must-be-pure-and-time-invariant"></a>

### Filtering a partial index on the clock

A partial index's filter is stored and evaluated on every write, so it cannot read `NOW` or a parameter: a filter on the clock would drift away from the rows the index holds.

```sql
-- fails with INVALID_DEFINITION
BEGIN MIGRATION 13;
CREATE INDEX ON [Shop].[Orders] ([Status]) WHERE [PlacedAt] > NOW;
```

Filter on literal values, and let an [expiry index](#expiry-indexes) remove rows by age.

<a id="pitfall-an-order-by-alone-never-uses-a-partial-index"></a>

### Expecting an ORDER BY alone to use a partial index

A query with no `WHERE` returns every row, which a partial index does not hold, so it reads and sorts the collection:

```sql
EXPLAIN FROM [Shop].[Orders] ORDER BY [DeliverOn] SELECT [Id];
```

Returns:

| Operation | Strategy | Index | Direction | EarlyExit | FilterCount | Notes | EstimatedRows | Collection |
|---|---|---|---|---|---|---|---|---|
| 'Select' | 'FullScan' | NULL | 'None' | FALSE | 0 | '[DeliverOn] is nullable through the field or its object parents — NULL rows aren''t in the secondary index, so the planner falls back to a full scan to preserve them.' | 4 | '[Shop].[Orders]' |

<a id="pitfall-or-and-index-usage"></a>

### Expecting every OR to use an index

An `OR` uses indexes when every branch is one equality on an indexed field: each branch seeks its index, and the rows are merged before they are read (`BitmapOr`).

```sql
EXPLAIN FROM [Shop].[Customers] WHERE [Country] = 'PT' OR [Email] = 'ada@example.com' SELECT [Name];
```

Returns:

| Operation | Strategy | Index | Direction | EarlyExit | FilterCount | Notes | EstimatedRows | Collection |
|---|---|---|---|---|---|---|---|---|
| 'Select' | 'BitmapOr' | 'Country \| Email' | 'None' | FALSE | 0 | 'Merged 2 OR groups via SlotIdSet (page-ordered heap fetch).' | NULL | '[Shop].[Customers]' |

- An `OR` of equalities on one field becomes an `IN` list (`SecondaryInList`, or `PkInList` on the primary key). `NOT IN`, a list with a `NULL` member, a value that is no key of the field, an array-element index, a partial index the query does not imply, a temporal collection's secondary index and a list of more primary keys than the collection has rows read the collection instead.
- Any other `OR`, such as a range inside a branch, a branch of several predicates or a field without an index, reads the collection.
- With fresh statistics from [`ANALYZE`](analyze.md), the planner reads the collection whenever that costs less than the seeks. `EXPLAIN` follows the same choice, and says why in `Notes`.

<a id="pitfall-and-and-index-usage"></a>

### Expecting AND to combine every index

Separate indexes on the fields of an `AND` can combine (`BitmapAnd`) when fresh statistics show the intersection costs less than one index or a full scan, and `EXPLAIN` lists the indexes it combines. A compound index whose trailing field is nullable cannot serve a query that leaves that field unconstrained. A combination that would pass its memory reads the collection, before it returns any row. Check the plan with `EXPLAIN`.

<a id="pitfall-dropping-an-index-by-its-fields-in-another-order"></a>

### Dropping an index by its fields in another order

`DROP INDEX` names the fields in the index's own order. Another order names no index:

```sql
-- fails with UNKNOWN_OBJECT
BEGIN MIGRATION 13;
DROP INDEX ON [Shop].[Orders] ([PlacedAt], [CustomerId]);
```

<a id="pitfall-recreating-an-index-to-change-what-it-includes"></a>

### Creating an index again to change what it includes

A second `CREATE INDEX` on the same fields fails with [`DUPLICATE_NAME`](errors.md#duplicate_name). Change the included fields with [`ALTER INDEX`](#alter-index), which keeps the index in use while it builds the new one.

## See also

- [EXPLAIN](explain.md) — the plan a query runs, and every strategy it names
- [ANALYZE](analyze.md) — the statistics the planner chooses indexes by
- [Migrations](migrations.md) — where offline index statements run
- [Vector search](vectors.md) — vector indexes
- [System collections](system-collections.md) — `[Mnemic].[Indexes]` and `[Mnemic].[IndexBuilds]`
- [Build an index in a cluster](../Clustering/index-builds.md) — **Enterprise.** How several servers build an index together.
