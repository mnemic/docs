# TypeScript client

The TypeScript client, `@mnemic/client`, lets an application on Node.js, Bun, Deno or Cloudflare Workers send MQL to a Mnemic server and read exact values. It is open source under the Apache License 2.0 and has no dependencies.

## Before you start

- Node.js 24 runs the examples as written: it runs a `.ts` file as it is and knows `await using`. The client itself supports Node.js 22.12 and later, Bun, Deno and Cloudflare Workers.
- A Mnemic server: the [quickstart](../../quickstart.md)'s container, or a server of your own.
- `MNEMIC_URL` set to the connection string of the database `shop` on that server, as the quickstart sets it. Every program on these pages reads its connection from it ([the connection string](connecting.md#the-connection-string)).

## Install

```shell
npm install @mnemic/client
```

To start from an empty folder, make it a project whose `.ts` files are modules, then install the client into it:

```shell
npm init -y
npm pkg set type=module
npm install @mnemic/client
```

Save each example as a file of the project, such as `app.ts`, and run it with `node app.ts`.

Bun and Deno install the same package, and Deno can also take it from JSR as `@mnemic/client`. A Cloudflare Workers project installs it with npm too: the Workers bundler picks the build that connects through Workers' own sockets ([Cloudflare Workers](connecting.md#cloudflare-workers)).

## The examples' collections

The examples on these pages run on `shop`, the [sample database](../../MqlReference/sample-database.md): products, customers, their orders and payments, and prices over time. This program creates its collections from the sample database's script and fills them with its data:

```ts title="setup.ts"
import { createClient } from '@mnemic/client';

// The sample database's setup script, then its data, one statement to a string.
const statements = [
  'BEGIN MIGRATION 0',
  `CREATE ENUM [Shop].[OrderStatus] (INT32)
VALUES (1 = 'Placed', 2 = 'Paid', 3 = 'Shipped', 4 = 'Delivered', 5 = 'Cancelled')`,
  `CREATE COLLECTION [Shop].[Products] WITH SCHEMA (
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
)`,
  `CREATE COLLECTION [Shop].[Customers] WITH SCHEMA (
  [Id] INT32 PRIMARY KEY,
  [Name] STRING NOT NULL,
  [Email] STRING NULLABLE,
  [Country] STRING NOT NULL,
  [Since] DATEONLY NOT NULL
)`,
  `CREATE COLLECTION [Shop].[Orders] WITH SCHEMA (
  [Id] GUID PRIMARY KEY SEQUENTIAL,
  [CustomerId] INT32 NOT NULL REFERENCES [Shop].[Customers],
  [Status] [Shop].[OrderStatus] NOT NULL DEFAULT 1,
  [PlacedAt] DATETIME NOT NULL DEFAULT NOW,
  [DeliverOn] DATEONLY NULLABLE
)`,
  `CREATE COLLECTION [Shop].[Lines] WITH SCHEMA (
  [Id] GUID PRIMARY KEY SEQUENTIAL,
  [OrderId] GUID NOT NULL REFERENCES [Shop].[Orders],
  [Sku] STRING NOT NULL REFERENCES [Shop].[Products],
  [Quantity] INT32 NOT NULL,
  [UnitPrice] DECIMAL NOT NULL
)`,
  `CREATE COLLECTION [Shop].[Prices] (Temporal: TRUE) WITH SCHEMA (
  [Sku] STRING PRIMARY KEY,
  [Price] DECIMAL NOT NULL
)`,
  `CREATE COLLECTION [Shop].[Payments] WITH SCHEMA (
  [Id] GUID PRIMARY KEY SEQUENTIAL,
  [OrderId] GUID NOT NULL REFERENCES [Shop].[Orders],
  [Amount] DECIMAL NOT NULL
)
WITH SUBTYPE [card] ([Last4] STRING NOT NULL)
WITH SUBTYPE [invoice] ([DueDays] INT32 NOT NULL)`,
  `CREATE COLLECTION [Shop].[Reviews] WITH SCHEMA (
  [Id] GUID PRIMARY KEY SEQUENTIAL,
  [Sku] STRING NOT NULL REFERENCES [Shop].[Products],
  [Stars] INT32 NOT NULL,
  [Text] STRING NULLABLE
)`,
  'CREATE INDEX ON [Shop].[Orders] ([PlacedAt])',
  'COMMIT MIGRATION',
  `INSERT INTO [Shop].[Products] (
  ([Sku]: 'ELE-2001', [Name]: 'Aurora headphones', [Price]: 2490, [Stock]: 12,
   [Tags]: ['wireless'], [Dimensions]: ([Width]: 180, [Height]: 200, [Depth]: 80),
   [Embedding]: VECTOR[0.9, 0.1, 0.0]),
  ([Sku]: 'CMP-1101', [Name]: 'Mechanical keyboard', [Price]: 1490, [Stock]: 30,
   [Tags]: ['usb-c'], [Embedding]: VECTOR[0.1, 0.9, 0.2]),
  ([Sku]: 'CMP-1102', [Name]: 'Ergonomic mouse', [Price]: 690, [Stock]: 45,
   [Tags]: ['wireless', 'usb-c'], [Embedding]: VECTOR[0.2, 0.8, 0.3]),
  ([Sku]: 'HOM-3002', [Name]: 'Ceramic mug set', [Price]: 290, [Stock]: 0)
)`,
  `INSERT INTO [Shop].[Customers] (
  ([Id]: 1, [Name]: 'Ada Lindqvist', [Email]: 'ada@example.com', [Country]: 'SE',
   [Since]: '2024-03-14'),
  ([Id]: 2, [Name]: 'Bruno Costa', [Email]: 'bruno@example.com', [Country]: 'PT',
   [Since]: '2025-01-09'),
  ([Id]: 3, [Name]: 'Chen Wei', [Country]: 'SE', [Since]: '2025-06-30')
)`,
  `INSERT INTO [Shop].[Orders] (
  ([Id]: '10000000-0000-4000-8000-000000000001', [CustomerId]: 1, [Status]: 4,
   [PlacedAt]: '2026-03-02T09:15:00Z', [DeliverOn]: '2026-03-05'),
  ([Id]: '10000000-0000-4000-8000-000000000002', [CustomerId]: 2, [Status]: 3,
   [PlacedAt]: '2026-03-10T14:40:00Z', [DeliverOn]: '2026-03-14'),
  ([Id]: '10000000-0000-4000-8000-000000000003', [CustomerId]: 1, [Status]: 2,
   [PlacedAt]: '2026-03-18T08:05:00Z', [DeliverOn]: '2026-03-21'),
  ([Id]: '10000000-0000-4000-8000-000000000004', [CustomerId]: 3, [Status]: 1,
   [PlacedAt]: '2026-03-20T19:30:00Z')
)`,
  `INSERT INTO [Shop].[Lines] (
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
)`,
  `INSERT INTO [Shop].[Prices] (
  ([Sku]: 'ELE-2001', [Price]: 2690)
    VALID FROM '2026-01-01T00:00:00Z' TO '2026-03-01T00:00:00Z',
  ([Sku]: 'ELE-2001', [Price]: 2490) VALID FROM '2026-03-01T00:00:00Z',
  ([Sku]: 'CMP-1101', [Price]: 1490) VALID FROM '2026-01-01T00:00:00Z',
  ([Sku]: 'CMP-1102', [Price]: 790)
    VALID FROM '2026-01-01T00:00:00Z' TO '2026-02-15T00:00:00Z',
  ([Sku]: 'CMP-1102', [Price]: 690) VALID FROM '2026-02-15T00:00:00Z',
  ([Sku]: 'HOM-3002', [Price]: 290) VALID FROM '2026-01-01T00:00:00Z'
)`,
  `INSERT INTO [Shop].[Payments] SUBTYPE [card] (
  ([Id]: '30000000-0000-4000-8000-000000000001',
   [OrderId]: '10000000-0000-4000-8000-000000000001', [Amount]: 3870, [Last4]: '4242'),
  ([Id]: '30000000-0000-4000-8000-000000000003',
   [OrderId]: '10000000-0000-4000-8000-000000000003', [Amount]: 690, [Last4]: '1881')
)`,
  `INSERT INTO [Shop].[Payments] SUBTYPE [invoice] (
  ([Id]: '30000000-0000-4000-8000-000000000002',
   [OrderId]: '10000000-0000-4000-8000-000000000002', [Amount]: 1490, [DueDays]: 30)
)`,
  `INSERT INTO [Shop].[Reviews] (
  ([Id]: '40000000-0000-4000-8000-000000000001', [Sku]: 'ELE-2001', [Stars]: 5,
   [Text]: 'Clear sound and a long battery life.'),
  ([Id]: '40000000-0000-4000-8000-000000000002', [Sku]: 'CMP-1102', [Stars]: 4,
   [Text]: 'Comfortable, but the scroll wheel is loud.'),
  ([Id]: '40000000-0000-4000-8000-000000000003', [Sku]: 'CMP-1101', [Stars]: 3)
)`,
];

await using shop = createClient(process.env['MNEMIC_URL'] ?? '');

// A migration belongs to one session, so the statements run on one leased connection.
await using session = await shop.acquire();
for (const statement of statements) {
  await session.execute(statement);
}

const counts = session.query(`FROM [Mnemic].[CollectionStats]
WHERE [Name] STARTSWITH '[Shop]'
ORDER BY [Name]
SELECT [Name], [DocumentCount]`);
for await (const { Name, DocumentCount } of counts) {
  console.log(`${String(Name)}: ${String(DocumentCount)}`);
}
```

Run it once:

```shell
node setup.ts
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

`BEGIN MIGRATION 0` runs only on a database that no migration has changed, and the statements up to `COMMIT MIGRATION` commit together and raise its schema level to 1 ([migrations](../../MqlReference/migrations.md)). So the program runs once. Run again, it fails with [`SCHEMA_LEVEL_MISMATCH`](../../MqlReference/errors.md#schema_level_mismatch) and changes nothing.

To start over, connect without a database, as [a connection to the server](connecting.md#a-connection-to-the-server) does, and run `DROP DATABASE [shop]`. Then run this program again ([start over](../../MqlReference/sample-database.md#start-over)).

## A first program

```ts title="app.ts"
import { createClient, mql } from '@mnemic/client';

await using shop = createClient(process.env['MNEMIC_URL'] ?? '');

await shop.execute(mql`INSERT INTO [Shop].[Products]
  ([Sku]: ${'HOM-3001'}, [Name]: ${'Pour-over coffee set'}, [Price]: 540, [Stock]: 8)
  ON CONFLICT DO NOTHING`);

const cheap = shop.query(mql`FROM [Shop].[Products]
WHERE [Price] < ${1000}
ORDER BY [Name]`);
for await (const product of cheap) {
  console.log(`${String(product['Sku'])}: ${String(product['Name'])}, ${String(product['Price'])}`);
}
```

```shell
node app.ts
```

It prints:

```text
HOM-3002: Ceramic mug set, 290
CMP-1102: Ergonomic mouse, 690
HOM-3001: Pour-over coffee set, 540
```

`createClient` makes a client for one database. It opens connections as its calls need them and keeps them for the next calls ([the pool](pooling.md)), and `await using` closes it at the end of the program. `execute` runs a statement and returns its outcome, and `query` streams the rows of one.

The values in a statement travel as parameters, never as text: an `mql` template turns each `${…}` into one ([queries](queries.md)). `ON CONFLICT DO NOTHING` leaves a product that is already there as it is, so the program runs again without a [`UNIQUE_VIOLATION`](../../MqlReference/errors.md#unique_violation).

## Next steps

- [Your own types](types.md): read rows as interfaces of your own, each row checked against its shape.
- [Transactions](transactions.md): run several writes as one, run again when they collide.
- [Subscriptions](subscriptions.md): hear of every change committed to a collection.
- [The shell](../../shell.md) and [Studio](../../studio.md): run statements by hand on the same database.

## What the client is made of

- `connect(url)` opens one `Connection`, one session on the server, whose statements run one after another in the order they were sent.
- `createClient(url)` makes a `Client`, a pool of such connections for one database, user and TLS setup. It leases a connection to each call, or to the holder of an `acquire()`.
- `query` and `execute`, on either, send one statement. Rows are plain objects of their columns, and values are exact: an `INT64` is a `bigint`, a `DECIMAL` a `Decimal` that keeps its scale, a `DATETIME` a `DateTime` that keeps its ticks and offset ([values](values.md)).
- `transaction(work)` and `batch(statements)` run statements as one atomic unit ([transactions](transactions.md)).
- `rowDecoder(shape)` reads rows into types you write yourself, holding each row to its type's shape ([your own types](types.md)). `@mnemic/codegen` can write the same types from a database's catalog instead ([code generation](codegen.md)).

Every call is a statement on the way to the server, so the client can do nothing an MQL statement cannot.

## Errors

A statement or a sign-in the server refuses rejects with `MnemicError`, whose `errorClass` and `code` say what kind of failure it is and which error. [Errors](errors.md) lists every error a call rejects with and the members that say what happened.

## Pages

- [Connecting](connecting.md): connection strings, certificates and their fingerprints, credentials, Cloudflare Workers, and closing.
- [Queries](queries.md): statements and their parameters, numbers, nested documents, streaming rows, request options and read sources.
- [Your own types](types.md): rows read into your own types, their nested objects, arrays, enums and subtypes, and the rows a type refuses.
- [Values](values.md): the exact types of MQL's values and their conversions.
- [Transactions](transactions.md): transactions that run again, atomic batches and distributed transactions.
- [Errors](errors.md): the errors a call rejects with, what each one holds, and what a refused sign-in rejects with.
- [Subscriptions](subscriptions.md): notifications of committed changes, of the documents a document references, and of plugin events.
- [Temporal collections](temporal.md): versions valid over time, reading the past, and scheduling a change.
- [The pool](pooling.md): leasing connections, resetting sessions and sizing the pool.
- [Several servers](several-servers.md) — **Enterprise.** One client for servers that hold the same data, where its reads go, and what it does when one fails.
- [Cancellation](cancellation.md): stopping a statement with an `AbortSignal`.
- [Telemetry](telemetry.md): OpenTelemetry spans and metrics.
- [Code generation](codegen.md): the same types written from a database's catalog, and keeping them current.
