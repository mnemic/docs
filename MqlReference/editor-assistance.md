# Editor assistance

Ask the server what fits at a position of MQL text, and which statements of the text do not parse.

An editor asks the server it is connected to instead of knowing MQL itself, so its completion and diagnostics follow the server's version and the plugins it loads. Both statements only read the text: nothing in it runs, they change nothing, and they leave an open transaction or migration as it was.

```
COMPLETE @<text> AT { @<position> | <position> }
VALIDATE @<text>
```

## The text

- The text is always a [parameter](parameters.md) that binds a `STRING`. Statement text reaches audit records and logs, so text written into the statement as a literal, which could hold a password being typed, fails with [`SYNTAX_ERROR`](errors.md#syntax_error) without quoting it.
- When the MQL a literal holds carries a credential, the refusal's message is withheld as a credential statement's is, and the server's log of the refusal masks the credential ([how credentials are masked](auth-admin.md#how-credentials-are-masked)).
- A text parameter that was not bound fails with [`UNKNOWN_PARAMETER`](errors.md#unknown_parameter), and one that binds no `STRING` with [`INVALID_VALUE`](errors.md#invalid_value).
- Positions and ranges count UTF-16 code units of the whole text from 0, as editors and the Language Server Protocol do, so a character outside the Basic Multilingual Plane counts twice.
- The text may hold a whole script. The statement a position belongs to is found as clients split scripts: at semicolons outside strings, bracketed names, parentheses, array literals, comments and a trigger's `BEGIN … END` body ([syntax](syntax.md#multi-statement-execution)).

## COMPLETE

`COMPLETE` lists what fits at a position of the text, best first, one row per completion.

```
COMPLETE @<text> AT { @<position> | <position> }
```

`AT` takes an integer parameter or literal from 0 to the text's length that does not fall between the two halves of a surrogate pair. Any other position fails with [`INVALID_VALUE`](errors.md#invalid_value).

| Column | Type | Meaning |
|---|---|---|
| `Label` | `STRING` | What a list shows and typing is matched against: a keyword, a function, or a name as MQL writes it, such as `[Shop].[Orders]` after `FROM` or `[Orders]` after `FROM [Shop].`. |
| `Kind` | `STRING` | `Keyword`, `Function`, `Collection`, `View`, `Cte`, `Field`, `Type`, `Enum`, `SubType`, `Namespace`, `Trigger`, `Diagram`, `Database` or `Setting`. A client treats a kind it does not know as plain text. |
| `Detail` | `STRING` (nullable) | A short note, such as a field's type, `Materialized view`, or a function's kind and argument count. |
| `Insert` | `STRING` (nullable) | The text the completion inserts where it differs from the label, such as `UPPER(` for a function. |
| `Boost` | `INT32` | The rank of the completion's kind: fields first, then the database's other names, then system collections, functions and settings, then keywords. Rows come ordered by it and, within a kind, by how early the grammar tries the word, so after `EVERY 1` in a [series](series.md#series) the time units come first. |
| `From` | `INT32` | Where the text a completion replaces starts: the start of the word or bracketed name at the position. The same in every row. |
| `To` | `INT32` | Where it ends: the end of that word or name, past the rest of it after the position and a closing bracket an editor inserted. The same in every row. |

The completions are what the server's parser would accept at the position: the keywords and functions the grammar expects there, a plugin's words where its statement or clause fits, and the names the database holds where the grammar expects a name of that kind. Names come from the database the connection is bound to as the caller reads it, the committed catalog: its collections (those [`[Mnemic].[Collections]`](system-collections.md#mnemiccollections) lists, never a materialized view's retired generation), views and materialized views, the [system collections](system-collections.md), named types and enums, triggers, [diagrams](diagrams.md), the common table expressions the statement declares, and the [session parameters](maintenance.md#set-and-show) `SET` and `SHOW` name. A field's name is offered from the relation the grammar reads it in: after an alias (`[c].`), a relation's or a joined relation's, a view's, a series' (`[Start]`, `[End]`), a named type's (`[Ship].`) or an array element's (`[Lines][].`). The fields each subtype of a polymorphic collection adds are offered too, and so are the keys of a document literal being written and a trigger's `OLD` and `NEW` fields. Database names are those the caller may [list](databases.md).

Inside an array literal, where an element stands, the completions are the words a value starts with, never a name. Right after `[Field]: [`, where the text may still become a field copy, names complete. Nothing is offered inside a string, a comment, a number or a parameter, or where the text before the position does not parse. A response holds at most 2,000 rows.

This completes the fields of `[Shop].[Customers]` after its alias `[c]`, at the end of the text. The comment shows the values the example binds, which a client sends beside the statement ([parameters](parameters.md)):

```sql
-- @text = 'FROM [Shop].[Customers] [c] WHERE [c].', @position = 38
COMPLETE @text AT @position;
```

Returns:

| Label | Kind | Detail | Insert | Boost | From | To |
|---|---|---|---|---|---|---|
| '[Id]' | 'Field' | 'INT32' | NULL | 3 | 38 | 38 |
| '[Name]' | 'Field' | 'STRING' | NULL | 3 | 38 | 38 |
| '[Email]' | 'Field' | 'STRING' | NULL | 3 | 38 | 38 |
| '[Country]' | 'Field' | 'STRING' | NULL | 3 | 38 | 38 |
| '[Since]' | 'Field' | 'DATEONLY' | NULL | 3 | 38 | 38 |

## VALIDATE

`VALIDATE` reports each statement of the text that does not parse, one row per statement, in script order.

```
VALIDATE @<text>
```

Text that parses returns no rows. The parser stops at a statement's first failure, so each failing statement reports one, and the statements after it report their own. It checks syntax only, as the server parses each statement before it runs it, including the grammars of its plugins. A name the database does not hold is not reported. A response holds at most 1,000 rows.

| Column | Type | Meaning |
|---|---|---|
| `Statement` | `INT32` | The statement's ordinal among the text's statements, from 0. The [white space](syntax.md#white-space) MQL skips and comments between semicolons are no statement, while any other white space, such as U+00A0, is a character of the statement, which the lexer refuses there with [`SYNTAX_ERROR`](errors.md#syntax_error). |
| `StatementFrom` | `INT32` | Where the statement starts, without the [white space](syntax.md#white-space) MQL skips before it. |
| `StatementTo` | `INT32` | Where it ends, before its semicolon and the [white space](syntax.md#white-space) MQL skips before that. |
| `From` | `INT32` | Where the token the failure is at starts. |
| `To` | `INT32` | Where that token ends: the rest of the statement for a string, bracketed name or comment left open, one character the lexer cannot read, or `From` itself for a failure at the end of the statement. |
| `Severity` | `STRING` | `Error`. |
| `Class` | `STRING` | The failure's class, as the server would report it on execution, such as `User`. |
| `Code` | `STRING` | The failure's code, such as [`SYNTAX_ERROR`](errors.md#syntax_error), [`INVALID_VALUE`](errors.md#invalid_value) or [`LIMIT_EXCEEDED`](errors.md#limit_exceeded). |
| `Message` | `STRING` | The parser's message. For a statement that carries a credential in a plugin's grammar, such as `CREATE USER … WITH PASSWORD`, the message is withheld, as on execution, while the range still marks where the statement fails. |

A failure is placed at the token its rule names, or at the furthest token the parser reached where the rule names none. A failure inside a view's body is placed in the view's statement, and one inside a trigger's body at its `BEGIN`.

This text misspells `WHERE`, so its one statement fails at `WHER`, characters 24 to 28:

```sql
-- @text = 'FROM [Shop].[Customers] WHER [Id] = 1;'
VALIDATE @text;
```

Returns:

| Statement | StatementFrom | StatementTo | From | To | Severity | Class | Code | Message |
|---|---|---|---|---|---|---|---|---|
| 0 | 0 | 37 | 24 | 28 | 'Error' | 'User' | 'SYNTAX_ERROR' | 'Unexpected token ''WHER'' at position 24. Expected end of query.' |

## Permissions and connections

- On a connection bound to a database, both statements read that database's names and need `Read` on it, as a query does.
- On a server-level connection they name none of the server's own objects: they complete the grammar, functions, settings and the databases [`LIST DATABASE`](databases.md#list-database) names to the caller, and any signed-in caller runs them.
- Both run on a database whose role is `ReadOnly`, `Draining` or `Fenced`, and on one quarantined by a lone [`WAL_FLUSH_FAILED`](errors.md#wal_flush_failed) ([engine health](health.md#reads-after-a-failed-wal-flush)).
- With audit set to record allowed decisions, each request is audited by its own text, `COMPLETE @text AT @position`, never by the text it reads ([LIST AUDIT](auth-admin.md#list-audit)).

The server runs one statement at a time on a connection, so an editor asks on a connection of its own: there a request never waits behind a statement the editor's script runs, and never runs inside that script's transaction.

## Common mistakes

**Writing the text into the statement.** Statement text reaches audit records and logs, so the text is always a parameter, and a literal fails with [`SYNTAX_ERROR`](errors.md#syntax_error). Bind it as `@text`:

```sql
-- fails with SYNTAX_ERROR
VALIDATE 'FROM [Shop].[Customers] WHER [Id] = 1;';
```

**Counting positions in bytes or code points.** Positions count UTF-16 code units, so an editor that holds its text as UTF-8 converts them both ways, and a character outside the Basic Multilingual Plane counts as two.

**Asking on the connection that runs the script.** A request there waits behind the statement the script runs. Open a connection for the editor's requests.

## See also

- [Reserved keywords](keywords.md) — `[Mnemic].[Keywords]` lists a loaded plugin's words for highlighting
- [Parameters](parameters.md) — binding the text and the position
- [Syntax](syntax.md) — how a script splits into statements
