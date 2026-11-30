# Temporal collections

Read what a document was at any instant, list its versions, and schedule a change to take effect later.

These examples run on the sample database your [README](README.md#the-examples-collections) created. A temporal collection keeps every version of each document, valid from one instant until the next version takes over. The sample's `[Shop].[Prices]` is one: each product's price over time ([temporal queries](../../MqlReference/temporal.md)).

## Read the past

`GetAsync` and `AsQueryable` take the instant to read at, and read the versions valid then. Without one they read the versions valid now:

```csharp
using Mnemic.Client.Remote;

await using var shop = await MnemicDatabaseExtensions.OpenRemoteAsync(
    Environment.GetEnvironmentVariable("MNEMIC_URL")!,
    options => options.Collection<ProductPrice>(
        "[Shop].[Prices]",
        collection => collection.HasKey(price => price.Sku).Temporal()));

var prices = shop.GetCollection<string, ProductPrice>("[Shop].[Prices]");
var february = new DateTimeOffset(2026, 2, 1, 0, 0, 0, TimeSpan.Zero);

var now = await prices.GetAsync("ELE-2001");
var then = await prices.GetAsync("ELE-2001", asOf: february);

Console.WriteLine($"ELE-2001 costs {now!.Body.Price}, and cost {then!.Body.Price} on 1 February");

public sealed class ProductPrice {
    public string Sku { get; set; } = "";
    public decimal Price { get; set; }
}
```

It prints:

```text
ELE-2001 costs 2490, and cost 2690 on 1 February
```

`Temporal()` on a registration requires a collection that exists to be temporal, and makes one temporal when the open creates it.

## List a document's versions

`GetAllVersionsAsync` returns every version of a document, oldest first, each with the instants it is valid between:

```csharp
using Mnemic.Client.Remote;

await using var shop = await MnemicDatabaseExtensions.OpenRemoteAsync(
    Environment.GetEnvironmentVariable("MNEMIC_URL")!,
    options => options.Collection<ProductPrice>(
        "[Shop].[Prices]",
        collection => collection.HasKey(price => price.Sku).Temporal()));

var prices = shop.GetCollection<string, ProductPrice>("[Shop].[Prices]");

foreach (var version in await prices.GetAllVersionsAsync("ELE-2001")) {
    var to = version.ValidTo?.ToString("O") ?? "no end";
    Console.WriteLine($"{version.Body.Price} from {version.ValidFrom:O} to {to}");
}

public sealed class ProductPrice {
    public string Sku { get; set; } = "";
    public decimal Price { get; set; }
}
```

It prints:

```text
2690 from 2026-01-01T00:00:00.0000000+00:00 to 2026-03-01T00:00:00.0000000+00:00
2490 from 2026-03-01T00:00:00.0000000+00:00 to no end
```

## Query the past

A LINQ query over `AsQueryable(asOf: …)` reads every document as it was at that instant:

```csharp
using Mnemic.Client.Remote;
using Mnemic.Client.Shared.Query;

await using var shop = await MnemicDatabaseExtensions.OpenRemoteAsync(
    Environment.GetEnvironmentVariable("MNEMIC_URL")!,
    options => options.Collection<ProductPrice>(
        "[Shop].[Prices]",
        collection => collection.HasKey(price => price.Sku).Temporal()));

var february = new DateTimeOffset(2026, 2, 1, 0, 0, 0, TimeSpan.Zero);
var cheap = await shop.GetCollection<string, ProductPrice>("[Shop].[Prices]")
    .AsQueryable(asOf: february)
    .Where(price => price.Body.Price < 2000m)
    .OrderBy(price => price.Body.Sku)
    .ToListAsync();

foreach (var price in cheap)
    Console.WriteLine($"{price.Id}: {price.Body.Price}");

public sealed class ProductPrice {
    public string Sku { get; set; } = "";
    public decimal Price { get; set; }
}
```

It prints:

```text
CMP-1101: 1490
CMP-1102: 790
HOM-3002: 290
```

In MQL, `AS OF` reads a collection at an instant, and `IN BETWEEN` lists the versions that overlap a range. `[Meta].[ValidFrom]` and `[Meta].[ValidTo]` hold the bounds of each version:

```csharp
using Mnemic.Client.Remote;

await using var shop = await MnemicDatabaseExtensions.OpenRemoteAsync(
    Environment.GetEnvironmentVariable("MNEMIC_URL")!,
    options => { });

var history = await shop.QueryAsync<PricePoint>("""
    FROM [Shop].[Prices] IN BETWEEN @from AND @to
    WHERE [Sku] = @sku
    ORDER BY [Meta].[ValidFrom]
    SELECT [Price], [Meta].[ValidFrom] AS [From]
    """,
    new {
        from = new DateTimeOffset(2026, 2, 1, 0, 0, 0, TimeSpan.Zero),
        to = new DateTimeOffset(2026, 3, 1, 0, 0, 0, TimeSpan.Zero),
        sku = "CMP-1102",
    });

foreach (var point in history)
    Console.WriteLine($"{point.Price} from {point.From:O}");

public sealed class PricePoint {
    public decimal Price { get; set; }
    public DateTimeOffset From { get; set; }
}
```

It prints:

```text
790 from 2026-01-01T00:00:00.0000000+00:00
690 from 2026-02-15T00:00:00.0000000+00:00
```

## Write versions

A document inserted without an instant is valid from the moment it is written. Every update or replace writes a new version, valid from the moment it is written, and the version before it ends there.

`InsertVersionAsync` writes a version over a range of its own, from one instant until another or with no end, in place of what the document held then. It leaves the versions before and after the range as they were. Here the coffee set, which the [first program](README.md#a-first-program) added, gets a price from the start of 2026, and a sale in June:

```csharp
using Mnemic.Client.Remote;

await using var shop = await MnemicDatabaseExtensions.OpenRemoteAsync(
    Environment.GetEnvironmentVariable("MNEMIC_URL")!,
    options => options.Collection<ProductPrice>(
        "[Shop].[Prices]",
        collection => collection.HasKey(price => price.Sku).Temporal()));

var prices = shop.GetCollection<string, ProductPrice>("[Shop].[Prices]");
var coffee = new ProductPrice { Sku = "HOM-3001", Price = 540m };
var sale = new ProductPrice { Sku = "HOM-3001", Price = 490m };

await prices.InsertVersionAsync(
    coffee,
    validFrom: new DateTimeOffset(2026, 1, 1, 0, 0, 0, TimeSpan.Zero));
await prices.InsertVersionAsync(
    sale,
    validFrom: new DateTimeOffset(2026, 6, 1, 0, 0, 0, TimeSpan.Zero),
    validTo: new DateTimeOffset(2026, 7, 1, 0, 0, 0, TimeSpan.Zero));

foreach (var version in await prices.GetAllVersionsAsync("HOM-3001"))
    Console.WriteLine($"{version.Body.Price} from {version.ValidFrom:O}");

await prices.DeleteAsync("HOM-3001");

public sealed class ProductPrice {
    public string Sku { get; set; } = "";
    public decimal Price { get; set; }
}
```

It prints:

```text
540 from 2026-01-01T00:00:00.0000000+00:00
490 from 2026-06-01T00:00:00.0000000+00:00
540 from 2026-07-01T00:00:00.0000000+00:00
```

The program then ends the coffee set's price with `DeleteAsync` ([end a document](#end-a-document)), so the prices valid now stay as the README made them, and a second run writes the same versions over the history the first one kept. `InsertAsync` takes the instant a document's first version starts at, which may lie in the past, as `validFrom`.

## Schedule a change

An update given `ValidFrom` in `MutationOptions` takes effect at that instant instead of now. The version valid then ends at it, and the new one lasts as long as that one would have. `CANCEL VERSION AT` removes a version that has not taken effect yet, by the instant it starts at, and `UPDATE PREVIOUS VALID TO NULL` gives the version before it its open end again ([CANCEL VERSION](../../MqlReference/dml.md#cancel-version)). So this program leaves the prices as it found them, and prints the same each time it runs:

```csharp
using Mnemic.Client.Remote;
using Mnemic.Client.Shared;

await using var shop = await MnemicDatabaseExtensions.OpenRemoteAsync(
    Environment.GetEnvironmentVariable("MNEMIC_URL")!,
    options => options.Collection<ProductPrice>(
        "[Shop].[Prices]",
        collection => collection.HasKey(price => price.Sku).Temporal()));

var prices = shop.GetCollection<string, ProductPrice>("[Shop].[Prices]");
var nextMonth = DateTimeOffset.UtcNow.AddMonths(1);

await prices.UpdateAsync(
    "ELE-2001",
    update => update.Set(price => price.Price, 2290m),
    new MutationOptions { ValidFrom = nextMonth });

var now = await prices.GetAsync("ELE-2001");
var then = await prices.GetAsync("ELE-2001", asOf: nextMonth.AddDays(1));
Console.WriteLine($"{now!.Body.Price} now, {then!.Body.Price} next month");

await shop.ExecuteAsync("""
    CANCEL VERSION AT @at FROM [Shop].[Prices]
    WHERE [Sku] = 'ELE-2001'
    UPDATE PREVIOUS VALID TO NULL
    """,
    new { at = then.ValidFrom });

var kept = await prices.GetAsync("ELE-2001", asOf: nextMonth.AddDays(1));
Console.WriteLine($"{kept!.Body.Price} next month once cancelled");

public sealed class ProductPrice {
    public string Sku { get; set; } = "";
    public decimal Price { get; set; }
}
```

It prints:

```text
2490 now, 2290 next month
2490 next month once cancelled
```

An instant in the past corrects what was valid from then on in the same way.

## End a document

`DeleteAsync` ends the document's current version at the moment it runs, and keeps its history: a read at an earlier instant still finds it. This program reads that instant from the server, the `ValidFrom` of the version it wrote, and reads now without an instant, so no clock but the server's decides what each read finds:

```csharp
using Mnemic.Client.Remote;

await using var shop = await MnemicDatabaseExtensions.OpenRemoteAsync(
    Environment.GetEnvironmentVariable("MNEMIC_URL")!,
    options => options.Collection<ProductPrice>(
        "[Shop].[Prices]",
        collection => collection.HasKey(price => price.Sku).Temporal()));

var prices = shop.GetCollection<string, ProductPrice>("[Shop].[Prices]");

await prices.InsertAsync(new ProductPrice { Sku = "OUT-4002", Price = 320m });
var written = await prices.GetAsync("OUT-4002");

await prices.DeleteAsync("OUT-4002");

var gone = await prices.GetAsync("OUT-4002");
var kept = await prices.GetAsync("OUT-4002", asOf: written!.ValidFrom);

Console.WriteLine($"Found now: {gone is not null}. Found before the delete: {kept?.Body.Price}");

public sealed class ProductPrice {
    public string Sku { get; set; } = "";
    public decimal Price { get; set; }
}
```

It prints:

```text
Found now: False. Found before the delete: 320
```

## See also

- [Temporal queries](../../MqlReference/temporal.md) in the MQL reference: `AS OF`, `IN BETWEEN`, scheduled versions and their bounds.
- [Meta fields](../../MqlReference/system-collections.md#meta-fields): a version's `ValidFrom` and `ValidTo`.
- [Subscriptions](subscriptions.md): the notifications a temporal collection sends.
