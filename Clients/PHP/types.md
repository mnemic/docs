# Your own types

Read rows into classes you write: `Rows::as` decodes each row into one as the rows stream, and refuses a row of another shape.

A class is plain PHP, one whose constructor's parameters are its fields, and needs nothing generated. The [code generator](codegen.md) writes the same classes from the database's catalog, for a program that would rather not write them. Either way the schema is MQL's: a migration defines a collection, and a class describes its rows and creates nothing ([schemas and typed models](../README.md#schemas-and-typed-models)). These examples run on the sample database your [README](README.md#the-examples-collections) created.

## Read the columns a SELECT names

A class of a `SELECT`'s rows has a constructor parameter for each column the `SELECT` names. `#[Field]` gives a parameter a column of another name:

```php title="product-names.php"
<?php

declare(strict_types=1);

use Mnemic\Connection;
use Mnemic\Decimal;
use Mnemic\Model\Field;

require __DIR__ . '/vendor/autoload.php';

final readonly class ProductName
{
    public function __construct(
        public string $sku,
        #[Field('Name')]
        public string $title,
        public Decimal $price,
    ) {}
}

$shop = Connection::connect((string) getenv('MNEMIC_URL'));
$cheap = $shop->query(
    'FROM [Shop].[Products]
    WHERE [Price] < @limit
    ORDER BY [Sku]
    SELECT [Sku], [Name], [Price]',
    ['limit' => Decimal::fromInt(1000)],
);
foreach ($cheap->as(ProductName::class) as $product) {
    echo $product->sku, ': ', $product->title, ', ', $product->price, "\n";
}
$shop->close();
```

```shell
php product-names.php
```

It prints:

```text
CMP-1102: Ergonomic mouse, 690
HOM-3001: Pour-over coffee set, 540
HOM-3002: Ceramic mug set, 290
```

Each parameter holds the column its `#[Field]` attribute names, or the column its own name names. The decoder finds the column by that name exactly, and then without regard to case as MQL compares names, so `sku` holds the column `Sku` ([decoding rows into models](../conventions.md#decoding-rows-into-models)). The columns' order is not checked.

A parameter's PHP type is the one the client decodes the column's values to ([values](values.md)). `T` takes a column that is never NULL, and refuses a NULL. `?T` takes one that may be NULL, which a NULL leaves `null`. `Mnemic\Model\Decoder::of(Model::class)` decodes a `Row` with `fromRow` and an `OBJECT` value with `fromArray`, as `Rows::as` does, and reads a class by reflection once per process.

## A collection's type

A query without a `SELECT` returns every field of the collection and then `Meta`, the engine-managed metadata of the row's version. Decoded into `ProductName`, such a row is refused at its first column the class has no parameter for:

```php title="whole.php"
<?php

declare(strict_types=1);

use Mnemic\Connection;
use Mnemic\Decimal;
use Mnemic\Exception\ShapeException;
use Mnemic\Model\Field;

require __DIR__ . '/vendor/autoload.php';

final readonly class ProductName
{
    public function __construct(
        public string $sku,
        #[Field('Name')]
        public string $title,
        public Decimal $price,
    ) {}
}

$shop = Connection::connect((string) getenv('MNEMIC_URL'));
try {
    iterator_to_array($shop->query('FROM [Shop].[Products]')->as(ProductName::class));
} catch (ShapeException $error) {
    echo $error->getMessage(), "\n";
}
$shop->close();
```

```shell
php whole.php
```

It prints:

```text
ProductName.Stock is a column ProductName does not have.
```

The decoder never drops a column a class does not take, so a row cannot come back half filled. Two fixes:

- Name the columns in a `SELECT`, as the class of the rows above does.
- Give the class a parameter for every field, including `Meta`, as a class of the collection's whole row does.

`Mnemic\Model\Meta` holds `Meta`: its `revision`, `createdAt`, `createdBy`, `sealed` and `schemaVersion`, and the `validFrom` and `validTo` of a temporal collection's version ([temporal collections](temporal.md)). Here is the class of a product's whole row:

```php title="product.php"
<?php

declare(strict_types=1);

use Mnemic\Connection;
use Mnemic\Decimal;
use Mnemic\Model\Field;
use Mnemic\Model\Meta;
use Mnemic\MqlType;
use Mnemic\Vector;

require __DIR__ . '/vendor/autoload.php';

final readonly class Dimensions
{
    public function __construct(
        public int $width,
        public int $height,
        public int $depth,
    ) {}
}

final readonly class Product
{
    /**
     * @param list<string> $tags
     */
    public function __construct(
        public string $sku,
        public string $name,
        public Decimal $price,
        public int $stock,
        #[Field(type: MqlType::STRING, array: 1)]
        public array $tags,
        public ?Dimensions $dimensions,
        #[Field(dimensions: 3)]
        public ?Vector $embedding,
        public Meta $meta,
    ) {}
}

$shop = Connection::connect((string) getenv('MNEMIC_URL'));
$rows = $shop->query(
    'FROM [Shop].[Products]
    WHERE [Sku] = @sku',
    ['sku' => 'ELE-2001'],
);
foreach ($rows->as(Product::class) as $product) {
    echo $product->sku, ': ', $product->name, ', tagged ', implode(', ', $product->tags), "\n";
    $sealed = $product->meta->sealed ? 'yes' : 'no';
    echo 'Schema version ', $product->meta->schemaVersion, ', sealed: ', $sealed, "\n";
}
$shop->close();
```

```shell
php product.php
```

It prints:

```text
ELE-2001: Aurora headphones, tagged wireless
Schema version 1, sealed: no
```

### Details

A class needs no attribute its parameters' own names and types do not already give. `#[Field]` says what they leave open, each by its name:

- `name`, the column's or the field's name as the catalog spells it, the parameter's own when it is left out.
- `type`, the `MqlType` of the value, or of an array's innermost elements, where the PHP type leaves it open. `MqlType::INT8`, `INT16` or `INT32` takes an `int` of a narrower integer and refuses a value outside its range, and `MqlType::FLOAT32` takes a `float` and refuses one no binary32 holds.
- `of`, the class, polymorphic interface or backed enum the value, or each innermost element of an array, is.
- `array`, the levels of `ARRAY` around the innermost elements: `1` for an array of values and `2` for an array of arrays ([nested objects and arrays](#nested-objects-and-arrays)).
- `pinned`, for a pinned reference, whose key is of `type`, decoded as a `PinnedReference`.
- `dimensions`, the dimensions of a `VECTOR`, which every value has.
- `extension`, for a field of a polymorphic collection's row that is its subtype's own, read from `Row::$extension` rather than from the columns ([subtypes](#subtypes)).

The parameter's type gives the rest: `?T` a field that may be NULL, a backed enum an enum field ([enums](#enums)), a class or a polymorphic interface carrying `#[Variants]` an `OBJECT`, and a value class such as `Decimal` its MQL type.

A class may carry `#[Collection]`, which holds its collection's name as MQL writes it, its primary key's plain name and whether it is temporal, as the generated classes do. `Collection::of(Model::class)->from($clauses)` writes `FROM` the collection followed by the clauses it is given, whose values stay parameters. It trims the clauses of the white space MQL skips, U+0020 and U+0009 to U+000D, and of no other ([white space](../../MqlReference/syntax.md#white-space)).

## Nested objects and arrays

A nested object is a class of its own, and an array a PHP `array` whose `#[Field]` gives its elements' type, as `Product`'s `dimensions` and `tags` above are. A row holds an `OBJECT` as an array of its fields by name ([values](values.md)). A parameter whose type is a class reads it into that class, each of its fields found as a row's columns are:

```php title="sizes.php"
<?php

declare(strict_types=1);

use Mnemic\Connection;
use Mnemic\Model\Field;
use Mnemic\MqlType;

require __DIR__ . '/vendor/autoload.php';

final readonly class Dimensions
{
    public function __construct(
        public int $width,
        public int $height,
        public int $depth,
    ) {}
}

final readonly class Size
{
    /**
     * @param list<string> $tags
     */
    public function __construct(
        public string $sku,
        #[Field(type: MqlType::STRING, array: 1)]
        public array $tags,
        public ?Dimensions $dimensions,
    ) {}
}

$shop = Connection::connect((string) getenv('MNEMIC_URL'));
$rows = $shop->query(
    "FROM [Shop].[Products]
    WHERE [Sku] IN ('CMP-1102', 'ELE-2001', 'HOM-3002')
    ORDER BY [Sku]
    SELECT [Sku], [Tags], [Dimensions]",
);
foreach ($rows->as(Size::class) as $product) {
    $size = $product->dimensions;
    $dimensions = $size === null
        ? 'no dimensions'
        : "{$size->width} x {$size->height} x {$size->depth}";
    echo $product->sku, ' [', implode(', ', $product->tags), '] ', $dimensions, "\n";
}
$shop->close();
```

```shell
php sizes.php
```

It prints:

```text
CMP-1102 [wireless, usb-c] no dimensions
ELE-2001 [wireless] 180 x 200 x 80
HOM-3002 [] no dimensions
```

`?T` takes an object that may be NULL, which a NULL object leaves `null`. An array's parameter is an `array` whose `#[Field]` gives its innermost elements' `type`, or their `of` for elements that are objects or enum members, and its `array` levels. Its doc comment says `list<T>`, a `list` per level, for PHPStan.

No element of an `ARRAY` is NULL, so an element's type is never nullable, and a NULL element is refused. An empty array decodes as an empty list, never `null`, and only an array that is NULL is `null`, in a parameter of type `?array`. An array of objects names its elements' class, `#[Field(of: Line::class, array: 1)]` for a `list<Line>`. A named type ([composite types](../../MqlReference/composite-types.md)) is a class of its fields, as a nested object is, which every field declared with it takes.

## Enums

An MQL enum is a PHP backed enum whose cases are backed by its members' values, since a row carries a member's value, never its label ([enums](../../MqlReference/enums.md)). An `int`-backed enum takes an enum of an integer type, and a `string`-backed one a `GUID` enum, each case backed by its member's canonical lowercase text. `[Shop].[Orders]`' `[Status]` is a `[Shop].[OrderStatus]`:

```php title="orders.php"
<?php

declare(strict_types=1);

use Mnemic\Connection;
use Mnemic\Uuid;

require __DIR__ . '/vendor/autoload.php';

enum OrderStatus: int
{
    case Placed = 1;
    case Paid = 2;
    case Shipped = 3;
    case Delivered = 4;
    case Cancelled = 5;
}

final readonly class Order
{
    public function __construct(
        public Uuid $id,
        public OrderStatus $status,
    ) {}
}

$shop = Connection::connect((string) getenv('MNEMIC_URL'));
$open = $shop->query(
    'FROM [Shop].[Orders]
    WHERE [CustomerId] = @customer AND [Status] != @delivered
    ORDER BY [PlacedAt]
    SELECT [Id], [Status]',
    ['customer' => 1, 'delivered' => OrderStatus::Delivered->value],
);
foreach ($open->as(Order::class) as $order) {
    echo $order->id, ' ', $order->status->name, "\n";
}
$shop->close();
```

```shell
php orders.php
```

It prints:

```text
10000000-0000-4000-8000-000000000003 Paid
```

A parameter whose type is the enum reads the case the row's value backs. A PHP enum is no parameter of a statement ([binding values](values.md#binding-values)), so a program binds its case's `value`: an `int` for an integer enum, and for a `GUID` enum `Uuid::parse($case->value)`, the `GUID` it is. A value no case backs is refused, as a member a later migration adds is until the enum gains its case ([when a row has another shape](#when-a-row-has-another-shape)).

## Subtypes

A polymorphic collection's rows decode into an interface carrying `#[Variants]`, which lists a class for each subtype ([subtypes](../../MqlReference/polymorphism.md)). Each class carries `#[Subtype]` with its subtype's name and implements the interface. Decoding a row into the interface returns the class of the subtype its `_type` names. `[Shop].[Payments]` holds payments by card and by invoice:

```php title="payments.php"
<?php

declare(strict_types=1);

use Mnemic\Bytes;
use Mnemic\Connection;
use Mnemic\Decimal;
use Mnemic\Model\Field;
use Mnemic\Model\Meta;
use Mnemic\Model\Subtype;
use Mnemic\Model\Variants;
use Mnemic\Uuid;

require __DIR__ . '/vendor/autoload.php';

/** @phpstan-sealed CardPayment|InvoicePayment */
#[Variants(CardPayment::class, InvoicePayment::class)]
interface Payment {}

#[Subtype('card')]
final readonly class CardPayment implements Payment
{
    public function __construct(
        #[Field('_type')]
        public string $type,
        public Uuid $id,
        public Uuid $orderId,
        public Decimal $amount,
        #[Field(extension: true)]
        public string $last4,
        public Meta $meta,
        public Bytes $envelope,
    ) {}
}

#[Subtype('invoice')]
final readonly class InvoicePayment implements Payment
{
    public function __construct(
        #[Field('_type')]
        public string $type,
        public Uuid $id,
        public Uuid $orderId,
        public Decimal $amount,
        #[Field(extension: true)]
        public int $dueDays,
        public Meta $meta,
        public Bytes $envelope,
    ) {}
}

$shop = Connection::connect((string) getenv('MNEMIC_URL'));
$payments = $shop->query(
    'FROM [Shop].[Payments]
    ORDER BY [Amount]',
);
foreach ($payments->as(Payment::class) as $payment) {
    echo match (true) {
        $payment instanceof CardPayment => "{$payment->amount} by card ending {$payment->last4}",
        $payment instanceof InvoicePayment => "{$payment->amount} due in {$payment->dueDays} days",
    }, "\n";
}
$shop->close();
```

```shell
php payments.php
```

It prints:

```text
690 by card ending 1881
1490 due in 30 days
3870 by card ending 4242
```

The interface lists its classes in `#[Variants]` for the decoder, since PHP cannot list an interface's implementations, and in `@phpstan-sealed` for PHPStan, which then holds a `match (true)` over the classes to cover them all. Each class names its subtype with `#[Subtype]`, which reads the subtype from `_type` unless its `discriminator` names another column.

A class takes every column a payment's row has, since the decoder refuses a row with a column no parameter takes:

- the discriminator and the fields every payment has;
- its subtype's own fields, each marked `#[Field(extension: true)]`, because a row holds them in `Row::$extension` rather than among its columns ([values](values.md));
- `Meta`, and `Envelope`, the row's stored envelope as `Bytes`, which is never NULL ([polymorphic envelopes](../../Protocol/rows.md#polymorphic-envelopes)).

A PHP 8.3 interface declares no property, so a program narrows a row to its class before it reads a field, even one every subtype has, as the `match (true)` over `instanceof` here does. A row of a subtype the interface lists no class for is refused, and a row decoded into one subtype's class, such as `CardPayment::class`, is refused unless it is of that subtype.

A polymorphic field's values decode the same way, into the interface its parameter's type names. Its `OBJECT` holds its subtype's own fields beside the others, in its one array, so `extension` changes nothing in its classes. [Code generation](codegen.md#subtypes) writes the same interface and classes from the catalog, named after the collection and its subtypes.

## When a row has another shape

A row of another shape than its class is refused with a `Mnemic\Exception\ShapeException`. Its `path` says where the row first differs, such as `ProductName.Stock`, and its message says where and how:

- a column no parameter takes, as an extra column of a `SELECT` is, or one whose parameter an earlier column took;
- a parameter no column fills, as one whose column a `SELECT` leaves out;
- a value of another type, or NULL in a field that is not nullable or in an array's element;
- an enum value no case backs;
- a discriminator that is missing or names no subtype the interface lists.

### Details

- A row is refused at the first difference, in the order every client's decoder follows ([decoding rows into models](../conventions.md#decoding-rows-into-models)). That is a polymorphic class's discriminator, then every column's name, then a parameter no column fills, then the values, inside an object or an array's element in the same order.
- The discriminator is the column of exactly its name, or else the first of its name as MQL compares names.
- A refused row ends the iteration as leaving it early does ([streaming rows](queries.md#streaming-rows)).
- A class no row could fill is refused with a `\LogicException` when its decoder is made, before any row is read. That is a class with an `array` parameter without its `type` or `of`, a type its attribute contradicts, or two parameters that take one name as MQL compares names, such as `$sku` beside `#[Field('SKU')]`. So is an interface whose two classes name one subtype.
- A class's decoder is made with the decoder of every class its parameters' values and elements are, and an interface's with its classes'. A class that holds such a class, or an interface that lists one, is refused when its own decoder is made.

A class is held to each row as it is decoded, never to the catalog. A migration that changes a collection's shape makes its rows refuse to decode into a class that does not describe them now, at the first place they differ, rather than decode wrongly. A field the migration adds is a column no parameter takes in a query that returns every field, until the class gains a parameter for it.

## See also

- [Decoding rows into models](../conventions.md#decoding-rows-into-models) — the rule every client's decoder follows
- [Code generation](codegen.md) — the same classes written from the catalog
- [Values](values.md) — the PHP type of each MQL value
- [Subtypes](../../MqlReference/polymorphism.md) — polymorphic collections in MQL
- [Enums](../../MqlReference/enums.md) — enum types in MQL
