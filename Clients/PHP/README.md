# PHP client

The PHP client, `mnemic/client`, runs MQL on a Mnemic server from PHP 8.3 or later, in a script, a worker or on an event loop.

It reads every MQL value into a PHP value that holds it exactly, and the same calls block a script or suspend a fiber. It needs no other package, and it is open source under the Apache License 2.0.

## Before you start

<a id="requirements"></a>

- PHP 8.3 or later, a 64-bit build, and [Composer](https://getcomposer.org/) 2.
- PHP's `ext-openssl`, for the TLS every program on these pages connects over. `php -m` lists it when it is on. On Windows, `extension=openssl` in `php.ini` turns it on, and Composer needs it too.
- A Mnemic server: the [quickstart](../../quickstart.md)'s container, or a server of your own.
- `MNEMIC_URL`, set as the quickstart's third step sets it: the server's URL, with its certificate's fingerprint. Every program on these pages reads its connection from it ([connecting](connecting.md)).

The client needs a 64-bit PHP because an `INT64` decodes into PHP's `int`. On a 32-bit build, Composer's autoloader throws as it loads the package. The client uses only `hash`, `json` and `pcre`, which every PHP build compiles in, and neither `mbstring`, `iconv`, `intl`, `bcmath` nor `gmp`. Composer suggests the rest, and the client loads each only when your program uses the class that needs it:

<a id="host-names"></a>

| Package or extension | What needs it |
|---|---|
| `ext-openssl` | `tcps://` connections, the TLS a server uses by default ([connecting](connecting.md)). |
| `ext-sockets` | Resolving a host name to every IPv6 and IPv4 address, and connecting without blocking an event loop ([host names](connecting.md#host-names)). |
| `ext-apcu` | Leaving word for the next process of the server that answered last ([under FPM](several-servers.md#under-fpm)). |
| `revolt/event-loop` | `RevoltWaiter`, which runs statements on fibers of an event loop ([blocking or fibers](connecting.md#blocking-or-fibers)). |
| `open-telemetry/api` | `Mnemic\Telemetry\OpenTelemetry`, its spans and metrics ([telemetry](telemetry.md)). |

## Install

```shell no-run
composer require mnemic/client
```

To start from an empty folder, create a project there first, without prompts, then add the client:

```bash
composer init \
  --no-interaction \
  --name example/shop \
  --autoload src/
composer require mnemic/client
```

In PowerShell:

```powershell
composer init `
  --no-interaction `
  --name example/shop `
  --autoload src/
composer require mnemic/client
```

`--autoload src/` lets Composer load your own classes from `src/`, where [code generation](codegen.md) writes them. Save each program on these pages in the project's folder, under the name its block shows, and run it with `php`, such as `php first.php`.

## The examples' collections

The examples on these pages run on `shop`, the [sample database](../../MqlReference/sample-database.md): the collections of a small online shop and the rows they start with. This program creates it, running the sample's setup script and data as that page writes them:

```php title="collections.php"
<?php

declare(strict_types=1);

use Mnemic\Connection;

require __DIR__ . '/vendor/autoload.php';

$statements = [
    'BEGIN MIGRATION 0',
    <<<'MQL'
        CREATE ENUM [Shop].[OrderStatus] (INT32)
        VALUES (1 = 'Placed', 2 = 'Paid', 3 = 'Shipped', 4 = 'Delivered', 5 = 'Cancelled')
        MQL,
    <<<'MQL'
        CREATE COLLECTION [Shop].[Products] WITH SCHEMA (
          [Sku] STRING PRIMARY KEY,
          [Name] STRING NOT NULL,
          [Price] DECIMAL NOT NULL,
          [Stock] INT32 NOT NULL,
          [Tags] ARRAY STRING NOT NULL DEFAULT [],
          [Dimensions] OBJECT (
            [Width] INT32 NOT NULL,
            [Height] INT32 NOT NULL,
            [Depth] INT32 NOT NULL
          ) NULLABLE,
          [Embedding] VECTOR(3) NULLABLE
        )
        MQL,
    <<<'MQL'
        CREATE COLLECTION [Shop].[Customers] WITH SCHEMA (
          [Id] INT32 PRIMARY KEY,
          [Name] STRING NOT NULL,
          [Email] STRING NULLABLE,
          [Country] STRING NOT NULL,
          [Since] DATEONLY NOT NULL
        )
        MQL,
    <<<'MQL'
        CREATE COLLECTION [Shop].[Orders] WITH SCHEMA (
          [Id] GUID PRIMARY KEY SEQUENTIAL,
          [CustomerId] INT32 NOT NULL REFERENCES [Shop].[Customers],
          [Status] [Shop].[OrderStatus] NOT NULL DEFAULT 1,
          [PlacedAt] DATETIME NOT NULL DEFAULT NOW,
          [DeliverOn] DATEONLY NULLABLE
        )
        MQL,
    <<<'MQL'
        CREATE COLLECTION [Shop].[Lines] WITH SCHEMA (
          [Id] GUID PRIMARY KEY SEQUENTIAL,
          [OrderId] GUID NOT NULL REFERENCES [Shop].[Orders],
          [Sku] STRING NOT NULL REFERENCES [Shop].[Products],
          [Quantity] INT32 NOT NULL,
          [UnitPrice] DECIMAL NOT NULL
        )
        MQL,
    <<<'MQL'
        CREATE COLLECTION [Shop].[Prices] (Temporal: TRUE) WITH SCHEMA (
          [Sku] STRING PRIMARY KEY,
          [Price] DECIMAL NOT NULL
        )
        MQL,
    <<<'MQL'
        CREATE COLLECTION [Shop].[Payments] WITH SCHEMA (
          [Id] GUID PRIMARY KEY SEQUENTIAL,
          [OrderId] GUID NOT NULL REFERENCES [Shop].[Orders],
          [Amount] DECIMAL NOT NULL
        )
        WITH SUBTYPE [card] ([Last4] STRING NOT NULL)
        WITH SUBTYPE [invoice] ([DueDays] INT32 NOT NULL)
        MQL,
    <<<'MQL'
        CREATE COLLECTION [Shop].[Reviews] WITH SCHEMA (
          [Id] GUID PRIMARY KEY SEQUENTIAL,
          [Sku] STRING NOT NULL REFERENCES [Shop].[Products],
          [Stars] INT32 NOT NULL,
          [Text] STRING NULLABLE
        )
        MQL,
    'CREATE INDEX ON [Shop].[Orders] ([PlacedAt])',
    'COMMIT MIGRATION',
    <<<'MQL'
        INSERT INTO [Shop].[Products] (
          ([Sku]: 'ELE-2001', [Name]: 'Aurora headphones', [Price]: 2490, [Stock]: 12,
           [Tags]: ['wireless'], [Dimensions]: ([Width]: 180, [Height]: 200, [Depth]: 80),
           [Embedding]: VECTOR[0.9, 0.1, 0.0]),
          ([Sku]: 'CMP-1101', [Name]: 'Mechanical keyboard', [Price]: 1490, [Stock]: 30,
           [Tags]: ['usb-c'], [Embedding]: VECTOR[0.1, 0.9, 0.2]),
          ([Sku]: 'CMP-1102', [Name]: 'Ergonomic mouse', [Price]: 690, [Stock]: 45,
           [Tags]: ['wireless', 'usb-c'], [Embedding]: VECTOR[0.2, 0.8, 0.3]),
          ([Sku]: 'HOM-3002', [Name]: 'Ceramic mug set', [Price]: 290, [Stock]: 0)
        )
        MQL,
    <<<'MQL'
        INSERT INTO [Shop].[Customers] (
          ([Id]: 1, [Name]: 'Ada Lindqvist', [Email]: 'ada@example.com', [Country]: 'SE',
           [Since]: '2024-03-14'),
          ([Id]: 2, [Name]: 'Bruno Costa', [Email]: 'bruno@example.com', [Country]: 'PT',
           [Since]: '2025-01-09'),
          ([Id]: 3, [Name]: 'Chen Wei', [Country]: 'SE', [Since]: '2025-06-30')
        )
        MQL,
    <<<'MQL'
        INSERT INTO [Shop].[Orders] (
          ([Id]: '10000000-0000-4000-8000-000000000001', [CustomerId]: 1, [Status]: 4,
           [PlacedAt]: '2026-03-02T09:15:00Z', [DeliverOn]: '2026-03-05'),
          ([Id]: '10000000-0000-4000-8000-000000000002', [CustomerId]: 2, [Status]: 3,
           [PlacedAt]: '2026-03-10T14:40:00Z', [DeliverOn]: '2026-03-14'),
          ([Id]: '10000000-0000-4000-8000-000000000003', [CustomerId]: 1, [Status]: 2,
           [PlacedAt]: '2026-03-18T08:05:00Z', [DeliverOn]: '2026-03-21'),
          ([Id]: '10000000-0000-4000-8000-000000000004', [CustomerId]: 3, [Status]: 1,
           [PlacedAt]: '2026-03-20T19:30:00Z')
        )
        MQL,
    <<<'MQL'
        INSERT INTO [Shop].[Lines] (
          ([Id]: '20000000-0000-4000-8000-000000000001',
           [OrderId]: '10000000-0000-4000-8000-000000000001',
           [Sku]: 'ELE-2001', [Quantity]: 1, [UnitPrice]: 2490),
          ([Id]: '20000000-0000-4000-8000-000000000002',
           [OrderId]: '10000000-0000-4000-8000-000000000001',
           [Sku]: 'CMP-1102', [Quantity]: 2, [UnitPrice]: 690),
          ([Id]: '20000000-0000-4000-8000-000000000003',
           [OrderId]: '10000000-0000-4000-8000-000000000002',
           [Sku]: 'CMP-1101', [Quantity]: 1, [UnitPrice]: 1490),
          ([Id]: '20000000-0000-4000-8000-000000000004',
           [OrderId]: '10000000-0000-4000-8000-000000000003',
           [Sku]: 'CMP-1102', [Quantity]: 1, [UnitPrice]: 690),
          ([Id]: '20000000-0000-4000-8000-000000000005',
           [OrderId]: '10000000-0000-4000-8000-000000000004',
           [Sku]: 'ELE-2001', [Quantity]: 1, [UnitPrice]: 2490),
          ([Id]: '20000000-0000-4000-8000-000000000006',
           [OrderId]: '10000000-0000-4000-8000-000000000004',
           [Sku]: 'CMP-1101', [Quantity]: 1, [UnitPrice]: 1490)
        )
        MQL,
    <<<'MQL'
        INSERT INTO [Shop].[Prices] (
          ([Sku]: 'ELE-2001', [Price]: 2690)
            VALID FROM '2026-01-01T00:00:00Z' TO '2026-03-01T00:00:00Z',
          ([Sku]: 'ELE-2001', [Price]: 2490) VALID FROM '2026-03-01T00:00:00Z',
          ([Sku]: 'CMP-1101', [Price]: 1490) VALID FROM '2026-01-01T00:00:00Z',
          ([Sku]: 'CMP-1102', [Price]: 790)
            VALID FROM '2026-01-01T00:00:00Z' TO '2026-02-15T00:00:00Z',
          ([Sku]: 'CMP-1102', [Price]: 690) VALID FROM '2026-02-15T00:00:00Z',
          ([Sku]: 'HOM-3002', [Price]: 290) VALID FROM '2026-01-01T00:00:00Z'
        )
        MQL,
    <<<'MQL'
        INSERT INTO [Shop].[Payments] SUBTYPE [card] (
          ([Id]: '30000000-0000-4000-8000-000000000001',
           [OrderId]: '10000000-0000-4000-8000-000000000001', [Amount]: 3870, [Last4]: '4242'),
          ([Id]: '30000000-0000-4000-8000-000000000003',
           [OrderId]: '10000000-0000-4000-8000-000000000003', [Amount]: 690, [Last4]: '1881')
        )
        MQL,
    <<<'MQL'
        INSERT INTO [Shop].[Payments] SUBTYPE [invoice] (
          ([Id]: '30000000-0000-4000-8000-000000000002',
           [OrderId]: '10000000-0000-4000-8000-000000000002', [Amount]: 1490, [DueDays]: 30)
        )
        MQL,
    <<<'MQL'
        INSERT INTO [Shop].[Reviews] (
          ([Id]: '40000000-0000-4000-8000-000000000001', [Sku]: 'ELE-2001', [Stars]: 5,
           [Text]: 'Clear sound and a long battery life.'),
          ([Id]: '40000000-0000-4000-8000-000000000002', [Sku]: 'CMP-1102', [Stars]: 4,
           [Text]: 'Comfortable, but the scroll wheel is loud.'),
          ([Id]: '40000000-0000-4000-8000-000000000003', [Sku]: 'CMP-1101', [Stars]: 3)
        )
        MQL,
];

$shop = Connection::connect((string) getenv('MNEMIC_URL'));
foreach ($statements as $statement) {
    $shop->execute($statement);
}
$counts = $shop->query(
    "FROM [Mnemic].[CollectionStats]
    WHERE [Name] STARTSWITH '[Shop]'
    ORDER BY [Name]
    SELECT [Name], [DocumentCount]",
);
foreach ($counts as $collection) {
    echo $collection['Name'], ': ', $collection['DocumentCount'], "\n";
}
$shop->close();
```

```shell
php collections.php
```

It prints:

```text
[Shop].[Customers]: 3
[Shop].[Lines]: 6
[Shop].[Orders]: 4
[Shop].[Payments]: 3
[Shop].[Prices]: 6
[Shop].[Products]: 4
[Shop].[Reviews]: 3
```

Connecting as `sa` to a database the server does not hold creates it, so the program's connection creates `shop`. `BEGIN MIGRATION 0` runs only on a database no migration has changed, and `COMMIT MIGRATION` raises its schema level to 1 ([migrations](../../MqlReference/migrations.md)). A migration's statements run on the connection that began it, as this program's do.

To start over, drop the database on a [connection to the server](connecting.md#a-connection-to-the-server), or in [the shell](../../shell.md), and run `collections.php` again:

> [!CAUTION]
> `DROP DATABASE` deletes the database's files and cannot be undone.

```sql
DROP DATABASE [shop];
```

## A first program

```php title="first.php"
<?php

declare(strict_types=1);

use Mnemic\Connection;
use Mnemic\Decimal;

require __DIR__ . '/vendor/autoload.php';

$shop = Connection::connect((string) getenv('MNEMIC_URL'));
$shop->execute(
    'INSERT INTO [Shop].[Products]
    ([Sku]: @sku, [Name]: @name, [Price]: @price, [Stock]: @stock)
    ON CONFLICT DO NOTHING',
    [
        'sku' => 'HOM-3001',
        'name' => 'Pour-over coffee set',
        'price' => Decimal::fromInt(540),
        'stock' => 8,
    ],
);
$cheap = $shop->query(
    'FROM [Shop].[Products]
    WHERE [Price] < @limit
    ORDER BY [Name]
    SELECT [Sku], [Name], [Price]',
    ['limit' => Decimal::fromInt(3000)],
);
foreach ($cheap as $product) {
    echo $product['Sku'], ': ', $product['Name'], ', ', $product['Price'], "\n";
}
$shop->close();
```

```shell
php first.php
```

It prints:

```text
ELE-2001: Aurora headphones, 2490
HOM-3002: Ceramic mug set, 290
CMP-1102: Ergonomic mouse, 690
CMP-1101: Mechanical keyboard, 1490
HOM-3001: Pour-over coffee set, 540
```

`Connection::connect` opens a connection to the database `MNEMIC_URL` names, and `close` closes it. `execute` runs a statement and returns its outcome, and `query` streams the rows of one, each a `Row` that reads its columns by name. The statement's text names each value with `@`, and the array gives the values by name, without the `@`, so every value travels as a parameter, never as text ([queries](queries.md)). `ON CONFLICT DO NOTHING` leaves a product that is already there as it is, so the program runs again without a [`UNIQUE_VIOLATION`](../../MqlReference/errors.md#unique_violation).

## Next steps

- [Your own types](types.md) — read rows into classes you write.
- [Transactions](transactions.md) — run several writes as one, and again when they collide with another.
- [Subscriptions](subscriptions.md) — hear about each change to the documents you name.
- [The shell](../../shell.md) and [Studio](../../studio.md) — run statements by hand.

## What the client is made of

- `Connection::connect($url, $options)` opens a `Mnemic\Connection`, one session on the server, which runs its statements in the order they were sent ([connecting](connecting.md)).
- `new Pool($url)` keeps connections to one database and lends one to each unit of work ([the pool](pooling.md)).
- `query` and `execute` send one statement. A `Row` reads like an array of its columns, and its values are exact: a `DECIMAL` is a `Mnemic\Decimal` that keeps its scale ([values](values.md)). `Rows::as` decodes each row into a class you write ([your own types](types.md)).
- `runTransaction($work)` and `batch($statements)` run statements as one atomic unit ([transactions](transactions.md)).
- `subscribe($statement)` delivers the notifications of a `SUBSCRIBE` statement ([subscriptions](subscriptions.md)).
- `vendor/bin/mnemic-codegen` writes the same classes from a database's catalog, for a program that would rather generate them ([code generation](codegen.md)).
- <a id="the-protocol-core"></a>`Mnemic\Protocol` is the client's core without its sockets, for a program with a transport of its own ([the protocol core](protocol-core.md)).

Every call is a statement on the way to the server, so the client can do nothing an MQL statement cannot.

## Errors

A statement or a connection the server refuses throws a `ServerException`, whose `errorClass` and `errorCode` say what kind of failure it is and which error. [Errors](errors.md) lists every exception the client throws and the members that say what happened.

## Pages

- [Connecting](connecting.md): connection URLs, certificates and fingerprints, credentials, blocking or fibers, revocation and closing.
- [Queries](queries.md): statements and their parameters, the statement builder, names, nested documents, streaming rows, request options and read sources.
- [Your own types](types.md): rows decoded into classes you write, with nested objects and arrays, enums and subtypes.
- [Values](values.md): the exact types of MQL's values, their conversions and how parameters bind.
- [Transactions](transactions.md): transactions that run again when they collide, atomic batches and distributed transactions.
- [Errors](errors.md): the exceptions the client throws and what each one holds.
- [Subscriptions](subscriptions.md): change, dependency and plugin notifications.
- [Temporal collections](temporal.md): versions valid over time, reading the past and scheduling a change.
- [The pool](pooling.md): leasing connections, resetting sessions, sizing the pool, and the pool under FPM and in workers.
- [Several servers](several-servers.md): one pool for servers that hold the same data, where reads go, and what happens when another takes over.
- [Cancellation](cancellation.md): timeouts, cancel handles and stopping a statement.
- [Telemetry](telemetry.md): OpenTelemetry spans and metrics.
- [Code generation](codegen.md): the same classes written from a database's catalog, and kept current.
- [The protocol core](protocol-core.md): `Mnemic\Protocol\ClientProtocol`, the client's core without its sockets.
