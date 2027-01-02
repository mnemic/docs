# MQL reference

Learn MQL here, then look up the statement for any task: reading, writing, schema changes, change notifications or administration.

Every query, write, schema change and administration task is an MQL statement. Every Mnemic client sends MQL and nothing else, so a program in any language that sends MQL text over TCP can do everything a client does ([clients](../Clients/README.md)). New to MQL? Read the [concepts](concepts.md), then take [the tour](tour.md). Run any statement by hand in the [shell](../shell.md#run-a-statement) or in [Studio](../studio.md#run-a-statement).

## Learn MQL

<a id="getting-started"></a>

- [Concepts](concepts.md) — databases, collections, documents, versions, migrations and sessions, with a glossary
- [The sample database](sample-database.md) — the `shop` database the examples run on: its setup script, its data and how to start over
- [A tour of MQL](tour.md) — a first session of statements, from an empty database to a subscription
- [Coming from SQL](coming-from-sql.md) — the seven differences that change a result, and the SQL habits whose form changes
- [Syntax](syntax.md) — names in brackets, strings, numbers, comments, white space and scripts of several statements
- [Document literals](document-literals.md) — the `(...)` and `[...]` values that `INSERT`, `UPDATE` and `REPLACE` write
- [Parameters](parameters.md) — `@name` values sent beside a statement, and the types they bind
- [Sessions](connecting.md) — what a connection holds, server-level connections, and the request options beside a statement

## Reading data

<a id="queries"></a>

- [Queries](queries.md) — `FROM`, `WHERE`, `ORDER BY`, `SKIP` and `LIMIT`, `SELECT`, set operations and a page of a result
- [Joins and APPLY](joins.md) — `JOIN`, `LEFT JOIN`, `CROSS JOIN`, `OMIT INNER KEY`, `CROSS APPLY` and `OUTER APPLY`
- [Functions and operators](functions.md) — computed projections, the built-in functions, and scalar `CONTAINS` and `STARTSWITH`
- [Aggregation](aggregation.md) — `GROUP BY`, `HAVING`, `COUNT`, `SUM`, `AVG`, `MIN` and `MAX`
- [Window functions](windows.md) — `OVER (...)`, `PARTITION BY`, `ORDER BY`, frames and named windows
- [WITH queries](cte.md) — `WITH` and `WITH RECURSIVE`
- [Array queries](arrays.md) — testing an array's elements with `[]` and `MATCH`, and editing an array in place
- [Temporal queries](temporal.md) — `AS OF`, `IN BETWEEN`, instant expressions, per-period reads and `LAST PER`
- [SERIES](series.md) — row sources of calendar steps or integers
- [Vector search](vectors.md) — `VECTOR(n)`, distance functions, `NEAREST` and Vamana indexes
- [Read sources](read-sources.md) — which read each column of a result came from, and how each read chose its versions
- [EXPLAIN](explain.md) — `EXPLAIN`, `EXPLAIN ANALYZE` and `FORMAT JSON` plans

## Writing data

<a id="mutations"></a>

- [Insert, update and delete](dml.md) — `INSERT`, `UPDATE`, `REPLACE`, `DELETE`, `SEAL`, `UNSEAL`, `CANCEL VERSION`, `ON CONFLICT` and `RETURNING`, with the checks `EXPECTED REVISION`, `SKIP IF UNCHANGED` and `FORCE WRITE`
- [Transactions](transactions.md) — `BEGIN TRANSACTION`, `COMMIT` and `ROLLBACK`, what a transaction sees, and distributed transactions

## Schema

- [Migrations](migrations.md) — `BEGIN MIGRATION` and `COMMIT MIGRATION`, the schema level, `MERGE` and `SCRIPT`
- [Collections and fields](ddl.md) — `CREATE`, `ALTER` and `DROP COLLECTION`, field types, modifiers, references, `CHECK` constraints and `DESCRIBE`
- [Subtypes](polymorphism.md) — subtypes of a collection and of an object field, and `SUBTYPE` in queries
- [Enums](enums.md) — `CREATE`, `ALTER` and `DROP ENUM`
- [Composite types](composite-types.md) — `CREATE`, `ALTER` and `DROP TYPE`, fields of a type, and `EXTENDS`
- [Indexes](indexes.md) — `CREATE`, `ALTER` and `DROP INDEX`: compound, covering, partial, unique, array-element, online and expiry indexes
- [Views](views.md) — `CREATE`, `ALTER`, `DROP` and `DESCRIBE VIEW`, and querying a view
- [Materialized views](materialized-views.md) — `CREATE`, `ALTER`, `REFRESH` and `DROP MATERIALIZED VIEW`, and maintained refresh
- [Triggers](triggers.md) — `CREATE` and `DROP TRIGGER`: row images, timing and conditions
- [Diagrams](diagrams.md) — `CREATE`, `ALTER` and `DROP DIAGRAM`: database diagrams stored in the database

## Change notifications

- [Subscriptions](subscriptions.md) — `SUBSCRIBE` and `UNSUBSCRIBE`: pushes for changed documents, their dependencies and plugin channels

## Administration

<a id="server"></a>

- [Databases](databases.md) — `CREATE`, `DROP`, `REOPEN` and `LIST DATABASE`, and `LIST PLUGINS`
- [Users and roles](auth-admin.md) — the built-in roles, `CREATE`, `ALTER` and `DROP USER`, `GRANT` and `REVOKE`, and the `LIST` statements
- [Backup and maintenance](maintenance.md) — `BACKUP`, WAL archiving, point-in-time recovery, verified `RESTORE`, `VERIFY DATABASE`, `DEFRAGMENT`, `SHRINK` and `SET CREATEDBY`
- [Planner statistics](analyze.md) — `ANALYZE`, `[Mnemic].[Statistics]`, and `CREATE STATISTICS` for fields whose values go together
- [Timeouts and cancellation](cancellation.md) — `SET STATEMENT TIMEOUT`, `LIST QUERIES`, `CANCEL QUERY`, `CANCEL INDEX BUILD` and `[Mnemic].[ActiveQueries]`
- [Engine health](health.md) — `[Mnemic].[Health]`, quarantine and fault domains
- [Editor assistance](editor-assistance.md) — `COMPLETE`, what fits at a position, and `VALIDATE`, what does not parse

## Clusters

Available in: **Mnemic Enterprise**, license capability `cluster`.

- [Cluster statements](../Clustering/statements.md) — every `ALTER CLUSTER` statement: its form, where it runs and what it answers
- [Cluster views](../Clustering/views.md) — every `SHOW CLUSTER` view and its columns
- [Cluster errors](../Clustering/errors.md) — every code a cluster statement fails with, and what to do

## Reference

- [System collections](system-collections.md) — the `[Mnemic]` collections that describe a database, and the `Meta` fields every row carries
- [Errors](errors.md) — every error code, what it means and what to do
- [Reserved keywords](keywords.md) — every word MQL reads as a keyword
- [Recipes](examples.md) — worked answers to adapt: paged lists, running totals, a tree walk, upserts, a document's history and more

## Conventions across this reference

- Every name you define is in square brackets, `[Namespace].[Collection]` and `[Field]`, and keywords are read in any case ([identifiers](syntax.md#identifiers)).
- Text is in single quotes, with a quote doubled: `'O''Brien'` ([strings](syntax.md#strings)).
- `STRING` values compare without regard to case, the same on every server: `'café' = 'CAFÉ'` ([string case-sensitivity](queries.md#string-case-sensitivity)).
- Examples run on [the sample database](sample-database.md), plus at most one setup block a page names. After a read, "Returns:" shows the table it returns. A statement meant to fail starts with `-- fails with <CODE>`, and one that reads [parameters](parameters.md) starts with a comment that gives their values, such as `-- @tag = 'wireless'`.
- A statement's form is shown as an outline in the notation of [reading the syntax](syntax.md#reading-the-syntax).
