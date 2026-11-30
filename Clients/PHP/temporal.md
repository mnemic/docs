# Temporal collections

Read what a document was at any instant, and schedule changes to take effect later, in a collection that keeps every version.

A temporal collection keeps every version of each document, each valid from one instant until the next version takes over. `[Shop].[Prices]` is one: each product's price over time ([temporal queries](../../MqlReference/temporal.md)). These examples run on the sample database your [README](README.md#the-examples-collections) created.

## Read the past

A query reads the versions valid now, and `AS OF` the versions valid at the instant it names. Here they are read for the two products whose price changed after 1 February:

```php title="then.php"
<?php

declare(strict_types=1);

use Mnemic\Connection;
use Mnemic\DateTime;

require __DIR__ . '/vendor/autoload.php';

$shop = Connection::connect((string) getenv('MNEMIC_URL'));
$february = DateTime::parse('2026-02-01T00:00:00Z');
foreach (['CMP-1102', 'ELE-2001'] as $sku) {
    $then = $shop->query(
        'FROM [Shop].[Prices] AS OF @at
        WHERE [Sku] = @sku
        SELECT [Price]',
        ['at' => $february, 'sku' => $sku],
    )->toList()[0]['Price'];
    $now = $shop->query(
        'FROM [Shop].[Prices]
        WHERE [Sku] = @sku
        SELECT [Price]',
        ['sku' => $sku],
    )->toList()[0]['Price'];
    echo $sku, ': ', $then, ' on 1 February, ', $now, " now\n";
}
$shop->close();
```

```shell
php then.php
```

It prints:

```text
CMP-1102: 790 on 1 February, 690 now
ELE-2001: 2690 on 1 February, 2490 now
```

A `\DateTimeInterface` binds as a `DATETIME` as well, its microseconds as ticks. One whose offset is no whole number of minutes is refused, as a `Mnemic\DateTime` holds an instant and its offset in minutes ([dates and times](values.md#dates-and-times)).

## List a document's versions

A row of a temporal collection carries the bounds of its version in its `Meta` column: `[Meta].[ValidFrom]`, the instant it starts at, and `[Meta].[ValidTo]`, the instant the next version takes over, NULL for a version with no end. `Mnemic\Model\Meta` holds them as its `validFrom` and `validTo`, `null` there. `IN BETWEEN` reads every version that overlaps a range, so the range from the first instant MQL writes to the last reads a document's whole history:

```php title="versions.php"
<?php

declare(strict_types=1);

use Mnemic\Connection;
use Mnemic\DateTime;
use Mnemic\Decimal;
use Mnemic\Model\Meta;
use Mnemic\RoundingMode;

require __DIR__ . '/vendor/autoload.php';

final readonly class Version
{
    public function __construct(
        public Decimal $price,
        public Meta $meta,
    ) {}
}

$shop = Connection::connect((string) getenv('MNEMIC_URL'));
$versions = $shop->query(
    "FROM [Shop].[Prices]
    IN BETWEEN '0001-01-01T00:00:00Z' AND '9999-12-31T23:59:59.9999999Z'
    WHERE [Sku] = @sku
    ORDER BY [Meta].[ValidFrom]
    SELECT [Price], [Meta]",
    ['sku' => 'CMP-1102'],
);
$day = static fn(?DateTime $at): string
    => $at?->toDateTimeImmutable(RoundingMode::TowardsZero)->format('Y-m-d') ?? 'open end';
foreach ($versions->as(Version::class) as $version) {
    $meta = $version->meta;
    echo $version->price, ' from ', $day($meta->validFrom), ' to ', $day($meta->validTo), "\n";
}

$february = $shop->query(
    'FROM [Shop].[Prices]
    IN BETWEEN @from AND @to
    WHERE [Sku] = @sku
    SELECT [Price]',
    [
        'from' => DateTime::parse('2026-02-01T00:00:00Z'),
        'to' => DateTime::parse('2026-03-01T00:00:00Z'),
        'sku' => 'CMP-1102',
    ],
)->toList();
echo count($february), " prices in February\n";
$shop->close();
```

```shell
php versions.php
```

It prints:

```text
790 from 2026-01-01 to 2026-02-15
690 from 2026-02-15 to open end
2 prices in February
```

A range between two instants lists the versions that overlap it, half-open: `IN BETWEEN @from AND @to` reads a version valid at any instant from `@from` up to, but not including, `@to`. A version's bounds are ticks of 100 nanoseconds, finer than PHP's `\DateTimeImmutable` holds, so `toDateTimeImmutable` is given the `RoundingMode` that drops what it cannot hold.

## Write versions

A document inserted without an instant is valid from the moment it is written, and `VALID FROM` gives the instant its version starts at, which may lie in the past. `VALID FROM … TO …` writes a version over a range of its own, in place of what the document held then, and leaves its versions before and after the range as they were ([INSERT](../../MqlReference/dml.md#insert)):

```php title="history.php"
<?php

declare(strict_types=1);

use Mnemic\Connection;

require __DIR__ . '/vendor/autoload.php';

$shop = Connection::connect((string) getenv('MNEMIC_URL'));
$shop->execute(
    "INSERT INTO [Shop].[Prices] ([Sku]: 'HOM-3001', [Price]: 590)
    VALID FROM '2026-01-01T00:00:00Z' TO '2026-03-01T00:00:00Z'",
);
$shop->execute(
    "INSERT INTO [Shop].[Prices] ([Sku]: 'HOM-3001', [Price]: 540)
    VALID FROM '2026-03-01T00:00:00Z'",
);
$prices = $shop->query(
    "FROM [Shop].[Prices]
    IN BETWEEN '0001-01-01T00:00:00Z' AND '9999-12-31T23:59:59.9999999Z'
    WHERE [Sku] = 'HOM-3001'
    ORDER BY [Meta].[ValidFrom]
    SELECT [Price]",
);
foreach ($prices as $price) {
    echo $price['Price'], "\n";
}
// End the price valid now, so the prices valid now stay as the README made them.
$shop->execute(
    "DELETE FROM [Shop].[Prices]
    WHERE [Sku] = 'HOM-3001'",
);
$shop->close();
```

```shell
php history.php
```

It prints:

```text
590
540
```

Every update or replace writes a new version, valid from the moment it is written, and the version before it ends there. Each write here names the range it replaces, so the program prints the same when it runs again. Its `DELETE` at the end ends the version valid now, so the prices valid now stay as the README made them.

## Schedule a change

<a id="scheduling-a-change"></a>

An update given `VALID FROM` takes effect at that instant instead. The version valid then ends at it, and the new one lasts as long as that one would have. `CANCEL VERSION AT` removes a version that has not taken effect yet, by the instant it starts at, and `UPDATE PREVIOUS VALID TO NULL` gives the version before it its open end again ([CANCEL VERSION](../../MqlReference/dml.md#cancel-version)). So this program leaves the prices as it found them, and prints the same each time it runs:

```php title="schedule.php"
<?php

declare(strict_types=1);

use Mnemic\Connection;

require __DIR__ . '/vendor/autoload.php';

$shop = Connection::connect((string) getenv('MNEMIC_URL'));
$shop->execute(
    "UPDATE [Shop].[Prices]
    SET ([Price]: 2290)
    WHERE [Sku] = 'ELE-2001'
    VALID FROM DATEADD('MONTH', 1, NOW)",
);
$nextMonth = "FROM [Shop].[Prices] AS OF DATEADD('DAY', 1, DATEADD('MONTH', 1, NOW))
    WHERE [Sku] = 'ELE-2001'
    SELECT [Price], [Meta].[ValidFrom] AS [From]";
$now = $shop->query(
    "FROM [Shop].[Prices]
    WHERE [Sku] = 'ELE-2001'
    SELECT [Price]",
)->toList()[0];
$then = $shop->query($nextMonth)->toList()[0];
echo $now['Price'], ' now, ', $then['Price'], " next month\n";

$shop->execute(
    "CANCEL VERSION AT @at FROM [Shop].[Prices]
    WHERE [Sku] = 'ELE-2001'
    UPDATE PREVIOUS VALID TO NULL",
    ['at' => $then['From']],
);
$kept = $shop->query($nextMonth)->toList()[0];
echo $kept['Price'], " next month once cancelled\n";
$shop->close();
```

```shell
php schedule.php
```

It prints:

```text
2490 now, 2290 next month
2490 next month once cancelled
```

An instant in the past corrects what was valid from then on in the same way.

## End a document

<a id="ending-a-document"></a>

A `DELETE` ends the document's current version at the moment it runs and keeps its history: a read at an earlier instant still finds it.

```php title="end.php"
<?php

declare(strict_types=1);

use Mnemic\Connection;

require __DIR__ . '/vendor/autoload.php';

$shop = Connection::connect((string) getenv('MNEMIC_URL'));
$shop->execute("INSERT INTO [Shop].[Prices] ([Sku]: 'OUT-4002', [Price]: 320)");
$starts = $shop->query(
    "FROM [Shop].[Prices]
    WHERE [Sku] = 'OUT-4002'
    SELECT [Meta].[ValidFrom] AS [From]",
)->toList()[0]['From'];
$shop->execute(
    "DELETE FROM [Shop].[Prices]
    WHERE [Sku] = 'OUT-4002'",
);

$gone = $shop->query(
    "FROM [Shop].[Prices]
    WHERE [Sku] = 'OUT-4002'
    SELECT [Price]",
)->toList();
$kept = $shop->query(
    "FROM [Shop].[Prices] AS OF @at
    WHERE [Sku] = 'OUT-4002'
    SELECT [Price]",
    ['at' => $starts],
)->toList();
echo $gone === [] ? 'Gone now' : 'Still there', ', ', $kept[0]['Price'], " as of its start\n";
$shop->close();
```

```shell
php end.php
```

It prints:

```text
Gone now, 320 as of its start
```

`DELETE … AT` ends it at another instant, and a version scheduled after the end is cancelled with it ([DELETE](../../MqlReference/dml.md#delete)).

## See also

- [Temporal queries](../../MqlReference/temporal.md) — `AS OF`, `IN BETWEEN` and validity in MQL
- [Meta fields](../../MqlReference/system-collections.md#meta-fields) — the bounds every version carries
- [Your own types](types.md) — the `Meta` class
- [Subscriptions](subscriptions.md) — notifications of versions that take effect
