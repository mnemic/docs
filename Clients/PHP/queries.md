# Queries

Run a statement with `query` to stream its rows, or with `execute` to learn how it ended.

A query without a `SELECT` returns every field of the collection and then `Meta`, the version's revision, timestamps and validity ([Meta fields](../../MqlReference/system-collections.md#meta-fields)). These examples run on the sample database your [README](README.md#the-examples-collections) created.

## Read rows and run a statement

`query` returns the rows as they arrive, and `execute` runs a statement to its end and returns its `Outcome`:

```php title="query.php"
<?php

declare(strict_types=1);

use Mnemic\Connection;

require __DIR__ . '/vendor/autoload.php';

$shop = Connection::connect((string) getenv('MNEMIC_URL'));
$products = $shop->query(
    'FROM [Shop].[Products]
    ORDER BY [Price] DESC
    SELECT [Sku], [Price]',
);
foreach ($products as $product) {
    echo $product['Sku'], ' ', $product['Price'], "\n";
}
$updated = $shop->execute(
    'UPDATE [Shop].[Customers]
    SET ([Email]: @email)
    WHERE [Id] = @id',
    ['email' => 'chen@example.com', 'id' => 3],
);
echo $updated->affectedCount, " customer updated\n";
// Clear the address again, so the sample stays as the README made it.
$shop->execute(
    'UPDATE [Shop].[Customers]
    SET ([Email]: NULL)
    WHERE [Id] = 3',
);
$shop->close();
```

```shell
php query.php
```

It prints:

```text
ELE-2001 2490
CMP-1101 1490
CMP-1102 690
HOM-3001 540
HOM-3002 290
1 customer updated
```

### Details

- A `Mnemic\Protocol\Row` reads a column by name or by position, `$row['Sku']` or `$row[0]`, as `get` does, and refuses a column the result does not have. `names()` lists the columns, `values()` gives the values in order and `toArray()` by name.
- `execute` returns an `Outcome`. Its `kind` is `OutcomeKind::Affected` for a statement that counts the documents it changed, whose number is `affectedCount`.
- `OutcomeKind::Done` is the kind of a statement that counts none, such as `BEGIN TRANSACTION`, whose `transactionId` names the transaction.
- `OutcomeKind::Rows` is the kind of a statement that answered with rows, which `execute` reads, counts in `rowCount` and drops. `statementOutcome` is set when those rows are a statement's outcome, such as a write's `RETURNING`.
- `query` returns `Rows`, whose `outcome()` is the same once the rows ran out.

## Values travel as parameters

A value reaches a statement only as a parameter, so no value can change what the statement means. The text names each parameter with `@`, and the array after the statement gives each value under its name, without the `@`:

```php title="parameters.php"
<?php

declare(strict_types=1);

use Mnemic\Connection;
use Mnemic\Decimal;
use Mnemic\Statement;

require __DIR__ . '/vendor/autoload.php';

$shop = Connection::connect((string) getenv('MNEMIC_URL'));
$expensive = $shop->query(
    'FROM [Shop].[Products]
    WHERE [Price] >= @minimum
    ORDER BY [Sku]
    SELECT [Sku]',
    ['minimum' => Decimal::fromInt(1000)],
);
foreach ($expensive as $product) {
    echo $product['Sku'], "\n";
}

$stocked = Statement::of(
    'FROM [Shop].[Products]
    WHERE [Stock] BETWEEN @low AND @high
    SELECT [Sku]',
    ['low' => 10, 'high' => 20],
);
echo $shop->execute($stocked)->rowCount, " product with 10 to 20 in stock\n";
$shop->close();
```

```shell
php parameters.php
```

It prints:

```text
CMP-1101
ELE-2001
1 product with 10 to 20 in stock
```

A `Statement` holds text and its parameters together. Parameters given beside it join its own, and a name bound twice is refused. A parameter's MQL type follows the PHP type of its value, never the value itself: an `int` binds as an `INT64`, a `string` as a `STRING` and a `Decimal` as a `DECIMAL`, and `Typed` names another type ([binding values](values.md#binding-values)). A key that is an `int` names the parameter of its decimal text.

## Building a statement

PHP has no tagged template, so a statement composed of parts goes through a `StatementBuilder`, from `Statement::builder()`. `text` appends MQL as written, `name` appends a bracketed name, and `value` a value bound as a parameter, which `build` names `@p1`, `@p2` and so on:

```php title="builder.php"
<?php

declare(strict_types=1);

use Mnemic\Connection;
use Mnemic\Decimal;
use Mnemic\Statement;

require __DIR__ . '/vendor/autoload.php';

$inStock = Statement::builder()->name('Stock')->text(' > ')->value(0);
$cheap = Statement::builder()->name('Price')->text(' < ')->value(Decimal::fromInt(1000));
$statement = Statement::builder()
    ->text('FROM ')->name('Shop', 'Products')
    ->text("\nWHERE ")->append($inStock)->text(' AND ')->append($cheap)
    ->text("\nORDER BY [Sku]")
    ->text("\nSELECT [Sku]")
    ->build();
echo $statement->text, "\n";

$shop = Connection::connect((string) getenv('MNEMIC_URL'));
foreach ($shop->query($statement) as $product) {
    echo $product['Sku'], "\n";
}
$shop->close();
```

```shell
php builder.php
```

It prints:

```text
FROM [Shop].[Products]
WHERE [Stock] > @p1 AND [Price] < @p2
ORDER BY [Sku]
SELECT [Sku]
CMP-1102
HOM-3001
```

### Details

- `build` reads the text as MQL's lexer does, each `[` opening a name, an element marker or an array literal as [square brackets](../../MqlReference/syntax.md#square-brackets-names-and-arrays) decide.
- It places a value wherever a parameter can stand, including inside an array literal: `->text('SET ([Tags]: [')->value($first)->text(', ')->value($second)->text('])')`. An array edit's `APPEND [`, `INSERT [` and `REPLACE [` take values as any other place does, and a name holding `'` or a doubled `]` hides no value after it.
- It refuses with a `ValueException` a value inside a quoted string, a bracketed name or a comment, where no parameter can stand, and one touching a name or another value. `->text("WHERE [Name] = '")->value($name)->text("'")` is an error rather than a quoted value, and `->text('WHERE [Name] = ')->value($name)` is the way to write it.
- `parameter('limit', $value)` binds a named parameter the text writes as `@limit`, and `append` adds another builder's parts, its values still parameters.
- The numbering skips every `@pN` the text already uses and every parameter bound by name, so a builder's values combine with named parameters of your own, including `@p2`.

## Names

The name of a collection or a field is no value and cannot be a parameter. The builder's `name` writes one as text, each part in brackets and the parts joined by dots, and `Mnemic\Mql\BracketedName::write` brackets one part. A name is written as MQL reads it between brackets ([characters in a bracketed name](../../MqlReference/syntax.md#characters-in-a-bracketed-name)): every character stands for itself, and each `]` is doubled, so `O'Brien` is `[O'Brien]` and `a]b` is `[a]]b]`.

`Mnemic\Mql\Scanner` reads a statement's text by MQL's lexical rules without parsing it, as the builder places values by it and `subscribe` and telemetry read a statement's first word by it:

```php title="names.php"
<?php

declare(strict_types=1);

use Mnemic\Mql\BracketedName;
use Mnemic\Mql\Scanner;

require __DIR__ . '/vendor/autoload.php';

echo BracketedName::write("O'Brien"), ' ', BracketedName::write('a]b'), "\n";
[$namespace, $name] = BracketedName::readQualified('[Shop].[Odd]]names]');
echo $namespace, ' and ', $name, "\n";

$mql = "UPDATE [Shop].[Products]
    SET ([Name]: '@not a parameter')
    WHERE [Sku] = @sku -- @this";
$scan = Scanner::scan($mql);
foreach ($scan->parameters as [$at, $parameter]) {
    echo '@', $parameter, ' at byte ', $at, "\n";
}
foreach ($scan->regions as $region) {
    $text = substr($mql, $region->start, $region->end - $region->start);
    echo $region->place, ': ', $text, "\n";
}
echo Scanner::leadingWord("-- a comment first\nsubscribe TO [Shop].[Products]"), "\n";
```

```shell
php names.php
```

It prints:

```text
[O'Brien] [a]]b]
Shop and Odd]names
@sku at byte 80
bracketed name: [Shop]
bracketed name: [Products]
bracketed name: [Name]
quoted string: '@not a parameter'
bracketed name: [Sku]
comment: -- @this
subscribe
```

### Details

- Only a name MQL reads as none is refused, with a `NameException`: an empty one, one of white space alone, one holding NUL and one that is not strict UTF-8.
- `build` places a name only where MQL reads one. After a `:`, where a `[` would open an array, a name such as `1st` is written in parentheses, `[Copy]: ([1st])`, the same field. A name inside a string or a comment, or where MQL reads an array anyway, is an error. Text you join from your own names with `.` is sent as written.
- `BracketedName::read` reads a text that is exactly one bracketed name back into its name. `readQualified` reads a catalog's name, `[Namespace].[Name]` or `[Name]`, into its namespace, empty for `[Name]`, and its name. `isFieldName` and `isSubtypeName` say whether a field, or a subtype, may take a name. Each refuses a name MQL reads as none, and a text that is no bracketed name, with a `NameException`, whose `rule` is the `NameRule` it breaks.
- `Scanner::scan` returns a `Scan` of the `Bracket`s, what each `[` outside a string, a comment and a name opens, `BracketKind::Name`, `Element` or `Array`, with its byte offsets. It also holds the `Region`s, each quoted string, bracketed name and comment, and the `parameters` the text names, each with the byte offset of its `@`. Its `unclosed` is the place the text ends inside, if any, which `placeAt` names for any byte offset.
- `leadingWord` is the word a statement begins with, past the white space MQL skips and its comments, and `firstToken` the byte offset of its first token ([a statement's first word](../conventions.md#a-statements-first-word)).

## Streaming rows

A query's rows arrive as the program iterates them: the connection reads the next row only when the loop asks for it, so the server waits for a slow reader instead of the program's memory filling. Leaving the loop before the rows end, by `break`, `return` or an exception, cancels the rest of the statement, and so does `close()`. `outcome()` then reports what the server did, a query's rows stopped early as a `CancelledException`:

```php title="stream.php"
<?php

declare(strict_types=1);

use Mnemic\Connection;
use Mnemic\Exception\CancelledException;

require __DIR__ . '/vendor/autoload.php';

$shop = Connection::connect((string) getenv('MNEMIC_URL'));
$steps = $shop->query(
    'FROM SERIES 0 TO 1000000 [s]
    SELECT [Value]',
);
foreach ($steps as $step) {
    if ($step['Value'] === 3) {
        break;
    }
}
try {
    $steps->outcome();
} catch (CancelledException) {
    echo "Stopped early, so the query was cancelled\n";
}
echo $shop->execute('FROM [Shop].[Products]')->rowCount, " products on the same connection\n";
$shop->close();
```

```shell
php stream.php
```

It prints:

```text
Stopped early, so the query was cancelled
5 products on the same connection
```

### Details

- `close()` reads the statement's answer to the end before it returns. A loop left early reads nothing as PHP ends it: its answer is read by the statement that runs on the connection next, by `outcome()`, or, under the [Revolt waiter](connecting.md#blocking-or-fibers), by the event loop at once.
- A completed write's `RETURNING` is reported as its outcome, never as cancelled ([cancellation](cancellation.md)).
- Rows are read once: a second loop over the same `Rows` is refused. `toList()` reads every row into a list, `schema()` describes the result's columns and `columns()` names them.
- An error that ends a query is thrown where the next row is read. The rows read before it stay delivered, and are not a whole result.
- A statement sent on the same connection while an earlier result's rows are still unread makes the connection read, and hold, those rows while it waits for its own answer. Read a result or close it before you rely on the memory its rows take.
- Rows a program drops without reading them to their end or closing them are read to their terminal frame and dropped, and their outcome is lost.

## Rows into models

`Rows::as(Model::class)` decodes each row into a class you write as it streams, and refuses a row of another shape. [Your own types](types.md#a-collections-type) shows how a class takes a collection's rows, and [code generation](codegen.md) writes such classes from the database's catalog.

## Nested documents

A field can hold an object of fields of its own, and an array of values: each product of `[Shop].[Products]` has its `[Tags]`, and may have its `[Dimensions]`. A row holds an `OBJECT` as an array of its fields by name, `null` where the object is NULL, and an `ARRAY` as a list of its elements ([values](values.md)). A document literal writes an object as its fields in parentheses, each value a parameter ([document literals](../../MqlReference/document-literals.md)):

```php title="nested.php"
<?php

declare(strict_types=1);

use Mnemic\Connection;

require __DIR__ . '/vendor/autoload.php';

$shop = Connection::connect((string) getenv('MNEMIC_URL'));
$shop->execute(
    'UPDATE [Shop].[Products]
    SET ([Dimensions]: ([Width]: @width, [Height]: @height, [Depth]: @depth))
    WHERE [Sku] = @sku',
    ['width' => 440, 'height' => 40, 'depth' => 130, 'sku' => 'CMP-1101'],
);
$products = $shop->query(
    'FROM [Shop].[Products]
    ORDER BY [Sku]
    SELECT [Sku], [Tags], [Dimensions]',
);
foreach ($products as $product) {
    $size = $product['Dimensions'];
    $dimensions = $size === null
        ? 'no dimensions'
        : "{$size['Width']} x {$size['Height']} x {$size['Depth']}";
    echo $product['Sku'], ' [', implode(', ', $product['Tags']), '] ', $dimensions, "\n";
}
// Take the dimensions away again, so the sample stays as the README made it.
$shop->execute(
    "UPDATE [Shop].[Products]
    SET ([Dimensions]: NULL)
    WHERE [Sku] = 'CMP-1101'",
);
$shop->close();
```

```shell
php nested.php
```

It prints:

```text
CMP-1101 [usb-c] 440 x 40 x 130
CMP-1102 [wireless, usb-c] no dimensions
ELE-2001 [wireless] 180 x 200 x 80
HOM-3001 [] no dimensions
HOM-3002 [] no dimensions
```

A PHP array or object is no parameter and is refused ([binding values](values.md#binding-values)). A class you write reads an object into a class of its fields, and an array into a list ([nested objects and arrays](types.md#nested-objects-and-arrays)).

A path of names reads a field inside an object, such as `[Dimensions].[Width]`, which is NULL where the object is. Selected with `AS`, it is a column of its own. `[]` after an array's name tests its elements, so `[Tags][] = @tag` matches a product any of whose tags is the parameter's ([array queries](../../MqlReference/arrays.md)):

```php title="wireless.php"
<?php

declare(strict_types=1);

use Mnemic\Connection;

require __DIR__ . '/vendor/autoload.php';

$shop = Connection::connect((string) getenv('MNEMIC_URL'));
$wireless = $shop->query(
    'FROM [Shop].[Products]
    WHERE [Tags][] = @tag
    ORDER BY [Sku]
    SELECT [Sku], [Dimensions].[Width] AS [Width]',
    ['tag' => 'wireless'],
);
foreach ($wireless as $product) {
    $width = $product['Width'];
    echo $product['Sku'], $width === null ? ' has no dimensions' : " is {$width} wide", "\n";
}
$shop->close();
```

```shell
php wireless.php
```

It prints:

```text
CMP-1102 has no dimensions
ELE-2001 is 180 wide
```

`ALTER` in an `UPDATE`'s `SET` edits an array in its document, element by element in the order its edits are written, without sending the whole array back ([editing arrays](../../MqlReference/arrays.md#editing-arrays)). Here `APPEND` adds a tag at the end, and `DELETE … WHERE` removes every element its condition matches, the element named by its alias. A second edit then puts the tags back as the sample has them, so the examples after this one read the sample's tags:

```php title="tags.php"
<?php

declare(strict_types=1);

use Mnemic\Connection;

require __DIR__ . '/vendor/autoload.php';

$shop = Connection::connect((string) getenv('MNEMIC_URL'));
$mouse = ['add' => 'ergonomic', 'remove' => 'usb-c', 'sku' => 'CMP-1102'];
$shop->execute(
    'UPDATE [Shop].[Products]
    SET (ALTER [Tags] (APPEND [@add], DELETE AS [tag] WHERE [tag] = @remove))
    WHERE [Sku] = @sku AND NOT ([Tags][] = @add)',
    $mouse,
);
$tags = $shop->query(
    'FROM [Shop].[Products]
    WHERE [Sku] = @sku
    SELECT [Tags]',
    ['sku' => $mouse['sku']],
)->toList()[0]['Tags'];
echo implode(', ', $tags), "\n";

$shop->execute(
    'UPDATE [Shop].[Products]
    SET (ALTER [Tags] (DELETE AS [tag] WHERE [tag] = @add, APPEND [@remove]))
    WHERE [Sku] = @sku AND NOT ([Tags][] = @remove)',
    $mouse,
);
$shop->close();
```

```shell
php tags.php
```

It prints:

```text
wireless, ergonomic
```

A program that builds an object or an array from values of its own writes each of them as a parameter inside the literal, as the statement builder places them, including inside an array literal ([building a statement](#building-a-statement)).

## Request options

Beside a statement, a request can ask for the total number of rows, a page of them and their [read sources](#read-sources), passed as a `Mnemic\Protocol\RequestOptions` ([request options](../../MqlReference/connecting.md#request-options)). None of these changes what the statement computes:

```php title="page.php"
<?php

declare(strict_types=1);

use Mnemic\Connection;
use Mnemic\Protocol\RequestOptions;

require __DIR__ . '/vendor/autoload.php';

$shop = Connection::connect((string) getenv('MNEMIC_URL'));
$options = new RequestOptions(includeTotalCount: true, pageOffset: 0, pageLimit: 2);
$page = $shop->query(
    'FROM [Shop].[Products]
    ORDER BY [Sku]
    SELECT [Sku]',
    [],
    $options,
);
foreach ($page as $product) {
    echo $product['Sku'], "\n";
}
echo $page->outcome()->totalCount, " products in all\n";
$shop->close();
```

```shell
php page.php
```

It prints:

```text
CMP-1101
CMP-1102
5 products in all
```

`includeTotalCount` puts the number of rows the statement returns, all its pages together, in the outcome's `totalCount`, which is there once the rows ran out. `pageOffset` and `pageLimit` send at most `pageLimit` of its rows, from `pageOffset` on.

## Read sources

A query asked for its read sources reports, once for its whole result, the reads it made and which of them each column's values came from ([read sources](../../MqlReference/read-sources.md)). `new RequestOptions(readSources: true)` asks for them, and they arrive in the result's schema, `$rows->schema()->readSources`, a `Mnemic\Protocol\Schema\ReadSources` that is `null` when the request did not ask:

```php title="sources.php"
<?php

declare(strict_types=1);

use Mnemic\Connection;
use Mnemic\Protocol\RequestOptions;
use Mnemic\Protocol\Schema\ReadEntryKind;

require __DIR__ . '/vendor/autoload.php';

$shop = Connection::connect((string) getenv('MNEMIC_URL'));
$rows = $shop->query(
    'FROM [Shop].[Products]
    WHERE [Sku] = @sku
    SELECT [Sku], [Price]',
    ['sku' => 'ELE-2001'],
    new RequestOptions(readSources: true),
);
$columns = $rows->columns();
$sources = $rows->schema()?->readSources;
foreach ($rows as $row) {
    echo $row['Sku'], ' ', $row['Price'], "\n";
}
foreach ($sources->entries ?? [] as $entry) {
    $read = $sources->reads[$entry->reads[0]];
    $collection = $shop->query(
        'FROM [Mnemic].[Collections]
        WHERE [CollectionId] = @id
        SELECT [Name]',
        ['id' => $read->collectionId],
    )->toList()[0]['Name'] ?? 'no stored collection';
    $how = $entry->kind === ReadEntryKind::Computed ? 'computed' : 'as stored';
    $column = $columns[$entry->path[0]];
    echo $column, ' comes from ', $collection, ', ', $how, ', read ', $read->mode->name, "\n";
}
$shop->close();
```

```shell
php sources.php
```

It prints:

```text
ELE-2001 2490
Sku comes from [Shop].[Products], as stored, read Current
Price comes from [Shop].[Products], as stored, read Current
```

### Details

- `reads` are the reads, each a `Read` with its `mode`, a `ReadMode`: `Current`, `AsOf`, `Range`, `LastPer`, `PerRow` or `Unknown`.
- A read's `at` is the instant of an `AS OF` read, and `from` and `to` the range of an `IN BETWEEN` one, `LAST PER` or not, in ticks of 100 nanoseconds since 0001-01-01 UTC, `null` where the mode has none.
- A read's `collectionId` is the one `[Mnemic].[Collections]` lists as `CollectionId`, and `0` for a relation that is no stored collection, such as a system collection or a series. Its `validFrom` and `validTo` are the paths of its version bounds in the rows, empty where the rows hold none.
- `entries` are the places in the rows, each a `ReadEntry` with its `path` of ordinals through the schema's fields, the first a column's. Its `kind` is `ReadEntryKind::Row` for values passed unchanged from one row or `ReadEntryKind::Computed` for values computed from several, and `reads` holds the indexes of its reads.
- Asking for them changes no row. A statement that reads no rows, such as a write, is refused with [`FEATURE_NOT_SUPPORTED`](../../MqlReference/errors.md#feature_not_supported) when it asks for them.

## Statement answers

A server's plugins can set values on the answer to a statement, such as a position a later read can wait for. The function you give `ConnectionOptions` as `onStatementAnswered` receives each answer as a `StatementAnswer`, the values among them:

```php title="answers.php"
<?php

declare(strict_types=1);

use Mnemic\Connection;
use Mnemic\ConnectionOptions;
use Mnemic\Exception\ServerException;
use Mnemic\StatementAnswer;

require __DIR__ . '/vendor/autoload.php';

$options = new ConnectionOptions(
    onStatementAnswered: static function (StatementAnswer $answer): void {
        $how = $answer->succeeded ? 'succeeded' : 'failed';
        echo $answer->mql, ': ', $how, ', ', count($answer->annotations), " values\n";
    },
);
$shop = Connection::connect((string) getenv('MNEMIC_URL'), $options);
$shop->execute('FROM [Shop].[Products]');
try {
    $shop->execute('FROM [Shop].[Missing]');
} catch (ServerException $error) {
    echo $error->errorCode, "\n";
}
$shop->close();
```

```shell
php answers.php
```

It prints:

```text
FROM [Shop].[Products]: succeeded, 0 values
FROM [Shop].[Missing]: failed, 0 values
COLLECTION_NOT_FOUND
```

The sample server runs no plugin that sets values, so each answer carries none. `annotations` is an array from each value's name, a plugin's namespace, a dot and a name, such as `sample.position`, to an `int`, a `bool` or a string.

### Details

- The function is called once for every statement whose answer arrived, the ones a transaction, a batch and a subscription send for you among them. A statement whose connection ended before its answer is not reported.
- It is called before the call that sent the statement returns, or before its rows end, while the client reads the connection. So it returns quickly. What it throws is dropped. A statement it sends on the connection that calls it throws an `InvalidOperationException`.
- The connections of a pool call the one of the `ConnectionOptions` its `PoolOptions` hold.

## See also

- [Queries](../../MqlReference/queries.md) — `FROM`, `WHERE`, `ORDER BY` and `SELECT` in MQL
- [Parameters](../../MqlReference/parameters.md) — how a statement names its values
- [Statements from templates](../conventions.md#statements-from-templates) — the rule every client's builder follows
- [Values](values.md) — the PHP type of each MQL value
- [Your own types](types.md) — rows decoded into classes you write
- [StatementAnnotations](../../Protocol/requests.md#statementannotations) — the frame that carries the values, and [statement answers](../conventions.md#statement-answers), the rule every client follows
