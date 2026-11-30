# Your own types

Read rows as values of your own types: an interface of a statement's columns, and a decoder that holds each row to it.

These examples run on the sample database your [README](README.md#the-examples-collections) created. [Code generation](codegen.md) writes the same types and decoders from the database's catalog, if you would rather generate them than write them.

## Read the columns a SELECT names

Write an interface of the columns a statement's `SELECT` names. Make its decoder once with `rowDecoder`, from a shape whose `fields` give each column's MQL type in `type`. The client decodes each type to the JavaScript type that [values](values.md) names:

```ts
import { createClient, rowDecoder, type DateOnly } from '@mnemic/client';

/** A customer, with the columns SELECT [Id], [Name], [Email], [Country], [Since] names. */
interface Customer {
  Id: number;
  Name: string;
  Email: string | null;
  Country: string;
  Since: DateOnly;
}

const decodeCustomer = rowDecoder<Customer>({
  fields: {
    Id: { type: 'INT32' },
    Name: { type: 'STRING' },
    Email: { type: 'STRING', nullable: true },
    Country: { type: 'STRING' },
    Since: { type: 'DATEONLY' },
  },
});

await using shop = createClient(process.env['MNEMIC_URL'] ?? '');

const rows = shop.query(`FROM [Shop].[Customers]
ORDER BY [Id]
SELECT [Id], [Name], [Email], [Country], [Since]`);
for await (const row of rows) {
  const customer = decodeCustomer(row);
  const email = customer.Email ?? 'no email';
  console.log(`${customer.Id}: ${customer.Name}, ${email}, since ${customer.Since.toString()}`);
}
```

It prints:

```text
1: Ada Lindqvist, ada@example.com, since 2024-03-14
2: Bruno Costa, bruno@example.com, since 2025-01-09
3: Chen Wei, no email, since 2025-06-30
```

The decoder holds a row to the shape, never to the interface, which a program cannot see as it runs. So the two say the same and are written side by side. A field that may hold NULL is `nullable: true` in its shape and `| null` in its type. A NULL in any other field is refused, so a field the type says always holds a value holds one in every row the decoder returns.

## A collection's type

<a id="read-the-whole-row"></a>

A query without `SELECT` returns every field of the collection and then `Meta`, the engine-managed fields every row carries ([Meta fields](../../MqlReference/system-collections.md#meta-fields)). The decoder of the lead example refuses such a row at the first column its shape does not have:

```ts
import { createClient, MnemicRowShapeError, rowDecoder, type DateOnly } from '@mnemic/client';

interface Customer {
  Id: number;
  Name: string;
  Email: string | null;
  Country: string;
  Since: DateOnly;
}

const decodeCustomer = rowDecoder<Customer>({
  fields: {
    Id: { type: 'INT32' },
    Name: { type: 'STRING' },
    Email: { type: 'STRING', nullable: true },
    Country: { type: 'STRING' },
    Since: { type: 'DATEONLY' },
  },
});

await using shop = createClient(process.env['MNEMIC_URL'] ?? '');

const [row] = await shop.query(`FROM [Shop].[Customers]
WHERE [Id] = 1`).all();
try {
  decodeCustomer(row ?? {});
} catch (error) {
  if (!(error instanceof MnemicRowShapeError)) {
    throw error;
  }
  console.log(String(error));
}
```

It prints:

```text
MnemicRowShapeError: row.Meta is a column the shape does not have.
```

Either fix works. Name the columns in a `SELECT`, as the lead example does, or give the type and its shape the `Meta` column, which `RowMeta` types and `metaShape` describes:

```ts
import { createClient, metaShape, rowDecoder, type DateOnly, type RowMeta } from '@mnemic/client';

/** A row of [Shop].[Customers], as FROM [Shop].[Customers] returns it. */
interface Customer {
  Id: number;
  Name: string;
  Email: string | null;
  Country: string;
  Since: DateOnly;
  Meta: RowMeta;
}

const decodeCustomer = rowDecoder<Customer>({
  fields: {
    Id: { type: 'INT32' },
    Name: { type: 'STRING' },
    Email: { type: 'STRING', nullable: true },
    Country: { type: 'STRING' },
    Since: { type: 'DATEONLY' },
    Meta: metaShape,
  },
});

await using shop = createClient(process.env['MNEMIC_URL'] ?? '');

const rows = shop.query(`FROM [Shop].[Customers]
ORDER BY [Id]`);
for await (const row of rows) {
  const customer = decodeCustomer(row);
  console.log(`${customer.Name}: revision ${String(customer.Meta.Revision)}`);
}
```

It prints:

```text
Ada Lindqvist: revision 1
Bruno Costa: revision 1
Chen Wei: revision 1
```

## Columns found by name

A decoder finds each column's field by its name, so the columns' order is not checked. A column fills the field of exactly its name, or else the field whose name MQL compares as equal, without regard to case by Unicode 16.0's mappings ([decoding rows into models](../conventions.md#decoding-rows-into-models)). So a column `sku`, as `SELECT [Sku] AS [sku]` names it, fills the field `Sku`.

A row whose every column has its field's exact name is returned as it is. Any other is returned as a copy keyed by the type's names, at every depth, and the row it was given is left unchanged. `Pick` types the columns a statement selects from a collection's type:

```ts
import { createClient, rowDecoder, type Decimal } from '@mnemic/client';

interface Product {
  Sku: string;
  Name: string;
  Price: Decimal;
  Stock: number;
}

const decodePrice = rowDecoder<Pick<Product, 'Sku' | 'Price'>>({
  fields: { Sku: { type: 'STRING' }, Price: { type: 'DECIMAL' } },
});

await using shop = createClient(process.env['MNEMIC_URL'] ?? '');

const rows = shop.query(`FROM [Shop].[Products]
WHERE [Price] > 1000
ORDER BY [Sku]
SELECT [Sku] AS [sku], [Price]`);
for await (const row of rows) {
  const product = decodePrice(row);
  console.log(product.Sku, product.Price.toString());
}
```

It prints:

```text
CMP-1101 1490
ELE-2001 2490
```

`query<T>` types the rows it yields without checking them, for a statement whose rows you know the shape of. A row of another shape then goes on as a `T` it is not, which only a decoder refuses:

```ts
import { createClient, type Decimal } from '@mnemic/client';

interface PriceRow {
  Sku: string;
  Price: Decimal;
}

await using shop = createClient(process.env['MNEMIC_URL'] ?? '');

const rows = shop.query<PriceRow>(`FROM [Shop].[Products]
WHERE [Sku] STARTSWITH 'CMP'
ORDER BY [Sku]
SELECT [Sku], [Price]`);
for await (const row of rows) {
  console.log(row.Sku, row.Price.toString());
}
```

It prints:

```text
CMP-1101 1490
CMP-1102 690
```

## Nested objects and arrays

A field that holds an object has an interface of its own, which the row's type names, and its shape is an `OBJECT` of the object's `fields`. A field that holds an array is an array of its element's type, and its shape an `ARRAY` of the shape of its `element`. The sample's products carry their tags in an array and their dimensions in an object that may be NULL ([nested documents](queries.md#nested-documents)).

`Dimensions` is the object's type, and its shape a constant beside it, which the product's shape takes as the shape of a field that may be NULL:

```ts
import { createClient, rowDecoder, type FieldShape } from '@mnemic/client';

/** The [Dimensions] of a product. */
interface Dimensions {
  Width: number;
  Height: number;
  Depth: number;
}

const dimensionsShape: FieldShape = {
  type: 'OBJECT',
  fields: { Width: { type: 'INT32' }, Height: { type: 'INT32' }, Depth: { type: 'INT32' } },
};

/** A product's SKU, tags and dimensions. */
interface Packed {
  Sku: string;
  Tags: string[];
  Dimensions: Dimensions | null;
}

const decodePacked = rowDecoder<Packed>({
  fields: {
    Sku: { type: 'STRING' },
    Tags: { type: 'ARRAY', element: { type: 'STRING' } },
    Dimensions: { ...dimensionsShape, nullable: true },
  },
});

await using shop = createClient(process.env['MNEMIC_URL'] ?? '');

const rows = shop.query(`FROM [Shop].[Products]
WHERE [Sku] = 'ELE-2001' OR [Sku] = 'HOM-3002'
ORDER BY [Sku]
SELECT [Sku], [Tags], [Dimensions]`);
for await (const row of rows) {
  const { Sku, Tags, Dimensions: size } = decodePacked(row);
  const tags = Tags.length === 0 ? 'no tags' : Tags.join(', ');
  const box = size === null ? 'no dimensions' : `${size.Width} x ${size.Height} x ${size.Depth}`;
  console.log(`${Sku}: ${tags}; ${box}`);
}
```

It prints:

```text
ELE-2001: wireless; 180 x 200 x 80
HOM-3002: no tags; no dimensions
```

An object's own fields find their columns by name and decode as a row's do, NULL refused in a field that is not nullable. An array's element is never NULL, so its shape never sets `nullable`, and a decoder made with a nullable element is refused. An empty array is an array, never NULL, so a product without tags holds `[]`.

A named type ([composite types](../../MqlReference/composite-types.md)) is an object of the same fields wherever a field is declared with it. So its interface and its shape are written once, and every such field names them.

## Enums

A row holds an enum member's value, never its label ([enums](../../MqlReference/enums.md)). So write an enum as a constant object of its members' values by label, and a type of those values. A statement binds a member as the value it is, and a row's value compares with it. The field's shape is the enum's underlying type with its members' `values`, and a decoder refuses a value no member names.

Each order's `[Status]` is a member of `[Shop].[OrderStatus]`, and a member binds as the `number` it is ([numbers](queries.md#numbers)). This program lists the orders placed before April 2026 that are not delivered:

```ts
import { createClient, mql, rowDecoder } from '@mnemic/client';

/** [Shop].[OrderStatus]: its members' values by label. */
const OrderStatus = { Placed: 1, Paid: 2, Shipped: 3, Delivered: 4, Cancelled: 5 } as const;
type OrderStatus = (typeof OrderStatus)[keyof typeof OrderStatus];

interface Order {
  Id: string;
  Status: OrderStatus;
}

const decodeOrder = rowDecoder<Order>({
  fields: { Id: { type: 'GUID' }, Status: { type: 'INT32', values: Object.values(OrderStatus) } },
});

await using shop = createClient(process.env['MNEMIC_URL'] ?? '');

const april = new Date(Date.UTC(2026, 3, 1));
const open = shop.query(mql`FROM [Shop].[Orders]
WHERE [Status] <> ${OrderStatus.Delivered} AND [PlacedAt] < ${april}
ORDER BY [PlacedAt]
SELECT [Id], [Status]`);
for await (const row of open) {
  const order = decodeOrder(row);
  const where = order.Status === OrderStatus.Shipped ? 'on its way' : 'not shipped yet';
  console.log(`${order.Id}: ${where}`);
}
```

It prints:

```text
10000000-0000-4000-8000-000000000002: on its way
10000000-0000-4000-8000-000000000003: not shipped yet
10000000-0000-4000-8000-000000000004: not shipped yet
```

## Subtypes

A polymorphic collection's row has the columns every row of it has, its discriminator `_type` among them, and then its subtype's own fields ([subtypes](../../MqlReference/polymorphism.md)). The sample's `[Shop].[Payments]` holds payments by card and by invoice:

```ts
import { createClient } from '@mnemic/client';

await using shop = createClient(process.env['MNEMIC_URL'] ?? '');

const rows = shop.query(`FROM [Shop].[Payments]
ORDER BY [Amount]`);
for await (const row of rows) {
  console.log(`${String(row['_type'])}: ${Object.keys(row).join(', ')}`);
}
```

It prints:

```text
card: _type, Id, OrderId, Amount, Meta, Envelope, Last4
invoice: _type, Id, OrderId, Amount, Meta, Envelope, DueDays
card: _type, Id, OrderId, Amount, Meta, Envelope, Last4
```

So the type of such a row is a union of a type for each subtype, which TypeScript tells apart by `_type`. Write an interface for each subtype, whose `_type` is its subtype's name, and `Payment`, the union of the two, which the decoder returns and a `switch` on `_type` narrows.

The shape's `fields` hold the columns every payment's row has, since a decoder refuses a column its shape lacks. These are `_type`, the fields of the base, `Meta`, and `Envelope`, the row's stored envelope as a `Uint8Array`, which is never NULL ([polymorphic envelopes](../../Protocol/rows.md#polymorphic-envelopes)). `discriminator` names `_type`, and `subtypes` holds each subtype's own fields:

```ts
import { createClient, metaShape, rowDecoder, type Decimal, type RowMeta } from '@mnemic/client';

interface PaymentBase {
  Id: string;
  OrderId: string;
  Amount: Decimal;
  Meta: RowMeta;
  Envelope: Uint8Array;
}

interface CardPayment extends PaymentBase {
  _type: 'card';
  Last4: string;
}

interface InvoicePayment extends PaymentBase {
  _type: 'invoice';
  DueDays: number;
}

type Payment = CardPayment | InvoicePayment;

const decodePayment = rowDecoder<Payment>({
  fields: {
    _type: { type: 'STRING' },
    Id: { type: 'GUID' },
    OrderId: { type: 'GUID' },
    Amount: { type: 'DECIMAL' },
    Meta: metaShape,
    Envelope: { type: 'BYTES' },
  },
  discriminator: '_type',
  subtypes: { card: { Last4: { type: 'STRING' } }, invoice: { DueDays: { type: 'INT32' } } },
});

await using shop = createClient(process.env['MNEMIC_URL'] ?? '');

const rows = shop.query(`FROM [Shop].[Payments]
ORDER BY [Amount]`);
for await (const row of rows) {
  const payment = decodePayment(row);
  switch (payment._type) {
    case 'card':
      console.log(`${payment.Amount.toString()} by card ending ${payment.Last4}`);
      break;
    case 'invoice':
      console.log(`${payment.Amount.toString()} due in ${payment.DueDays} days`);
      break;
  }
}
```

It prints:

```text
690 by card ending 1881
1490 due in 30 days
3870 by card ending 4242
```

Each subtype's own field is `nullable: true` exactly when its subtype declares it without `NOT NULL`. A `NOT NULL` field holds a value in every row of its subtype, including one written before the subtype gained the field, since the `ADD SUBTYPE` that adds it gives every stored version its default ([ALTER COLLECTION](../../MqlReference/ddl.md#alter-collection)).

A polymorphic field, an object whose subtypes the schema declares, decodes the same way: its shape is an `OBJECT` whose `discriminator` and `subtypes` stand beside its `fields`. The generator writes the same union for the same payments ([subtypes](codegen.md#subtypes)).

## When a row has another shape

A decoder refuses a row of another shape with a `MnemicRowShapeError`, a `TypeError` whose `path` names where the row first differs, such as `row.Tags[0]` or `row.Dimensions.Width`, and whose `message` says how. It refuses at the first difference, in the order every Mnemic client checks ([decoding rows into models](../conventions.md#decoding-rows-into-models)):

1. A polymorphic row's discriminator that is missing, no string or names no subtype.
2. A column, in the row's order, that no field takes or whose field an earlier column took.
3. The first field, in the type's order, that no column fills.
4. The values, field by field, an object's or an array element's own columns and values before the next field's. A value is refused when it is of another type, NULL in a field that is not nullable or in an array's element, or an enum value no member names.

So a decoder of one statement's columns refuses the rows of another:

```ts
import { createClient, MnemicRowShapeError, rowDecoder, type Decimal } from '@mnemic/client';

interface PriceRow {
  Sku: string;
  Price: Decimal;
}

const decodePrice = rowDecoder<PriceRow>({
  fields: { Sku: { type: 'STRING' }, Price: { type: 'DECIMAL' } },
});

await using shop = createClient(process.env['MNEMIC_URL'] ?? '');

const [stock] = await shop.query(`FROM [Shop].[Products]
ORDER BY [Sku]
SELECT [Sku], [Stock]`).all();
try {
  decodePrice(stock ?? {});
} catch (error) {
  if (!(error instanceof MnemicRowShapeError)) {
    throw error;
  }
  console.log(error.message);
}
```

It prints:

```text
row.Stock is a column the shape does not have.
```

A shape no row can have is refused with a `TypeError` as its decoder is made, before it reads a row. One whose array element is nullable is refused, and so is one with two fields, or two subtypes, of one name as MQL compares names, including a subtype's own field and a field every subtype has.

A decoder holds each row to its shape as it decodes it, never to the catalog. So a migration that changes a collection's shape makes its rows refuse to decode with a shape that does not describe them any more, at the first place they differ, rather than decode wrongly. A field the migration adds is a column the shape does not have, until the shape and its interface gain it.

## See also

- [Decoding rows into models](../conventions.md#decoding-rows-into-models) — the decoding rules every client shares.
- [Subtypes](../../MqlReference/polymorphism.md) — collections whose documents are of several subtypes.
- [Enums](../../MqlReference/enums.md) — fields that hold one of a list of members.
- [Values](values.md) — the JavaScript type each column decodes to.
- [Code generation](codegen.md) — the same types written from the catalog.
