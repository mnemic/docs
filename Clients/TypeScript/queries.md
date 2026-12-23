# Queries

Run a statement with `query` to stream its rows or with `execute` to get its whole answer, each row holding its fields and `Meta`.

These examples run on the sample database your [README](README.md#the-examples-collections) created.

## Read rows and run a statement

`query` streams a statement's rows, and `execute` sends a statement and returns its outcome once it ended:

```ts
import { createClient } from '@mnemic/client';

await using shop = createClient(process.env['MNEMIC_URL'] ?? '');

const products = shop.query(`FROM [Shop].[Products]
ORDER BY [Price] DESC
LIMIT 3
SELECT [Sku], [Price]`);
for await (const product of products) {
  console.log(product['Sku'], String(product['Price']));
}

const restocked = await shop.execute(`UPDATE [Shop].[Products]
SET ([Stock]: 24)
WHERE [Sku] = 'HOM-3002'`);
console.log(restocked.kind, restocked.affectedCount);

// Put the mug set's stock back.
await shop.execute(`UPDATE [Shop].[Products]
SET ([Stock]: 0)
WHERE [Sku] = 'HOM-3002'`);
```

It prints:

```text
ELE-2001 2490
CMP-1101 1490
CMP-1102 690
affected 1n
```

A row is a plain object of the statement's columns, in their order, holding exact values ([values](values.md)). A query without `SELECT` returns every field of the collection and then `Meta`, the row's revision and timestamps ([Meta fields](../../MqlReference/system-collections.md#meta-fields)). `all()` reads every row of a query into an array.

`execute` answers with the outcome's `kind`:

- `affected`, with the `affectedCount` of documents a write changed, a `bigint`.
- `done`, for a statement without a count, such as `BEGIN TRANSACTION`, whose `txId` names the transaction.
- `rows`, for a statement whose outcome is rows, such as a write's `RETURNING`, which it collects in `rows`.

## Values travel as parameters

A value reaches a statement only as a parameter, so no value can change what the statement means. The `mql` template turns each `${…}` into one:

```ts
import { createClient, mql } from '@mnemic/client';

await using shop = createClient(process.env['MNEMIC_URL'] ?? '');

const minimum = 1000;
const expensive = await shop.query(mql`FROM [Shop].[Products]
WHERE [Price] >= ${minimum}
ORDER BY [Sku]
SELECT [Sku]`).all();
console.log(expensive);
```

It prints:

```text
[ { Sku: 'CMP-1101' }, { Sku: 'ELE-2001' } ]
```

The template writes `@p1`, `@p2` and so on in place of the values, numbered from 1 in the order they appear, and sends the values beside the statement. A template interpolated into another is joined to it, and its values are still parameters:

```ts
import { createClient, mql } from '@mnemic/client';

await using shop = createClient(process.env['MNEMIC_URL'] ?? '');

const peripherals = mql`[Sku] STARTSWITH ${'CMP'}`;
const cheap = mql`[Price] < ${1000}`;
const found = await shop.query(mql`FROM [Shop].[Products]
WHERE ${peripherals} AND ${cheap}
ORDER BY [Sku]
SELECT [Sku]`).all();
console.log(found);
```

It prints:

```text
[ { Sku: 'CMP-1102' } ]
```

A joined template must read where it stands as it reads alone. The template refuses one that would read otherwise there, such as one whose name a `[` after a `:` would take for an array, or one that a `-` before it would turn into a comment.

Text with named parameters and an object of their values, without the `@`, is the other form:

```ts
import { createClient } from '@mnemic/client';

await using shop = createClient(process.env['MNEMIC_URL'] ?? '');

const text = `FROM [Shop].[Products]
WHERE [Sku] = @sku
SELECT [Name]`;
const [product] = await shop.query(text, { sku: 'ELE-2001' }).all();
console.log(product?.['Name']);
```

It prints:

```text
Aurora headphones
```

### Details

- The template's numbering skips every `@pN` its own text already uses outside its strings, bracketed names and comments. It compares by the exact name, since parameter names are case-sensitive, so a text's `@P1` leaves `@p1` free.
- The template reads its own text as MQL's lexer does: a `[` opens a name, an element marker or an array literal by the rules of [square brackets](../../MqlReference/syntax.md#square-brackets-names-and-arrays). So a `${…}` may stand wherever a parameter can, including as an element of an array literal, such as `[Tags]: [${first}, ${second}]` or `APPEND [${tag}]`.
- The template refuses a `${…}` inside a quoted string, a bracketed name or a comment, where no parameter can stand. So `WHERE [Name] = '${name}'` is an error rather than a quoted value. Write `WHERE [Name] = ${name}` instead.

## Names

A name of a collection or a field is no value and cannot be a parameter. `identifier` writes one into a template as text, each part in brackets and the parts joined by dots:

```ts
import { createClient, identifier, mql } from '@mnemic/client';

await using shop = createClient(process.env['MNEMIC_URL'] ?? '');

const collection = identifier('Shop', 'Products');
const column = identifier('Price');
const expensive = await shop.query(mql`FROM ${collection}
WHERE ${column} > ${1000}
ORDER BY [Sku]
SELECT [Sku], ${column}`).all();
for (const product of expensive) {
  console.log(product['Sku'], String(product['Price']));
}
```

It prints:

```text
CMP-1101 1490
ELE-2001 2490
```

`identifier` writes a name as MQL reads it between brackets ([characters in a bracketed name](../../MqlReference/syntax.md#characters-in-a-bracketed-name)). Every character stands for itself, including spaces, punctuation, `'`, `[` and letters of any script, and each `]` of the name is doubled. Only a name MQL reads as no name is refused, with a `TypeError`: an empty one, one of white space alone, one that holds NUL and one that is not well-formed UTF-16. `parseIdentifier` reads such text back into its names. `sameName` compares two names as MQL does, without regard to case by Unicode 16.0's mappings, whatever the runtime's own are:

```ts
import { identifier, parseIdentifier, sameName } from '@mnemic/client';

console.log(identifier("O'Brien", 'a]b').text);
console.log(parseIdentifier('[Sales [EU]]].[Orders]'));
console.log(sameName('Straße', 'STRAßE'), sameName('Straße', 'STRASSE'));
```

It prints:

```text
[O'Brien].[a]]b]
[ 'Sales [EU]', 'Orders' ]
true false
```

The template reads a bracketed name the same way, to the first `]` that no other `]` follows. So a name holding a `'` or a doubled `]` hides no parameter after it, and a `${…}` inside a name is refused. After a `:`, a `[` whose text begins as a value does opens an array. So a field copied there whose name begins that way, such as `[1st]` or `[TRUE]`, is written in parentheses, as in `[Flag]: (${identifier('TRUE')})`.

## Numbers

A JavaScript `number` binds as a `FLOAT64` and a `bigint` as an `INT64`, whatever the value. A parameter's type follows the JavaScript type, so a statement types the same whether a number happens to be whole or not. MQL takes a whole `FLOAT64` wherever an integer goes: in an integer field or key, in `LIMIT` and `SKIP` and as a function's count. It refuses a fraction there with [`INVALID_VALUE`](../../MqlReference/errors.md#invalid_value), so plain numbers work for ids, quantities and limits. Arithmetic with a number parameter is `FLOAT64` arithmetic, as it is in JavaScript: `${3} / 2` is 1.5.

Where an integer must stay exact, bind a `bigint`, or name the type with `int8`, `int16`, `int32` or `int64`. `float64` and `guid` name theirs too. `float32` holds a number to a `FLOAT32`'s value. It refuses a number no `FLOAT32` holds exactly unless `{ round: true }` asks for the nearest. It sends the `FLOAT64` of that value, since no parameter carries a `FLOAT32` ([floating point](../../Protocol/values.md#floating-point)):

```ts
import { createClient, int32, int64, mql } from '@mnemic/client';

await using shop = createClient(process.env['MNEMIC_URL'] ?? '');

const [row] = await shop.query(mql`FROM SERIES 1 TO 2 [s]
SELECT ${int64(2n ** 62n)} + 1 AS [Big], ${int32(7)} / 2 AS [Half]`).all();
console.log(row?.['Big'], row?.['Half']);
```

It prints:

```text
4611686018427387905n 3n
```

An `INT64` column read back is a `bigint`, which does not mix with `number` in arithmetic. `Number(value)` converts one whose size allows it. A revision for `EXPECTED REVISION` binds as the `bigint` read from `[Meta].[Revision]`.

## Streaming rows

A query's rows arrive as the server sends them. Once a result holds 1,024 rows or 4 MiB of rows that the application has not read, whichever comes first, the connection stops reading. So the server waits for a slow reader instead of the application's memory filling. Leaving the loop early, with `break` or an exception, cancels the rest of the statement:

```ts
import { createClient } from '@mnemic/client';

await using shop = createClient(process.env['MNEMIC_URL'] ?? '');

let read = 0;
const steps = shop.query(`FROM SERIES 0 TO 1000000 [s]
SELECT [Value]`);
for await (const step of steps) {
  read++;
  if (step['Value'] === 3n) {
    break;
  }
}
console.log(`Stopped after ${read} rows.`);
```

It prints:

```text
Stopped after 4 rows.
```

### Details

- A connection that stopped reading for a result reads again once the result holds fewer than 512 rows and less than 2 MiB.
- A result is read once, to its end or until the loop leaves it.
- A query left before it was sent is never sent, and its `summary()` rejects with an `AbortError`.
- A result that nobody reads keeps its connection from reading the answers behind it.
- `schema()` returns the result's columns once they arrived, and `summary()` how the answer ended.
- An error that ends a query is thrown where the rows are read, and the rows before it are not a result.

## Typed rows

An application reads rows into types it writes itself, through a decoder that holds each row to the type's shape ([your own types](types.md#a-collections-type)), or into the same types written from the database's catalog by [code generation](codegen.md).

## Nested documents

A field can hold an object of fields of its own or an array of values, and a statement writes and reads them as it does any other field. Each of the sample's products carries its tags in the array `[Tags]` and, where they are known, its dimensions in the object `[Dimensions]`.

A document literal writes an object as its fields in parentheses and an array as its elements in square brackets, and each value inside them may be a parameter ([document literals](../../MqlReference/document-literals.md)). A JavaScript object or array is no parameter and is refused ([binding values](values.md#binding-values)). A row holds an object as a plain object of its fields, an array as an array of its elements and a `NULL` object as `null` ([nested objects and arrays](types.md#nested-objects-and-arrays)).

This program gives the coffee set your first program added its tags and its dimensions, then reads the products back:

```ts
import { createClient, mql } from '@mnemic/client';

await using shop = createClient(process.env['MNEMIC_URL'] ?? '');

const size = { width: 120, height: 240, depth: 160 };
await shop.execute(mql`UPDATE [Shop].[Products]
SET (
  [Tags]: [${'kitchen'}, ${'coffee'}],
  [Dimensions]: ([Width]: ${size.width}, [Height]: ${size.height}, [Depth]: ${size.depth}))
WHERE [Sku] = ${'HOM-3001'}`);

const products = shop.query(`FROM [Shop].[Products]
WHERE [Sku] STARTSWITH 'HOM'
ORDER BY [Sku]
SELECT [Sku], [Tags], [Dimensions]`);
for await (const product of products) {
  console.log(product['Sku'], product['Tags'], product['Dimensions']);
}

// Put the coffee set back as the README made it.
await shop.execute(`UPDATE [Shop].[Products]
SET ([Tags]: [], [Dimensions]: NULL)
WHERE [Sku] = 'HOM-3001'`);
```

It prints:

```text
HOM-3001 [ 'kitchen', 'coffee' ] { Width: 120, Height: 240, Depth: 160 }
HOM-3002 [] null
```

A path of names reads a field inside an object, such as `[Dimensions].[Width]`, which is `null` where the object is `NULL`. Selected with `AS` it is a column of its own, and selected without `AS` the row holds the whole object it is in. `[]` after an array's name tests its elements, so `[Tags][] = 'wireless'` matches a product any of whose tags is `wireless` ([array queries](../../MqlReference/arrays.md)):

```ts
import { createClient, mql } from '@mnemic/client';

await using shop = createClient(process.env['MNEMIC_URL'] ?? '');

const wireless = await shop.query(mql`FROM [Shop].[Products]
WHERE [Tags][] = ${'wireless'}
ORDER BY [Sku]
SELECT [Sku], [Dimensions].[Width] AS [Width]`).all();
console.log(wireless);
```

It prints:

```text
[ { Sku: 'CMP-1102', Width: null }, { Sku: 'ELE-2001', Width: 180 } ]
```

`ALTER` edits an array in its document, element by element in the order its edits are written, without sending the whole array back ([editing arrays](../../MqlReference/arrays.md#editing-arrays)). This edit takes `usb-c` off the mouse and gives it `ergonomic` once, however often it runs:

```ts
import { createClient, mql } from '@mnemic/client';

await using shop = createClient(process.env['MNEMIC_URL'] ?? '');

const [added, removed] = ['ergonomic', 'usb-c'];
await shop.execute(mql`UPDATE [Shop].[Products]
SET (ALTER [Tags] (
  DELETE AS [tag] WHERE [tag] = ${added} OR [tag] = ${removed},
  APPEND [${added}]))
WHERE [Sku] = ${'CMP-1102'}`);
const [mouse] = await shop.query(mql`FROM [Shop].[Products]
WHERE [Sku] = ${'CMP-1102'}
SELECT [Tags]`).all();
console.log(mouse?.['Tags']);

// Edit the tags back, so the sample stays as the README made it.
await shop.execute(mql`UPDATE [Shop].[Products]
SET (ALTER [Tags] (
  DELETE AS [tag] WHERE [tag] = ${added},
  APPEND [${removed}]))
WHERE [Sku] = ${'CMP-1102'}`);
```

It prints:

```text
[ 'wireless', 'ergonomic' ]
```

## Request options

Beside a statement, a request can ask for the total number of rows, a page of them and their [read sources](#read-sources) ([request options](../../MqlReference/connecting.md#request-options)). None of these changes what the statement computes:

```ts
import { createClient } from '@mnemic/client';

await using shop = createClient(process.env['MNEMIC_URL'] ?? '');

const statement = `FROM [Shop].[Products]
ORDER BY [Sku]
SELECT [Sku]`;
const page = shop.query(statement, undefined, {
  includeTotalCount: true,
  page: { offset: 0, limit: 1 },
});
const skus = (await page.all()).map((row) => row['Sku']);
console.log(`${skus.join(', ')}, the first of ${String((await page.summary()).totalCount)}`);
```

It prints:

```text
CMP-1101, the first of 5
```

`includeTotalCount` puts the number of rows the statement returns, all its pages together, in the summary's `totalCount`, and `page` sends at most `limit` of its rows, from `offset` on.

## Read sources

`readSources: true` asks the server which read each column of a statement's rows came from ([read sources](../../MqlReference/read-sources.md)). Asking for them changes no row. A statement that reads no rows, such as a write, refuses the request with [`FEATURE_NOT_SUPPORTED`](../../MqlReference/errors.md#feature_not_supported):

```ts
import { createClient } from '@mnemic/client';

await using shop = createClient(process.env['MNEMIC_URL'] ?? '');

const statement = `FROM [Shop].[Products]
ORDER BY [Sku]
SELECT [Sku], [Price]`;
const { schema } = await shop.execute(statement, undefined, { readSources: true });
const sources = schema?.readSources;
console.log(sources?.reads.map((read) => read.mode));
for (const entry of sources?.entries ?? []) {
  console.log(`column ${entry.path.join('.')} from read ${entry.reads.join(', ')}`);
}
```

It prints:

```text
[ 'Current' ]
column 0 from read 0
column 1 from read 0
```

The read sources arrive once, in the result schema's `readSources`, which is `null` when the request did not ask. A query's result has them in its `schema()` too, once its columns arrived.

- `reads` holds each read. Its `mode` says how it chose its versions: `Current`, `AsOf` an instant, over a `Range`, or another way. Its `at`, or its `from` and `to`, are the instant or the bounds it resolved, in UTC ticks.
- A read's `collectionId` names the collection it read, and its `validFrom` and `validTo` where its `Meta.ValidFrom` and `Meta.ValidTo` lie in each row, as column positions.
- `entries` holds each place in the rows, by its `path` of column positions, with the `reads` its values came from.

## Statement answers

A server's plugins can set values on the answer to a statement, such as a position a later read can wait for. The `onStatementAnswered` option receives each answer, the values among them:

```ts
import { connect, MnemicError } from '@mnemic/client';

await using shop = await connect(process.env['MNEMIC_URL'] ?? '', {
  onStatementAnswered: ({ mql, succeeded, annotations }) => {
    console.log(`${mql}: ${succeeded ? 'succeeded' : 'failed'}, ${annotations.size} values`);
  },
});

await shop.execute('FROM [Shop].[Products]');
try {
  await shop.execute('FROM [Shop].[Missing]');
} catch (error) {
  if (!(error instanceof MnemicError)) {
    throw error;
  }
  console.log(error.code);
}
```

It prints:

```text
FROM [Shop].[Products]: succeeded, 0 values
FROM [Shop].[Missing]: failed, 0 values
COLLECTION_NOT_FOUND
```

The sample server runs no plugin that sets values, so each answer carries none. `annotations` is a `Map` from each value's name, a plugin's namespace, a dot and a name, such as `sample.position`, to a `bigint`, a `boolean` or a `string`.

### Details

- It is called once for every statement whose answer arrived, the ones a transaction, a batch and a subscription send for you among them. A statement whose connection ended before its answer is not reported.
- It is called before the promise of the call that sent the statement settles, or before its rows end, while the client reads the connection. So it returns quickly. What it throws, or rejects with, is dropped.
- `createClient` takes the same option.

## See also

- [Queries](../../MqlReference/queries.md) — `FROM`, `WHERE`, `ORDER BY` and `SELECT` in MQL.
- [Parameters](../../MqlReference/parameters.md) — how a statement names its values.
- [Statements from templates](../conventions.md#statements-from-templates) — the rule every client's templates follow.
- [Values](values.md) — the JavaScript type of each value.
- [Your own types](types.md) — rows read into types of your own.
- [StatementAnnotations](../../Protocol/requests.md#statementannotations) — the frame that carries the values, and [statement answers](../conventions.md#statement-answers), the rule every client follows.
