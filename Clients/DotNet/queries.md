# Queries

Query a collection with LINQ, which the client translates into one MQL statement, and write in MQL what LINQ does not express.

These examples run on the sample database your [README](README.md#the-examples-collections) created. A query reads each document's body through `Body`, beside `Meta`, what the database keeps with it: its revision and the instants its version is valid between.

## LINQ

`AsQueryable` returns the collection's documents as `Document<TKey, TDocument>`, so a query reaches the class's fields through `Body`. Run a query with `ToListAsync`, `FirstOrDefaultAsync`, `CountAsync`, `AnyAsync`, `SumAsync` or another `Async` method of `Mnemic.Client.Shared.Query`, or with `await foreach`:

```csharp
using Mnemic.Client.Remote;
using Mnemic.Client.Shared.Attributes;
using Mnemic.Client.Shared.Query;

await using var shop = await MnemicDatabaseExtensions.OpenRemoteAsync(
    Environment.GetEnvironmentVariable("MNEMIC_URL")!,
    options => options.Collection<Product>(
        "[Shop].[Products]",
        collection => collection.HasKey(product => product.Sku)));

var products = shop.GetCollection<string, Product>("[Shop].[Products]");

var inStock = await products.AsQueryable()
    .Where(product => product.Body.Stock > 20 && product.Body.Price < 1500m)
    .OrderByDescending(product => product.Body.Price)
    .ToListAsync();

foreach (var product in inStock)
    Console.WriteLine($"{product.Id}: {product.Body.Name}, {product.Body.Price}");

var cheapest = await products.AsQueryable()
    .OrderBy(product => product.Body.Price)
    .FirstOrDefaultAsync();

Console.WriteLine($"Cheapest: {cheapest!.Body.Name}");

var wireless = await products.AsQueryable()
    .Where(product => product.Body.Tags.Contains("wireless"))
    .CountAsync();

Console.WriteLine($"{wireless} wireless products");

public sealed class Product {
    public string Sku { get; set; } = "";
    public string Name { get; set; } = "";
    public decimal Price { get; set; }
    public int Stock { get; set; }
    public List<string> Tags { get; set; } = [];
    public Dimensions? Dimensions { get; set; }

    [MnemicVector(3)]
    public float[]? Embedding { get; set; }
}

public sealed class Dimensions {
    public int Width { get; set; }
    public int Height { get; set; }
    public int Depth { get; set; }
}
```

It prints:

```text
CMP-1101: Mechanical keyboard, 1490
CMP-1102: Ergonomic mouse, 690
Cheapest: Ceramic mug set
2 wireless products
```

The client translates a query as a whole. A method it cannot translate, or a synchronous one such as `ToList`, throws `NotSupportedException` instead of reading the collection into memory to finish the query there. A value the query captures from the program, such as a variable, is sent as a parameter.

## Reading a large result

`await foreach` reads a query's documents as the server sends them, one at a time, so a result of any size takes little memory when each document is handled before the next is read. Leaving the loop early, with `break` or an exception, cancels the rest of the query, which in a transaction function also [ends the transaction](transactions.md#run-a-transaction):

```csharp
using Mnemic.Client.Remote;
using Mnemic.Client.Shared.Attributes;
using Mnemic.Client.Shared.Query;

await using var shop = await MnemicDatabaseExtensions.OpenRemoteAsync(
    Environment.GetEnvironmentVariable("MNEMIC_URL")!,
    options => options.Collection<Product>(
        "[Shop].[Products]",
        collection => collection.HasKey(product => product.Sku)));

var products = shop.GetCollection<string, Product>("[Shop].[Products]");

await foreach (var product in products.AsQueryable().OrderBy(product => product.Body.Sku)) {
    Console.WriteLine($"{product.Id}: {product.Body.Stock} in stock");

    if (product.Body.Stock == 0)
        break;
}

public sealed class Product {
    public string Sku { get; set; } = "";
    public string Name { get; set; } = "";
    public decimal Price { get; set; }
    public int Stock { get; set; }
    public List<string> Tags { get; set; } = [];
    public Dimensions? Dimensions { get; set; }

    [MnemicVector(3)]
    public float[]? Embedding { get; set; }
}

public sealed class Dimensions {
    public int Width { get; set; }
    public int Height { get; set; }
    public int Depth { get; set; }
}
```

It prints:

```text
CMP-1101: 30 in stock
CMP-1102: 45 in stock
ELE-2001: 12 in stock
HOM-3001: 8 in stock
HOM-3002: 0 in stock
```

### Details

- The client holds at most about a megabyte of rows the loop has not read yet. While the loop is busy, the server waits for it instead of the client filling its memory.
- `ToListAsync` and the other methods that return a whole result read it all into memory.
- The database's connection answers one statement at a time. A statement sent while a loop still reads a result waits for the rest of that result, which the client then reads into memory to get there. Open a second database for work that runs beside a long read.
- The token `WithCancellation` gives the loop, as in `await foreach (var product in query.WithCancellation(token))`, cancels the query. The rows of a write that completed, such as an `UPDATE` with `RETURNING`, are still returned ([cancellation](cancellation.md)).

## Projections and groups

`Select` asks for the fields it names and nothing else, and `GroupBy` groups and aggregates on the server:

```csharp
using Mnemic.Client.Remote;
using Mnemic.Client.Shared.Query;

await using var shop = await MnemicDatabaseExtensions.OpenRemoteAsync(
    Environment.GetEnvironmentVariable("MNEMIC_URL")!,
    options => options.Collection<Customer>(
        "[Shop].[Customers]",
        collection => collection.HasKey(customer => customer.Id)));

var customers = shop.GetCollection<int, Customer>("[Shop].[Customers]");

var names = await customers.AsQueryable()
    .Where(customer => customer.Body.Email != null)
    .OrderBy(customer => customer.Body.Name)
    .Select(customer => new { customer.Body.Name, customer.Body.Email })
    .ToListAsync();

foreach (var row in names)
    Console.WriteLine($"{row.Name} <{row.Email}>");

var perCountry = await customers.AsQueryable()
    .GroupBy(customer => customer.Body.Country)
    .Select(group => new { Country = group.Key, Customers = group.Count() })
    .OrderBy(row => row.Country)
    .ToListAsync();

foreach (var row in perCountry)
    Console.WriteLine($"{row.Country}: {row.Customers} customers");

public sealed class Customer {
    public int Id { get; set; }
    public string Name { get; set; } = "";
    public string? Email { get; set; }
    public string Country { get; set; } = "";
    public DateOnly Since { get; set; }
}
```

It prints:

```text
Ada Lindqvist <ada@example.com>
Bruno Costa <bruno@example.com>
PT: 1 customers
SE: 2 customers
```

## Nested documents

A field can hold an object of fields of its own or an array of values. A property of a class of your own, or of a list, maps it ([how properties become fields](types.md#how-properties-become-fields)), and a query reads and filters it as any other field. The products carry their tags in a list and, where they are known, their dimensions in an object, which only the headphones have:

```csharp
using Mnemic.Client.Remote;
using Mnemic.Client.Shared.Attributes;
using Mnemic.Client.Shared.Query;

await using var shop = await MnemicDatabaseExtensions.OpenRemoteAsync(
    Environment.GetEnvironmentVariable("MNEMIC_URL")!,
    options => options.Collection<Product>(
        "[Shop].[Products]",
        collection => collection.HasKey(product => product.Sku)));

var products = shop.GetCollection<string, Product>("[Shop].[Products]");

var described = await products.AsQueryable()
    .OrderBy(product => product.Body.Sku)
    .Select(product => new { product.Body.Sku, product.Body.Tags, product.Body.Dimensions })
    .ToListAsync();

foreach (var item in described) {
    var tags = item.Tags.Count > 0 ? string.Join(", ", item.Tags) : "no tags";
    var size = item.Dimensions is { } box
        ? $"{box.Width} x {box.Height} x {box.Depth} mm"
        : "no dimensions";
    Console.WriteLine($"{item.Sku}: {tags}; {size}");
}

public sealed class Product {
    public string Sku { get; set; } = "";
    public string Name { get; set; } = "";
    public decimal Price { get; set; }
    public int Stock { get; set; }
    public List<string> Tags { get; set; } = [];
    public Dimensions? Dimensions { get; set; }

    [MnemicVector(3)]
    public float[]? Embedding { get; set; }
}

public sealed class Dimensions {
    public int Width { get; set; }
    public int Height { get; set; }
    public int Depth { get; set; }
}
```

It prints:

```text
CMP-1101: usb-c; no dimensions
CMP-1102: wireless, usb-c; no dimensions
ELE-2001: wireless; 180 x 200 x 80 mm
HOM-3001: no tags; no dimensions
HOM-3002: no tags; no dimensions
```

A member of an object reads the field inside it, such as `[Dimensions].[Width]`, which is `NULL` where the object is, so read it as an `int?`. `Contains` on a list tests its elements, so the filter below is `[Tags][] = 'wireless'`, a product any of whose tags is `wireless` ([array queries](../../MqlReference/arrays.md)):

```csharp
using Mnemic.Client.Remote;
using Mnemic.Client.Shared.Attributes;
using Mnemic.Client.Shared.Query;

await using var shop = await MnemicDatabaseExtensions.OpenRemoteAsync(
    Environment.GetEnvironmentVariable("MNEMIC_URL")!,
    options => options.Collection<Product>(
        "[Shop].[Products]",
        collection => collection.HasKey(product => product.Sku)));

var wireless = await shop.GetCollection<string, Product>("[Shop].[Products]").AsQueryable()
    .Where(product => product.Body.Tags.Contains("wireless"))
    .OrderBy(product => product.Body.Sku)
    .Select(product => new { product.Body.Sku, Width = (int?)product.Body.Dimensions!.Width })
    .ToListAsync();

foreach (var item in wireless)
    Console.WriteLine($"{item.Sku}: {item.Width?.ToString() ?? "no width"}");

public sealed class Product {
    public string Sku { get; set; } = "";
    public string Name { get; set; } = "";
    public decimal Price { get; set; }
    public int Stock { get; set; }
    public List<string> Tags { get; set; } = [];
    public Dimensions? Dimensions { get; set; }

    [MnemicVector(3)]
    public float[]? Embedding { get; set; }
}

public sealed class Dimensions {
    public int Width { get; set; }
    public int Height { get; set; }
    public int Depth { get; set; }
}
```

It prints:

```text
CMP-1102: no width
ELE-2001: 180
```

An update edits an array in its document, element by element in the order its edits are written, without sending the whole array back. Here it appends `ergonomic` to the mouse's tags and deletes `usb-c`, then puts the tags back as the sample has them ([updating fields](documents.md#updating-fields)):

```csharp
using Mnemic.Client.Remote;
using Mnemic.Client.Shared.Attributes;

await using var shop = await MnemicDatabaseExtensions.OpenRemoteAsync(
    Environment.GetEnvironmentVariable("MNEMIC_URL")!,
    options => options.Collection<Product>(
        "[Shop].[Products]",
        collection => collection.HasKey(product => product.Sku)));

var products = shop.GetCollection<string, Product>("[Shop].[Products]");

await products.UpdateAsync("CMP-1102", update => update
    .Array(product => product.Tags, tags => tags
        .Append("ergonomic")
        .DeleteWhere(tag => tag == "usb-c")));
Console.WriteLine(string.Join(", ", (await products.GetAsync("CMP-1102"))!.Body.Tags));

await products.UpdateAsync("CMP-1102", update => update
    .Array(product => product.Tags, tags => tags
        .DeleteWhere(tag => tag == "ergonomic")
        .Append("usb-c")));
Console.WriteLine(string.Join(", ", (await products.GetAsync("CMP-1102"))!.Body.Tags));

public sealed class Product {
    public string Sku { get; set; } = "";
    public string Name { get; set; } = "";
    public decimal Price { get; set; }
    public int Stock { get; set; }
    public List<string> Tags { get; set; } = [];
    public Dimensions? Dimensions { get; set; }

    [MnemicVector(3)]
    public float[]? Embedding { get; set; }
}

public sealed class Dimensions {
    public int Width { get; set; }
    public int Height { get; set; }
    public int Depth { get; set; }
}
```

It prints:

```text
wireless, ergonomic
wireless, usb-c
```

[Reading and writing](documents.md#updating-fields) shows the other edits of an array and of the objects it holds.

## Joins

`Join` joins the documents of two collections on a key, and runs on the server as one `JOIN`. `GroupJoin` followed by `SelectMany` over `DefaultIfEmpty` keeps the documents that match nothing, as a `LEFT JOIN` does:

```csharp
using Mnemic.Client.Remote;
using Mnemic.Client.Shared.Attributes;
using Mnemic.Client.Shared.Query;

await using var shop = await MnemicDatabaseExtensions.OpenRemoteAsync(
    Environment.GetEnvironmentVariable("MNEMIC_URL")!,
    options => {
        options.Collection<Product>("[Shop].[Products]", products => products.HasKey(p => p.Sku));
        options.Collection<Line>("[Shop].[Lines]", lines => lines.HasKey(line => line.Id));
    });

var products = shop.GetCollection<string, Product>("[Shop].[Products]").AsQueryable();
var lines = shop.GetCollection<Guid, Line>("[Shop].[Lines]").AsQueryable();
var first = Guid.Parse("10000000-0000-4000-8000-000000000001");

var ordered = await lines
    .Where(line => line.Body.OrderId == first)
    .Join(products, line => line.Body.Sku, product => product.Body.Sku,
        (line, product) => new { product.Body.Name, line.Body.Quantity })
    .OrderBy(row => row.Name)
    .ToListAsync();

foreach (var row in ordered)
    Console.WriteLine($"{row.Quantity} x {row.Name}");

var everyProduct = await products
    .GroupJoin(lines, product => product.Body.Sku, line => line.Body.Sku,
        (product, matches) => new { product, matches })
    .SelectMany(pair => pair.matches.DefaultIfEmpty(),
        (pair, line) => new { pair.product.Body.Sku, Line = (Guid?)line!.Body.Id })
    .ToListAsync();

Console.WriteLine($"{everyProduct.Count(row => row.Line is null)} products on no order line");

public sealed class Line {
    public Guid Id { get; set; }

    [MnemicReferences("[Shop].[Orders]")]
    public Guid OrderId { get; set; }

    [MnemicReferences("[Shop].[Products]")]
    public string Sku { get; set; } = "";

    public int Quantity { get; set; }
    public decimal UnitPrice { get; set; }
}

public sealed class Product {
    public string Sku { get; set; } = "";
    public string Name { get; set; } = "";
    public decimal Price { get; set; }
    public int Stock { get; set; }
    public List<string> Tags { get; set; } = [];
    public Dimensions? Dimensions { get; set; }

    [MnemicVector(3)]
    public float[]? Embedding { get; set; }
}

public sealed class Dimensions {
    public int Width { get; set; }
    public int Height { get; set; }
    public int Depth { get; set; }
}
```

It prints:

```text
1 x Aurora headphones
2 x Ergonomic mouse
2 products on no order line
```

A join written in query syntax, `from line in … join product in … on … equals …`, is the same `Join`. The operators after a join, `Where`, `OrderBy`, `GroupBy`, `Take` and the aggregates, read the joined rows on the server too.

## Paging

`QueryPageAsync` reads one page of a collection with the number of documents in all of it, and a query pages with `Skip` and `Take`:

```csharp
using Mnemic.Client.Remote;
using Mnemic.Client.Shared.Attributes;
using Mnemic.Client.Shared.Query;

await using var shop = await MnemicDatabaseExtensions.OpenRemoteAsync(
    Environment.GetEnvironmentVariable("MNEMIC_URL")!,
    options => options.Collection<Product>(
        "[Shop].[Products]",
        collection => collection.HasKey(product => product.Sku)));

var products = shop.GetCollection<string, Product>("[Shop].[Products]");

var page = await products.QueryPageAsync(skip: 0, take: 2);

Console.WriteLine($"{page.Items.Count} of {page.TotalCount}");

var second = await products.AsQueryable()
    .OrderBy(product => product.Body.Sku)
    .Skip(2)
    .Take(2)
    .ToListAsync();

Console.WriteLine(string.Join(", ", second.Select(product => product.Id)));

public sealed class Product {
    public string Sku { get; set; } = "";
    public string Name { get; set; } = "";
    public decimal Price { get; set; }
    public int Stock { get; set; }
    public List<string> Tags { get; set; } = [];
    public Dimensions? Dimensions { get; set; }

    [MnemicVector(3)]
    public float[]? Embedding { get; set; }
}

public sealed class Dimensions {
    public int Width { get; set; }
    public int Height { get; set; }
    public int Depth { get; set; }
}
```

It prints:

```text
2 of 5
ELE-2001, HOM-3001
```

## References

A property marked `[MnemicResolve]` names the field that holds the key of a document in another registered collection, and `Include` fills it in. The client reads the referenced documents in batches after the query, one statement for many keys:

```csharp
using Mnemic.Client.Remote;
using Mnemic.Client.Shared.Attributes;
using Mnemic.Client.Shared.Query;

await using var shop = await MnemicDatabaseExtensions.OpenRemoteAsync(
    Environment.GetEnvironmentVariable("MNEMIC_URL")!,
    options => {
        options.Collection<Product>("[Shop].[Products]", products => products.HasKey(p => p.Sku));
        options.Collection<Review>("[Shop].[Reviews]", reviews => reviews.HasKey(r => r.Id));
    });

var reviews = await shop.GetCollection<Guid, Review>("[Shop].[Reviews]").AsQueryable()
    .OrderByDescending(review => review.Body.Stars)
    .Include(review => review.Product)
    .ToListAsync();

foreach (var review in reviews)
    Console.WriteLine($"{review.Body.Stars} stars for {review.Body.Product?.Name}");

public sealed class Review {
    public Guid Id { get; set; }

    [MnemicReferences("[Shop].[Products]")]
    public string Sku { get; set; } = "";

    public int Stars { get; set; }
    public string? Text { get; set; }

    [MnemicResolve(nameof(Sku))]
    public Product? Product { get; set; }
}

public sealed class Product {
    public string Sku { get; set; } = "";
    public string Name { get; set; } = "";
    public decimal Price { get; set; }
    public int Stock { get; set; }
    public List<string> Tags { get; set; } = [];
    public Dimensions? Dimensions { get; set; }

    [MnemicVector(3)]
    public float[]? Embedding { get; set; }
}

public sealed class Dimensions {
    public int Width { get; set; }
    public int Height { get; set; }
    public int Depth { get; set; }
}
```

It prints:

```text
5 stars for Aurora headphones
4 stars for Ergonomic mouse
3 stars for Mechanical keyboard
```

`ThenInclude` follows a reference of the referenced document in turn.

## Subtypes

In a collection of [subtypes](types.md#subtypes), `OfType` asks for the documents of one class:

```csharp
using Mnemic.Client.Remote;
using Mnemic.Client.Shared;
using Mnemic.Client.Shared.Attributes;
using Mnemic.Client.Shared.Query;

await using var shop = await MnemicDatabaseExtensions.OpenRemoteAsync(
    Environment.GetEnvironmentVariable("MNEMIC_URL")!,
    options => options.Collection<Payment>(
        "[Shop].[Payments]",
        collection => collection
            .HasKey(payment => payment.Id)
            .SubType<CardPayment>("card")
            .SubType<InvoicePayment>("invoice")));

var invoices = await shop.GetCollection<Guid, Payment>("[Shop].[Payments]").AsQueryable()
    .OfType<Document<Guid, InvoicePayment>>()
    .Where(payment => payment.Body.DueDays > 14)
    .ToListAsync();

foreach (var invoice in invoices)
    Console.WriteLine($"{invoice.Body.Amount} due in {invoice.Body.DueDays} days");

public abstract class Payment {
    public Guid Id { get; set; }

    [MnemicReferences("[Shop].[Orders]")]
    public Guid OrderId { get; set; }

    public decimal Amount { get; set; }
}

public sealed class CardPayment : Payment {
    public string Last4 { get; set; } = "";
}

public sealed class InvoicePayment : Payment {
    public int DueDays { get; set; }
}
```

It prints:

```text
1490 due in 30 days
```

## Vector search

`NearestBy` orders documents by their distance from a vector and takes the nearest. It compares every document exactly, or, with `approximate: true`, uses a vector index on the field ([vector search](../../MqlReference/vectors.md)). The distance is the cosine distance unless `metric` names another, `MnemicVectorMetric.L2` or `MnemicVectorMetric.Dot`:

```csharp
using Mnemic.Client.Remote;
using Mnemic.Client.Shared.Attributes;
using Mnemic.Client.Shared.Query;

await using var shop = await MnemicDatabaseExtensions.OpenRemoteAsync(
    Environment.GetEnvironmentVariable("MNEMIC_URL")!,
    options => options.Collection<Product>(
        "[Shop].[Products]",
        collection => collection.HasKey(product => product.Sku)));

var products = shop.GetCollection<string, Product>("[Shop].[Products]");

var similar = await products.AsQueryable()
    .NearestBy(product => product.Body.Embedding!, [0.85f, 0.15f, 0.05f], k: 2)
    .ToListAsync();

Console.WriteLine($"Nearest by cosine: {string.Join(", ", similar.Select(p => p.Body.Name))}");

var closest = await products.AsQueryable()
    .NearestBy(product => product.Body.Embedding!, [0.15f, 0.85f, 0.25f], k: 1,
        metric: MnemicVectorMetric.L2)
    .ToListAsync();

Console.WriteLine($"Nearest by L2: {closest[0].Body.Name}");

public sealed class Product {
    public string Sku { get; set; } = "";
    public string Name { get; set; } = "";
    public decimal Price { get; set; }
    public int Stock { get; set; }
    public List<string> Tags { get; set; } = [];
    public Dimensions? Dimensions { get; set; }

    [MnemicVector(3)]
    public float[]? Embedding { get; set; }
}

public sealed class Dimensions {
    public int Width { get; set; }
    public int Height { get; set; }
    public int Depth { get; set; }
}
```

It prints:

```text
Nearest by cosine: Aurora headphones, Ergonomic mouse
Nearest by L2: Mechanical keyboard
```

The query vector travels as a parameter, as every vector a query names does, so a vector as wide as the widest field, 32,768 components, is searched for like any other. An approximate search uses an index built for its metric. `VectorFunctions` holds the distance functions for use in a query's other clauses.

## Queries in MQL

`QueryAsync<T>` runs a query written in MQL and reads each row into a `T`, whose properties must be the row's columns ([rows into a class](types.md#rows-into-a-class)). Values travel as parameters, named in the statement with `@` and given as the properties of an object:

```csharp
using Mnemic.Client.Remote;

await using var shop = await MnemicDatabaseExtensions.OpenRemoteAsync(
    Environment.GetEnvironmentVariable("MNEMIC_URL")!,
    options => { });

var totals = await shop.QueryAsync<ProductTotal>("""
    FROM [Shop].[Lines] [l]
    JOIN [Shop].[Products] [p] ON [p].[Sku] = [l].[Sku]
    WHERE [l].[UnitPrice] >= @minimum
    GROUP BY [p].[Name]
    ORDER BY [Revenue] DESC
    SELECT [p].[Name] AS [Product], SUM([l].[Quantity]) AS [Units],
      SUM([l].[Quantity] * [l].[UnitPrice]) AS [Revenue]
    """,
    new { minimum = 1000m });

foreach (var total in totals)
    Console.WriteLine($"{total.Product}: {total.Units} units, {total.Revenue}");

public sealed class ProductTotal {
    public string Product { get; set; } = "";
    public long Units { get; set; }
    public decimal Revenue { get; set; }
}
```

It prints:

```text
Aurora headphones: 2 units, 4980
Mechanical keyboard: 2 units, 2980
```

`QueryPageAsync<T>` on the database reads one page of such a query with the number of rows in all of it, and `ExecuteAsync` runs statements that change data or schema. Parameters keep values out of the statement's text, so a value can never change what the statement means. Statements that differ only in their values share one plan on the server. The [MQL reference](../../MqlReference/README.md) describes the language, and [parameters](../../MqlReference/parameters.md) the values a parameter takes.

## Request options

Beside a statement, a request can ask for the number of rows the whole result holds, a page of the rows and their read sources ([request options](../../MqlReference/connecting.md#request-options)). None of them changes what the statement computes, and the statement is sent as written.

`QueryPageAsync<T>` asks for a page and the count. The client `GetClientAsync` returns takes all three as `MqlRequestOptions` on `ExecuteMqlAsync`, which returns the result as the server sends it, its rows in their binary form ([rows](../../Protocol/rows.md)):

```csharp
using Mnemic.Abstractions;
using Mnemic.Client.Remote;

await using var shop = await MnemicDatabaseExtensions.OpenRemoteAsync(
    Environment.GetEnvironmentVariable("MNEMIC_URL")!,
    options => { });

var client = await shop.GetClientAsync();

var firstTwo = await client.ExecuteMqlAsync(
    """
    FROM [Shop].[Products]
    ORDER BY [Sku]
    SELECT [Sku], [Price]
    """,
    options: new MqlRequestOptions { IncludeTotalCount = true, Page = new MqlResultPage(0, 2) });

var rows = firstTwo.Rows?.Count ?? 0;
if (firstTwo.RowsAsync is { } streamed)
    await foreach (var _ in streamed)
        rows++;

Console.WriteLine($"{rows} of {firstTwo.TotalCount} products");
```

It prints:

```text
2 of 5 products
```

A page's offset and its limit take the values `SKIP` and `LIMIT` take. A page or read sources around a statement that reads no rows are refused with [`FEATURE_NOT_SUPPORTED`](../../MqlReference/errors.md#feature_not_supported). The typed queries and LINQ never ask for read sources.

## Read sources

`ReadSources = true` asks a statement that reads rows to report, once for its whole result, which read each of its columns came from ([read sources](../../MqlReference/read-sources.md)). The answer lands in the result's `ReadSources`, a `ResultReadSources` (`Mnemic.Abstractions.Results`), before the first row:

```csharp
using Mnemic.Abstractions;
using Mnemic.Client.Remote;

await using var shop = await MnemicDatabaseExtensions.OpenRemoteAsync(
    Environment.GetEnvironmentVariable("MNEMIC_URL")!,
    options => { });

var client = await shop.GetClientAsync();

var sourced = await client.ExecuteMqlAsync("""
    FROM [Shop].[Lines] [l]
    JOIN [Shop].[Products] [p] ON [p].[Sku] = [l].[Sku]
    SELECT [p].[Name] AS [Product], [l].[Quantity] * [l].[UnitPrice] AS [Total]
    """,
    options: new MqlRequestOptions { ReadSources = true });

foreach (var read in sourced.ReadSources!.Reads)
    Console.WriteLine($"{read.Mode} read of collection {read.CollectionId}");

foreach (var column in sourced.ReadSources.Columns) {
    var reads = string.Join(", ", column.Reads);
    Console.WriteLine($"Column {string.Join('.', column.Path)}: {column.Kind} of read {reads}");
}

if (sourced.RowsAsync is { } sourcedRows)
    await foreach (var _ in sourcedRows) { }
```

It prints:

```text
Current read of collection 5
Current read of collection 8
Column 0: Row of read 0
Column 1: Computed of read 0, 1
```

Here read 0 is the products, collection 5, and read 1 the lines, collection 8. The product's name passes unchanged from the products, and the total is computed from both.

`Reads` lists each read: how it chose its versions, current, at one instant, over a range or once per row, as its `Mode`, a `ResultReadMode`. A read `AS OF` an instant has `At`, and a range has `From` and `To`. `CollectionId` is the collection's identity in `[Mnemic].[Collections]`, and `ValidFrom` and `ValidTo` are the places in a row that hold the version's bounds.

`Columns` gives each place in the rows, by its `Path`, the positions of the fields that lead to it, the reads its values came from. Its `Kind` is `Row` when each value passed unchanged from one row of the read, and `Computed` when it was computed from them. `Find` looks a place up by its path.

## Statement answers

A server's plugins can set values on the answer to a statement, such as a position a later read can wait for. The remote client raises `StatementAnswered` with each answer, the values among them:

```csharp
using Mnemic.Abstractions.Errors;
using Mnemic.Client.Remote;

await using var shop = await MnemicDatabaseExtensions.OpenRemoteAsync(
    Environment.GetEnvironmentVariable("MNEMIC_URL")!,
    options => { });

var remote = (RemoteClient)await shop.GetClientAsync();
remote.StatementAnswered += answered => {
    var outcome = answered.Succeeded ? "succeeded" : "failed";
    Console.WriteLine($"{answered.Statement.Mql}: {outcome}, {answered.Annotations.Count} values");
};

var products = await remote.ExecuteMqlAsync("FROM [Shop].[Products]");
if (products.RowsAsync is { } rows)
    await foreach (var _ in rows) { }

try {
    await remote.ExecuteMqlAsync("FROM [Shop].[Missing]");
} catch (MqlException missing) {
    Console.WriteLine(missing.Code);
}
```

It prints:

```text
FROM [Shop].[Products]: succeeded, 0 values
FROM [Shop].[Missing]: failed, 0 values
COLLECTION_NOT_FOUND
```

The sample server runs no plugin that sets values, so each answer carries none. `Annotations` maps each value's name, a plugin's namespace, a dot and a name, such as `sample.position`, to a `long`, a `bool` or a `string`.

### Details

- `StatementAnswered` is raised once for every statement `StatementSending` reports, the transactions', batches' and subscriptions' own among them, with the same `RemoteStatement`. A statement whose connection ended before its answer raises nothing.
- It is raised before the caller sees the answer end: before the call returns, or before the reading of the rows it streams ends. `Succeeded` is false for an error the server answered.
- It is raised on the thread that reads the connection, so a handler returns quickly and never waits on the client. A handler that throws is ignored, and the answer goes on to its caller.
- The client asks for the values when it connects ([features](../../Protocol/connection.md#features)). A server that sets none, or that predates them, answers with none, and `Annotations` is empty.

## See also

- [Queries](../../MqlReference/queries.md) in the MQL reference: `FROM`, `WHERE`, `SELECT`, `GROUP BY` and the rest of a read.
- [Joins and APPLY](../../MqlReference/joins.md), [array queries](../../MqlReference/arrays.md) and [vector search](../../MqlReference/vectors.md) in the MQL reference.
- [Your own types](types.md): the classes a query reads into.
- [Reading and writing](documents.md): a document by its key, and the writes.
- [StatementAnnotations](../../Protocol/requests.md#statementannotations) in the protocol: the frame that carries the values, and [statement answers](../conventions.md#statement-answers), the rule every client follows.
