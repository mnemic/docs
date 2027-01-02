# Python client

`mnemic` sends MQL to a Mnemic server from CPython 3.11 and later, from blocking code or asyncio, and reads the answers as exact Python values. It has no dependencies.

## Before you start

- Python 3.11 or later, with its `venv` module, which Debian and Ubuntu install as the `python3-venv` package.
- A Mnemic server, such as the one the [quickstart](../../quickstart.md) starts in a container.
- `MNEMIC_URL` set to the URL of the database `shop` on that server, with its certificate's fingerprint, as the quickstart sets it. Every program on these pages reads it.

## Install

Install the client from PyPI into your project's environment:

```shell no-run
pip install mnemic
```

To set up a project for the examples, make a virtual environment in an empty folder, activate it and install the client into it:

```bash
python -m venv .venv
source .venv/bin/activate
pip install mnemic
```

In PowerShell:

```powershell
python -m venv .venv
.venv\Scripts\Activate.ps1
pip install mnemic
```

Save each program on these pages as `app.py` in that folder and run it with `python app.py`, with the environment active.

Where the interpreter is named `python3`, as on macOS and on Debian or Ubuntu, the first command is `python3 -m venv .venv`. Once the environment is active, `python` is its interpreter.

If PowerShell answers `running scripts is disabled on this system`, run `Set-ExecutionPolicy -Scope CurrentUser RemoteSigned` once and activate the environment again.

In a uv project, `uv add mnemic` installs the client, and `uv run app.py` runs a program.

## The examples' collections

The examples on these pages run on the [sample database](../../MqlReference/sample-database.md), a small online shop. This program creates its collections in `shop` and fills them, with the setup script and the data of that page:

```python title="app.py"
import os

import mnemic

SETUP = """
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
"""

DATA = """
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
"""

with mnemic.connect(os.environ["MNEMIC_URL"]) as shop:
    for script in (SETUP, DATA):
        # A request holds one statement, and a blank line ends each statement of the scripts.
        for statement in script.strip().split("\n\n"):
            shop.execute(statement)
    (count,) = shop.query(
        """
        FROM [Shop].[Products]
        SELECT COUNT(*) AS [Count]
        """
    )
    print(f"The sample database holds {count['Count']} products.")
```

Run it once:

```shell
python app.py
```

It prints:

```text
The sample database holds 4 products.
```

`BEGIN MIGRATION 0` begins the migration that creates the collections, on a database no migration has changed. `COMMIT MIGRATION` creates them all at once and raises the database's schema level to 1 ([migrations](../../MqlReference/migrations.md)). So the program runs once. Run again, it fails with [`SCHEMA_LEVEL_MISMATCH`](../../MqlReference/errors.md#schema_level_mismatch) and changes nothing.

A migration belongs to the session that began it, so its statements run on one connection.

To start over, connect without a database, as [a connection to the server](connecting.md#a-connection-to-the-server) does, and run `DROP DATABASE [shop]`. Then run this program again ([start over](../../MqlReference/sample-database.md#start-over)).

## A first program

```python title="app.py"
import os
from decimal import Decimal

import mnemic

with mnemic.connect(os.environ["MNEMIC_URL"]) as shop:
    shop.execute(
        """
        INSERT INTO [Shop].[Products] ([Sku]: @sku, [Name]: @name, [Price]: @price, [Stock]: @stock)
        ON CONFLICT DO NOTHING
        """,
        {"sku": "HOM-3001", "name": "Pour-over coffee set", "price": Decimal(540), "stock": 8},
    )
    products = shop.query(
        """
        FROM [Shop].[Products]
        WHERE [Price] < @limit
        ORDER BY [Name]
        """,
        {"limit": Decimal(1000)},
    )
    for product in products:
        print(f"{product['Sku']}: {product['Name']}, {product['Price']}")
```

Run it:

```shell
python app.py
```

It prints:

```text
HOM-3002: Ceramic mug set, 290
CMP-1102: Ergonomic mouse, 690
HOM-3001: Pour-over coffee set, 540
```

`connect` opens a connection to the database `MNEMIC_URL` names, and `with` closes it at the end of the block. `execute` runs a statement and returns how it ended, and `query` streams the rows of one. The text names each value with `@`, and the mapping gives it, so a value travels as a parameter and never as text ([queries](queries.md)). `ON CONFLICT DO NOTHING` keeps a product that is already there, so the program runs again without a [`UNIQUE_VIOLATION`](../../MqlReference/errors.md#unique_violation) and prints the same, also after the other pages' examples ran.

## Next steps

- [Your own types](types.md) — read rows as dataclasses that refuse a row of another shape.
- [Transactions](transactions.md) — run several writes as one, and again when they collide with another transaction.
- [Subscriptions](subscriptions.md) — be told when a document changes.
- [The shell](../../shell.md) and [Studio](../../studio.md) — run statements by hand.

## What the client is made of

- `mnemic.connect(url)` opens a `Connection`, one session on the server, whose statements run in the order they were sent ([connecting](connecting.md)).
- <a id="the-same-with-asyncio"></a>`AsyncConnection.connect(url)` opens the same for asyncio, and every blocking class has an asyncio twin ([blocking or asyncio](connecting.md#blocking-or-asyncio)).
- `ConnectionPool(url)` keeps connections to one database and lends one to each unit of work ([the pool](pooling.md)). Given one or more servers of a group, it finds the one that takes writes ([several servers](several-servers.md)).
- A `Row` reads like a tuple and like a mapping of its columns, and its values are exact ([values](values.md)).
- `mnemic.models` reads rows into frozen dataclasses you write, and `mnemic-codegen` writes them from a database's catalog ([your own types](types.md), [code generation](codegen.md)).
- <a id="the-protocol-core"></a>`mnemic.protocol` is the protocol core both APIs run on, for a transport of your own ([the protocol core](protocol-core.md)).

Every call sends MQL, so the client can do nothing an MQL statement cannot.

## Errors

A statement or a sign-in the server refuses raises `mnemic.ServerError`, whose `error_class` and `code` say what failed. [Errors](errors.md) lists every exception the client raises and what each one holds.

## Pages

- [Connecting](connecting.md): connection URLs, certificates and their fingerprints, revocation, credentials, blocking or asyncio, and closing.
- [Queries](queries.md): statements and their parameters, t-strings, streaming rows, nested documents, request options and read sources.
- [Your own types](types.md): rows read into dataclasses you write, their nested objects and arrays, enums and subtypes, and the rows they refuse.
- [Values](values.md): the exact types of MQL's values and their conversions.
- [Transactions](transactions.md): transactions that retry, distributed transactions, and atomic batches.
- [Errors](errors.md): the exceptions the client raises, what each one holds, and what a refused sign-in raises.
- [Subscriptions](subscriptions.md): change, dependency and plugin notifications.
- [Temporal collections](temporal.md): a document's versions, reading at an instant or over a range, and scheduled changes.
- [The pool](pooling.md): leasing connections, resetting sessions and sizing the pool.
- [Several servers](several-servers.md) — **Enterprise.** A pool of several servers that hold the same data, where reads go, and what happens when another server takes over.
- [Cancellation](cancellation.md): timeouts and stopping a statement.
- [Telemetry](telemetry.md): OpenTelemetry spans and metrics.
- [Code generation](codegen.md): the same types written from a database's catalog, and schema levels.
- [The protocol core](protocol-core.md): `mnemic.protocol`, the core both APIs run on, for a transport of your own.
