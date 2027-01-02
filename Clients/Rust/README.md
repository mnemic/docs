# Rust client

The Rust client, the crate `mnemic`, sends MQL to a Mnemic server from stable Rust 1.88 or later, async on tokio or blocking. It is open source under the Apache License 2.0.

## Before you start

- Rust 1.88 or later, stable, with Cargo.
- A Mnemic server: the [quickstart](../../quickstart.md)'s container, or a server of your own.
- `MNEMIC_URL` set to the server's URL, as the quickstart sets it. Every program on these pages connects with it, and its `?fingerprint=` trusts the quickstart server's own certificate ([a server's own certificate](connecting.md#a-servers-own-certificate)).

## Install

Add the client to a crate:

```shell no-run
cargo add mnemic
```

To follow these pages, create a project with the client and tokio, which runs the client's async API:

```shell
cargo new shop --vcs none
cd shop
cargo add mnemic
cargo add tokio --features macros,rt-multi-thread,time
```

Each program on these pages is a whole `src/main.rs`, and `cargo run` builds and runs it. The crate's features choose what it builds:

| Feature | What it adds |
|---|---|
| `tokio` (default) | The async API on tokio, `mnemic::Connection`. |
| `blocking` (default) | The blocking API over the standard library's sockets, `mnemic::blocking::Connection`, which starts no runtime. |
| `aws-lc-rs` (default), `ring` | The crypto provider of rustls, which runs TLS. A build with neither opens no `tcps://` connection. aws-lc-rs negotiates a post-quantum key exchange where the server offers one. |
| `jiff`, `time`, `uuid`, `rust_decimal`, `bytes` | Conversions to and from those crates' types ([values](values.md#other-crates-types)). |
| `serde` | Rows read into any `serde::Deserialize` type, through the same exact values ([values](values.md#rows-through-serde)). |

- `cargo add mnemic --no-default-features --features blocking,ring` builds the blocking API alone.
- Building either crypto provider needs a C compiler.
- The client depends on rustls and its platform verifier, tokio and a few small crates. Its protocol core, the crate `mnemic-protocol`, depends on nothing.
- OpenTelemetry is a crate of its own, `mnemic-opentelemetry`, so a program that does not depend on it builds no OpenTelemetry code ([telemetry](telemetry.md)).

## The examples' collections

The examples on these pages run on `shop`, the [sample database](../../MqlReference/sample-database.md): seven collections of an online shop and an enum. This program runs its setup script and its data, and counts the documents of each collection:

```rust title="src/main.rs"
use std::env;

use mnemic::{Config, Connection};

/// The sample database's setup script and data, a statement each.
const SCRIPT: [&str; 19] = [
    "BEGIN MIGRATION 0",
    "CREATE ENUM [Shop].[OrderStatus] (INT32)
VALUES (1 = 'Placed', 2 = 'Paid', 3 = 'Shipped', 4 = 'Delivered', 5 = 'Cancelled')",
    "CREATE COLLECTION [Shop].[Products] WITH SCHEMA (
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
)",
    "CREATE COLLECTION [Shop].[Customers] WITH SCHEMA (
  [Id] INT32 PRIMARY KEY,
  [Name] STRING NOT NULL,
  [Email] STRING NULLABLE,
  [Country] STRING NOT NULL,
  [Since] DATEONLY NOT NULL
)",
    "CREATE COLLECTION [Shop].[Orders] WITH SCHEMA (
  [Id] GUID PRIMARY KEY SEQUENTIAL,
  [CustomerId] INT32 NOT NULL REFERENCES [Shop].[Customers],
  [Status] [Shop].[OrderStatus] NOT NULL DEFAULT 1,
  [PlacedAt] DATETIME NOT NULL DEFAULT NOW,
  [DeliverOn] DATEONLY NULLABLE
)",
    "CREATE COLLECTION [Shop].[Lines] WITH SCHEMA (
  [Id] GUID PRIMARY KEY SEQUENTIAL,
  [OrderId] GUID NOT NULL REFERENCES [Shop].[Orders],
  [Sku] STRING NOT NULL REFERENCES [Shop].[Products],
  [Quantity] INT32 NOT NULL,
  [UnitPrice] DECIMAL NOT NULL
)",
    "CREATE COLLECTION [Shop].[Prices] (Temporal: TRUE) WITH SCHEMA (
  [Sku] STRING PRIMARY KEY,
  [Price] DECIMAL NOT NULL
)",
    "CREATE COLLECTION [Shop].[Payments] WITH SCHEMA (
  [Id] GUID PRIMARY KEY SEQUENTIAL,
  [OrderId] GUID NOT NULL REFERENCES [Shop].[Orders],
  [Amount] DECIMAL NOT NULL
)
WITH SUBTYPE [card] ([Last4] STRING NOT NULL)
WITH SUBTYPE [invoice] ([DueDays] INT32 NOT NULL)",
    "CREATE COLLECTION [Shop].[Reviews] WITH SCHEMA (
  [Id] GUID PRIMARY KEY SEQUENTIAL,
  [Sku] STRING NOT NULL REFERENCES [Shop].[Products],
  [Stars] INT32 NOT NULL,
  [Text] STRING NULLABLE
)",
    "CREATE INDEX ON [Shop].[Orders] ([PlacedAt])",
    "COMMIT MIGRATION",
    "INSERT INTO [Shop].[Products] (
  ([Sku]: 'ELE-2001', [Name]: 'Aurora headphones', [Price]: 2490, [Stock]: 12,
   [Tags]: ['wireless'], [Dimensions]: ([Width]: 180, [Height]: 200, [Depth]: 80),
   [Embedding]: VECTOR[0.9, 0.1, 0.0]),
  ([Sku]: 'CMP-1101', [Name]: 'Mechanical keyboard', [Price]: 1490, [Stock]: 30,
   [Tags]: ['usb-c'], [Embedding]: VECTOR[0.1, 0.9, 0.2]),
  ([Sku]: 'CMP-1102', [Name]: 'Ergonomic mouse', [Price]: 690, [Stock]: 45,
   [Tags]: ['wireless', 'usb-c'], [Embedding]: VECTOR[0.2, 0.8, 0.3]),
  ([Sku]: 'HOM-3002', [Name]: 'Ceramic mug set', [Price]: 290, [Stock]: 0)
)",
    "INSERT INTO [Shop].[Customers] (
  ([Id]: 1, [Name]: 'Ada Lindqvist', [Email]: 'ada@example.com', [Country]: 'SE',
   [Since]: '2024-03-14'),
  ([Id]: 2, [Name]: 'Bruno Costa', [Email]: 'bruno@example.com', [Country]: 'PT',
   [Since]: '2025-01-09'),
  ([Id]: 3, [Name]: 'Chen Wei', [Country]: 'SE', [Since]: '2025-06-30')
)",
    "INSERT INTO [Shop].[Orders] (
  ([Id]: '10000000-0000-4000-8000-000000000001', [CustomerId]: 1, [Status]: 4,
   [PlacedAt]: '2026-03-02T09:15:00Z', [DeliverOn]: '2026-03-05'),
  ([Id]: '10000000-0000-4000-8000-000000000002', [CustomerId]: 2, [Status]: 3,
   [PlacedAt]: '2026-03-10T14:40:00Z', [DeliverOn]: '2026-03-14'),
  ([Id]: '10000000-0000-4000-8000-000000000003', [CustomerId]: 1, [Status]: 2,
   [PlacedAt]: '2026-03-18T08:05:00Z', [DeliverOn]: '2026-03-21'),
  ([Id]: '10000000-0000-4000-8000-000000000004', [CustomerId]: 3, [Status]: 1,
   [PlacedAt]: '2026-03-20T19:30:00Z')
)",
    "INSERT INTO [Shop].[Lines] (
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
)",
    "INSERT INTO [Shop].[Prices] (
  ([Sku]: 'ELE-2001', [Price]: 2690)
    VALID FROM '2026-01-01T00:00:00Z' TO '2026-03-01T00:00:00Z',
  ([Sku]: 'ELE-2001', [Price]: 2490) VALID FROM '2026-03-01T00:00:00Z',
  ([Sku]: 'CMP-1101', [Price]: 1490) VALID FROM '2026-01-01T00:00:00Z',
  ([Sku]: 'CMP-1102', [Price]: 790)
    VALID FROM '2026-01-01T00:00:00Z' TO '2026-02-15T00:00:00Z',
  ([Sku]: 'CMP-1102', [Price]: 690) VALID FROM '2026-02-15T00:00:00Z',
  ([Sku]: 'HOM-3002', [Price]: 290) VALID FROM '2026-01-01T00:00:00Z'
)",
    "INSERT INTO [Shop].[Payments] SUBTYPE [card] (
  ([Id]: '30000000-0000-4000-8000-000000000001',
   [OrderId]: '10000000-0000-4000-8000-000000000001', [Amount]: 3870, [Last4]: '4242'),
  ([Id]: '30000000-0000-4000-8000-000000000003',
   [OrderId]: '10000000-0000-4000-8000-000000000003', [Amount]: 690, [Last4]: '1881')
)",
    "INSERT INTO [Shop].[Payments] SUBTYPE [invoice] (
  ([Id]: '30000000-0000-4000-8000-000000000002',
   [OrderId]: '10000000-0000-4000-8000-000000000002', [Amount]: 1490, [DueDays]: 30)
)",
    "INSERT INTO [Shop].[Reviews] (
  ([Id]: '40000000-0000-4000-8000-000000000001', [Sku]: 'ELE-2001', [Stars]: 5,
   [Text]: 'Clear sound and a long battery life.'),
  ([Id]: '40000000-0000-4000-8000-000000000002', [Sku]: 'CMP-1102', [Stars]: 4,
   [Text]: 'Comfortable, but the scroll wheel is loud.'),
  ([Id]: '40000000-0000-4000-8000-000000000003', [Sku]: 'CMP-1101', [Stars]: 3)
)",
];

#[tokio::main]
async fn main() -> Result<(), Box<dyn std::error::Error>> {
    let config = Config::parse(&env::var("MNEMIC_URL")?)?;
    let shop = Connection::connect_with(&config).await?;
    for statement in SCRIPT {
        shop.execute(statement).await?;
    }

    let counts = shop
        .execute(
            "FROM [Mnemic].[CollectionStats]
             WHERE [Name] STARTSWITH '[Shop]'
             ORDER BY [Name]
             SELECT [Name], [DocumentCount]",
        )
        .await?;
    for collection in counts.rows() {
        let name: String = collection.get("Name")?;
        let documents: i64 = collection.get("DocumentCount")?;
        println!("{name}: {documents}");
    }
    shop.close().await?;
    Ok(())
}
```

```shell
cargo run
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

`Config::parse` reads the URL, and `Connection::connect_with` opens a connection with it. A migration belongs to the session that began it, so the script runs on one connection. `BEGIN MIGRATION 0` runs on a database that no migration has changed, and `COMMIT MIGRATION` raises its schema level to 1 ([migrations](../../MqlReference/migrations.md)).

To start over, connect without a database and drop `shop`, then run the program again. A URL without a database, such as `tcps://sa:<password>@localhost:5150/?fingerprint=<fingerprint>`, opens a [connection to the server](connecting.md#a-connection-to-the-server), on which `DROP DATABASE [shop]` deletes the database and everything in it ([database management](../../MqlReference/databases.md)).

## A first program

```rust title="src/main.rs"
use std::env;

use mnemic::{Config, Connection, Decimal, mql};

#[tokio::main]
async fn main() -> Result<(), Box<dyn std::error::Error>> {
    let config = Config::parse(&env::var("MNEMIC_URL")?)?;
    let shop = Connection::connect_with(&config).await?;

    let (sku, name, price, stock) = ("HOM-3001", "Pour-over coffee set", Decimal::from(540), 8);
    shop.execute(mql!(
        "INSERT INTO [Shop].[Products]
           ([Sku]: {sku}, [Name]: {name}, [Price]: {price}, [Stock]: {stock})
         ON CONFLICT DO NOTHING"
    ))
    .await?;

    let limit = Decimal::from(3000);
    let mut products = shop
        .query(mql!(
            "FROM [Shop].[Products]
             WHERE [Price] < {limit}
             ORDER BY [Name]
             SELECT [Sku], [Name], [Price]"
        ))
        .await?;
    while let Some(product) = products.next().await {
        let product = product?;
        let sku: String = product.get("Sku")?;
        let name: String = product.get("Name")?;
        let price: Decimal = product.get("Price")?;
        println!("{sku}: {name}, {price}");
    }
    shop.close().await?;
    Ok(())
}
```

```shell
cargo run
```

It prints:

```text
ELE-2001: Aurora headphones, 2490
HOM-3002: Ceramic mug set, 290
CMP-1102: Ergonomic mouse, 690
CMP-1101: Mechanical keyboard, 1490
HOM-3001: Pour-over coffee set, 540
```

- `execute` runs a statement and returns its outcome, and `query` streams the rows of one. `close` closes the connection, and dropping its last handle closes it too.
- The values in a statement travel as parameters, never as text. `mql!` makes each `{…}` a parameter, and `Statement::new(text).bind(name, value)` binds the parameters a text names with `@` ([queries](queries.md)).
- `ON CONFLICT DO NOTHING` leaves a product that is already there as it is, so the program runs again without a `UNIQUE_VIOLATION` ([upserts](../../MqlReference/dml.md#insert--on-conflict-upsert)).
- `get` reads a column as a Rust type that holds its value exactly, such as a `DECIMAL` as a `mnemic::Decimal` ([values](values.md)).

`Connection::connect(&url)` parses the URL and connects in one call, as the other pages' programs do. A `Config` takes the options no URL carries, such as timeouts ([connecting](connecting.md)).

## Next steps

- [Your own types](types.md) — read rows into structs of your own, which refuse a row of another shape.
- [Transactions](transactions.md) — run several writes as one, which the client runs again when another transaction wrote first.
- [Subscriptions](subscriptions.md) — hear of each change that commits, without polling.
- [The shell](../../shell.md) and [Studio](../../studio.md) — run statements by hand against the same server.

## What the client is made of

- `mnemic::Connection::connect(url)` opens one session on the server. A `Connection` is a handle that clones cheaply. The statements of several tasks are written to it at once and run one after another, in the order they were sent ([connecting](connecting.md)).
- `query` streams a statement's rows as `mnemic::Row`s, which read their columns by name or position. `execute` returns a `mnemic::Outcome`, which holds the rows when the statement answered with rows ([queries](queries.md)).
- Every value is exact: a `DECIMAL` is a `mnemic::Decimal` that keeps its scale, and a `DATETIME` a `mnemic::DateTime` that keeps its offset ([values](values.md)).
- `mql!`, `Statement` and `StatementBuilder` write statements. Their values are parameters, and their names are bracketed by MQL's rule ([queries](queries.md)).
- `#[derive(FromRow)]` reads rows into structs and enums of your own, refusing a row of another shape ([your own types](types.md)). `mnemic-codegen` writes the same types from a database's catalog ([code generation](codegen.md)).
- A statement's timeout, and dropping its future or its rows, cancel it on the server ([cancellation](cancellation.md)).
- `mnemic::Pool::new(url)` keeps connections to one database and lends one to each unit of work ([the pool](pooling.md)). Given one or more servers of a group, it finds the one that takes writes ([several servers](several-servers.md)).
- `transaction(options, work)` and `batch(statements)` run statements as one atomic unit ([transactions](transactions.md)).
- `subscribe(statement)` delivers the notifications of a `SUBSCRIBE` statement ([subscriptions](subscriptions.md)).
- <a id="the-protocol-core"></a>`mnemic::protocol`, the crate `mnemic-protocol`, is the client's core without its sockets. It holds the frames, the values and the rules that keep a session consistent, which a program with a transport of its own drives ([the protocol core](protocol-core.md)).

Every call is a statement on the way to the server, so the client can do nothing an MQL statement cannot.

## Errors

A statement or a sign-in the server refuses fails with an `Error::Server`, and its `class()` and `code()` say what kind of failure it is and which error it is. [Errors](errors.md) lists every variant of `mnemic::Error` and what each holds.

## Pages

- [Connecting](connecting.md): connection URLs, certificates and fingerprints, revocation, credentials, timeouts, the blocking API and closing.
- [Queries](queries.md): statements and their parameters, `mql!` and the builder, names, nested documents, streaming rows, request options and read sources.
- [Your own types](types.md): structs of your own for a collection's rows, nested objects and arrays, MQL enums, subtypes, and the rows they refuse.
- [Values](values.md): the exact types of MQL's values, reading them as Rust types, how parameters bind, and rows through serde.
- [Transactions](transactions.md): transactions that run again, transaction handles, atomic batches and distributed transactions.
- [Errors](errors.md): the variants of `mnemic::Error`, what each one holds, and what a refused sign-in fails with.
- [Subscriptions](subscriptions.md): notifications of committed changes, of the documents a document references, and of plugin events.
- [Temporal collections](temporal.md): versions valid over time, reading the past, and scheduling a change.
- [The pool](pooling.md): leasing connections, resetting sessions and sizing the pool.
- [Several servers](several-servers.md) — **Enterprise.** A pool of several servers that hold the same data, where reads go, and what happens when another server takes over.
- [Cancellation](cancellation.md): timeouts, dropped futures and rows, and what a cancelled write reports.
- [Telemetry](telemetry.md): OpenTelemetry spans and metrics, and telemetry of your own.
- [Code generation](codegen.md): `mnemic-codegen`, which writes the same types from a database's catalog, schema levels, and keeping them current.
- [The protocol core](protocol-core.md): `mnemic-protocol`, the client's core without its sockets, for a transport of your own.
