# Reserved keywords

Look up which words MQL reads as keywords, and where a contextual word is one.

All keywords are case-insensitive. A **reserved** word is a keyword wherever it appears. A **contextual** word is a keyword only where the grammar expects it (`NOW` after `AS OF`, `CASCADE` after `DROP VIEW`) and an ordinary identifier everywhere else, such as a function name, a session-parameter key or a grammar option. Neither kind limits user-defined names: fields, aliases and every other user-defined name are always bracketed ([identifiers](syntax.md#identifiers)), so `[Order]`, `[Using]` and `[Now]` are valid names, and an unbracketed relation alias fails with [`SYNTAX_ERROR`](errors.md#syntax_error) whatever its spelling (`FROM [App].[T] t`, `FROM [App].[T] wal`).

`[Mnemic].[Keywords]` lists the words the connected server reads as keywords, and whether each is reserved:

```sql
FROM [Mnemic].[Keywords] WHERE [Word] IN ('FROM', 'NOW', 'USER') ORDER BY [Word] SELECT [Word], [IsReserved];
```

Returns:

| Word | IsReserved |
|---|---|
| 'FROM' | TRUE |
| 'NOW' | FALSE |
| 'USER' | FALSE |

It is the authoritative list for the server's version and the plugins it loads ([system collections](system-collections.md#mnemickeywords)). A plugin's statement or clause extension declares the words it reads, such as the [authentication](auth-admin.md) statements' `USER`, `ROLE`, `PASSWORD`, `GRANT` and `REVOKE` and the `VAMANA` index options. They are listed as contextual while the plugin is loaded. A word an extension reads without declaring it is refused, so the list misses none.

## Query & control flow

Reserved: `FROM`, `WHERE`, `AND`, `OR`, `NOT`, `ORDER`, `BY`, `ASC`, `DESC`, `SKIP`, `LIMIT`, `SELECT`, `JOIN`, `INNER`, `LEFT`, `CROSS`, `OUTER`, `APPLY`, `LATERAL`, `ON`, `AS`, `OF`, `IN`, `IS`, `BETWEEN`, `LIKE`, `ESCAPE`, `EXISTS`, `CONTAINS`, `STARTSWITH`, `MATCH`, `WITH`, `RECURSIVE`, `UNION`, `INTERSECT`, `EXCEPT`, `ALL`, `EXPLAIN`, `NEAREST`, `USING`, `OPTION`

Contextual: `ANY` (a trailing element quantifier, as `ALL`), `TOP`, `APPROXIMATE`, `COSINE`, `L2`, `DOT`, and `SEARCH_LIST` (a `NEAREST` clause), `SERIES` and `EVERY` (a generated [series source](series.md#series) after `FROM` or `JOIN`, and its step), `OMIT` (`OMIT INNER KEY`), `FORMAT`, `TEXT`, and `JSON` (`EXPLAIN (FORMAT …)`), `MAXDOP` and `TIMEOUT` (`OPTION (…)`, [cancellation](cancellation.md#option---per-statement-options)), `OUTCOME`, `AGE` and `WAIT` ([`SHOW TRANSACTION OUTCOME`](transactions.md#ask-what-became-of-a-transaction))

- `COSINE_DISTANCE`, `L2_DISTANCE` and `DOT_PRODUCT` are function names, not keywords.
- `EXCLUDE`, `REPLACE` and `RENAME` are also the modifiers of a wildcard projection after `SELECT *` or `SELECT [alias].*`. They may be written in any order, and the server prints them in that order.
- A series' units (`MINUTE` … `YEAR`), `TO`, `IN` and `TIMEZONE` keep their reserved roles.
- `OMIT INNER KEY` removes the joined relation's key only from a wildcard or implicit result projection.

## Conditional expressions

Reserved: `CASE`, `WHEN`, `THEN`, `ELSE`, `END`, `CAST`

Contextual: `TRY_CAST`

## Aggregation

Reserved: `GROUP`, `HAVING`, `COUNT`, `SUM`, `AVG`, `MIN`, `MAX`, `COLLECT_ARRAY`, `JOIN_STRING`, `DISTINCT`, `FILTER`

## Window functions

Reserved: `OVER`, `WINDOW`, `PARTITION`, `RANGE`, `ROWS`, `GROUPS`, `ROW`, `PRECEDING`, `FOLLOWING`, `UNBOUNDED`, `EXCLUDE`, `TIES`, `OTHERS`, `CURRENT`, `NO`

The window functions `ROW_NUMBER`, `RANK`, `DENSE_RANK`, `LAG`, `LEAD`, `NTILE`, `PERCENT_RANK` and `CUME_DIST` are function names, not keywords. The aggregates `SUM`, `AVG`, `MIN`, `MAX` and `COUNT` are reserved keywords that also compute a window with `OVER (...)`.

## DML

Reserved: `INSERT`, `INTO`, `UPDATE`, `SET`, `DELETE`, `REPLACE`, `VALID`, `TO`, `RETURNING`, `CONFLICT`, `NOTHING`, `DO`, `EXCLUDED`, `CANCEL`, `VERSION`, `PREVIOUS`, `CREATEDBY`

Contextual: `AT`, `CLEAR`, `CONFIRM`, `FORCE`, `ID`, `WRITE`, `EXPECTED`, `REVISION`, `IF`, `UNCHANGED`, `CREATEDAT`, `COPY`, `APPEND`, `SEAL`, `UNSEAL`

- `COPY` follows `CREATEDBY` and keeps the actor of the document a write changes. `COPY OR <actor>` names the actor for a document that has none ([statement attribution](dml.md#createdby-attribution)).
- `DEFAULT`, reserved for DDL, is also a field's whole value in a written document or `SET` list: the field's declared default ([DEFAULT](dml.md#default)).
- `APPEND` names an [array edit](arrays.md#editing-arrays).
- `SEAL` and `UNSEAL` begin the statements that seal and unseal documents. Without `WHERE`, they end with `CONFIRM SEAL ALL` or `CONFIRM UNSEAL ALL` ([SEAL and UNSEAL](dml.md#seal-and-unseal)).

## DDL

Reserved: `CREATE`, `DROP`, `ALTER`, `COLLECTION`, `DATABASE`, `INDEX`, `UNIQUE`, `INCLUDE`, `FIELD`, `RENAME`, `ADD`, `REMOVE`, `SCHEMA`, `SUBTYPE`, `DISCRIMINATOR`, `NULLABLE`, `NOT`, `NULL`, `PRIMARY`, `KEY`, `DEFAULT`, `AUTOINCREMENT`, `SEQUENTIAL`, `COMPUTED`, `STORED`, `TEMPORAL`, `REFERENCES`, `MATCH`, `PIN`, `PINNED`, `CHECK`, `ENUM`, `VALUES`, `VALUE`, `TYPE`, `EXTENDS`, `NAMESPACE`, `EXTERNAL`, `DESCRIBE`, `LIST`

Contextual: `SKIPUNCHANGEDUPDATES`, `CACHECURRENTVERSION`, `RESTRICT`, `CASCADE`, `SETNULL`, `FULL`, `SIMPLE`, `ONLINE`, `OFF`, `STATISTICS`, `MOVE`, `FIRST`, `EXISTING`, `DOCUMENTS`

- `SKIPUNCHANGEDUPDATES` and `CACHECURRENTVERSION` are collection settings ([CREATE COLLECTION](ddl.md#create-collection)).
- `RESTRICT`, `CASCADE` and `SETNULL` are `ON REMOVE` actions, and `CASCADE` also ends `DROP … CASCADE`. `FULL` and `SIMPLE` follow `MATCH` on a foreign key.
- `ONLINE` and `OFF` are values of `CREATE INDEX … WITH (ONLINE = …)`, and `STATISTICS` follows `CREATE` and `DROP` ([planner statistics](analyze.md#create-statistics)).
- `MOVE` and `FIRST` form [`MOVE FIELD … FIRST`](ddl.md#move-a-field), whose `LAST`, `BEFORE` and `AFTER` keep their reserved roles.
- `EXISTING` and `DOCUMENTS` end [`ADD SUBTYPE … FOR EXISTING DOCUMENTS`](ddl.md#make-a-collection-polymorphic), whose `FOR` keeps its reserved role.

Contextual while the optional vector-index plugin is loaded: `VAMANA`, `INDEXES`, `METRIC`, `MAX_DEGREE`, `BUILD_LIST`, `ALPHA`, `FILTER_FIELDS` and `IN_SERVICE`, the words of `CREATE VECTOR INDEX` and `LIST VECTOR INDEXES` ([vector search](vectors.md)).

## Types

Reserved: `STRING`, `INT`, `INT8`, `INT16`, `INT32`, `INT64`, `LONG`, `BOOL`, `DECIMAL`, `GUID`, `DATETIME`, `DATEONLY`, `TIMEONLY`, `FLOAT`, `FLOAT32`, `FLOAT64`, `DOUBLE`, `SINGLE`, `BYTES`, `VECTOR`, `OBJECT`, `ARRAY`

## Transaction / migration

Reserved: `BEGIN`, `COMMIT`, `ROLLBACK`, `ABORT`, `MIGRATION`, `TRANSACTION`, `ISOLATION`, `SERIALIZABLE`, `SNAPSHOT`, `JOIN`, `MERGE`, `SCRIPT`

## Maintenance, subscriptions and settings

Reserved: `ARCHIVE`, `BACKUP`, `RESTORE`, `VERIFY`, `DEFRAGMENT`, `SHRINK`, `ANALYZE`, `SUBSCRIBE`, `UNSUBSCRIBE`, `PLUGIN`, `CHANNEL`, `DEPENDENCY`, `SHOW`

Contextual: `RECLAIM`, `ORPHAN`, `PAGES`, `INCREMENTAL`, `BUDGET`, `WAL`, `REQUIRE`, `PITR`, `TIMELINE`, `LATEST`, `CSN`, `TIMESTAMP`, `POINT`, `REPLAY`, `PLAN`, `RETENTION`, `KEEP`, `BACKUPS`, `TIMELINES`, `SERVER`, `ROTATE`, `CERTIFICATE`, `HOLD`, `RELEASE`, `LEVEL`, `PLUGINS`, `REOPEN`, `DISCARD`, `DISPLAY`, `RESET`

- `SHOW` and `RESET`, with `SET`, read, change and take back a session parameter: `SET <name> = <value>`, `SHOW <name>`, `SHOW ALL`, `RESET <name>` and `RESET ALL` ([SET, SHOW and RESET](maintenance.md#set-show-and-reset)).
- `RECLAIM`, `ORPHAN` and `PAGES` form [`RECLAIM ORPHAN PAGES`](maintenance.md#reclaim-orphan-pages). `INCREMENTAL` and `BUDGET` bound one pass of [`DEFRAGMENT INCREMENTAL … BUDGET <n>`](maintenance.md#defragment-incremental).
- `WAL`, `REQUIRE` and `PITR` are words of `ARCHIVE WAL` and `BACKUP … REQUIRE PITR`. `TIMELINE`, `LATEST`, `CSN`, `TIMESTAMP`, `POINT` and `REPLAY` are words of a point-in-time restore and its rehearsal, whose `USING` is reserved ([WAL archiving and point-in-time recovery](maintenance.md#wal-archiving-and-point-in-time-recovery)).
- `PLAN`, `RETENTION`, `KEEP`, `BACKUPS` and `TIMELINES` form [`PLAN WAL ARCHIVE RETENTION` and `APPLY WAL ARCHIVE RETENTION`](maintenance.md#wal-archive-retention), whose `APPLY`, `ARCHIVE` and `IN` keep their reserved roles.
- `SERVER`, `ROTATE` and `CERTIFICATE` are words of the [server identity](maintenance.md#server-identity) statements `BACKUP SERVER`, `RESTORE SERVER`, `RESTORE DATABASE` and `ALTER SERVER ROTATE CERTIFICATE`, whose `DATABASE`, `FROM` and `VERIFY` keep their reserved roles. `HOLD`, `RELEASE` and `LEVEL`, with `FORMAT` and `AT`, are words of [`ALTER SERVER HOLD FORMAT LEVEL`](maintenance.md#alter-server-hold-format-level) and [`ALTER SERVER RELEASE FORMAT LEVEL`](maintenance.md#alter-server-release-format-level).
- `PLUGINS` ends `LIST PLUGINS`, and `REOPEN` begins [`REOPEN DATABASE`](databases.md#reopening-a-database). `DISCARD` begins [`DISCARD RESTORE` and `DISCARD RESTORE DATABASE`](maintenance.md#discard-restore), whose `RESTORE` and `DATABASE` keep their reserved roles. `DISPLAY` says how the actors of [`SET CREATEDBY`](maintenance.md#createdby-display) read.

## Engine administration

Contextual: `ENGINE`, `RESUME`, `ADMISSION`, `SLOWQUERY`, `THRESHOLD`, `RINGCAPACITY`, `NONE`

They are words of [`ALTER ENGINE RESUME`](health.md#alter-engine-resume), [`ALTER ENGINE SET ADMISSION`](health.md#alter-engine-set-admission) and [`ALTER ENGINE SET SLOWQUERY`](health.md#alter-engine-set-slowquery). `NONE` also clears a session's statement timeout.

## Temporal & bucketing

Reserved: `LAST`, `PER`, `STARTING`, `TIMEZONE`, `MINUTE`, `HOUR`, `DAY`, `WEEK`, `MONTH`, `YEAR`, `MONDAY`, `TUESDAY`, `WEDNESDAY`, `THURSDAY`, `FRIDAY`, `SATURDAY`, `SUNDAY`

## Auth administration

Reserved: `ENABLE`, `DISABLE`

Contextual: `USER`, `USERS`, `ROLE`, `ROLES`, `GRANT`, `GRANTS`, `REVOKE`, `AUDIT`, `PASSWORD`, `PERMISSIONS`, and the permission names `READ`, `WRITE`, `DDL`, `USERADMIN`, `SOFT_VETO_BYPASS`, `SERVER_MONITOR` and `SERVER_OPERATOR`

The authentication plugin's statements read them, not the core lexer, and every server loads that plugin ([users and roles](auth-admin.md)).

## Editor assistance

Contextual: `COMPLETE`, `VALIDATE`

They begin `COMPLETE @text AT @position` and `VALIDATE @text`, whose `AT` is contextual under DML ([editor assistance](editor-assistance.md)).

## Cancellation

Contextual: `STATEMENT`, `TIMEOUT`, `QUERIES`, `QUERY`, `NONE`, `BUILD`

They are words of `SET STATEMENT TIMEOUT`, `LIST QUERIES`, `CANCEL QUERY` and `CANCEL INDEX BUILD` ([timeouts and cancellation](cancellation.md)).

## Literals

Reserved: `TRUE`, `FALSE`, `NULL`

Contextual: `NOW`

## Triggers

Reserved: `TRIGGER`, `BEFORE`, `AFTER`, `FOR`, `EACH`, `ROW`

Contextual: `OLD`, `NEW`

They are words of `CREATE TRIGGER` and `DROP TRIGGER` ([triggers](triggers.md)). A trigger runs `BEFORE` or `AFTER` an `INSERT`, `UPDATE` or `DELETE`, `FOR EACH ROW`, and its body reads the row's images as `OLD` and `NEW`.

## Views

Reserved: `VIEW`

It is the word of `CREATE VIEW`, `CREATE OR REPLACE VIEW`, `ALTER VIEW` and `DROP VIEW` ([views](views.md)).

## Materialized views

Reserved: `MATERIALIZED`, `REFRESH`

Contextual: `MANUAL`, `INCREMENTAL`

They are words of `CREATE MATERIALIZED VIEW`, `ALTER MATERIALIZED VIEW`, `REFRESH MATERIALIZED VIEW`, `EXPLAIN REFRESH MATERIALIZED VIEW` and `DROP MATERIALIZED VIEW` ([materialized views](materialized-views.md)). `WITH (REFRESH = MANUAL)` or `WITH (REFRESH = INCREMENTAL)` says how a view stays current.

## Diagrams

Contextual: `DIAGRAM`, `FIELDS`, `KEYS`

They are words of `CREATE DIAGRAM`, `ALTER DIAGRAM` and `DROP DIAGRAM` ([database diagrams](diagrams.md)). A box takes its position after `AT`, and `WITH (FIELDS = …)` takes `ALL`, `KEYS` or `NONE`: `AT` and `NONE` are contextual words above, and `ALL` is reserved.

## Expiry policies

Reserved: `TTL`, `EXPIRY`

They set an index's expiry policy: `CREATE INDEX … WITH TTL` deletes each row once its key, a `DATETIME`, is a given age, and `CREATE INDEX … WITH EXPIRY` once the key's own time arrives ([expiry indexes](indexes.md#expiry-indexes)).

## Common mistakes

**Writing an alias without brackets.** A relation alias is a name, so it is bracketed whatever its spelling, and a bare one fails with [`SYNTAX_ERROR`](errors.md#syntax_error), keyword or not:

```sql
-- fails with SYNTAX_ERROR
FROM [Shop].[Orders] o SELECT [o].[CustomerId];
```

Write `FROM [Shop].[Orders] [o]`.

**Highlighting from this page's list.** A server reads the words of its own release and of the plugins it loads. An editor reads `[Mnemic].[Keywords]` from the server it is connected to, as [editor assistance](editor-assistance.md) does for completion.

**Looking for a function among the keywords.** `ROW_NUMBER`, `COSINE_DISTANCE` and the other functions are names, not keywords: `[Mnemic].[Functions]` lists them ([system collections](system-collections.md#mnemicfunctions)).

## See also

- [Syntax](syntax.md) — identifiers, brackets and how MQL reads a statement
- [System collections](system-collections.md#mnemickeywords) — `[Mnemic].[Keywords]` and `[Mnemic].[Functions]`
- [Editor assistance](editor-assistance.md) — completion and diagnostics from the server
