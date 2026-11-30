# Values

Read every MQL value as a JavaScript value that holds it exactly, and convert a value only with a call you make.

These examples run on the sample database your [README](README.md#the-examples-collections) created.

## Read a row's values

Each column of a row holds the JavaScript value of its MQL type:

```ts
import { createClient } from '@mnemic/client';

await using shop = createClient(process.env['MNEMIC_URL'] ?? '');

const [order] = await shop.query(`FROM [Shop].[Orders]
WHERE [Id] = '10000000-0000-4000-8000-000000000001'
SELECT [Id], [CustomerId], [PlacedAt], [DeliverOn]`).all();
for (const [column, value] of Object.entries(order ?? {})) {
  console.log(column, value?.constructor.name, String(value));
}
```

It prints:

```text
Id String 10000000-0000-4000-8000-000000000001
CustomerId Number 1
PlacedAt DateTime 2026-03-02T09:15:00.0000000+00:00
DeliverOn DateOnly 2026-03-05
```

| MQL type | JavaScript |
|---|---|
| `BOOL` | `boolean` |
| `INT8`, `INT16`, `INT32` | `number` |
| `INT64` | `bigint` |
| `FLOAT32`, `FLOAT64` | `number` |
| `DECIMAL` | `Decimal` |
| `DATETIME` | `DateTime` |
| `DATEONLY` | `DateOnly` |
| `TIMEONLY` | `TimeOnly` |
| `GUID` | `string`, lowercase with hyphens |
| `STRING` | `string` |
| `BYTES` | `Uint8Array` |
| `VECTOR` | `Float32Array` |
| `OBJECT` | a plain object of its fields |
| `ARRAY` | an array of its elements, none of them `null` |
| a pinned reference | `PinnedReference`, with the key in `id` and the `revision` |
| `NULL` | `null` |

A value of an enum field is the member's underlying value, a number, a `bigint` or a GUID's text, never its label ([enums](../../MqlReference/enums.md)). So an application names the members by a constant object of their values ([enums in your own types](types.md#enums)). A row of a polymorphic collection also holds the extension fields of its own subtype, after its other columns, which a union of a type for each subtype tells apart ([subtypes in your own types](types.md#subtypes)).

## Decimals

A `Decimal` is an exact decimal number that keeps its scale, so `1.0` and `1.00` are different values that compare equal, as in MQL. Text converts in and out exactly, and nothing converts it through a binary float:

```ts
import { Decimal } from '@mnemic/client';

const price = Decimal.parse('12.50');
console.log(price.toString(), price.scale, price.unscaled);
console.log(price.equals(Decimal.parse('12.5')), Decimal.compare(price, Decimal.parse('12.5')));
const rounded = Decimal.parse('2.345').rescale(2, { roundingMode: 'halfEven' });
console.log(price.rescale(4).toString(), rounded.toString());
```

It prints:

```text
12.50 2 1250n
false 0
12.5000 2.34
```

`equals` compares the value, the scale and the sign of a zero, as the value's bytes do. `compare` compares the value alone. A negative zero, which a `DECIMAL`'s sign bit can hold, keeps its sign: `Decimal.parse('-0.00')` prints as `-0.00`, equals no `0.00` and compares as zero. `rescale` changes the scale, refusing to drop digits that are not zeros unless a `roundingMode` says how to round, in Temporal's names (`halfExpand`, `halfEven`, `floor`, `ceil`, `trunc` and the others). A `DECIMAL` holds a scale of at most 28 and an unscaled value below 2^96. A `Decimal` outside that range is refused when a statement would send it.

## Dates and times

A `DateTime` holds an instant in ticks of 100 nanoseconds and the offset of the wall clock it was written in, `DateOnly` a calendar date and `TimeOnly` a time of day in ticks. Each reads and writes ISO 8601 text, and converts to and from JavaScript's own types:

```ts
import { DateOnly, DateTime, TimeOnly } from '@mnemic/client';

const placed = DateTime.parse('2024-06-15T10:30:45.1234567+02:00');
console.log(placed.toString(), placed.utcTicks, placed.offsetMinutes);
console.log(placed.toDate({ roundingMode: 'floor' }).toISOString());
console.log(DateTime.fromDate(new Date(Date.UTC(2024, 5, 15)), 120).toString());
console.log(DateOnly.parse('2024-02-29').toString(), TimeOnly.from(12, 30).toString());
```

It prints:

```text
2024-06-15T10:30:45.1234567+02:00 638540370451234567n 120
2024-06-15T08:30:45.123Z
2024-06-15T02:00:00.0000000+02:00
2024-02-29 12:30:00.0000000
```

A `Date` holds whole milliseconds and no offset, so `toDate` refuses an instant with ticks below the millisecond unless a `roundingMode` is given, and `fromDate` takes the offset as an argument. `equals` compares the instant and the offset, `isSameInstant` the instant alone, which is how MQL compares `DATETIME` values. Where the runtime has Temporal, `toTemporalInstant`, `toTemporalZonedDateTime` and `fromTemporal` convert exactly, and `fromTemporal` refuses nanoseconds that are not whole ticks unless asked to round.

## Binding values

A parameter's MQL type follows its JavaScript type:

| JavaScript | Parameter |
|---|---|
| `string` | `STRING` |
| `boolean` | `BOOL` |
| `number` | `FLOAT64` |
| `bigint` | `INT64` |
| `Decimal` | `DECIMAL` |
| `DateTime`, `Date` | `DATETIME`, a `Date` at offset 0 |
| `DateOnly`, `TimeOnly` | `DATEONLY`, `TIMEONLY` |
| `Uint8Array` | `BYTES` |
| `Float32Array` | `VECTOR` |
| `null` | NULL |
| `int8(n)`, `int16(n)`, `int32(n)`, `int64(n)`, `float64(n)`, `guid(text)` | the type it names |
| `float32(n)` | `FLOAT64`, holding a `FLOAT32`'s value |

`undefined`, an object and an array have no parameter type and are refused before anything is sent: an object or array is written as a document literal whose values are parameters. Text that holds a lone UTF-16 surrogate is refused too, since UTF-8 cannot carry it. `float32` refuses a number no `FLOAT32` holds exactly unless `{ round: true }` asks for the nearest. It sends that `FLOAT32`'s value as the `FLOAT64` that holds it exactly, since no parameter carries a `FLOAT32`. So a `FLOAT32` field stores the value the application held, and MQL types the parameter as `FLOAT64` wherever its own type matters ([floating point](../../Protocol/values.md#floating-point)).

This query binds a `Date`, a GUID and a `Decimal`:

```ts
import { createClient, Decimal, guid, mql } from '@mnemic/client';

await using shop = createClient(process.env['MNEMIC_URL'] ?? '');

const from = new Date(Date.UTC(2026, 2, 10));
const to = new Date(Date.UTC(2026, 3, 1));
const skip = guid('10000000-0000-4000-8000-000000000004');
const orders = await shop.query(mql`FROM [Shop].[Orders]
WHERE [PlacedAt] >= ${from} AND [PlacedAt] < ${to} AND [Id] <> ${skip}
ORDER BY [PlacedAt]
SELECT [CustomerId], [DeliverOn]`).all();
for (const order of orders) {
  console.log(order['CustomerId'], String(order['DeliverOn']));
}

const [line] = await shop.query(mql`FROM [Shop].[Lines]
WHERE [UnitPrice] = ${Decimal.parse('2490.00')}
SELECT COUNT(*) AS [Lines]`).all();
console.log(line?.['Lines']);
```

It prints:

```text
2 2026-03-14
1 2026-03-21
2n
```

## See also

- [Parameters](../../MqlReference/parameters.md) — how a statement names its values.
- [Values](../../Protocol/values.md) in the protocol — how each value travels.
- [Queries](queries.md) — statements and their parameters.
- [Your own types](types.md) — rows read into types of your own.
