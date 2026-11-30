# Values

Read every MQL value as a PHP value that holds it exactly, and convert one only by a call that says what it does.

These examples run on the sample database your [README](README.md#the-examples-collections) created.

## Read a row's values

A row's values arrive as the PHP types of the table below, so a value never passes through a type that could change it:

```php title="order-values.php"
<?php

declare(strict_types=1);

use Mnemic\Connection;
use Mnemic\Uuid;

require __DIR__ . '/vendor/autoload.php';

$shop = Connection::connect((string) getenv('MNEMIC_URL'));
$order = $shop->query(
    'FROM [Shop].[Orders]
    WHERE [Id] = @id
    SELECT [Id], [Status], [PlacedAt], [DeliverOn]',
    ['id' => Uuid::parse('10000000-0000-4000-8000-000000000001')],
)->toList()[0];
foreach ($order->toArray() as $column => $value) {
    echo $column, ': ', get_debug_type($value), ' ', $value, "\n";
}
$shop->close();
```

```shell
php order-values.php
```

It prints:

```text
Id: Mnemic\Uuid 10000000-0000-4000-8000-000000000001
Status: int 4
PlacedAt: Mnemic\DateTime 2026-03-02T09:15:00.0000000+00:00
DeliverOn: Mnemic\DateOnly 2026-03-05
```

| MQL type | PHP |
|---|---|
| `BOOL` | `bool` |
| `INT8`, `INT16`, `INT32`, `INT64` | `int` |
| `FLOAT32`, `FLOAT64` | `float`, which holds every `FLOAT32` value exactly |
| `DECIMAL` | `Mnemic\Decimal`, with its scale and its sign |
| `DATETIME` | `Mnemic\DateTime`, ticks of 100 ns and the offset in minutes |
| `DATEONLY` | `Mnemic\DateOnly` |
| `TIMEONLY` | `Mnemic\TimeOnly`, ticks of 100 ns since midnight |
| `GUID` | `Mnemic\Uuid` |
| `STRING` | `string`, strict UTF-8 |
| `BYTES` | `Mnemic\Bytes`, the bytes unchanged |
| `VECTOR` | `Mnemic\Vector`, its components held in floats |
| `OBJECT` | an array of its fields in schema order, by name |
| `ARRAY` | a list of its elements, none of them `null` |
| a pinned reference | `Mnemic\PinnedReference`, its `key` and its `revision` |
| `NULL` | `null` |

### Details

- PHP's `int` is 64 bits on the builds the client runs on, so every integer type decodes into it, and its `float` is a binary64, so both float types decode into it.
- A PHP string is bytes, so a `STRING` and a `BYTES` value would be the same PHP type. A `BYTES` value is a `Bytes`, which binds back as `BYTES`.
- No array element is NULL: an empty `ARRAY` is an empty list, never `null`, and only a NULL one is `null`.
- A field name that is an integer's decimal text, such as `1`, is an `int` key of an `OBJECT` value's array and of `Row::toArray()`, as everywhere in PHP.
- A value of an enum field is the member's underlying value, an `int` or a `Uuid`, never its label, as `Status` is above ([enums](types.md#enums)).
- A row of a polymorphic collection holds the base fields as its columns and the fields of its own subtype in `$row->extension`. A class you write reads both, decoding the row as its subtype's class ([subtypes](types.md#subtypes)).

## Decimals

A `Decimal` keeps its scale, so `2490` and `2490.00` are different values that `compareTo` finds equal, as in MQL, and it keeps its sign, so a `-0.00` stored comes back as `-0.00`. `equals` compares the scale and the sign too:

```php title="decimals.php"
<?php

declare(strict_types=1);

use Mnemic\Connection;
use Mnemic\Decimal;
use Mnemic\RoundingMode;

require __DIR__ . '/vendor/autoload.php';

$shop = Connection::connect((string) getenv('MNEMIC_URL'));
$price = $shop->query(
    'FROM [Shop].[Products]
    WHERE [Sku] = @sku
    SELECT [Price]',
    ['sku' => 'ELE-2001'],
)->toList()[0]['Price'];
$quoted = Decimal::parse('2490.00');
$same = $price->equals($quoted) ? 'equal' : 'not equal';
echo $price, ' and ', $quoted, ': compareTo ', $price->compareTo($quoted), ', ', $same, "\n";
echo Decimal::parse('1.005')->rescale(2, RoundingMode::HalfEven), "\n";
$shop->close();
```

```shell
php decimals.php
```

It prints:

```text
2490 and 2490.00: compareTo 0, not equal
1.00
```

A `Decimal` holds a scale of at most 28 and an unscaled value below 2^96. `Decimal::parse`, `Decimal::of` and `rescale` refuse a value outside that range with a `ValueException`. No conversion passes it through a binary float, and it needs neither `bcmath` nor `gmp`: text goes in and out exactly, and `toInt` returns its integer value when it has one. `rescale` refuses a scale that would drop digits unless it is given a `RoundingMode`, whose cases are those of PHP 8.4's `\RoundingMode`, such as `HalfEven`, `HalfAwayFromZero` and `TowardsZero`.

## Dates and times

A `DateTime` is an instant in UTC ticks of 100 ns and the offset of the wall clock it was written in, in minutes, so its instant and its wall clock both come back as they were stored. `equals` compares both, and `sameInstant` and `compareTo` the instant first. A `DateOnly` is a calendar date and a `TimeOnly` a time of day, and each reads and writes ISO 8601 text and converts to and from PHP's own:

```php title="dates.php"
<?php

declare(strict_types=1);

use Mnemic\DateOnly;
use Mnemic\DateTime;
use Mnemic\Exception\ValueException;
use Mnemic\RoundingMode;
use Mnemic\TimeOnly;

require __DIR__ . '/vendor/autoload.php';

$placed = DateTime::parse('2024-06-15T10:30:45.1234567+02:00');
echo $placed, ' at offset ', $placed->offsetMinutes, "\n";
try {
    $placed->toDateTimeImmutable();
} catch (ValueException) {
    echo "toDateTimeImmutable() refuses the ticks below a microsecond\n";
}
echo $placed->toDateTimeImmutable(RoundingMode::HalfEven)->format('Y-m-d\TH:i:s.uP'), "\n";
$stockholm = new DateTimeImmutable('2024-06-15 08:30', new DateTimeZone('Europe/Stockholm'));
echo DateTime::fromDateTimeInterface($stockholm), "\n";

$day = DateOnly::parse('2024-02-29');
$at = TimeOnly::parse('12:34:56.7890123');
echo $day, ' ', $day->toDateTimeImmutable()->format('l'), ' ', $at, ' ', $at->ticks, "\n";
```

```shell
php dates.php
```

It prints:

```text
2024-06-15T10:30:45.1234567+02:00 at offset 120
toDateTimeImmutable() refuses the ticks below a microsecond
2024-06-15T10:30:45.123457+02:00
2024-06-15T08:30:00.0000000+02:00
2024-02-29 Thursday 12:34:56.7890123 452967890123
```

PHP's own `\DateTimeInterface` stops at microseconds and may carry an offset in seconds, so the conversions are calls that say what they do:

- `DateTime::fromDateTimeInterface` takes the microseconds as ticks. It refuses an offset that is no whole number of minutes, such as a zone's local mean time, one beyond ±14:00, and a date outside the years 1 to 9999.
- `toDateTimeImmutable` and `toUnixMicroseconds` refuse ticks below a microsecond with a `ValueException` unless they are given a `RoundingMode`. Its message says so: `2024-06-15T10:30:45.1234567+02:00 holds ticks below a microsecond, which PHP does not; name a rounding mode to drop them.`
- `DateOnly::of` and `TimeOnly::of` refuse a date that does not exist, such as February 30, and a time out of range.
- `DateOnly::fromDateTimeInterface` and `TimeOnly::fromDateTimeInterface` take the date or the time of day of a value's wall clock in its own zone.

## GUIDs

A `Uuid` is the 16 bytes of an RFC 9562 UUID in network order, as every GUID travels, ordered by its bytes. `Uuid::parse` reads one from text, `toString` writes it in lower case, and `Uuid::fromBytes` and `$uuid->bytes` convert to and from the 16 bytes a UUID library of your own holds.

## Floats and vectors

A `FLOAT32` value decodes into a `float` that holds it exactly. PHP has no binary32 type of its own, so a float binds as a `FLOAT64`. `Typed::float32` holds a float to a `FLOAT32`'s value, refusing one that is no binary32 value exactly, such as `0.1`, unless `nearest: true` asks for the nearest. It sends that value as the `FLOAT64` that holds it exactly, since no parameter carries a `FLOAT32` ([floating point](../../Protocol/values.md#floating-point)). A `FLOAT32` field then stores the value the program held, and MQL types the parameter as `FLOAT64` wherever its own type matters.

A `Vector` is 1 to 32,768 finite binary32 components held in floats. Its constructor refuses a component that is no binary32 value exactly, and `Vector::nearest` rounds each to the nearest, ties to even.

## Binding values

A parameter's MQL type follows the PHP type of its value, never the value itself, so an `int` is an `INT64` however small. `Typed` names a type the PHP value does not:

```php title="binding.php"
<?php

declare(strict_types=1);

use Mnemic\Connection;
use Mnemic\DateTime;
use Mnemic\Exception\ValueException;
use Mnemic\Typed;
use Mnemic\Uuid;

require __DIR__ . '/vendor/autoload.php';

$shop = Connection::connect((string) getenv('MNEMIC_URL'));
$orders = $shop->query(
    'FROM [Shop].[Orders]
    WHERE [CustomerId] = @customer AND [PlacedAt] >= @since
    ORDER BY [PlacedAt]
    SELECT [Id], [PlacedAt]',
    ['customer' => Typed::int32(1), 'since' => DateTime::parse('2026-03-10T00:00:00Z')],
);
foreach ($orders as $order) {
    echo $order['Id'], ' placed ', $order['PlacedAt'], "\n";
}

try {
    $shop->execute(
        'FROM [Shop].[Orders]
        WHERE [Id] = @id',
        ['id' => ['Id' => Uuid::nil()]],
    );
} catch (ValueException $error) {
    echo get_class($error), "\n";
}
$shop->close();
```

```shell
php binding.php
```

It prints:

```text
10000000-0000-4000-8000-000000000003 placed 2026-03-18T08:05:00.0000000+00:00
Mnemic\Exception\ValueException
```

The refusal's message names the parameter and the type of its value, and then what to do instead. It reads `Parameter @id: A value of type array has no MQL parameter encoding.` and then `Objects, arrays and pinned references are written in the statement's text, with parameters for their scalars; Mnemic\Typed names a type explicitly.`

| PHP | Parameter |
|---|---|
| `null` | NULL |
| `bool` | `BOOL` |
| `int` | `INT64` |
| `float` | `FLOAT64` |
| `string` | `STRING`, refusing text that is not strict UTF-8 |
| `Bytes` | `BYTES` |
| `Decimal`, `Uuid`, `DateTime`, `DateOnly`, `TimeOnly`, `Vector` | `DECIMAL`, `GUID`, `DATETIME`, `DATEONLY`, `TIMEONLY`, `VECTOR` |
| any `\DateTimeInterface` | `DATETIME`, when a `DateTime` holds it exactly |
| `Typed` | the type it names |
| `Typed::float32` | `FLOAT64`, holding a `FLOAT32`'s value |

### Details

- `Typed::int8`, `int16`, `int32` and `int64` refuse an `int` outside their range.
- `Typed::float32` holds a float to a `FLOAT32`'s value and sends it as a `FLOAT64` ([floats and vectors](#floats-and-vectors)).
- `Typed::decimal` takes an `int` or text, and `Typed::of(MqlType::INT16, $value)` refuses a value no exact conversion makes of the type and binds `null` as NULL.
- An array, any other object and a PHP enum have no parameter type, and the client refuses them with a `ValueException` before anything is sent. Write an object or an array as a document literal in the text, whose scalars are parameters, and bind a PHP enum's `value`, never the enum.
- Parameter names are the array's keys, each strict UTF-8 of at most 255 bytes.

## See also

- [Values](../../Protocol/values.md) — how each type travels
- [Parameters](../../MqlReference/parameters.md) — how a statement names its values
- [Queries](queries.md) — statements and their parameters
- [Your own types](types.md) — rows decoded into classes you write
