# Values

Read every value a row carries as a Python value that holds it exactly, and make every conversion that could change a value yourself.

These examples run on the sample database your [README](README.md#the-examples-collections) created.

## Read a row's values

Each column of a row arrives as the Python type of its MQL type:

```python
import os

import mnemic

with mnemic.connect(os.environ["MNEMIC_URL"]) as shop:
    (order,) = shop.query(
        """
        FROM [Shop].[Orders]
        WHERE [Id] = '10000000-0000-4000-8000-000000000002'
        SELECT [Id], [CustomerId], [Status], [PlacedAt], [DeliverOn]
        """
    )

for name, value in order.items():
    print(f"{name}: {type(value).__name__} {value!r}")
```

It prints:

```text
Id: UUID UUID('10000000-0000-4000-8000-000000000002')
CustomerId: int 2
Status: int 3
PlacedAt: DateTime mnemic.DateTime('2026-03-10T14:40:00.0000000+00:00')
DeliverOn: date datetime.date(2026, 3, 14)
```

| MQL type | Python |
|---|---|
| `BOOL` | `bool` |
| `INT8`, `INT16`, `INT32`, `INT64` | `int` |
| `FLOAT32`, `FLOAT64` | `float` |
| `DECIMAL` | `decimal.Decimal`, with its scale |
| `DATETIME` | `mnemic.DateTime` |
| `DATEONLY` | `datetime.date` |
| `TIMEONLY` | `mnemic.TimeOnly` |
| `GUID` | `uuid.UUID` |
| `STRING` | `str` |
| `BYTES` | `bytes` |
| `VECTOR` | `array.array` of type code `"f"` |
| `OBJECT` | a `dict` of its fields |
| `ARRAY` | a `list` of its elements, none of them `None` |
| a pinned reference | `mnemic.PinnedReference`, its `key` and its `revision` |
| `NULL` | `None` |

A value of an enum field is the member's underlying value, an `int` or a `uuid.UUID`, never its label ([enums](../../MqlReference/enums.md)), as `Status` is above. A type of your own decodes it as a member of its enum class ([your own types](types.md#enums)). A row of a polymorphic collection holds the base fields as its columns and the fields of its own subtype in `row.extension`, a `dict`, and a type of your own decodes it as its subtype's class ([subtypes](types.md#subtypes)).

## Decimals

A `decimal.Decimal` keeps its scale, so `Decimal("1.0")` and `Decimal("1.00")` are different values that compare equal, as in MQL. It also keeps its sign, so `-0.00` comes back as `Decimal("-0.00")`. A stored `DECIMAL` keeps both, and so does a parameter a query returns, as here:

```python
import os
from decimal import Decimal

import mnemic

with mnemic.connect(os.environ["MNEMIC_URL"]) as shop:
    (row,) = shop.query(
        """
        FROM SERIES 1 TO 2 [s]
        SELECT @price AS [Price], @zero AS [Zero]
        """,
        {"price": Decimal("290.00"), "zero": Decimal("-0.00")},
    )
    price = row["Price"]
    print(price, price.as_tuple().exponent, price == Decimal(290), repr(row["Zero"]))
```

It prints:

```text
290.00 -2 True Decimal('-0.00')
```

A `DECIMAL` holds a scale of at most 28 and an unscaled value below 2^96. The client refuses a `Decimal` outside that range when a statement would send it.

## Dates and times

A `mnemic.DateTime` holds an instant in ticks of 100 nanoseconds and the offset of the wall clock it was written in, and a `mnemic.TimeOnly` a time of day in ticks. Each reads and writes ISO 8601 text and converts to and from Python's own types. A `DATEONLY` is a `datetime.date` as it is:

```python
import datetime as dt
import decimal

from mnemic import DateTime, TimeOnly

placed = DateTime.fromisoformat("2024-06-15T10:30:45.1234567+02:00")
print(placed.isoformat(), placed.utc_ticks, placed.offset_minutes)
print(placed.to_datetime(rounding=decimal.ROUND_FLOOR))
print(DateTime.from_datetime(dt.datetime(2024, 6, 15, 8, 30, tzinfo=dt.UTC)).isoformat())
print(TimeOnly.fromisoformat("12:34:56.7890123").to_time(rounding=decimal.ROUND_HALF_EVEN))
```

It prints:

```text
2024-06-15T10:30:45.1234567+02:00 638540370451234567 120
2024-06-15 10:30:45.123456+02:00
2024-06-15T08:30:00.0000000+00:00
12:34:56.789012
```

- Python's `datetime` holds whole microseconds, so `to_datetime()` and `to_time()` refuse a value with ticks below the microsecond unless `rounding` names a `decimal.ROUND_*` mode.
- `from_datetime` takes an aware `datetime`. It refuses, with `ValueError`, a naive one, which has no offset, and an offset that is not whole minutes.
- Two `DateTime` values are equal when their instants are, as two aware `datetime` values are, and `same_as` also compares the offset.
- `unix_ticks` and `from_unix_ticks` count from 1970.

## Binding values

A parameter's MQL type follows its Python type:

| Python | Parameter |
|---|---|
| `None` | NULL |
| `bool` | `BOOL` |
| `int` | `INT64`, or beyond its range a `DECIMAL` of scale 0 |
| `float` | `FLOAT64` |
| `str` | `STRING` |
| `bytes`, `bytearray`, `memoryview` | `BYTES` |
| `decimal.Decimal` | `DECIMAL`, with its scale |
| `uuid.UUID` | `GUID` |
| `mnemic.DateTime`, an aware `datetime.datetime` | `DATETIME` |
| `datetime.date` | `DATEONLY` |
| `mnemic.TimeOnly`, a naive `datetime.time` | `TIMEONLY` |
| `array.array("f", …)` | `VECTOR` |
| `mnemic.Typed(MqlType.INT32, 7)` | the type it names |

This program places an order and binds its `[Id]` as a `GUID`, its `[PlacedAt]` as a `DATETIME` and its `[DeliverOn]` as a `DATEONLY`:

```python
import datetime as dt
import os
import uuid

import mnemic

order = uuid.UUID("0193f2a1-7b5c-7d11-8e2a-91b7c4d05f13")
with mnemic.connect(os.environ["MNEMIC_URL"]) as shop:
    shop.execute(
        """
        INSERT INTO [Shop].[Orders] (
          [Id]: @id, [CustomerId]: @customer, [PlacedAt]: @placed, [DeliverOn]: @deliver)
        ON CONFLICT DO NOTHING
        """,
        {
            "id": order,
            "customer": 2,
            "placed": dt.datetime(2024, 6, 15, 8, 30, tzinfo=dt.UTC),
            "deliver": dt.date(2024, 6, 20),
        },
    )
    (placed,) = shop.query(
        """
        FROM [Shop].[Orders]
        WHERE [Id] = @id
        SELECT [PlacedAt], [DeliverOn]
        """,
        {"id": order},
    )
    print(placed["PlacedAt"].isoformat(), placed["DeliverOn"])
    # Delete the order, so the sample stays as the README made it.
    shop.execute(
        """
        DELETE FROM [Shop].[Orders]
        WHERE [Id] = @id
        """,
        {"id": order},
    )
```

It prints:

```text
2024-06-15T08:30:00.0000000+00:00 2024-06-20
```

A `dict`, a `list` and any other type have no parameter type and raise `TypeError` before anything is sent. Write an object or an array as a document literal in the text, whose scalars are parameters ([nested documents](queries.md#nested-documents)).

A value of a type that binds, but that its MQL type cannot hold, raises `ValueError` before anything is sent, as Python raises for an argument of the right type and a wrong value:

- a naive `datetime`, which names no offset, or one whose offset is not whole minutes;
- an aware `datetime.time`;
- an `int` beyond both the `INT64` and the `DECIMAL` range, and a `Decimal` beyond the `DECIMAL` range;
- text that holds a lone surrogate, which UTF-8 cannot carry;
- a `Typed` value its type cannot hold exactly.

## See also

- [Parameters](../../MqlReference/parameters.md) — how a statement names its values.
- [Values](../../Protocol/values.md) — how each value travels.
- [Your own types](types.md) — rows decoded into dataclasses.
