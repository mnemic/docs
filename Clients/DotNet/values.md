# Values

Read and write each MQL value as the .NET type that holds it exactly, and bind a statement's parameters by their .NET types.

These examples run on the sample database your [README](README.md#the-examples-collections) created. A document's fields are read and written as the .NET types of its class's properties ([how properties become fields](types.md#how-properties-become-fields)). Every conversion keeps the value exactly: a number, an instant or a text never passes through a type that would round it or reinterpret it.

## Decimals

A `decimal` holds a `DECIMAL` exactly, including its scale, so `12.50m` is read back as `12.50`. A `double` bound where a `DECIMAL` is expected is the decimal its shortest text names, so `0.1` is `0.1` ([coercion](../../MqlReference/parameters.md#coercion-edge-cases)). Here a transaction changes a price and reads it back, then rolls back, so the sample keeps its price:

```csharp
using System.Globalization;
using Mnemic.Client.Remote;

await using var shop = await MnemicDatabaseExtensions.OpenRemoteAsync(
    Environment.GetEnvironmentVariable("MNEMIC_URL")!,
    options => { });

await using (var transaction = await shop.BeginTransactionAsync()) {
    await shop.ExecuteAsync("""
        UPDATE [Shop].[Products]
        SET ([Price]: @price)
        WHERE [Sku] = 'ELE-2001'
        """,
        new { price = 2489.9 });

    var read = await shop.QueryAsync<Price>("""
        FROM [Shop].[Products]
        WHERE [Sku] = 'ELE-2001'
        SELECT [Price] AS [Value]
        """);

    Console.WriteLine(read[0].Value.ToString(CultureInfo.InvariantCulture));
}

public sealed class Price {
    public decimal Value { get; set; }
}
```

It prints:

```text
2489.9
```

It never prints `2489.90000000000009094947`, the exact value of the `double` nearest to 2489.9. A `float` is the decimal of the `double` that holds it exactly, so `0.1f` is `0.10000000149011612`. `ToString(CultureInfo.InvariantCulture)` writes the decimal point whatever the machine's culture.

A `DECIMAL` holds at most 28 digits after its point and an unscaled value below 2^96, as a `decimal` does. Arithmetic that mixes a `DECIMAL` with a floating-point value, such as `[Price] * @factor` with a `double` factor, is floating-point arithmetic, whose result is stored as the decimal its text names. Bind a `decimal` to keep it decimal.

## Dates and times

A `DateTimeOffset` is a `DATETIME`, an instant with the offset of the clock it was written in, kept to the tick of 100 nanoseconds. A `DateOnly` and a `TimeOnly` are a `DATEONLY` and a `TIMEONLY`:

```csharp
using Mnemic.Client.Remote;

await using var shop = await MnemicDatabaseExtensions.OpenRemoteAsync(
    Environment.GetEnvironmentVariable("MNEMIC_URL")!,
    options => { });

var placed = new DateTimeOffset(2026, 3, 10, 12, 0, 0, TimeSpan.FromHours(1));
var late = await shop.QueryAsync<Delivery>("""
    FROM [Shop].[Orders]
    WHERE [PlacedAt] >= @placed AND [DeliverOn] > @day
    ORDER BY [PlacedAt]
    SELECT [PlacedAt], [DeliverOn]
    """,
    new { placed, day = new DateOnly(2026, 3, 13) });

foreach (var row in late)
    Console.WriteLine($"Placed {row.PlacedAt:O}, delivers on {row.DeliverOn:O}");

public sealed class Delivery {
    public DateTimeOffset PlacedAt { get; set; }
    public DateOnly DeliverOn { get; set; }
}
```

It prints:

```text
Placed 2026-03-10T14:40:00.0000000+00:00, delivers on 2026-03-14
Placed 2026-03-18T08:05:00.0000000+00:00, delivers on 2026-03-21
```

A `DateTime` binds a `DATETIME` whose offset follows its `Kind`:

- A `Utc` one is at offset zero.
- A `Local` one is at the host's offset with its wall clock kept, so a date taken from it later is the date the host saw.
- An `Unspecified` one is at offset zero, so a statement binds the same instant on every host.

Text bound where a date or a time is expected is read only in the ISO 8601 forms of [temporal text](../../MqlReference/document-literals.md#temporal-text), never in the host's culture: `"2026-03-10T12:00:00+01:00"` is an instant, and `"03/10/2026"` is refused. The format `O` writes an instant or a date in ISO 8601 whatever the machine's culture, as the program above does.

## GUIDs

A `Guid` is a `GUID`. It travels in the byte order of RFC 9562, which a GUID read in any other language's client has too. That order sorts GUIDs as their text does, so a key of `Guid.CreateVersion7()` values keeps their order of creation.

## Binding values

`QueryAsync`, `QueryPageAsync` and `ExecuteAsync` take parameters as the properties of an object, an anonymous one as above or a class of your own, or as a `Dictionary<string, object?>`. A parameter's name in the statement is `@` and the property's name, matched exactly, including its case:

```csharp
using Mnemic.Client.Remote;

await using var shop = await MnemicDatabaseExtensions.OpenRemoteAsync(
    Environment.GetEnvironmentVariable("MNEMIC_URL")!,
    options => { });

var counted = await shop.QueryAsync<SkuUnits>("""
    FROM [Shop].[Lines]
    WHERE [Sku] IN (@first, @second) AND [Quantity] >= @least
    GROUP BY [Sku]
    ORDER BY [Sku]
    SELECT [Sku], SUM([Quantity]) AS [Units]
    """,
    new Dictionary<string, object?> {
        ["first"] = "ELE-2001",
        ["second"] = "CMP-1102",
        ["least"] = (byte)1,
    });

foreach (var row in counted)
    Console.WriteLine($"{row.Sku}: {row.Units} units");

public sealed class SkuUnits {
    public string Sku { get; set; } = "";
    public long Units { get; set; }
}
```

It prints:

```text
CMP-1102: 3 units
ELE-2001: 2 units
```

Each value binds the MQL type its .NET type names, in process and over TCP:

| .NET type | Parameter |
|---|---|
| `string`, `char` | `STRING` |
| `bool` | `BOOL` |
| `sbyte` | `INT8` |
| `byte`, `short` | `INT16` |
| `ushort`, `int` | `INT32` |
| `uint`, `long` | `INT64` |
| `ulong` | `INT64` when it fits, and otherwise `DECIMAL` |
| `float`, `double` | `FLOAT64` |
| `decimal` | `DECIMAL` |
| `Guid` | `GUID` |
| `DateTimeOffset`, `DateTime` | `DATETIME` |
| `DateOnly`, `TimeOnly` | `DATEONLY`, `TIMEONLY` |
| `byte[]` | `BYTES` |
| `float[]` | `VECTOR`, its components as they are |
| an enum | the number its member holds, typed as its underlying type is above, so a member of an `int` enum is an `INT32` |
| `null` | NULL |

### Details

- A parameter that a computed `SELECT` returns as it is keeps its type, so a `byte[]` comes back as bytes and a `float[]` as a vector, never as text ([parameters](../../MqlReference/parameters.md#supported-parameter-types)).
- An enum binds the number an enum field stores, so a statement compares and writes it as the field holds it, never by its name.
- A value of any other type, such as a record of your own, binds the text its invariant-culture `ToString` gives. Convert it to one of the types above to bind it as what the statement compares it with.
- Text holding a lone UTF-16 surrogate is refused with `ArgumentException` before anything is sent, since strict UTF-8 cannot carry it.
- A typed operation and a LINQ query bind every value they carry in the same way, so a statement that differs from another only in its values runs as the same statement on the server.

## See also

- [Parameters](../../MqlReference/parameters.md) in the MQL reference: what a parameter binds and how it coerces.
- [Values](../../Protocol/values.md) in the protocol: each type's bytes on the wire.
- [Your own types](types.md): the .NET type each field of a class maps.
