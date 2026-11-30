# Your own types

Read rows into classes of your own, and register a class to read and write a collection's documents as its instances.

These examples run on the sample database your [README](README.md#the-examples-collections) created.

## Rows into a class

`QueryAsync<T>` reads each row of a query into a `T`, matching each column to the property of its name. A `SELECT` names the columns, so the class holds those and no others:

```csharp
using Mnemic.Client.Remote;

await using var shop = await MnemicDatabaseExtensions.OpenRemoteAsync(
    Environment.GetEnvironmentVariable("MNEMIC_URL")!,
    options => { });

var affordable = await shop.QueryAsync<ProductPrice>("""
    FROM [Shop].[Products]
    WHERE [Price] < @limit
    ORDER BY [Price]
    SELECT [Sku], [Name], [Price]
    """,
    new { limit = 1000m });

foreach (var product in affordable)
    Console.WriteLine($"{product.Sku}: {product.Name}, {product.Price}");

public sealed class ProductPrice {
    public string Sku { get; set; } = "";
    public string Name { get; set; } = "";
    public decimal Price { get; set; }
}
```

It prints:

```text
HOM-3002: Ceramic mug set, 290
HOM-3001: Pour-over coffee set, 540
CMP-1102: Ergonomic mouse, 690
```

Such a class needs no registration, so the row of a join, a group or a computed column reads into one. [Values](values.md) gives the .NET type each MQL type is read as.

## A row of another shape

A class is held to each row's shape. A query without a `SELECT` returns every field of the collection and then `Meta`, what the database keeps of the document's version ([Meta fields](../../MqlReference/system-collections.md#meta-fields)). This program reads such a row into the class above, which refuses it, and then into a class of every column:

```csharp
using Mnemic.Abstractions.Schema;
using Mnemic.Client.Remote;
using Mnemic.Client.Shared;

await using var shop = await MnemicDatabaseExtensions.OpenRemoteAsync(
    Environment.GetEnvironmentVariable("MNEMIC_URL")!,
    options => { });

const string mouse = """
    FROM [Shop].[Products]
    WHERE [Sku] = 'CMP-1102'
    """;

try {
    await shop.QueryAsync<ProductPrice>(mouse);
} catch (SchemaMismatchException mismatch) {
    Console.WriteLine(mismatch.Message);
}

var row = (await shop.QueryAsync<ProductRow>(mouse)).Single();
Console.WriteLine($"{row.Name}, revision {row.Meta.Revision}");

public sealed class ProductPrice {
    public string Sku { get; set; } = "";
    public string Name { get; set; } = "";
    public decimal Price { get; set; }
}

public sealed class ProductRow {
    public string Sku { get; set; } = "";
    public string Name { get; set; } = "";
    public decimal Price { get; set; }
    public int Stock { get; set; }
    public List<string> Tags { get; set; } = [];
    public Dimensions? Dimensions { get; set; }
    public float[]? Embedding { get; set; }
    public RowMeta Meta { get; set; } = new();
}

public sealed class Dimensions {
    public int Width { get; set; }
    public int Height { get; set; }
    public int Depth { get; set; }
}
```

It prints:

```text
The column 'Stock' has no property in ProductPrice.
Ergonomic mouse, revision <n>
```

A row that differs from the class fails with `SchemaMismatchException` at the first place it differs, which the message names ([decoding rows into models](../conventions.md#decoding-rows-into-models)). The checks run in this order:

1. A column, in the row's order, that no property takes.
2. A property, in the class's order, that no column fills, as `No column fills ProductPrice.Price: the row has no column 'Price'.` reports.
3. An `OBJECT` column's fields, by the same rules, for a property whose type is a class.

There are two fixes:

- Name the columns the class has in a `SELECT`, as the [first example](#rows-into-a-class) does.
- Give the class a property for every column, including `Meta`, which `RowMeta` reads, as `ProductRow` does.

A column takes the property of exactly its name, or else the one of its name without regard to case, as MQL compares names. So the column `sku` fills the property `Sku`. A column whose name no C# property can carry, such as `[Unit price]` with its space, fills no property, so name it in the `SELECT` with an alias a property can carry: `[Unit price] AS [UnitPrice]`. A class with two properties of one name by that comparison, such as `Sku` and `SKU`, reads no row. A record reads its row through its constructor, whose parameters are its properties.

## A collection's documents

To read and write a collection's documents, register a class that describes them whole, with `options.Collection<T>`, which names the collection and its key. A read then returns each document as a `Document<TKey, TDocument>`: the body as an instance of the class, beside `Meta`, what the database keeps with it:

```csharp
using Mnemic.Client.Remote;
using Mnemic.Client.Shared.Attributes;

await using var shop = await MnemicDatabaseExtensions.OpenRemoteAsync(
    Environment.GetEnvironmentVariable("MNEMIC_URL")!,
    options => options.Collection<Product>(
        "[Shop].[Products]",
        collection => collection.HasKey(product => product.Sku)));

var products = shop.GetCollection<string, Product>("[Shop].[Products]");
var headphones = await products.GetAsync("ELE-2001");

Console.WriteLine($"{headphones!.Body.Name}, revision {headphones.Revision}");
Console.WriteLine($"Valid from {headphones.ValidFrom:O}");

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
Aurora headphones, revision 1
Valid from <instant>
```

`Id` is the document's key, `Revision` counts its writes, `CreatedAt` is when its version was written, and `ValidFrom` and `ValidTo` are the instants its version is valid between ([Meta fields](../../MqlReference/system-collections.md#meta-fields)).

## When a class does not describe the collection

Opening the database checks each registered class against its collection. A class that leaves out a field, or states one otherwise, stops the open:

```csharp
using Mnemic.Abstractions.Schema;
using Mnemic.Client.Remote;

try {
    await using var shop = await MnemicDatabaseExtensions.OpenRemoteAsync(
        Environment.GetEnvironmentVariable("MNEMIC_URL")!,
        options => options.Collection<ProductPrice>(
            "[Shop].[Products]",
            collection => collection.HasKey(product => product.Sku)));
} catch (SchemaMismatchException mismatch) {
    Console.WriteLine($"The open failed with {mismatch.GetType().Name}");
}

public sealed class ProductPrice {
    public string Sku { get; set; } = "";
    public string Name { get; set; } = "";
    public decimal Price { get; set; }
}
```

It prints:

```text
The open failed with SchemaMismatchException
```

Its message reads `Collection '[Shop].[Products]' already exists with a schema that is incompatible with the typed registration.` Fix it in one of two ways:

- Describe the whole collection in the class, every field in the order the collection holds them, as `Product` does above.
- Read only the columns you need, with a `SELECT`, into a class of them, as the [first example](#rows-into-a-class) does.

## How properties become fields

Every public property with both a getter and a setter is a field of the collection, in the order the class declares them, under the property's name:

| .NET type | Field type |
|---|---|
| `string` | `STRING` |
| `bool` | `BOOL` |
| `sbyte`, `short`, `int`, `long` | `INT8`, `INT16`, `INT32`, `INT64` |
| `byte`, `ushort`, `uint` | `INT16`, `INT32`, `INT64`, the next wider signed integer |
| `ulong` | `DECIMAL` |
| `float`, `double` | `FLOAT32`, `FLOAT64` |
| `decimal` | `DECIMAL` |
| `Guid` | `GUID` |
| `DateTimeOffset`, `DateTime` | `DATETIME` |
| `DateOnly`, `TimeOnly` | `DATEONLY`, `TIMEONLY` |
| `byte[]` | `BYTES` |
| an enum | the integer field that holds every value of its underlying type |
| a class | `OBJECT`, whose fields are the class's properties |
| `T[]`, `List<T>`, `IList<T>`, `IReadOnlyList<T>`, `ICollection<T>`, `IEnumerable<T>` | `ARRAY` of `T` |
| `float[]` marked `[MnemicVector(n)]` | `VECTOR(n)` |

A field is `NULLABLE` when its property may hold null, and `NOT NULL` when it may not:

- A value type may hold null only as a nullable value type, such as `int?`.
- A `string`, a `byte[]`, a class, an array or a list may hold null when its nullable annotation lets it, as `string?` does. In a nullable context, `string` may not.
- The key never holds null.

A property of a type the table does not name stops the open with an `InvalidOperationException` that names it. A property marked `[MnemicResolve]` holds a document another collection refers to and is not stored ([references](queries.md#references)). [Field types](../../MqlReference/ddl.md#field-types) describes each type.

## Registering a class

`GetCollection<TKey, T>` takes the type of the key and the class, and every operation on the collection that names a document takes its key. Here the customers and their orders are registered, and a LINQ query reads a customer's orders:

```csharp
using Mnemic.Client.Remote;
using Mnemic.Client.Shared.Attributes;
using Mnemic.Client.Shared.Query;

await using var shop = await MnemicDatabaseExtensions.OpenRemoteAsync(
    Environment.GetEnvironmentVariable("MNEMIC_URL")!,
    options => {
        options.Collection<Customer>("[Shop].[Customers]", people => people.HasKey(c => c.Id));
        options.Collection<Order>("[Shop].[Orders]", orders => orders.HasKey(o => o.Id));
    });

var ada = await shop.GetCollection<int, Customer>("[Shop].[Customers]").GetAsync(1);
var orders = await shop.GetCollection<Guid, Order>("[Shop].[Orders]").AsQueryable()
    .Where(order => order.Body.CustomerId == 1)
    .OrderBy(order => order.Body.PlacedAt)
    .ToListAsync();

Console.WriteLine($"{ada!.Body.Name}, a customer since {ada.Body.Since:O}");
foreach (var order in orders)
    Console.WriteLine($"{order.Body.PlacedAt:O}: {order.Body.Status}");

public sealed class Customer {
    public int Id { get; set; }
    public string Name { get; set; } = "";
    public string? Email { get; set; }
    public string Country { get; set; } = "";
    public DateOnly Since { get; set; }
}

public sealed class Order {
    public Guid Id { get; set; }

    [MnemicReferences("[Shop].[Customers]")]
    public int CustomerId { get; set; }

    public OrderStatus Status { get; set; }
    public DateTimeOffset PlacedAt { get; set; }
    public DateOnly? DeliverOn { get; set; }
}

public enum OrderStatus {
    Placed = 1,
    Paid = 2,
    Shipped = 3,
    Delivered = 4,
    Cancelled = 5,
}
```

It prints:

```text
Ada Lindqvist, a customer since 2024-03-14
2026-03-02T09:15:00.0000000+00:00: Delivered
2026-03-18T08:05:00.0000000+00:00: Paid
```

## Keys

`HasKey` names the property that is the collection's primary key: an `sbyte`, `short`, `int`, `long`, `Guid`, `string` or `byte[]`. A document's key is the value of that property, so you choose it when you insert, as with a new order's `Guid.CreateVersion7()`.

`AutoIncrement` on an `int` or `long` key lets a collection number its documents instead. Each inserted document then gets the next number, and the `Document` that `InsertAsync` returns holds it as its `Id`.

## Enums

A CLR enum maps a field by the number its member holds, as `OrderStatus` maps the orders' `[Status]` above. The field may be an MQL enum, as `[Shop].[OrderStatus]` is, or an integer field of the enum's underlying type. A statement compares and writes the number, and the server refuses a number the MQL enum does not list ([enums](../../MqlReference/enums.md)).

## References

A field that holds the key of a document of another collection declares the reference, as `REFERENCES` declares it in MQL ([field modifiers](../../MqlReference/ddl.md#field-modifiers)). `[MnemicReferences]` on the property names the collection it refers to. The server then refuses a document whose field names no document of that collection:

```csharp
using Mnemic.Abstractions.Errors;
using Mnemic.Client.Remote;
using Mnemic.Client.Shared.Attributes;

await using var shop = await MnemicDatabaseExtensions.OpenRemoteAsync(
    Environment.GetEnvironmentVariable("MNEMIC_URL")!,
    options => options.Collection<Review>(
        "[Shop].[Reviews]",
        collection => collection.HasKey(review => review.Id)));

var reviews = shop.GetCollection<Guid, Review>("[Shop].[Reviews]");

try {
    var review = new Review { Id = Guid.CreateVersion7(), Sku = "NOP-0000", Stars = 5 };
    await reviews.InsertAsync(review);
} catch (MqlException refused) {
    Console.WriteLine($"Refused: {refused.Code}");
}

public sealed class Review {
    public Guid Id { get; set; }

    [MnemicReferences("[Shop].[Products]")]
    public string Sku { get; set; } = "";

    public int Stars { get; set; }
    public string? Text { get; set; }
}
```

It prints:

```text
Refused: FK_VIOLATION
```

### Details

- `OnRemove` on the attribute says what becomes of the document when the one it refers to is removed: `Restrict`, `Cascade` or `SetNull`. Without it, the removal is refused as under `Restrict`.
- An open matches the class only to a collection that declares the same action. A collection created with `ON REMOVE RESTRICT` declares an action, so a class without `OnRemove` does not match it, and one with `OnRemove = RemoveAction.Restrict` does.
- The property holds a key of the collection it refers to, an array or list of them, or a `PinnedRef<TKey>`. A `PinnedRef<TKey>` is a key and the revision of the document it pins, which declares a pinned reference to a temporal collection ([pinned references](../../MqlReference/ddl.md#pinned-references-pinned-references)).
- A `PinnedRef<TKey>` that declares no reference is a field stored pinned that references nothing, as `PINNED` alone declares it.
- The attribute may sit on a property of a nested class, and `MatchFull` makes a reference inside an array of objects all or nothing.
- `collection.References(part => part.SupplierCode, "[Inventory].[Suppliers]", RemoveAction.Cascade)` in the registration declares the same for a property of the class itself, in place of an attribute on it.
- An open that creates a collection declares its references with it ([reading and writing](documents.md#a-collection-of-your-own)).

## Computed fields

A property marked `[MnemicComputed]` holds a value the database computes from the document's other fields with an MQL expression, and the client never writes it. The sample's collections have no computed field, so [reading and writing](documents.md#computed-fields) shows one on a collection of its own.

## Subtypes

A collection can hold documents of several classes that derive from one base, told apart by a discriminator the database keeps with each document. The payments are cards and invoices:

```csharp
using Mnemic.Client.Remote;
using Mnemic.Client.Shared.Attributes;

await using var shop = await MnemicDatabaseExtensions.OpenRemoteAsync(
    Environment.GetEnvironmentVariable("MNEMIC_URL")!,
    options => options.Collection<Payment>(
        "[Shop].[Payments]",
        collection => collection
            .HasKey(payment => payment.Id)
            .SubType<CardPayment>("card")
            .SubType<InvoicePayment>("invoice")));

var payments = shop.GetCollection<Guid, Payment>("[Shop].[Payments]");
var invoice = await payments.GetAsync(Guid.Parse("30000000-0000-4000-8000-000000000002"));

if (invoice?.Body is InvoicePayment { DueDays: var days })
    Console.WriteLine($"Due in {days} days");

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
Due in 30 days
```

A document is read back as the class its discriminator names, and a query can ask for one subtype ([subtypes in queries](queries.md#subtypes)). [Subtypes](../../MqlReference/polymorphism.md) in the MQL reference describes how the collection keeps them. `PolymorphicField` maps a field whose objects are of several classes in the same way.

## New and existing collections

Opening a database checks every class it registers against the database:

- A collection that does not exist is created, in a migration the open runs. The user who opens it needs a role that may change the schema, such as `Admin` ([a collection of your own](documents.md#a-collection-of-your-own)).
- A collection that exists must have the fields the class describes, in the same order and of the same types, with the same nullability and [references](#references). It must also have the same settings, such as whether it is temporal. A collection that does not match stops the open with `SchemaMismatchException`, and nothing changes.
- A migration may give a field what a class does not state: a `DEFAULT`, `SEQUENTIAL` on a `GUID` key, and an enum type. The open leaves each to the collection, which applies it to every write. A subtype collection's discriminator may stand anywhere among the fields.

Registering a class never changes a collection that exists. A schema change is a [migration](../../MqlReference/migrations.md) in MQL, which `ExecuteAsync` runs, and the class that matches it goes out with it.

Each migration moves the database to its next schema level. An application built for one level sets `options.SchemaLevel` to it, and an open at another level then throws `SchemaMismatchException`. `SchemaLevelCheckMode.Minimum` accepts that level or a later one:

```csharp
using Mnemic.Client.Remote;
using Mnemic.Client.Shared.Configuration;

await using var shop = await MnemicDatabaseExtensions.OpenRemoteAsync(
    Environment.GetEnvironmentVariable("MNEMIC_URL")!,
    options => {
        options.SchemaLevel = 1;
        options.SchemaLevelCheck = SchemaLevelCheckMode.Minimum;
    });

Console.WriteLine($"Opened, since shop is at schema level 1 or later");
```

It prints:

```text
Opened, since shop is at schema level 1 or later
```

## See also

- [Collections and fields](../../MqlReference/ddl.md) in the MQL reference: the field types and modifiers a class maps.
- [Subtypes](../../MqlReference/polymorphism.md) and [enums](../../MqlReference/enums.md) in the MQL reference.
- [Decoding rows into models](../conventions.md#decoding-rows-into-models) in the client conventions.
- [Queries](queries.md) and [reading and writing](documents.md): what a registered class is read and written by.
