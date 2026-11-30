# The sample database

The examples in this manual run on `shop`, a small online shop that one migration creates and one block of inserts fills.

## What it holds

The database has one namespace, `[Shop]`, with seven collections and one enum:

| Collection | Kind | What it shows |
|---|---|---|
| `[Shop].[Products]` | Standard, keyed by its `[Sku]` text | A nested object, `[Dimensions]`, an array, `[Tags]`, and a vector, `[Embedding]` ([document literals](document-literals.md), [array queries](arrays.md), [vector search](vectors.md)) |
| `[Shop].[Customers]` | Standard, keyed by an `INT32` | A field that may be NULL, `[Email]` |
| `[Shop].[Orders]` | Standard, keyed by a `GUID` | An enum field, `[Status]` of `[Shop].[OrderStatus]` ([enums](enums.md)), and a reference to `[Shop].[Customers]` |
| `[Shop].[Lines]` | Standard, keyed by a `GUID` | References to `[Shop].[Orders]` and `[Shop].[Products]`, the rows a join combines ([joins](joins.md)) |
| `[Shop].[Prices]` | Temporal | Each product's price over time, read `AS OF` an instant ([temporal queries](temporal.md)) |
| `[Shop].[Payments]` | Standard, with the subtypes `[card]` and `[invoice]` | Fields that only one subtype has ([polymorphism](polymorphism.md)) |
| `[Shop].[Reviews]` | Standard, keyed by a `GUID` | A reference to `[Shop].[Products]` that a dependency subscription follows ([subscriptions](subscriptions.md)) |

Every `GUID` key is `SEQUENTIAL`, so an insert that leaves it out gets one from the server ([`SEQUENTIAL`](ddl.md#sequential--timestamp-local-guid-keys)).

## The setup script

Run the script on a connection to the database `shop`. Connecting as `sa` to a database the server does not hold creates it ([the session's database](connecting.md#the-sessions-database)), as `CREATE DATABASE [shop]` does ([database management](databases.md)). `BEGIN MIGRATION 0` requires a database that no migration has changed, and `COMMIT MIGRATION` raises its schema level to 1 ([migrations](migrations.md)).

```sql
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
```

The statements of a migration commit together, so a statement the server refuses leaves the database as it was ([a failed statement ends the migration](migrations.md#a-failed-statement-ends-the-migration)).

## The data

Run this block after the setup script. Its keys and its instants are fixed, so a query returns the same rows on every server:

```sql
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
```

`HOM-3002` has no tags, so `[Tags]` takes its default, an empty array, and it has no dimensions and no embedding, which are NULL. `ELE-2001` and `CMP-1102` each have two prices, the earlier one valid until the later one starts. The fourth order has no payment.

## Check the data

Count the documents of each collection:

```sql
FROM [Mnemic].[CollectionStats]
WHERE [Name] STARTSWITH '[Shop]'
ORDER BY [Name]
SELECT [Name], [DocumentCount];
```

Returns:

| Name | DocumentCount |
|---|---|
| '[Shop].[Customers]' | 3 |
| '[Shop].[Lines]' | 6 |
| '[Shop].[Orders]' | 4 |
| '[Shop].[Payments]' | 3 |
| '[Shop].[Prices]' | 6 |
| '[Shop].[Products]' | 4 |
| '[Shop].[Reviews]' | 3 |

A temporal collection counts each version of a document, so `[Shop].[Prices]` counts six for its four products ([system collections](system-collections.md)).

## Start over

To start over, connect without a database and drop `shop`, then run the setup script and the data again. A connection without a database leaves its URL's database segment empty ([server-level connections](connecting.md#server-level-connections)).

> [!CAUTION]
> `DROP DATABASE` deletes the database's files and cannot be undone. It ends every other session connected to `shop` ([database management](databases.md)).

```sql
DROP DATABASE [shop];
```

## See also

- [Migrations](migrations.md) — `BEGIN MIGRATION` and the schema level
- [Collections and fields](ddl.md) — `CREATE COLLECTION` and the field types the script uses
- [Insert, update and delete](dml.md) — `INSERT` with a row list and a validity window per row
- [Databases](databases.md) — `CREATE DATABASE` and `DROP DATABASE`
