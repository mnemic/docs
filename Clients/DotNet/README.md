# .NET client

Read and write Mnemic documents as instances of your own .NET classes, and query them with LINQ.

The client is the NuGet package `Mnemic.Client.Remote`, for .NET 11. Each LINQ query becomes one MQL statement, which the server runs like any other.

## Before you start

- The .NET 11 SDK.
- A Mnemic server: the [quickstart](../../quickstart.md)'s container, or one of your own.
- `MNEMIC_URL` set to the URL of the database `shop` on that server, with the certificate's fingerprint, as the quickstart sets it. Every program on these pages reads its connection from it.

## Install

```shell no-run
dotnet add package Mnemic.Client.Remote
```

That command adds the client to a .NET 11 project. To follow these pages from an empty folder, create a console application in it and add the client:

```shell
dotnet new console
dotnet add package Mnemic.Client.Remote
```

Each program on these pages is the whole of the project's `Program.cs`, and `dotnet run` runs it.

`Mnemic.Client.Remote` connects to a server and holds no database engine. To keep the database inside your own process instead, install `Mnemic.Client.InProcess` ([embedded databases](embedded.md)).

## The examples' collections

The examples run on `shop`, the [sample database](../../MqlReference/sample-database.md): an online shop with products, customers, orders and payments. Put this program in `Program.cs`. It creates the collections with the sample's setup script, then fills them with its data:

```csharp title="Program.cs"
using Mnemic.Client.Remote;

await using var shop = await MnemicDatabaseExtensions.OpenRemoteAsync(
    Environment.GetEnvironmentVariable("MNEMIC_URL")!,
    options => { });

await shop.ExecuteAsync("""
    BEGIN MIGRATION 0;

    CREATE ENUM [Shop].[OrderStatus] (INT32)
    VALUES (1 = 'Placed', 2 = 'Paid', 3 = 'Shipped', 4 = 'Delivered', 5 = 'Cancelled');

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
    );

    CREATE COLLECTION [Shop].[Customers] WITH SCHEMA (
      [Id] INT32 PRIMARY KEY,
      [Name] STRING NOT NULL,
      [Email] STRING NULLABLE,
      [Country] STRING NOT NULL,
      [Since] DATEONLY NOT NULL
    );

    CREATE COLLECTION [Shop].[Orders] WITH SCHEMA (
      [Id] GUID PRIMARY KEY SEQUENTIAL,
      [CustomerId] INT32 NOT NULL REFERENCES [Shop].[Customers],
      [Status] [Shop].[OrderStatus] NOT NULL DEFAULT 1,
      [PlacedAt] DATETIME NOT NULL DEFAULT NOW,
      [DeliverOn] DATEONLY NULLABLE
    );

    CREATE COLLECTION [Shop].[Lines] WITH SCHEMA (
      [Id] GUID PRIMARY KEY SEQUENTIAL,
      [OrderId] GUID NOT NULL REFERENCES [Shop].[Orders],
      [Sku] STRING NOT NULL REFERENCES [Shop].[Products],
      [Quantity] INT32 NOT NULL,
      [UnitPrice] DECIMAL NOT NULL
    );

    CREATE COLLECTION [Shop].[Prices] (Temporal: TRUE) WITH SCHEMA (
      [Sku] STRING PRIMARY KEY,
      [Price] DECIMAL NOT NULL
    );

    CREATE COLLECTION [Shop].[Payments] WITH SCHEMA (
      [Id] GUID PRIMARY KEY SEQUENTIAL,
      [OrderId] GUID NOT NULL REFERENCES [Shop].[Orders],
      [Amount] DECIMAL NOT NULL
    )
    WITH SUBTYPE [card] ([Last4] STRING NOT NULL)
    WITH SUBTYPE [invoice] ([DueDays] INT32 NOT NULL);

    CREATE COLLECTION [Shop].[Reviews] WITH SCHEMA (
      [Id] GUID PRIMARY KEY SEQUENTIAL,
      [Sku] STRING NOT NULL REFERENCES [Shop].[Products],
      [Stars] INT32 NOT NULL,
      [Text] STRING NULLABLE
    );

    CREATE INDEX ON [Shop].[Orders] ([PlacedAt]);

    COMMIT MIGRATION;
    """);

await shop.ExecuteAsync("""
    INSERT INTO [Shop].[Products] (
      ([Sku]: 'ELE-2001', [Name]: 'Aurora headphones', [Price]: 2490, [Stock]: 12,
       [Tags]: ['wireless'], [Dimensions]: ([Width]: 180, [Height]: 200, [Depth]: 80),
       [Embedding]: VECTOR[0.9, 0.1, 0.0]),
      ([Sku]: 'CMP-1101', [Name]: 'Mechanical keyboard', [Price]: 1490, [Stock]: 30,
       [Tags]: ['usb-c'], [Embedding]: VECTOR[0.1, 0.9, 0.2]),
      ([Sku]: 'CMP-1102', [Name]: 'Ergonomic mouse', [Price]: 690, [Stock]: 45,
       [Tags]: ['wireless', 'usb-c'], [Embedding]: VECTOR[0.2, 0.8, 0.3]),
      ([Sku]: 'HOM-3002', [Name]: 'Ceramic mug set', [Price]: 290, [Stock]: 0)
    );

    INSERT INTO [Shop].[Customers] (
      ([Id]: 1, [Name]: 'Ada Lindqvist', [Email]: 'ada@example.com', [Country]: 'SE',
       [Since]: '2024-03-14'),
      ([Id]: 2, [Name]: 'Bruno Costa', [Email]: 'bruno@example.com', [Country]: 'PT',
       [Since]: '2025-01-09'),
      ([Id]: 3, [Name]: 'Chen Wei', [Country]: 'SE', [Since]: '2025-06-30')
    );

    INSERT INTO [Shop].[Orders] (
      ([Id]: '10000000-0000-4000-8000-000000000001', [CustomerId]: 1, [Status]: 4,
       [PlacedAt]: '2026-03-02T09:15:00Z', [DeliverOn]: '2026-03-05'),
      ([Id]: '10000000-0000-4000-8000-000000000002', [CustomerId]: 2, [Status]: 3,
       [PlacedAt]: '2026-03-10T14:40:00Z', [DeliverOn]: '2026-03-14'),
      ([Id]: '10000000-0000-4000-8000-000000000003', [CustomerId]: 1, [Status]: 2,
       [PlacedAt]: '2026-03-18T08:05:00Z', [DeliverOn]: '2026-03-21'),
      ([Id]: '10000000-0000-4000-8000-000000000004', [CustomerId]: 3, [Status]: 1,
       [PlacedAt]: '2026-03-20T19:30:00Z')
    );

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
    );

    INSERT INTO [Shop].[Prices] (
      ([Sku]: 'ELE-2001', [Price]: 2690)
        VALID FROM '2026-01-01T00:00:00Z' TO '2026-03-01T00:00:00Z',
      ([Sku]: 'ELE-2001', [Price]: 2490) VALID FROM '2026-03-01T00:00:00Z',
      ([Sku]: 'CMP-1101', [Price]: 1490) VALID FROM '2026-01-01T00:00:00Z',
      ([Sku]: 'CMP-1102', [Price]: 790)
        VALID FROM '2026-01-01T00:00:00Z' TO '2026-02-15T00:00:00Z',
      ([Sku]: 'CMP-1102', [Price]: 690) VALID FROM '2026-02-15T00:00:00Z',
      ([Sku]: 'HOM-3002', [Price]: 290) VALID FROM '2026-01-01T00:00:00Z'
    );

    INSERT INTO [Shop].[Payments] SUBTYPE [card] (
      ([Id]: '30000000-0000-4000-8000-000000000001',
       [OrderId]: '10000000-0000-4000-8000-000000000001', [Amount]: 3870, [Last4]: '4242'),
      ([Id]: '30000000-0000-4000-8000-000000000003',
       [OrderId]: '10000000-0000-4000-8000-000000000003', [Amount]: 690, [Last4]: '1881')
    );

    INSERT INTO [Shop].[Payments] SUBTYPE [invoice] (
      ([Id]: '30000000-0000-4000-8000-000000000002',
       [OrderId]: '10000000-0000-4000-8000-000000000002', [Amount]: 1490, [DueDays]: 30)
    );

    INSERT INTO [Shop].[Reviews] (
      ([Id]: '40000000-0000-4000-8000-000000000001', [Sku]: 'ELE-2001', [Stars]: 5,
       [Text]: 'Clear sound and a long battery life.'),
      ([Id]: '40000000-0000-4000-8000-000000000002', [Sku]: 'CMP-1102', [Stars]: 4,
       [Text]: 'Comfortable, but the scroll wheel is loud.'),
      ([Id]: '40000000-0000-4000-8000-000000000003', [Sku]: 'CMP-1101', [Stars]: 3)
    );
    """);

Console.WriteLine($"shop is at schema level {shop.SchemaLevel}");
```

```shell
dotnet run
```

It prints:

```text
shop is at schema level 1
```

`BEGIN MIGRATION 0` requires a database that no migration has changed, and `COMMIT MIGRATION` raises its schema level to 1 ([migrations](../../MqlReference/migrations.md)). So the program runs once. Run again, it fails with [`SCHEMA_LEVEL_MISMATCH`](../../MqlReference/errors.md#schema_level_mismatch) and changes nothing.

Connecting as `sa` creates `shop`, since the server holds no database of that name. To start over, drop the database and run the program again ([start over](../../MqlReference/sample-database.md#start-over)).

## A first program

```csharp title="Program.cs"
using Mnemic.Client.Remote;
using Mnemic.Client.Shared.Attributes;
using Mnemic.Client.Shared.Query;

await using var shop = await MnemicDatabaseExtensions.OpenRemoteAsync(
    Environment.GetEnvironmentVariable("MNEMIC_URL")!,
    options => options.Collection<Product>(
        "[Shop].[Products]",
        collection => collection.HasKey(product => product.Sku)));

await shop.ExecuteAsync("""
    INSERT INTO [Shop].[Products]
      ([Sku]: 'HOM-3001', [Name]: 'Pour-over coffee set', [Price]: 540, [Stock]: 8)
    ON CONFLICT DO NOTHING
    """);

var affordable = await shop.GetCollection<string, Product>("[Shop].[Products]")
    .AsQueryable()
    .Where(product => product.Body.Price < 1000m)
    .OrderBy(product => product.Body.Name)
    .ToListAsync();

foreach (var product in affordable)
    Console.WriteLine($"{product.Id}: {product.Body.Name}, {product.Body.Price}");

public sealed class Product {
    public string Sku { get; set; } = "";
    public string Name { get; set; } = "";
    public decimal Price { get; set; }
    public int Stock { get; set; }
    public List<string> Tags { get; set; } = [];
    public Dimensions? Dimensions { get; set; }

    [MnemicVector(3)]
    public float[]? Embedding { get; set; }
}

public sealed class Dimensions {
    public int Width { get; set; }
    public int Height { get; set; }
    public int Depth { get; set; }
}
```

```shell
dotnet run
```

It prints:

```text
HOM-3002: Ceramic mug set, 290
CMP-1102: Ergonomic mouse, 690
HOM-3001: Pour-over coffee set, 540
```

`OpenRemoteAsync` opens the database that `MNEMIC_URL` names. It registers `Product` as the class of `[Shop].[Products]`, keyed by its `Sku`, and checks that the class describes the collection the migration created ([your own types](types.md)).

`ON CONFLICT DO NOTHING` leaves a product the collection already holds as it is, so the program prints the same when it runs again. The LINQ query becomes one MQL statement, a `FROM [Shop].[Products]` with its `WHERE` and `ORDER BY`, which the server runs as it runs one you write ([queries](queries.md)).

## Next steps

- [Reading and writing](documents.md): insert, read, update and delete a product by its key, without writing MQL.
- [Your own types](types.md): map the other collections to classes, and read a query's rows into a class of their shape.
- [Transactions](transactions.md): place an order and its lines so that both commit or neither does.
- [Subscriptions](subscriptions.md): hear about a product's change as it commits.
- [The shell](../../shell.md) and [Studio](../../studio.md): run a statement by hand, without a program.

## What the client is made of

- `MnemicDatabase` is an open database: one session on one connection at a time, which `OpenRemoteAsync` opens and disposing it gives back ([connecting](connecting.md)).
- `IMnemicCollection<TKey, TDocument>` is a collection of the database, typed by its key and its class. It reads and writes documents by key and starts a LINQ query ([reading and writing](documents.md)).
- `Document<TKey, TDocument>` is a document as the database holds it: its key, its body as an instance of the class, its revision, and the instants its version is valid from and to.
- `QueryAsync<T>` and `ExecuteAsync` send MQL as you write it, for what LINQ does not express ([queries](queries.md)).

Every operation becomes an MQL statement on its way to the server, so the client can do nothing an MQL statement cannot. The .NET client has no code generator, unlike the clients in other languages: your classes describe the collections, and the compiler checks the LINQ queries over them.

## Errors

A statement or a sign-in the server refuses throws `MqlException`, whose `Class` and `Code` say what kind of failure it is and which error. [Errors](errors.md) lists the exceptions the client throws, each for its own kind of failure, and the members that say what happened.

## Pages

- [Connecting](connecting.md): connection strings, certificates and their fingerprints, revocation, mutual TLS, credentials, timeouts and how long to keep a database open.
- [Queries](queries.md): LINQ, nested documents, joins, paging, MQL with parameters, request options, read sources, references and vector search.
- [Your own types](types.md): rows read into classes, registering a class, keys, references, computed fields, subtypes, and schema changes.
- [Values](values.md): the .NET type each MQL type is read as, and the MQL type each parameter's .NET type binds.
- [Transactions](transactions.md): several writes that commit or roll back as one, a function that runs a transaction again when it collides with another, batches and distributed transactions.
- [Errors](errors.md): the exceptions the client throws, what each one holds, and what a refused sign-in throws.
- [Subscriptions](subscriptions.md): hearing when documents change, when what a document refers to changes, and what a plugin publishes.
- [Temporal collections](temporal.md): versions valid over time, reading the past, and scheduling a change.
- [The pool](pooling.md): the connections opens share, sizing the pool and waiting for a connection.
- [Cancellation](cancellation.md): cancellation tokens, what a cancelled write reports, and statement timeouts.
- [Telemetry](telemetry.md): spans and metrics for OpenTelemetry.
- [Reading and writing](documents.md): inserting, reading, replacing, updating, upserting and deleting documents, with revision checks and attribution.
- [Embedded databases](embedded.md): a database inside your own process, in a file or in memory, its sessions and its backups.
