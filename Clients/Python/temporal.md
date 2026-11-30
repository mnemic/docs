# Temporal collections

Read what a document held at any instant, list its versions and schedule a change for later, in a collection that keeps every version.

These examples run on the sample database your [README](README.md#the-examples-collections) created.

A temporal collection keeps every version of each document. A version is valid from one instant until the next version takes over, so the collection answers what a document was at any instant, and holds changes scheduled to take effect later. The sample database's `[Shop].[Prices]` is one, created with `(Temporal: TRUE)` ([temporal queries](../../MqlReference/temporal.md)).

## Read the past

<a id="reading-the-past-and-the-future"></a>

A query reads the versions valid now, and `AS OF` reads those valid at an instant:

```python
import os

import mnemic

with mnemic.connect(os.environ["MNEMIC_URL"]) as shop:
    prices = shop.query(
        """
        FROM [Shop].[Prices] AS OF '2026-02-01T00:00:00Z'
        ORDER BY [Sku]
        SELECT [Sku], [Price]
        """
    )
    for price in prices:
        print(price["Sku"], price["Price"])
```

It prints:

```text
CMP-1101 1490
CMP-1102 790
ELE-2001 2690
HOM-3002 290
```

An instant is a parameter, such as a `mnemic.DateTime` or an aware `datetime.datetime`, a timestamp string, `NOW`, or an expression over them ([instant expressions](../../MqlReference/temporal.md#instant-expressions)), which the server evaluates by its own clock.

## List a document's versions

`IN BETWEEN` reads every version that overlaps a range, so it lists a document's versions. Each version's `[Meta].[ValidFrom]` and `[Meta].[ValidTo]` hold the instants it is valid between, and `[Meta].[ValidTo]` is NULL for a version with an open end:

```python
import os

import mnemic

with mnemic.connect(os.environ["MNEMIC_URL"]) as shop:
    versions = shop.query(
        """
        FROM [Shop].[Prices] IN BETWEEN '2026-01-01T00:00:00Z' AND '2027-01-01T00:00:00Z'
        WHERE [Sku] = @sku
        ORDER BY [Meta].[ValidFrom]
        SELECT [Price],
          CAST([Meta].[ValidFrom] AS DATEONLY) AS [From],
          CAST([Meta].[ValidTo] AS DATEONLY) AS [To]
        """,
        {"sku": "CMP-1102"},
    )
    for version in versions:
        print(f"{version['Price']} from {version['From']} to {version['To'] or 'open end'}")
```

It prints:

```text
790 from 2026-01-01 to 2026-02-15
690 from 2026-02-15 to open end
```

The instants are `DATETIME` values, which arrive as `mnemic.DateTime`, and this example casts them to their dates. A row read without a `SELECT` carries the same instants in its `Meta` column, a `dict` of the version's metadata, which a type of your own decodes as `mnemic.models.Meta`, with `valid_from` and `valid_to` ([a collection's type](types.md#a-collections-type)).

## Write versions

<a id="writing-versions"></a>

A document inserted without an instant is valid from the moment it is written. `VALID FROM` gives the instant its first version starts at, which may lie in the past or the future:

```python
import os
from decimal import Decimal

import mnemic

with mnemic.connect(os.environ["MNEMIC_URL"]) as shop:
    shop.execute(
        """
        INSERT INTO [Shop].[Prices] ([Sku]: @sku, [Price]: @price)
        VALID FROM '2026-06-01T00:00:00Z'
        """,
        {"sku": "HOM-3001", "price": Decimal(540)},
    )
    (summer,) = shop.query(
        """
        FROM [Shop].[Prices] AS OF '2026-07-01T00:00:00Z'
        WHERE [Sku] = 'HOM-3001'
        SELECT [Price]
        """
    )
    print(f"HOM-3001 costs {summer['Price']} in July")
    # End the price, so the prices valid now stay as the README made them.
    shop.execute(
        """
        DELETE FROM [Shop].[Prices]
        WHERE [Sku] = 'HOM-3001'
        """
    )
```

It prints:

```text
HOM-3001 costs 540 in July
```

Every update or replace writes a new version, valid from the moment it is written, and the version before it ends there.

`VALID FROM … TO …` writes a version over the range it names, in place of what the document held then, and leaves its versions before and after the range as they were ([INSERT](../../MqlReference/dml.md#insert)). Here the headphones are on sale for April:

```python
import os
from decimal import Decimal

import mnemic

with mnemic.connect(os.environ["MNEMIC_URL"]) as shop:
    shop.execute(
        """
        INSERT INTO [Shop].[Prices] ([Sku]: @sku, [Price]: @price)
        VALID FROM '2026-04-01T00:00:00Z' TO '2026-05-01T00:00:00Z'
        """,
        {"sku": "ELE-2001", "price": Decimal(1990)},
    )
    versions = shop.query(
        """
        FROM [Shop].[Prices] IN BETWEEN '2026-01-01T00:00:00Z' AND '2026-06-01T00:00:00Z'
        WHERE [Sku] = 'ELE-2001'
        ORDER BY [Meta].[ValidFrom]
        SELECT [Price], CAST([Meta].[ValidFrom] AS DATEONLY) AS [From]
        """
    )
    print([f"{version['Price']} from {version['From']}" for version in versions])
    # Put the price back as the README made it: 2490 from March on.
    shop.execute(
        """
        INSERT INTO [Shop].[Prices] ([Sku]: 'ELE-2001', [Price]: 2490)
        VALID FROM '2026-03-01T00:00:00Z'
        """
    )
```

It prints:

```text
['2690 from 2026-01-01', '2490 from 2026-03-01', '1990 from 2026-04-01', '2490 from 2026-05-01']
```

The price before April and after it stays 2490.

## Schedule a change

<a id="scheduling-a-change"></a>

An update given `VALID FROM` takes effect at that instant instead. The version valid then ends at it, and the new one lasts as long as that one would have. `CANCEL VERSION AT` removes a version that has not taken effect yet, by the instant it starts at, and `UPDATE PREVIOUS VALID TO NULL` gives the version before it its open end again ([CANCEL VERSION](../../MqlReference/dml.md#cancel-version)). So this program leaves the prices as it found them, and prints the same each time it runs:

```python
import os

import mnemic

with mnemic.connect(os.environ["MNEMIC_URL"]) as shop:
    shop.execute(
        """
        UPDATE [Shop].[Prices]
        SET ([Price]: 2290)
        WHERE [Sku] = 'ELE-2001'
        VALID FROM DATEADD('MONTH', 1, NOW)
        """
    )
    (now,) = shop.query(
        """
        FROM [Shop].[Prices]
        WHERE [Sku] = 'ELE-2001'
        SELECT [Price]
        """
    )
    (then,) = shop.query(
        """
        FROM [Shop].[Prices] AS OF DATEADD('DAY', 1, DATEADD('MONTH', 1, NOW))
        WHERE [Sku] = 'ELE-2001'
        SELECT [Price], [Meta].[ValidFrom] AS [From]
        """
    )
    print(f"{now['Price']} now, {then['Price']} next month")

    shop.execute(
        """
        CANCEL VERSION AT @at FROM [Shop].[Prices]
        WHERE [Sku] = 'ELE-2001'
        UPDATE PREVIOUS VALID TO NULL
        """,
        {"at": then["From"]},
    )
    (kept,) = shop.query(
        """
        FROM [Shop].[Prices] AS OF DATEADD('DAY', 1, DATEADD('MONTH', 1, NOW))
        WHERE [Sku] = 'ELE-2001'
        SELECT [Price]
        """
    )
    print(f"{kept['Price']} next month once cancelled")
```

It prints:

```text
2490 now, 2290 next month
2490 next month once cancelled
```

An instant in the past corrects what was valid from then on in the same way.

## End a document

<a id="ending-a-document"></a>

`DELETE` ends the document's current version at the moment it runs and keeps its history, so a read at an earlier instant still finds it:

```python
import os

import mnemic

with mnemic.connect(os.environ["MNEMIC_URL"]) as shop:
    shop.execute("INSERT INTO [Shop].[Prices] ([Sku]: 'OUT-4002', [Price]: 320)")
    (written,) = shop.query(
        """
        FROM [Shop].[Prices]
        WHERE [Sku] = 'OUT-4002'
        SELECT [Meta].[ValidFrom] AS [From]
        """
    )

    shop.execute(
        """
        DELETE FROM [Shop].[Prices]
        WHERE [Sku] = 'OUT-4002'
        """
    )

    later = """
        FROM [Shop].[Prices] AS OF DATEADD('SECOND', 1, NOW)
        WHERE [Sku] = 'OUT-4002'
    """
    gone = not list(shop.query(later))
    earlier = """
        FROM [Shop].[Prices] AS OF @at
        WHERE [Sku] = 'OUT-4002'
        SELECT [Price]
    """
    (kept,) = shop.query(earlier, {"at": written["From"]})
    print(f"Gone now: {gone}, and {kept['Price']} when it was written")
```

It prints:

```text
Gone now: True, and 320 when it was written
```

`DELETE … AT` ends a document at another instant ([temporal mutations](../../MqlReference/temporal.md#temporal-mutations)).

## See also

- [Temporal queries](../../MqlReference/temporal.md) — `AS OF`, `IN BETWEEN` and the temporal writes in MQL.
- [Your own types](types.md#a-collections-type) — a version's `Meta` decoded.
- [Subscriptions](subscriptions.md) — the change types of a temporal collection.
