# Go client

The Go client, `mnemic.io/go`, runs MQL on a Mnemic server from Go 1.26 or later and reads the answers as exact Go values. It is open source under the Apache License 2.0 and has no dependencies.

## Before you start

- Go 1.26 or later.
- A Mnemic server: the [quickstart](../../quickstart.md)'s container, or a server of your own.
- `MNEMIC_URL` set to the server's URL, with the database `shop` and the certificate's fingerprint, as the quickstart sets it. Every program on these pages reads it.

## Install

Add the client to your module:

```shell no-run
go get mnemic.io/go
```

To follow these pages, make a module for their programs in an empty folder and add the client to it:

```shell
go mod init example.com/shop
go get mnemic.io/go
```

Each program on these pages is a whole `main.go`. Save it in that folder in place of the one before, and run it with `go run .`. OpenTelemetry support is a module of its own, `mnemic.io/go/otel`, so a program that does not import it pulls no OpenTelemetry code ([telemetry](telemetry.md)).

## The examples' collections

The examples on these pages run on `shop`, the [sample database](../../MqlReference/sample-database.md): seven collections of a small online shop, an enum and the rows in them. This program creates them with the sample's script, one statement at a time, and counts the documents of each collection:

```go title="main.go"
package main

import (
	"context"
	"fmt"
	"log"
	"os"

	mnemic "mnemic.io/go"
)

// script is the sample database's setup script and its data, one statement to a string.
var script = []string{
	`BEGIN MIGRATION 0;`,
	`CREATE ENUM [Shop].[OrderStatus] (INT32)
VALUES (1 = 'Placed', 2 = 'Paid', 3 = 'Shipped', 4 = 'Delivered', 5 = 'Cancelled');`,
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
);`,
	`CREATE COLLECTION [Shop].[Customers] WITH SCHEMA (
  [Id] INT32 PRIMARY KEY,
  [Name] STRING NOT NULL,
  [Email] STRING NULLABLE,
  [Country] STRING NOT NULL,
  [Since] DATEONLY NOT NULL
);`,
	`CREATE COLLECTION [Shop].[Orders] WITH SCHEMA (
  [Id] GUID PRIMARY KEY SEQUENTIAL,
  [CustomerId] INT32 NOT NULL REFERENCES [Shop].[Customers],
  [Status] [Shop].[OrderStatus] NOT NULL DEFAULT 1,
  [PlacedAt] DATETIME NOT NULL DEFAULT NOW,
  [DeliverOn] DATEONLY NULLABLE
);`,
	`CREATE COLLECTION [Shop].[Lines] WITH SCHEMA (
  [Id] GUID PRIMARY KEY SEQUENTIAL,
  [OrderId] GUID NOT NULL REFERENCES [Shop].[Orders],
  [Sku] STRING NOT NULL REFERENCES [Shop].[Products],
  [Quantity] INT32 NOT NULL,
  [UnitPrice] DECIMAL NOT NULL
);`,
	`CREATE COLLECTION [Shop].[Prices] (Temporal: TRUE) WITH SCHEMA (
  [Sku] STRING PRIMARY KEY,
  [Price] DECIMAL NOT NULL
);`,
	`CREATE COLLECTION [Shop].[Payments] WITH SCHEMA (
  [Id] GUID PRIMARY KEY SEQUENTIAL,
  [OrderId] GUID NOT NULL REFERENCES [Shop].[Orders],
  [Amount] DECIMAL NOT NULL
)
WITH SUBTYPE [card] ([Last4] STRING NOT NULL)
WITH SUBTYPE [invoice] ([DueDays] INT32 NOT NULL);`,
	`CREATE COLLECTION [Shop].[Reviews] WITH SCHEMA (
  [Id] GUID PRIMARY KEY SEQUENTIAL,
  [Sku] STRING NOT NULL REFERENCES [Shop].[Products],
  [Stars] INT32 NOT NULL,
  [Text] STRING NULLABLE
);`,
	`CREATE INDEX ON [Shop].[Orders] ([PlacedAt]);`,
	`COMMIT MIGRATION;`,
	`INSERT INTO [Shop].[Products] (
  ([Sku]: 'ELE-2001', [Name]: 'Aurora headphones', [Price]: 2490, [Stock]: 12,
   [Tags]: ['wireless'], [Dimensions]: ([Width]: 180, [Height]: 200, [Depth]: 80),
   [Embedding]: VECTOR[0.9, 0.1, 0.0]),
  ([Sku]: 'CMP-1101', [Name]: 'Mechanical keyboard', [Price]: 1490, [Stock]: 30,
   [Tags]: ['usb-c'], [Embedding]: VECTOR[0.1, 0.9, 0.2]),
  ([Sku]: 'CMP-1102', [Name]: 'Ergonomic mouse', [Price]: 690, [Stock]: 45,
   [Tags]: ['wireless', 'usb-c'], [Embedding]: VECTOR[0.2, 0.8, 0.3]),
  ([Sku]: 'HOM-3002', [Name]: 'Ceramic mug set', [Price]: 290, [Stock]: 0)
);`,
	`INSERT INTO [Shop].[Customers] (
  ([Id]: 1, [Name]: 'Ada Lindqvist', [Email]: 'ada@example.com', [Country]: 'SE',
   [Since]: '2024-03-14'),
  ([Id]: 2, [Name]: 'Bruno Costa', [Email]: 'bruno@example.com', [Country]: 'PT',
   [Since]: '2025-01-09'),
  ([Id]: 3, [Name]: 'Chen Wei', [Country]: 'SE', [Since]: '2025-06-30')
);`,
	`INSERT INTO [Shop].[Orders] (
  ([Id]: '10000000-0000-4000-8000-000000000001', [CustomerId]: 1, [Status]: 4,
   [PlacedAt]: '2026-03-02T09:15:00Z', [DeliverOn]: '2026-03-05'),
  ([Id]: '10000000-0000-4000-8000-000000000002', [CustomerId]: 2, [Status]: 3,
   [PlacedAt]: '2026-03-10T14:40:00Z', [DeliverOn]: '2026-03-14'),
  ([Id]: '10000000-0000-4000-8000-000000000003', [CustomerId]: 1, [Status]: 2,
   [PlacedAt]: '2026-03-18T08:05:00Z', [DeliverOn]: '2026-03-21'),
  ([Id]: '10000000-0000-4000-8000-000000000004', [CustomerId]: 3, [Status]: 1,
   [PlacedAt]: '2026-03-20T19:30:00Z')
);`,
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
);`,
	`INSERT INTO [Shop].[Prices] (
  ([Sku]: 'ELE-2001', [Price]: 2690)
    VALID FROM '2026-01-01T00:00:00Z' TO '2026-03-01T00:00:00Z',
  ([Sku]: 'ELE-2001', [Price]: 2490) VALID FROM '2026-03-01T00:00:00Z',
  ([Sku]: 'CMP-1101', [Price]: 1490) VALID FROM '2026-01-01T00:00:00Z',
  ([Sku]: 'CMP-1102', [Price]: 790)
    VALID FROM '2026-01-01T00:00:00Z' TO '2026-02-15T00:00:00Z',
  ([Sku]: 'CMP-1102', [Price]: 690) VALID FROM '2026-02-15T00:00:00Z',
  ([Sku]: 'HOM-3002', [Price]: 290) VALID FROM '2026-01-01T00:00:00Z'
);`,
	`INSERT INTO [Shop].[Payments] SUBTYPE [card] (
  ([Id]: '30000000-0000-4000-8000-000000000001',
   [OrderId]: '10000000-0000-4000-8000-000000000001', [Amount]: 3870, [Last4]: '4242'),
  ([Id]: '30000000-0000-4000-8000-000000000003',
   [OrderId]: '10000000-0000-4000-8000-000000000003', [Amount]: 690, [Last4]: '1881')
);`,
	`INSERT INTO [Shop].[Payments] SUBTYPE [invoice] (
  ([Id]: '30000000-0000-4000-8000-000000000002',
   [OrderId]: '10000000-0000-4000-8000-000000000002', [Amount]: 1490, [DueDays]: 30)
);`,
	`INSERT INTO [Shop].[Reviews] (
  ([Id]: '40000000-0000-4000-8000-000000000001', [Sku]: 'ELE-2001', [Stars]: 5,
   [Text]: 'Clear sound and a long battery life.'),
  ([Id]: '40000000-0000-4000-8000-000000000002', [Sku]: 'CMP-1102', [Stars]: 4,
   [Text]: 'Comfortable, but the scroll wheel is loud.'),
  ([Id]: '40000000-0000-4000-8000-000000000003', [Sku]: 'CMP-1101', [Stars]: 3)
);`,
}

func main() {
	ctx := context.Background()
	shop, err := mnemic.Connect(ctx, os.Getenv("MNEMIC_URL"))
	if err != nil {
		log.Fatal(err)
	}
	defer shop.Close()

	for _, statement := range script {
		if _, err := shop.Exec(ctx, statement); err != nil {
			log.Fatal(err)
		}
	}

	counts, err := shop.Query(ctx, `
		FROM [Mnemic].[CollectionStats]
		WHERE [Name] STARTSWITH '[Shop]'
		ORDER BY [Name]
		SELECT [Name], [DocumentCount]`)
	if err != nil {
		log.Fatal(err)
	}
	for row, err := range counts.All() {
		if err != nil {
			log.Fatal(err)
		}
		fmt.Println(row.Value(0), row.Value(1))
	}
}
```

```shell
go run .
```

It prints:

```text
[Shop].[Customers] 3
[Shop].[Lines] 6
[Shop].[Orders] 4
[Shop].[Payments] 3
[Shop].[Prices] 6
[Shop].[Products] 4
[Shop].[Reviews] 3
```

`BEGIN MIGRATION 0` runs only on a database that no migration has changed, and the statements up to `COMMIT MIGRATION` commit together ([migrations](../../MqlReference/migrations.md)). A migration belongs to the session that began it, so the program runs every statement on one connection. Connecting as `sa` to a database the server does not hold creates it, so the program's connection makes `shop`.

To start over, drop `shop` and run this program again ([start over](../../MqlReference/sample-database.md#start-over)). A connection to `shop` cannot drop it, so this command drops it with [the shell](../../shell.md) in the quickstart's container, which connects to the server alone ([a connection to the server](connecting.md#a-connection-to-the-server)):

> [!CAUTION]
> `DROP DATABASE` deletes the database's files and cannot be undone.

```shell no-run
docker exec mnemic mnemic-shell -c "DROP DATABASE [shop]"
```

## A first program

```go title="main.go"
package main

import (
	"context"
	"fmt"
	"log"
	"os"

	mnemic "mnemic.io/go"
)

// product is a row of a query that selects these three columns.
type product struct {
	Sku   string
	Name  string
	Price mnemic.Decimal
}

func main() {
	ctx := context.Background()
	shop, err := mnemic.Connect(ctx, os.Getenv("MNEMIC_URL"))
	if err != nil {
		log.Fatal(err)
	}
	defer shop.Close()

	_, err = shop.Exec(ctx, `
		INSERT INTO [Shop].[Products]
			([Sku]: @sku, [Name]: @name, [Price]: @price, [Stock]: @stock)
		ON CONFLICT DO NOTHING`,
		mnemic.NamedArgs{
			"sku":   "HOM-3001",
			"name":  "Pour-over coffee set",
			"price": mnemic.DecimalFromInt64(540),
			"stock": 8,
		})
	if err != nil {
		log.Fatal(err)
	}

	products, err := mnemic.QueryAs[product](ctx, shop, `
		FROM [Shop].[Products]
		WHERE [Price] < @limit
		ORDER BY [Name]
		SELECT [Sku], [Name], [Price]`,
		mnemic.Named("limit", mnemic.DecimalFromInt64(1000)))
	if err != nil {
		log.Fatal(err)
	}
	for _, p := range products {
		fmt.Printf("%s: %s, %s\n", p.Sku, p.Name, p.Price)
	}
}
```

Run it:

```shell
go run .
```

It prints:

```text
HOM-3002: Ceramic mug set, 290
CMP-1102: Ergonomic mouse, 690
HOM-3001: Pour-over coffee set, 540
```

- `Connect` opens a connection to the database `MNEMIC_URL` names, and `Close` closes it.
- `Exec` runs a statement and returns its outcome. `ON CONFLICT DO NOTHING` leaves a product that is already there as it is, so the program runs again without a [`UNIQUE_VIOLATION`](../../MqlReference/errors.md#unique_violation).
- `QueryAs` reads every row into a struct of your own, whose fields are the columns the `SELECT` names ([your own types](types.md)).
- A value travels as a parameter, never as text: the statement names it with `@`, and `Named` or `NamedArgs` gives its value ([queries](queries.md)).
- Every call takes a `context.Context`, whose cancellation or deadline cancels the statement ([cancellation](cancellation.md)).

## Next steps

- [Your own types](types.md) — read rows into structs of your own, with nested objects, enums and subtypes.
- [Transactions](transactions.md) — run several statements as one, and run them again when another transaction wrote first.
- [Subscriptions](subscriptions.md) — hear about each change to the documents you name.
- [The shell](../../shell.md) and [Studio](../../studio.md) — run statements by hand against the same server.

## What the client is made of

- `mnemic.Connect(ctx, url)` opens a `*mnemic.Conn`, one session on the server. It is safe for concurrent use: the statements of several goroutines are sent at once and run one after another, in the order they were sent ([connecting](connecting.md)).
- `mnemic.NewPool(url)` keeps connections to one database and lends one to each unit of work ([the pool](pooling.md)). Given one or more servers of a group, it finds the one that takes writes ([several servers](several-servers.md)).
- `Query` and `Exec` send one statement. `Scan` copies a row's columns into variables, and `QueryAs`, `CollectRows` and `ScanStruct` copy them into structs of your own ([your own types](types.md)).
- Every value is exact: a `DECIMAL` is a `mnemic.Decimal` that keeps its scale, and a `DATETIME` a `time.Time` that keeps its offset ([values](values.md)).
- `RunTx(ctx, opts, work)` and `Batch(ctx, statements, opts)` run statements as one atomic unit ([transactions](transactions.md)).
- `Subscribe(ctx, statement)` delivers the notifications of a `SUBSCRIBE` statement ([subscriptions](subscriptions.md)).
- `mnemic-codegen` writes the same types from a database's catalog, for a program that would rather generate them than write them ([code generation](codegen.md)).
- <a id="the-protocol-core"></a>`mnemic.io/go/protocol` is the client's core without its sockets: the frames, the values and the rules that keep a session consistent. A program with a transport of its own drives it ([the protocol core](protocol-core.md)).

Every call is a statement on the way to the server, so the client can do nothing an MQL statement cannot.

## Errors

A statement or a `Connect` the server refuses returns a `*mnemic.Error`, whose `Class` and `Code` say what kind of failure it is and which error. [Errors](errors.md) lists every error the client returns and the members that say what happened.

## Pages

- [Connecting](connecting.md): connection URLs, certificates and their fingerprints, credentials, and closing.
- [Queries](queries.md): statements and their parameters, the `Builder`, streaming rows, nested documents, request options and read sources.
- [Your own types](types.md): structs of a collection's rows, nested objects and arrays, enums, subtypes and rows of another shape.
- [Values](values.md): the exact types of MQL's values, their conversions and how parameters bind.
- [Transactions](transactions.md): transactions that retry, a transaction step by step, distributed transactions and atomic batches.
- [Errors](errors.md): the errors the client returns, what each one holds, and what a refused `Connect` returns.
- [Subscriptions](subscriptions.md): change, dependency and plugin notifications.
- [Temporal collections](temporal.md): versions valid over time, reading the past, and scheduling a change.
- [The pool](pooling.md): leasing connections, resetting sessions and sizing the pool.
- [Several servers](several-servers.md) — **Enterprise.** A pool of several servers that hold the same data, where reads go, and what happens when another server takes over.
- [Cancellation](cancellation.md): contexts, deadlines and stopping a statement.
- [Telemetry](telemetry.md): OpenTelemetry spans and metrics.
- [Code generation](codegen.md): the same types, generated from a database's catalog.
- [The protocol core](protocol-core.md): `mnemic.io/go/protocol`, the client's core without its sockets, for a transport of your own.
