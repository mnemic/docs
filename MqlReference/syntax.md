# Syntax

Write MQL statements: names in square brackets, values as literals or parameters, clauses in a fixed order and one statement at a time.

<a id="syntax-conventions"></a>

## MQL at a glance

A query starts with `FROM` and ends with `SELECT`. This one reads the sample database's products that cost less than 1500 and are in stock:

```sql
FROM [Shop].[Products]
WHERE [Price] < 1500 AND [Stock] > 0
ORDER BY [Price]
SELECT [Sku], [Name], [Price];
```

Returns:

| Sku | Name | Price |
|---|---|---|
| 'CMP-1102' | 'Ergonomic mouse' | 690 |
| 'CMP-1101' | 'Mechanical keyboard' | 1490 |

- **Clauses come in a fixed order.** `FROM` first, then `WHERE`, `ORDER BY`, `SKIP` and `LIMIT`, and `SELECT` last ([clause order](queries.md#from)).
- **Every name is in square brackets.** A collection is `[Namespace].[Collection]` and a field is `[Field]` ([identifiers](#identifiers)).
- **Text is in single quotes.** Numbers, `TRUE`, `FALSE` and `NULL` are written bare ([strings](#strings), [numbers](#numbers), [special values](#special-values)).
- **Keywords are read in any case**, and so are names: `from [shop].[products]` is the same query ([letter case](#letter-case)).
- **A statement may end with `;`.** A script of several statements separates them with `;` ([multi-statement execution](#multi-statement-execution)).

Run any statement in the [shell](../shell.md#run-a-statement) or in [Studio](../studio.md#run-a-statement).

## Reading the syntax

Each statement's page shows its form as an untagged outline before the examples:

```
FROM <collection> [AS OF <instant>] [WHERE <condition>] [ORDER BY <field> [ASC | DESC] [, ...]] [SELECT <field> [, ...]]
```

| Notation | Meaning |
|---|---|
| `KEYWORD` | A word you write as shown, in any case. |
| `<collection>` | A placeholder you replace. A placeholder for a name includes its brackets, so `<collection>` stands for `[Shop].[Products]`. |
| `[ ... ]` | An optional part. |
| `{ a \| b }` | A choice of one of the parts. |
| `...` | The part before it may repeat. |
| `( )` and `,` | Written as shown. |

## Identifiers

<a id="syntax-identifiers"></a>
<a id="detailed-syntax-and-execution"></a>

Every name you define is written in square brackets, where it is declared and wherever it is used. That holds for namespaces, collections, fields, databases, enums, composite types, common table expressions, aliases and named windows:

```sql
FROM [Shop].[Orders] [o]
JOIN [Shop].[Customers] [c] ON [o].[CustomerId] = [c].[Id]
WHERE [c].[Country] = 'PT'
SELECT [o].[PlacedAt] AS [PlacedAt], [c].[Name] AS [Customer];
```

Returns:

| PlacedAt | Customer |
|---|---|
| '2026-03-10T14:40:00Z' | 'Bruno Costa' |

- A path brackets each segment, `[Dimensions].[Width]`, and a compact path in one pair of brackets means the same: `[Dimensions.Width]` is `[Dimensions].[Width]`. An empty segment, such as `[Dimensions..Width]`, is a [`SYNTAX_ERROR`](errors.md#syntax_error).
- An enum or a composite type is `[Namespace].[TypeName]`, or `[TypeName]` outside a namespace, and a named window is `WINDOW [w] AS (...)` and `OVER [w]`.
- `CREATE DATABASE [shop]` brackets a database's name. The `ON DATABASE` scope of the [user and role statements](auth-admin.md) also takes a plain identifier, such as `ON DATABASE shop`.
- Built-in type keywords (`STRING`, `INT32`, `ARRAY`), function names, session-parameter keys and grammar options are written without brackets. Values are literals or parameters, never bracketed.
- A `[` also opens an array literal, `['red', 'blue']`, and `[]` after a field marks every element of an array, `[Tags][]`. How a reader tells the three apart is in [square brackets](#square-brackets-names-and-arrays).

A type keyword always names its built-in type, in any case and as one of its aliases (`INT`, `LONG`, `FLOAT`, `DOUBLE`, `SINGLE`), and only a bracketed name names an enum or a composite type. A type of your own may therefore take a keyword's letters without capturing the keyword. After `CREATE TYPE [String] AS ([Some] INT32)`, a field declared `[S] STRING` or `[S] string` is a `STRING`, and one declared `[S] [STRING]` is of the type `[String]`, whose name compares without regard to case. This holds wherever a type is named: the fields of a collection, a subtype and a type, an array's elements, `ADD FIELD` and `ALTER FIELD … SET TYPE`. A bracketed name is never a keyword: `[INT32]` names an enum or a type, or is [`UNKNOWN_OBJECT`](errors.md#unknown_object) when none has that name, and is no enum's underlying type, no `CAST` target and no `OBJECT`, `ARRAY` or `VECTOR` of a declaration.

### Characters in a bracketed name

A bracketed name is `[`, its characters and `]`, as SQL Server writes one. Every character stands for itself, including white space, punctuation, non-ASCII letters, `[` and `'`: `[ä ö]`, `[a;b--c]`, `[O'Brien]` and `[a[b]` are names, and `[ lead]` keeps its space. The exception is `]`. Two `]` in a row stand for one `]` of the name, and the first `]` that no other `]` follows closes the name. So `[a]]b]` is the name `a]b`, `[]]]` the name `]`, and `[x]].[y]` the one name `x].[y`.

A name is never empty, since `[]` is an [element marker or an empty array](#square-brackets-names-and-arrays). It is never white space alone by Unicode's whole [White_Space](../Protocol/framing.md#white-space) set, so `[ ]`, or a name of U+3000 alone, is a [`SYNTAX_ERROR`](errors.md#syntax_error) where a name stands. It never holds NUL, and text that ends before a name's closing `]` is a `SYNTAX_ERROR` too.

A field path reads `.` as its separator and `[` and `]` as its element markers, so a field name never holds any of them: `[Parent.Child]` is the path `[Parent].[Child]`. The name of a result's field, an output alias such as `AS [Total]`, never holds them either. A name a field path holds whole beside its fields never holds `[` or `]`: a subtype's, which a path names as its `SUBTYPE [name]` segment, and a relation alias, a common table expression's name or an array element's alias, each of which qualifies a path as its first segment (`[o].[Total]`).

Every other name may hold all of these characters, including a namespace's, a collection's, a type's and a user's: `[Core.Billing].[Tariff]` and `[Sales [EU]]].[Orders]`, the collection `Orders` in the namespace `Sales [EU]`. A collection whose name holds `[` or `]` qualifies its fields through an alias: `FROM [App].[a]]b] [t] WHERE [t].[Id] = 1`. The name of a type or an enum outside a namespace never begins with a bracketed name and a `.`, such as `[a].b`, written `[[a]].b]`, which would name the type `b` in the namespace `a`.

A client that writes names into MQL text, in a template or a code generator, writes a name as `[`, the name with each `]` doubled, and `]`: `O'Brien` as `[O'Brien]`, `a]b` as `[a]]b]` and `]` as `[]]]`. It refuses only a name that is empty, white space alone, holds NUL or is not well-formed UTF-16, none of which MQL reads as a name. The [conformance kit](../Protocol/conformance.md#namesjson) lists names with the text each is written as, and bracketed texts with the name each reads as.

## Strings

<a id="syntax-strings"></a>

Text is written in single quotes, and a single quote inside it is doubled:

```sql
FROM [Shop].[Customers]
WHERE [Name] = 'Chen Wei'
SELECT [Name], 'It''s ' || [Country] AS [Note];
```

Returns:

| Name | Note |
|---|---|
| 'Chen Wei' | 'It''s SE' |

- `''` is the empty string, and text in quotes keeps `(`, `;`, `--` and every other character as written.
- Double quotes are no string: `"Chen Wei"` is a [`SYNTAX_ERROR`](errors.md#syntax_error), `Unexpected character '"'`.
- The NUL character, U+0000, is refused everywhere in statement text, including strings, bracketed names and comments, with `SYNTAX_ERROR`. A `STRING` value that holds NUL travels as a [parameter](parameters.md), which carries every character of its text.
- Statement text is well-formed UTF-16 when a program hands it to the engine, and strict UTF-8 on the wire. An unpaired surrogate is a `SYNTAX_ERROR`, including inside a string or a bracketed name, while a surrogate pair such as an emoji is accepted.
- A string or a name may be as long as you like. The limits that bound a statement are in [limits](#limits).

## Numbers

<a id="syntax-numbers"></a>

Numbers are written in decimal: `42`, `3.14`, `99.99`. Hexadecimal, octal and scientific notation are no numbers: `0x1F` and `1e3` are a [`SYNTAX_ERROR`](errors.md#syntax_error).

- A number without a decimal point is an `INT64` when it fits one. A larger whole number, and every number written with a decimal point, is an exact `DECIMAL`.
- A number that `DECIMAL` cannot hold exactly is refused before the statement runs with [`INVALID_VALUE`](errors.md#invalid_value), `a numeric literal must be exactly representable as DECIMAL`. That includes a fraction so small that it would round to zero. Leading and trailing zeros are accepted while the value stays exact.
- A floating-point value outside that range travels as [numeric text or a typed parameter](document-literals.md#numeric-text).

## Special values

<a id="syntax-booleans--null--now"></a>

| Value | Meaning |
|-------|-------------|
| `TRUE`, `FALSE` | The two `BOOL` values, in any case. |
| `NULL` | No value. |
| `DEFAULT` | A field's declared default, or NULL when it declares none. It is a field's whole value in a written document or a SET list and nothing else ([DEFAULT](dml.md#default)). |
| `NOW` | The current UTC instant, in any case, wherever a `DATETIME` is expected ([NOW](#now)). |

### NOW

`NOW` takes its instant when the statement runs, never when it is parsed. It is accepted in `AS OF`, `IN BETWEEN`, `WHERE`, correlated subqueries, join conditions, window filters, computed projections, `VALID FROM`, `VALID TO`, `DELETE … AT` and `CANCEL VERSION AT`.

- One statement takes one instant: every `NOW`, `CURRENT_TIMESTAMP()` and `CURRENT_DATE()` of one run of a statement reads it, and the next run reads a new one. A statement the server keeps parsed reads the clock afresh each time it runs.
- `NOW` never goes backwards while the database is open, whatever the host's clock does, and never falls before the last commit the database recovered when it opened ([the database's time](temporal.md#the-databases-time-never-goes-backwards)).

## Letter case

<a id="syntax-case-sensitivity"></a>
<a id="case-sensitivity"></a>

Keywords are read in any case, and names compare without regard to case, so `from [shop].[products] where [sku] = 'ELE-2001' select [name]` is a query of `[Shop].[Products]`. A result names a field as its collection declares it, `Name`.

`STRING` values compare without regard to case too, by Unicode 16.0's simple lowercase mapping on every server: `'café' = 'CAFÉ'` matches, in `WHERE`, `ORDER BY`, an index and every other comparison ([string case-sensitivity](queries.md#string-case-sensitivity)). `EXACT_EQUALS(a, b)` compares two `STRING` values ordinally, with their case. It treats two NULL operands as equal and a NULL and a value as unequal, refuses arguments of other types, and changes neither `=` nor what an index finds:

```sql
FROM [Shop].[Customers]
WHERE [Name] = 'ADA LINDQVIST'
SELECT [Name], EXACT_EQUALS([Name], 'ADA LINDQVIST') AS [Exact];
```

Returns:

| Name | Exact |
|---|---|
| 'Ada Lindqvist' | FALSE |

<a id="syntax-binary-comparison"></a>
<a id="syntax-numeric-comparison"></a>
<a id="binary-comparison"></a>
<a id="numeric-comparison"></a>

How `BYTES`, numbers of different types, numeric text and the other types compare is in [comparison value notes](queries.md#comparison-value-notes), and how arithmetic chooses its type in [numeric promotion](queries.md#numeric-promotion).

## Comments

<a id="syntax-comments"></a>

A line comment starts with `--` and runs to the next line feed (U+000A) or carriage return (U+000D), or to the end of the text. No other character ends one, including U+0085, U+2028 and U+2029. A block comment is `/* ... */`, may span lines, and may nest up to 100 levels:

```sql
-- Products that are out of stock
FROM [Shop].[Products] /* every product /* nested */ is read */
WHERE [Stock] = 0
SELECT [Sku];
```

Returns:

| Sku |
|---|
| 'HOM-3002' |

- Comments separate tokens as white space does. Inside a string or a bracketed name, `--` and `/*` are text.
- A block comment that is never closed is a [`SYNTAX_ERROR`](errors.md#syntax_error), and one nested deeper than 100 levels is [`LIMIT_EXCEEDED`](errors.md#limit_exceeded).

## White space

MQL skips white space before a statement's first token and between tokens, and six characters are white space there: U+0020 (space) and U+0009 to U+000D (tab, line feed, vertical tab, form feed and carriage return). Line breaks and indentation never change what a statement means.

Any other character Unicode calls white space is refused outside a string, a bracketed name and a comment, including before a statement's first keyword, with [`SYNTAX_ERROR`](errors.md#syntax_error). That includes U+00A0 (no-break space), U+0085, U+2028 and U+3000 (ideographic space). A no-break space pasted from a web page or a word processor is the most common case: `Unexpected character ' '`.

## Multi-statement execution

<a id="syntax-multi-statement-scripts"></a>

A request carries one statement, which may end with one `;`. A second statement in the same request, an empty statement and a repeated `;` are refused with [`SYNTAX_ERROR`](errors.md#syntax_error).

The shell, Studio and the .NET client run a script of several statements by splitting it at each top-level `;` and sending each statement in order on one session, trimmed of the white space MQL skips. A `;` inside a string, a bracketed name, a comment, parentheses, an array literal or a trigger's `AS BEGIN ... END` body does not split the script, and the last statement may end without one. A script of comments alone runs nothing, and quoting or a comment left open is an error:

```sql
BEGIN TRANSACTION;
UPDATE [Shop].[Products] SET ([Stock]: [Stock] - 1) WHERE [Sku] = 'CMP-1101';
INSERT INTO [Shop].[Reviews] ([Sku]: 'CMP-1101', [Stars]: 5, [Text]: 'Quiet keys; a joy to type on.');
COMMIT;

FROM [Shop].[Products] WHERE [Sku] = 'CMP-1101' SELECT [Sku], [Stock];
```

Returns:

| Sku | Stock |
|---|---|
| 'CMP-1101' | 29 |

<a id="syntax-session-execution-ownership"></a>
<a id="session-execution-ownership"></a>

The statements of one session run one at a time, in the order they were sent ([session execution ownership](connecting.md#session-execution-ownership)).

## Limits

Three limits bound one statement's text. Each refusal comes before the statement runs.

| Limit | Refusal |
|---|---|
| 65,536 tokens, counting an array literal's elements and commas | [`LIMIT_EXCEEDED`](errors.md#limit_exceeded): `MQL statement exceeds the maximum of 65536 tokens at position <n>.` |
| 256 binary operators in all the statement's expressions together: every `AND` and `OR`, and every arithmetic, concatenation or comparison operator inside an expression | [`LIMIT_EXCEEDED`](errors.md#limit_exceeded): `Expression has too many operators (limit 256) at position <n>. Use IN (…) for large value sets instead of a long chain of AND / OR / arithmetic operators.` |
| 100 levels of nested block comments | [`LIMIT_EXCEEDED`](errors.md#limit_exceeded): `Block comment nesting exceeds 100 at position <n>.` |

The operator limit counts across the statement, so a `WHERE` of 200 `OR`s and a `SELECT` of 100 `+`s fail together. It bounds the filter of a [partial index](indexes.md) and every other expression a statement declares in the same way. Write a long list of values as `IN (...)`, which counts as one comparison.

## Details for tools that read MQL text

These rules matter to a program that reads statement text without running the parser, such as an editor, a script splitter or a template engine.

### Square brackets: names and arrays

A `[` opens a bracketed name, the element marker `[]` of a field path, or an array literal. The tokens before it decide which, and after `:` the start of the text after it decides too, so a scanner tells them apart without parsing the statement. At each `[` outside a string, a comment and a name, where white space and comments are no tokens, the first rule that holds decides:

1. Inside an array, right after its `[` or one of its commas: an array, a nested element (`[[1], [2]]`).
2. After `DEFAULT` or `VECTOR`: an array (`DEFAULT []`, `VECTOR[1, 0]`).
3. After `APPEND`, `INSERT` or `REPLACE`, in any case, that follows `(` or a comma: an array, the values of an [array edit](arrays.md#editing-arrays).
4. After `:`: an array when the text after the `[` begins as a value does, and a name otherwise. The rule looks past the [white space](#white-space) MQL skips, but not past a comment. A value begins with `]`, `[`, `(`, `'` or `@`, an ASCII digit, `-` before a digit or another `-`, or `/*`. It also begins with one of the words `TRUE`, `FALSE`, `NULL`, `DEFAULT`, `NOW`, `PIN`, `VECTOR` and `SUBTYPE`, in any case, when no ASCII letter, digit or `_` follows the word.
5. Anywhere else, `[]` that no other `]` follows is an element marker (`[Tags][]`), and every other `[` opens a name.

An array's elements are ordinary tokens, read by these same rules. A `]` closes the innermost array, and a `(` opens a document whose keys are names. A `)` while an array is the innermost open construct is a [`SYNTAX_ERROR`](errors.md#syntax_error), like a `]` where no array is open. A comment counts as a value's start, so `[Notes]: [/* first */ 'a']` is an array.

After `:` a copy from a field whose name begins as a value does is written in parentheses, `[Target]: ([1st])` or `[Total]: ([1st]) + 1`, since `[Target]: [1st]` is an array. An array after `:` that the statement goes on with `.` or an operator is refused with that advice, and the canonical printer parenthesizes every such copy.

### Reading white space without parsing

A reader of statement text that does not parse it skips the six white-space characters and comments, and reads any other character as a token of its own, so it agrees with the lexer on where every token begins. That holds for a reader that frames a script into statements, names a statement by its leading keyword or tells what a `[` opens. A client trims a statement it sends of these six characters and no others.

- A mask of credentials is the one reader that passes over the rest of Unicode's white space as well, so a password in a statement the lexer refuses for a no-break space is still masked ([`LIST AUDIT`](auth-admin.md#list-audit)).
- The [bracket rule after `:`](#square-brackets-names-and-arrays) looks past the six characters but not past a comment.
- A name of white space alone is judged by Unicode's whole [White_Space](../Protocol/framing.md#white-space) set ([characters in a bracketed name](#characters-in-a-bracketed-name)), as is all text a page calls blank, such as a connection URL's database ([client conventions](../Clients/conventions.md#white-space)).

## Common mistakes

<a id="usage-pitfalls"></a>

<a id="pitfall-block-comments-must-close"></a>

### Block comments must close

A `/*` without its `*/` comments out the rest of the text, and the statement fails with [`SYNTAX_ERROR`](errors.md#syntax_error) (`Unterminated block comment`). Close every block comment, including each nested one, or use `--` for a comment to the end of the line.

<a id="pitfall-there-is-no-if-exists-or-if-not-exists"></a>

### There is no `IF EXISTS` or `IF NOT EXISTS`

No MQL statement takes `IF EXISTS` or `IF NOT EXISTS`. `DROP COLLECTION IF EXISTS [Shop].[Old]`, `CREATE COLLECTION IF NOT EXISTS …` and `CREATE DATABASE IF NOT EXISTS [shop]` are parse errors:

```sql
-- fails with SYNTAX_ERROR
DROP COLLECTION IF EXISTS [Shop].[Old];
```

A `CREATE` of a name that is taken reports [`DUPLICATE_NAME`](errors.md#duplicate_name). A `DROP` or `ALTER` of a missing collection reports [`COLLECTION_NOT_FOUND`](errors.md#collection_not_found), and of any other missing object [`UNKNOWN_OBJECT`](errors.md#unknown_object). Check the catalog first, with `LIST DATABASE` for a database or a query of `[Mnemic].[Collections]`, which returns no row here:

```sql
FROM [Mnemic].[Collections] WHERE [Name] = '[Shop].[Old]' SELECT [Name];
```

Returns:

| Name |
|---|

A statement that fails inside a migration rolls the whole migration back ([migrations](migrations.md)).

<a id="pitfall-when-parser-errors-are-unhelpful"></a>
<a id="when-parser-errors-are-unhelpful"></a>

### Find where a statement fails to parse

Every parse error names a position, counted in characters from the start of the statement, which points at the token the parser could not read. To check text without running it, run `VALIDATE @text` with the text as the parameter `text`: it returns one row for each statement that does not parse, with the range of the failing token, its code and its message, and no rows for text that parses ([VALIDATE](editor-assistance.md#validate)).

## See also

- [Document literals](document-literals.md) — the `(...)` and `[...]` values of INSERT, UPDATE and REPLACE
- [Parameters](parameters.md) — values sent beside a statement's text
- [Reserved keywords](keywords.md) — every word MQL reads as a keyword
- [Errors](errors.md) — what each error code means
