# Java client

The Java client, `io.mnemic:mnemic-client`, lets your application on Java 21 or later send MQL to a Mnemic server and read exact Java values back.

Its calls block the calling thread, which costs nothing on a virtual thread. It is open source under the Apache License 2.0. Its one dependency is JSpecify's nullness annotations, `org.jspecify:jspecify`, which nothing reads at run time.

## Before you start

- Java 21 or later, and Gradle to build the examples. The pages test their build files with Gradle 9.9.
- A Mnemic server: the [quickstart](../../quickstart.md)'s container, or your own.
- `MNEMIC_URL` set to the server's URL with the database `shop`, as the quickstart sets it. Every program on these pages connects through it, and its `?fingerprint=` trusts a server's own certificate ([connecting](connecting.md#a-servers-own-certificate)).

## Install

Add the client to a Gradle build:

```kotlin
dependencies {
    implementation("io.mnemic:mnemic-client:1.0.0")
}
```

With Maven:

```xml
<dependency>
  <groupId>io.mnemic</groupId>
  <artifactId>mnemic-client</artifactId>
  <version>1.0.0</version>
</dependency>
```

The client is the module `io.mnemic.client`, which an application on the module path `requires`. OpenTelemetry is an artifact of its own, `io.mnemic:mnemic-client-opentelemetry`, so an application without it carries no OpenTelemetry code ([telemetry](telemetry.md)). So are the Kotlin coroutine extensions, `io.mnemic:mnemic-client-kotlin` ([Kotlin](kotlin.md)).

To run the examples, make an empty folder with these two files:

```kotlin title="settings.gradle.kts"
rootProject.name = "shop"
```

```kotlin title="build.gradle.kts"
plugins {
    application
}

repositories {
    mavenCentral()
}

dependencies {
    implementation("io.mnemic:mnemic-client:1.0.0")
}

application {
    mainClass = "Main"
}
```

Each program on these pages is a class `Main`, the file `src/main/java/Main.java` of this project. `gradle --quiet run` compiles and runs it, and `--quiet` leaves only what the program prints.

## The examples' collections

The examples on these pages run on `shop`, the [sample database](../../MqlReference/sample-database.md) of a small online shop. This program creates its collections and fills them, with the sample database's script:

```java title="src/main/java/Main.java"
import io.mnemic.client.Connection;
import io.mnemic.client.Mnemic;
import io.mnemic.client.Row;
import java.util.List;

public class Main {
    static final List<String> SETUP = List.of(
            "BEGIN MIGRATION 0",
            """
            CREATE ENUM [Shop].[OrderStatus] (INT32)
            VALUES (1 = 'Placed', 2 = 'Paid', 3 = 'Shipped', 4 = 'Delivered', 5 = 'Cancelled')""",
            """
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
            )""",
            """
            CREATE COLLECTION [Shop].[Customers] WITH SCHEMA (
              [Id] INT32 PRIMARY KEY,
              [Name] STRING NOT NULL,
              [Email] STRING NULLABLE,
              [Country] STRING NOT NULL,
              [Since] DATEONLY NOT NULL
            )""",
            """
            CREATE COLLECTION [Shop].[Orders] WITH SCHEMA (
              [Id] GUID PRIMARY KEY SEQUENTIAL,
              [CustomerId] INT32 NOT NULL REFERENCES [Shop].[Customers],
              [Status] [Shop].[OrderStatus] NOT NULL DEFAULT 1,
              [PlacedAt] DATETIME NOT NULL DEFAULT NOW,
              [DeliverOn] DATEONLY NULLABLE
            )""",
            """
            CREATE COLLECTION [Shop].[Lines] WITH SCHEMA (
              [Id] GUID PRIMARY KEY SEQUENTIAL,
              [OrderId] GUID NOT NULL REFERENCES [Shop].[Orders],
              [Sku] STRING NOT NULL REFERENCES [Shop].[Products],
              [Quantity] INT32 NOT NULL,
              [UnitPrice] DECIMAL NOT NULL
            )""",
            """
            CREATE COLLECTION [Shop].[Prices] (Temporal: TRUE) WITH SCHEMA (
              [Sku] STRING PRIMARY KEY,
              [Price] DECIMAL NOT NULL
            )""",
            """
            CREATE COLLECTION [Shop].[Payments] WITH SCHEMA (
              [Id] GUID PRIMARY KEY SEQUENTIAL,
              [OrderId] GUID NOT NULL REFERENCES [Shop].[Orders],
              [Amount] DECIMAL NOT NULL
            )
            WITH SUBTYPE [card] ([Last4] STRING NOT NULL)
            WITH SUBTYPE [invoice] ([DueDays] INT32 NOT NULL)""",
            """
            CREATE COLLECTION [Shop].[Reviews] WITH SCHEMA (
              [Id] GUID PRIMARY KEY SEQUENTIAL,
              [Sku] STRING NOT NULL REFERENCES [Shop].[Products],
              [Stars] INT32 NOT NULL,
              [Text] STRING NULLABLE
            )""",
            "CREATE INDEX ON [Shop].[Orders] ([PlacedAt])",
            "COMMIT MIGRATION");

    static final List<String> DATA = List.of(
            """
            INSERT INTO [Shop].[Products] (
              ([Sku]: 'ELE-2001', [Name]: 'Aurora headphones', [Price]: 2490, [Stock]: 12,
               [Tags]: ['wireless'], [Dimensions]: ([Width]: 180, [Height]: 200, [Depth]: 80),
               [Embedding]: VECTOR[0.9, 0.1, 0.0]),
              ([Sku]: 'CMP-1101', [Name]: 'Mechanical keyboard', [Price]: 1490, [Stock]: 30,
               [Tags]: ['usb-c'], [Embedding]: VECTOR[0.1, 0.9, 0.2]),
              ([Sku]: 'CMP-1102', [Name]: 'Ergonomic mouse', [Price]: 690, [Stock]: 45,
               [Tags]: ['wireless', 'usb-c'], [Embedding]: VECTOR[0.2, 0.8, 0.3]),
              ([Sku]: 'HOM-3002', [Name]: 'Ceramic mug set', [Price]: 290, [Stock]: 0)
            )""",
            """
            INSERT INTO [Shop].[Customers] (
              ([Id]: 1, [Name]: 'Ada Lindqvist', [Email]: 'ada@example.com', [Country]: 'SE',
               [Since]: '2024-03-14'),
              ([Id]: 2, [Name]: 'Bruno Costa', [Email]: 'bruno@example.com', [Country]: 'PT',
               [Since]: '2025-01-09'),
              ([Id]: 3, [Name]: 'Chen Wei', [Country]: 'SE', [Since]: '2025-06-30')
            )""",
            """
            INSERT INTO [Shop].[Orders] (
              ([Id]: '10000000-0000-4000-8000-000000000001', [CustomerId]: 1, [Status]: 4,
               [PlacedAt]: '2026-03-02T09:15:00Z', [DeliverOn]: '2026-03-05'),
              ([Id]: '10000000-0000-4000-8000-000000000002', [CustomerId]: 2, [Status]: 3,
               [PlacedAt]: '2026-03-10T14:40:00Z', [DeliverOn]: '2026-03-14'),
              ([Id]: '10000000-0000-4000-8000-000000000003', [CustomerId]: 1, [Status]: 2,
               [PlacedAt]: '2026-03-18T08:05:00Z', [DeliverOn]: '2026-03-21'),
              ([Id]: '10000000-0000-4000-8000-000000000004', [CustomerId]: 3, [Status]: 1,
               [PlacedAt]: '2026-03-20T19:30:00Z')
            )""",
            """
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
            )""",
            """
            INSERT INTO [Shop].[Prices] (
              ([Sku]: 'ELE-2001', [Price]: 2690)
                VALID FROM '2026-01-01T00:00:00Z' TO '2026-03-01T00:00:00Z',
              ([Sku]: 'ELE-2001', [Price]: 2490) VALID FROM '2026-03-01T00:00:00Z',
              ([Sku]: 'CMP-1101', [Price]: 1490) VALID FROM '2026-01-01T00:00:00Z',
              ([Sku]: 'CMP-1102', [Price]: 790)
                VALID FROM '2026-01-01T00:00:00Z' TO '2026-02-15T00:00:00Z',
              ([Sku]: 'CMP-1102', [Price]: 690) VALID FROM '2026-02-15T00:00:00Z',
              ([Sku]: 'HOM-3002', [Price]: 290) VALID FROM '2026-01-01T00:00:00Z'
            )""",
            """
            INSERT INTO [Shop].[Payments] SUBTYPE [card] (
              ([Id]: '30000000-0000-4000-8000-000000000001',
               [OrderId]: '10000000-0000-4000-8000-000000000001', [Amount]: 3870, [Last4]: '4242'),
              ([Id]: '30000000-0000-4000-8000-000000000003',
               [OrderId]: '10000000-0000-4000-8000-000000000003', [Amount]: 690, [Last4]: '1881')
            )""",
            """
            INSERT INTO [Shop].[Payments] SUBTYPE [invoice] (
              ([Id]: '30000000-0000-4000-8000-000000000002',
               [OrderId]: '10000000-0000-4000-8000-000000000002', [Amount]: 1490, [DueDays]: 30)
            )""",
            """
            INSERT INTO [Shop].[Reviews] (
              ([Id]: '40000000-0000-4000-8000-000000000001', [Sku]: 'ELE-2001', [Stars]: 5,
               [Text]: 'Clear sound and a long battery life.'),
              ([Id]: '40000000-0000-4000-8000-000000000002', [Sku]: 'CMP-1102', [Stars]: 4,
               [Text]: 'Comfortable, but the scroll wheel is loud.'),
              ([Id]: '40000000-0000-4000-8000-000000000003', [Sku]: 'CMP-1101', [Stars]: 3)
            )""");

    public static void main(String[] args) {
        try (Connection shop = Mnemic.connect(System.getenv("MNEMIC_URL"))) {
            for (String statement : SETUP) {
                shop.execute(statement);
            }
            for (String statement : DATA) {
                shop.execute(statement);
            }
            String counts = """
                    FROM [Mnemic].[CollectionStats]
                    WHERE [Name] STARTSWITH '[Shop]'
                    ORDER BY [Name]
                    SELECT [Name], [DocumentCount]""";
            for (Row collection : shop.execute(counts).rows()) {
                System.out.println(collection.get("Name") + ": " + collection.get("DocumentCount"));
            }
        }
    }
}
```

```shell
gradle --quiet run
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

`BEGIN MIGRATION 0` requires a database that no migration has changed, and `COMMIT MIGRATION` raises its schema level to 1 ([migrations](../../MqlReference/migrations.md)). A migration belongs to the session that began it, so its statements run on one connection.

To start over, connect without a database and run `DROP DATABASE [shop]`, then run this program again ([start over](../../MqlReference/sample-database.md#start-over)).

## A first program

```java title="src/main/java/Main.java"
import io.mnemic.client.Connection;
import io.mnemic.client.Mnemic;
import io.mnemic.client.Row;
import io.mnemic.client.Rows;
import java.math.BigDecimal;
import java.util.Map;

public class Main {
    public static void main(String[] args) {
        try (Connection shop = Mnemic.connect(System.getenv("MNEMIC_URL"))) {
            shop.execute("""
                    INSERT INTO [Shop].[Products]
                      ([Sku]: @sku, [Name]: @name, [Price]: @price, [Stock]: @stock)
                    ON CONFLICT DO NOTHING""",
                    Map.of("sku", "HOM-3001", "name", "Pour-over coffee set",
                            "price", new BigDecimal("540"), "stock", 8));
            String cheap = """
                    FROM [Shop].[Products]
                    WHERE [Price] < @limit
                    ORDER BY [Name]
                    SELECT [Sku], [Name], [Price]""";
            try (Rows products = shop.query(cheap, Map.of("limit", new BigDecimal("3000")))) {
                for (Row product : products) {
                    System.out.println(product.get("Sku") + ": " + product.get("Name") + ", "
                            + product.get("Price"));
                }
            }
        }
    }
}
```

```shell
gradle --quiet run
```

It prints:

```text
ELE-2001: Aurora headphones, 2490
HOM-3002: Ceramic mug set, 290
CMP-1102: Ergonomic mouse, 690
CMP-1101: Mechanical keyboard, 1490
HOM-3001: Pour-over coffee set, 540
```

`Mnemic.connect` opens a connection to the database that `MNEMIC_URL` names, and the end of the `try` block closes it. `execute` runs a statement and returns its outcome, and `query` streams the rows of one, which close once read.

The values in a statement travel as parameters, never as text: the text names each one with `@`, and a map gives their values ([queries](queries.md)). `ON CONFLICT DO NOTHING` leaves a product that is already there as it is, so the program runs again without a [`UNIQUE_VIOLATION`](../../MqlReference/errors.md#unique_violation).

## Next steps

- [Your own types](types.md) — read rows into records of your own.
- [Transactions](transactions.md) — commit several writes as one, retried when another transaction wrote first.
- [Subscriptions](subscriptions.md) — hear about each change to the documents you name as it commits.
- [The shell](../../shell.md) and [Studio](../../studio.md) — run statements by hand.

## What the client is made of

- `Mnemic.connect(url)` opens a `Connection`, one session on the server. It is safe to share between threads: the statements of several threads are sent at once and run one after another, in the order they were sent ([connecting](connecting.md)).
- `Mnemic.pool(url)` keeps connections to one database and lends one to each unit of work ([the pool](pooling.md)).
- `query` and `execute` send one statement. A `Row` holds the columns in their order. Every value is exact: a `DECIMAL` is a `BigDecimal` that keeps its scale, and a `DATETIME` an `OffsetDateTime` that keeps its offset ([values](values.md)).
- `runTransaction(work)` and `batch(statements)` run statements as one atomic unit ([transactions](transactions.md)).
- `subscribe(statement)` delivers the notifications of a `SUBSCRIBE` statement ([subscriptions](subscriptions.md)).
- A timeout, a `CancelHandle` or an interrupt of the waiting thread cancels a statement ([cancellation](cancellation.md)).
- A `RecordDecoder` reads rows into records of your own and holds each row to its record's shape ([your own types](types.md)). `io.mnemic:mnemic-codegen` writes the same records from a database's catalog ([code generation](codegen.md)).

Every call is a statement on the way to the server, so the client can do nothing an MQL statement cannot.

## Errors

A statement or a sign-in the server refuses throws a `ServerException`, whose `errorClass()` and `code()` say what kind of failure it is and which error. [Errors](errors.md) lists every exception the client throws and the members that say what happened.

## Pages

- [Connecting](connecting.md): connection URLs, certificates and their fingerprints, credentials, and closing.
- [Queries](queries.md): statements and their parameters, the statement builder, nested documents, streaming rows, the result schema, request options and read sources.
- [Your own types](types.md): records of your own for a collection's rows, nested objects and arrays, enums and subtypes, and the rows a decoder refuses.
- [Values](values.md): the exact types of MQL's values and how parameters bind.
- [Transactions](transactions.md): transactions that retry, transactions by hand, atomic batches and transactions across connections.
- [Errors](errors.md): the exceptions the client throws, what each one holds, and what a refused sign-in throws.
- [Subscriptions](subscriptions.md): change, dependency and plugin notifications.
- [Temporal collections](temporal.md): every version of a document, written for an instant and read as of one or over a range.
- [The pool](pooling.md): leasing connections, resetting sessions and sizing the pool.
- [Several servers](several-servers.md) — **Enterprise.** One pool for servers that hold the same data, where its reads go, and what it does when one fails.
- [Cancellation](cancellation.md): timeouts, cancel handles, interrupts and what a cancelled write reports.
- [Telemetry](telemetry.md): OpenTelemetry spans and metrics, and telemetry of your own.
- [Code generation](codegen.md): the same records, generated from a database's catalog.
- [Kotlin](kotlin.md): suspend functions, flows and a transaction builder for coroutines.
