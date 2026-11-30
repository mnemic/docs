# Your own types

Read rows as frozen dataclasses you write, which decode each row and refuse a row of another shape.

These examples run on the sample database your [README](README.md#the-examples-collections) created.

## Read the columns a SELECT names

A type derives from `mnemic.models.Model`, and `bind` describes its columns once the class exists. `from_row` then decodes each row the `SELECT` names:

```python
import dataclasses
import os
from decimal import Decimal

import mnemic
from mnemic import MqlType
from mnemic.models import FieldSpec, Model, ValueSpec, bind


@dataclasses.dataclass(frozen=True, slots=True, kw_only=True)
class PriceTag(Model):
    sku: str
    name: str
    price: Decimal


bind(PriceTag, [
    FieldSpec("sku", "Sku", ValueSpec(MqlType.STRING)),
    FieldSpec("name", "Name", ValueSpec(MqlType.STRING)),
    FieldSpec("price", "Price", ValueSpec(MqlType.DECIMAL)),
])

with mnemic.connect(os.environ["MNEMIC_URL"]) as shop:
    rows = shop.query(
        """
        FROM [Shop].[Products]
        WHERE [Price] < 1000
        ORDER BY [Sku]
        SELECT [Sku], [Name], [Price]
        """
    )
    tags = [PriceTag.from_row(row) for row in rows]

for tag in tags:
    print(tag)
```

It prints:

```text
PriceTag(sku='CMP-1102', name='Ergonomic mouse', price=Decimal('690'))
PriceTag(sku='HOM-3001', name='Pour-over coffee set', price=Decimal('540'))
PriceTag(sku='HOM-3002', name='Ceramic mug set', price=Decimal('290'))
```

A type is a frozen, slotted dataclass with keyword-only fields. `bind` names each attribute, the column it holds and the exact type of that column's value, a `ValueSpec` of its `MqlType`, which decodes to the Python type [values](values.md) gives it. The [code generator](codegen.md) writes the same types from the catalog. Either way a migration declares the collection, and a type describes the rows it gives and creates nothing ([schemas and typed models](../README.md#schemas-and-typed-models)).

## A collection's type

A collection's type is the row `FROM` returns without a `SELECT`: every field of the collection, then `Meta`, the engine-managed metadata of the row's version, which `mnemic.models.Meta` holds:

```python
import dataclasses
import datetime
import os

import mnemic
from mnemic import MqlType
from mnemic.models import FieldSpec, Meta, Model, ValueSpec, bind


@dataclasses.dataclass(frozen=True, slots=True, kw_only=True)
class Customer(Model):
    id: int
    name: str
    email: str | None
    country: str
    since: datetime.date
    meta: Meta


bind(Customer, [
    FieldSpec("id", "Id", ValueSpec(MqlType.INT32)),
    FieldSpec("name", "Name", ValueSpec(MqlType.STRING)),
    FieldSpec("email", "Email", ValueSpec(MqlType.STRING, nullable=True)),
    FieldSpec("country", "Country", ValueSpec(MqlType.STRING)),
    FieldSpec("since", "Since", ValueSpec(MqlType.DATEONLY)),
    FieldSpec("meta", "Meta", ValueSpec(MqlType.OBJECT, model=Meta)),
])

with mnemic.connect(os.environ["MNEMIC_URL"]) as shop:
    rows = shop.query(
        """
        FROM [Shop].[Customers]
        ORDER BY [Id]
        """
    )
    customers = [Customer.from_row(row) for row in rows]

for customer in customers:
    print(customer.name, customer.email, customer.since, customer.meta.revision)
```

It prints:

```text
Ada Lindqvist ada@example.com 2024-03-14 1
Bruno Costa bruno@example.com 2025-01-09 1
Chen Wei None 2025-06-30 1
```

A type without `meta` refuses every row the collection gives, at its last column:

```text
mnemic.models.ShapeError: A row for Customer has the column Meta, which the model does not.
```

Either fix works. Name the columns you read with a `SELECT`, as the first example does, or give the type a `meta: Meta` field bound to `Meta`, as this one does.

### Details

- A column fills the field of its name, exactly or as MQL compares names, so a column `email` fills the field bound to `Email`. The order of a row's columns is not checked ([decoding rows into models](../conventions.md#decoding-rows-into-models)), and the attribute's name is yours.
- `bind` refuses a type two of whose fields are one name as MQL compares names, with `ValueError`, before it decodes anything, since a column would not say which it fills.
- A field takes NULL only where its `ValueSpec` says so. `ValueSpec(MqlType.STRING, nullable=True)` takes NULL as `None`, its attribute typed `str | None`, and a field that is not nullable refuses NULL ([when a row has another shape](#when-a-row-has-another-shape)).
- `model=` gives the type of an `OBJECT`, and `item=` the `ValueSpec` of an `ARRAY`'s elements ([nested objects and arrays](#nested-objects-and-arrays)).
- `enum=` gives the enum class of an enum's values ([enums](#enums)).
- `pinned=True` reads a pinned reference ([pinned references](../../MqlReference/ddl.md#pinned-references-pinned-references)) as a `mnemic.PinnedReference`, whose `key` is of the `ValueSpec`'s `MqlType`, the type of the referenced collection's primary key, such as `ValueSpec(MqlType.GUID, pinned=True)`.
- `dimensions=` gives the component count of a `VECTOR`, an `array.array` of type code `"f"`. A vector of another count is refused, and without `dimensions=` any count is taken ([vectors](../../MqlReference/vectors.md#vector-fields-and-values)).
- `Meta`'s `revision` is the document's revision, `created_at` when the version was written and `created_by` its attribution, or `None` without one.
- `Meta`'s `valid_from` and `valid_to` are the version's validity. Both are `None` on a collection that is not temporal. On a temporal one, `valid_to` is `None` for the current version, whose validity has no end ([temporal collections](temporal.md)).

## Nested objects and arrays

A nested object decodes into a type you write too, which its field's `ValueSpec` names with `model=`. An array is a tuple of its elements, whose `ValueSpec` its field's `item=` gives. The sample database's products hold their tags in an array and, where they are known, their dimensions in an object. The headphones have both, and the mug set neither:

```python
import dataclasses
import os

import mnemic
from mnemic import MqlType
from mnemic.models import FieldSpec, Model, ValueSpec, bind


@dataclasses.dataclass(frozen=True, slots=True, kw_only=True)
class Dimensions(Model):
    width: int
    height: int
    depth: int


@dataclasses.dataclass(frozen=True, slots=True, kw_only=True)
class TaggedProduct(Model):
    sku: str
    tags: tuple[str, ...]
    dimensions: Dimensions | None


bind(Dimensions, [
    FieldSpec("width", "Width", ValueSpec(MqlType.INT32)),
    FieldSpec("height", "Height", ValueSpec(MqlType.INT32)),
    FieldSpec("depth", "Depth", ValueSpec(MqlType.INT32)),
])
bind(TaggedProduct, [
    FieldSpec("sku", "Sku", ValueSpec(MqlType.STRING)),
    FieldSpec("tags", "Tags", ValueSpec(MqlType.ARRAY, item=ValueSpec(MqlType.STRING))),
    FieldSpec(
        "dimensions", "Dimensions", ValueSpec(MqlType.OBJECT, nullable=True, model=Dimensions)
    ),
])

with mnemic.connect(os.environ["MNEMIC_URL"]) as shop:
    rows = shop.query(
        """
        FROM [Shop].[Products]
        WHERE [Sku] IN ('ELE-2001', 'HOM-3002')
        ORDER BY [Sku]
        SELECT [Sku], [Tags], [Dimensions]
        """
    )
    products = [TaggedProduct.from_row(row) for row in rows]

for product in products:
    size = "no dimensions" if product.dimensions is None else f"width {product.dimensions.width}"
    print(product.sku, product.tags, size)
```

It prints:

```text
ELE-2001 ('wireless',) width 180
HOM-3002 () no dimensions
```

- The field that holds `Dimensions` is nullable, since a product without dimensions holds NULL.
- No element of an array is NULL, so an element's `ValueSpec` is never nullable, and `ValueSpec` refuses one that is with `ValueError`.
- An empty array is an empty tuple, never `None`, and only an object or an array whose field is nullable reads `None`.
- An object decodes by the same rules as a row, its fields its columns, and an array element by element. So a decoder that refuses a value inside one names its path, such as `TaggedProduct.Dimensions.Width` or `TaggedProduct.Tags[1]`.
- A named type ([composite types](../../MqlReference/composite-types.md)) is an object of the same fields wherever a field is declared with it. Write and bind its type once, and name it with `model=` in every field declared with it.

## Enums

An MQL enum is an `enum.IntEnum` of its members' values, or an `enum.Enum` of `uuid.UUID` values for a `GUID` enum, because a row carries a member's value, never its label ([enums](../../MqlReference/enums.md)). The sample database's orders hold their `[Status]` as a member of `[Shop].[OrderStatus]`, and `enum=` names the class on the `ValueSpec` of the enum's underlying type:

```python
import dataclasses
import enum
import os
import uuid

import mnemic
from mnemic import MqlType
from mnemic.models import FieldSpec, Model, ValueSpec, bind


class OrderStatus(enum.IntEnum):
    PLACED = 1
    PAID = 2
    SHIPPED = 3
    DELIVERED = 4
    CANCELLED = 5


@dataclasses.dataclass(frozen=True, slots=True, kw_only=True)
class OrderState(Model):
    id: uuid.UUID
    status: OrderStatus


bind(OrderState, [
    FieldSpec("id", "Id", ValueSpec(MqlType.GUID)),
    FieldSpec("status", "Status", ValueSpec(MqlType.INT32, enum=OrderStatus)),
])

with mnemic.connect(os.environ["MNEMIC_URL"]) as shop:
    rows = shop.query(
        """
        FROM [Shop].[Orders]
        WHERE [Status] <> @placed
        ORDER BY [PlacedAt]
        SELECT [Id], [Status]
        """,
        {"placed": OrderStatus.PLACED},
    )
    under_way = [OrderState.from_row(row) for row in rows]

for order in under_way:
    print(order.id, order.status.name)
```

It prints:

```text
10000000-0000-4000-8000-000000000001 DELIVERED
10000000-0000-4000-8000-000000000002 SHIPPED
10000000-0000-4000-8000-000000000003 PAID
```

The decoder turns each value into its member. It refuses a value no member has, as it refuses a member a later migration adds until the class gains it. An `IntEnum` member binds as a parameter as it is, as the `INT64` of its value, and so does a `GUID` member's `value`.

## Subtypes

A polymorphic collection's rows decode into a base class and a subclass of it for each subtype ([subtypes](../../MqlReference/polymorphism.md)). The sample database's payments are by card or by invoice. Each row holds the fields every payment has as its columns, `_type` first, and the fields of its own subtype in `row.extension`:

```python
import os

import mnemic

with mnemic.connect(os.environ["MNEMIC_URL"]) as shop:
    for payment in shop.query(
        """
        FROM [Shop].[Payments]
        ORDER BY [Amount]
        """
    ):
        print(payment["_type"], payment["Amount"], payment.extension)
```

It prints:

```text
card 690 {'Last4': '1881'}
invoice 1490 {'DueDays': 30}
card 3870 {'Last4': '4242'}
```

`bind` names the discriminator with `discriminator=` and, with `subtypes=`, each subtype's class and the fields it adds. `from_row` returns the subclass the row's `_type` names, which `match` tells apart:

```python
import dataclasses
import os
import uuid
from decimal import Decimal

import mnemic
from mnemic import MqlType
from mnemic.models import FieldSpec, Meta, Model, ValueSpec, bind


@dataclasses.dataclass(frozen=True, slots=True, kw_only=True)
class Payment(Model):
    type: str
    id: uuid.UUID
    order_id: uuid.UUID
    amount: Decimal
    meta: Meta
    envelope: bytes


@dataclasses.dataclass(frozen=True, slots=True, kw_only=True)
class CardPayment(Payment):
    last4: str


@dataclasses.dataclass(frozen=True, slots=True, kw_only=True)
class InvoicePayment(Payment):
    due_days: int


bind(Payment, [
    FieldSpec("type", "_type", ValueSpec(MqlType.STRING)),
    FieldSpec("id", "Id", ValueSpec(MqlType.GUID)),
    FieldSpec("order_id", "OrderId", ValueSpec(MqlType.GUID)),
    FieldSpec("amount", "Amount", ValueSpec(MqlType.DECIMAL)),
    FieldSpec("meta", "Meta", ValueSpec(MqlType.OBJECT, model=Meta)),
    FieldSpec("envelope", "Envelope", ValueSpec(MqlType.BYTES)),
], discriminator="_type", subtypes={
    "card": (CardPayment, [FieldSpec("last4", "Last4", ValueSpec(MqlType.STRING))]),
    "invoice": (InvoicePayment, [FieldSpec("due_days", "DueDays", ValueSpec(MqlType.INT32))]),
})

with mnemic.connect(os.environ["MNEMIC_URL"]) as shop:
    rows = shop.query(
        """
        FROM [Shop].[Payments]
        ORDER BY [Amount]
        """
    )
    payments = [Payment.from_row(row) for row in rows]

for payment in payments:
    match payment:
        case CardPayment(amount=amount, last4=last4):
            print(f"{amount} by card ending {last4}")
        case InvoicePayment(amount=amount, due_days=days):
            print(f"{amount} due in {days} days")
```

It prints:

```text
690 by card ending 1881
1490 due in 30 days
3870 by card ending 4242
```

- The base class holds every column of a payment's row, including `_type`, `Meta` and `Envelope`, since the decoder refuses a row with a column no field takes.
- The discriminator names its subtype as MQL compares names, and a `_type` that names no subtype of the base is refused.
- `Envelope` is the row's stored envelope as `bytes`, which is never NULL.
- A subtype's field is `nullable=True` exactly when the subtype declares it nullable. A field added to a subtype later gives every stored row of it the field's default. A `NOT NULL` field without a default cannot be added while such a row exists, so a `NOT NULL` field never reads NULL ([polymorphic envelopes](../../Protocol/rows.md#polymorphic-envelopes)).
- A polymorphic field, an `OBJECT` whose values have subtypes, decodes the same way, its subtype's fields beside its own in the one `dict` of its value.
- The generator writes the same base class and subclasses from the catalog ([subtypes](codegen.md#subtypes)).

## When a row has another shape

A row of another shape than its type raises `mnemic.models.ShapeError`, a `ValueError`, naming the first place it differs and that place alone. Here the row has a column the type does not:

```python
import dataclasses
import os
from decimal import Decimal

import mnemic
from mnemic import MqlType
from mnemic.models import FieldSpec, Model, ShapeError, ValueSpec, bind


@dataclasses.dataclass(frozen=True, slots=True, kw_only=True)
class PriceTag(Model):
    sku: str
    price: Decimal


bind(PriceTag, [
    FieldSpec("sku", "Sku", ValueSpec(MqlType.STRING)),
    FieldSpec("price", "Price", ValueSpec(MqlType.DECIMAL)),
])

with mnemic.connect(os.environ["MNEMIC_URL"]) as shop:
    query = """
        FROM [Shop].[Products]
        WHERE [Sku] = 'ELE-2001'
        SELECT [Sku], [Price], [Stock]
    """
    (row,) = shop.query(query)
try:
    PriceTag.from_row(row)
except ShapeError as error:
    print(error)
```

It prints:

```text
A row for PriceTag has the column Stock, which the model does not.
```

The decoder looks for these in order, as the [conventions](../conventions.md#decoding-rows-into-models) give it, and inside each object and array element the same way:

1. A subtype the type does not know.
2. A column the type does not have, or whose field an earlier column filled, in the row's order.
3. A field no column fills, as a `SELECT` of some fields leaves, in the type's order.
4. A value of another type, NULL in a field that is not nullable, or an enum value no member has, in the type's order.

A value is of another type when it is not exactly the Python type its field's `MqlType` decodes to. Examples are the `Decimal` of a `DECIMAL` column in a field described as `INT32`, a `bool` in an integer's field and an integer outside its field's range.

The type is held to each row as it is decoded, never to the catalog. So after a migration changes a collection's shape, its rows refuse to decode into a type that does not describe them, at the first place they differ, rather than decode wrongly. A field the migration adds is a column the type does not have, until the type gains it.

## See also

- [Decoding rows into models](../conventions.md#decoding-rows-into-models) — the decoding rules every client shares.
- [Values](values.md) — the Python type of each MQL type.
- [Code generation](codegen.md) — the same types written from the catalog.
- [Subtypes](../../MqlReference/polymorphism.md) — polymorphic collections in MQL.
