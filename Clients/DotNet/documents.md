# Reading and writing

Insert, read, replace, update, upsert and delete documents by their keys, each write one MQL statement.

These examples run on the sample database your [README](README.md#the-examples-collections) created. Each program puts back what it wrote, so the sample database stays as the README made it and every program runs again. Each write commits on its own unless a [transaction](transactions.md) is open.

## Inserting

`InsertAsync` returns the document as the database stored it, with its key and its first revision. `InsertManyAsync` sends its documents as one statement. The program then deletes the three products it inserted:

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

var cable = await products.InsertAsync(new Product {
    Sku = "CAB-0420", Name = "USB-C cable", Price = 90m, Stock = 12, Tags = ["usb-c"],
});

await products.InsertManyAsync([
    new Product { Sku = "CAB-0421", Name = "HDMI cable", Price = 120m, Stock = 30 },
    new Product { Sku = "PSU-0100", Name = "Power supply", Price = 340m, Stock = 45 },
]);

Console.WriteLine($"Inserted {cable.Id} at revision {cable.Revision}");
Console.WriteLine($"{await products.AsQueryable().CountAsync()} products");

foreach (var sku in new[] { "CAB-0420", "CAB-0421", "PSU-0100" })
    await products.DeleteAsync(sku);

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
Inserted CAB-0420 at revision 1
8 products
```

A document whose key the collection already holds is refused with [`UNIQUE_VIOLATION`](../../MqlReference/errors.md#unique_violation). When one document of `InsertManyAsync` fails, `InsertManyPartialException` says how many were inserted before it and which one failed.

## Reading

`GetAsync` returns the document of a key, or `null` for a key the collection does not hold:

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
var missing = await products.GetAsync("CAB-9999");

Console.WriteLine($"{headphones!.Body.Name}, {headphones.Body.Price}");
Console.WriteLine($"CAB-9999 found: {missing is not null}");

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
Aurora headphones, 2490
CAB-9999 found: False
```

A `Document<TKey, TDocument>` carries the body and what the database keeps beside it: `Id`, `Revision`, which counts the document's writes, `CreatedAt`, and `ValidFrom` and `ValidTo`, the instants its version is valid between ([temporal collections](temporal.md)).

## Replacing

`ReplaceAsync` writes a whole new body for a key. Given the revision it was read at, it writes only when the document is still at that revision, so a change another writer made in between is never lost without notice. The program then puts the headphones' stock back:

```csharp
using Mnemic.Abstractions.Errors;
using Mnemic.Client.Remote;
using Mnemic.Client.Shared.Attributes;

await using var shop = await MnemicDatabaseExtensions.OpenRemoteAsync(
    Environment.GetEnvironmentVariable("MNEMIC_URL")!,
    options => options.Collection<Product>(
        "[Shop].[Products]",
        collection => collection.HasKey(product => product.Sku)));

var products = shop.GetCollection<string, Product>("[Shop].[Products]");
var read = (await products.GetAsync("ELE-2001"))!;

// Another writer sells a pair of headphones after they were read.
await products.UpdateAsync("ELE-2001", update => update.Set(product => product.Stock, 11));

try {
    var cheaper = read.Body;
    cheaper.Price = 2290m;
    await products.ReplaceAsync("ELE-2001", cheaper, read.Revision);
} catch (MqlException failure) when (failure.Code == "REVISION_MISMATCH") {
    Console.WriteLine("Someone changed the headphones first; read them again and decide.");
}

await products.UpdateAsync("ELE-2001", update => update.Set(product => product.Stock, 12));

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
Someone changed the headphones first; read them again and decide.
```

The new body carries the key it replaces. Here the update in between moved the headphones to a later revision, so the replace is refused with [`REVISION_MISMATCH`](../../MqlReference/errors.md#revision_mismatch) and changes nothing.

## Updating fields

`UpdateAsync` changes the fields it names and leaves the rest as they are. A value is set as it is, or computed from the document's own fields by an expression the database evaluates. An array is edited in place, element by element. The program keeps the keyboard as it read it and replaces it with that body at the end:

```csharp
using Mnemic.Client.Remote;
using Mnemic.Client.Shared.Attributes;

await using var shop = await MnemicDatabaseExtensions.OpenRemoteAsync(
    Environment.GetEnvironmentVariable("MNEMIC_URL")!,
    options => options.Collection<Product>(
        "[Shop].[Products]",
        collection => collection.HasKey(product => product.Sku)));

var products = shop.GetCollection<string, Product>("[Shop].[Products]");
var before = (await products.GetAsync("CMP-1101"))!.Body;

await products.UpdateAsync("CMP-1101", update => update
    .Set(product => product.Price, 1390m)
    .Set(product => product.Stock, product => product.Stock - 1));

await products.UpdateAsync("CMP-1101", update => update
    .Array(product => product.Tags, tags => tags
        .Append("backlit")
        .DeleteWhere(tag => tag == "usb-c")));

await products.UpdateAsync("CMP-1101", update => update
    .Array(product => product.Tags, tags => tags.InsertAt(0, "bestseller").ReplaceAt(1, "usb-c")));

var keyboard = (await products.GetAsync("CMP-1101"))!.Body;
var tags = string.Join(", ", keyboard.Tags);
Console.WriteLine($"{keyboard.Price}, {keyboard.Stock} in stock, tagged {tags}");

await products.ReplaceAsync("CMP-1101", before);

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
1390, 29 in stock, tagged bestseller, usb-c
```

An element is edited by its position, counted from 0, or by a condition on it, and the edits apply in the order they are written:

| Edit | What it does |
|---|---|
| `Append(values)` | Adds the values at the end. |
| `InsertAt(index, values)` | Inserts the values before a position. |
| `ReplaceAt(index, value)`, `DeleteAt(index)` | Replaces or deletes the element at a position. |
| `DeleteWhere(condition)` | Deletes every element the condition matches. |
| `UpdateAt(index, …)`, `UpdateWhere(condition, …)` | Updates the fields of an element of an array of objects, as `UpdateAsync` updates a document's. |
| `EditAt(index, …)`, `EditWhere(condition, …)` | Edits an array nested in an element ([editing arrays](../../MqlReference/arrays.md#editing-arrays)). |

`UpdateWhereAsync` updates every document that matches a condition and returns how many it changed. Here it restocks the products with fewer than 10 in stock, then takes the 50 back:

```csharp
using Mnemic.Client.Remote;
using Mnemic.Client.Shared.Attributes;

await using var shop = await MnemicDatabaseExtensions.OpenRemoteAsync(
    Environment.GetEnvironmentVariable("MNEMIC_URL")!,
    options => options.Collection<Product>(
        "[Shop].[Products]",
        collection => collection.HasKey(product => product.Sku)));

var products = shop.GetCollection<string, Product>("[Shop].[Products]");

var restocked = await products.UpdateWhereAsync(
    product => product.Stock < 10,
    update => update.Set(product => product.Stock, product => product.Stock + 50));

Console.WriteLine($"{restocked} restocked");

await products.UpdateWhereAsync(
    product => product.Stock >= 50 && product.Stock < 60,
    update => update.Set(product => product.Stock, product => product.Stock - 50));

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
2 restocked
```

`MutationOptions` gives an update the revision it expects, as `ReplaceAsync` takes one, or the instant a temporal change takes effect ([scheduling a change](temporal.md#schedule-a-change)).

## Inserting or updating

`UpsertAsync` inserts a document when the collection does not hold its key, and otherwise applies the update to the document it holds. The first call inserts the adapter with 10 in stock and the second adds 10 to it, and the program then deletes the adapter:

```csharp
using Mnemic.Client.Remote;
using Mnemic.Client.Shared.Attributes;

await using var shop = await MnemicDatabaseExtensions.OpenRemoteAsync(
    Environment.GetEnvironmentVariable("MNEMIC_URL")!,
    options => options.Collection<Product>(
        "[Shop].[Products]",
        collection => collection.HasKey(product => product.Sku)));

var products = shop.GetCollection<string, Product>("[Shop].[Products]");
var adapter = new Product { Sku = "ADP-0001", Name = "Travel adapter", Price = 150m, Stock = 10 };

for (var call = 1; call <= 2; call++) {
    await products.UpsertAsync(
        adapter,
        update => update.Set(product => product.Stock, product => product.Stock + 10));
    var stock = (await products.GetAsync("ADP-0001"))!.Body.Stock;
    Console.WriteLine($"After call {call}: {stock} in stock");
}

await products.DeleteAsync("ADP-0001");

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
After call 1: 10 in stock
After call 2: 20 in stock
```

## Deleting

`DeleteAsync` deletes the document of a key. Here the program deletes a spare cable it inserted:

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

await products.InsertAsync(new Product { Sku = "CAB-0499", Name = "Spare cable", Price = 50m });
Console.WriteLine($"{await products.AsQueryable().CountAsync()} products");

await products.DeleteAsync("CAB-0499");
Console.WriteLine($"{await products.AsQueryable().CountAsync()} products");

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
6 products
5 products
```

A delete in a [temporal collection](temporal.md) ends the document's current version and keeps its history.

## Statements in MQL

`ExecuteAsync` runs MQL that writes and returns how many documents it changed, and `QueryAsync` runs a query ([queries in MQL](queries.md#queries-in-mql)):

```csharp
using Mnemic.Client.Remote;

await using var shop = await MnemicDatabaseExtensions.OpenRemoteAsync(
    Environment.GetEnvironmentVariable("MNEMIC_URL")!,
    options => { });

var unchanged = await shop.ExecuteAsync("""
    UPDATE [Shop].[Products]
    SET ([Price]: [Price])
    WHERE [Stock] > @stock
    """,
    new { stock = 20 });

Console.WriteLine($"{unchanged} products written");
```

It prints:

```text
2 products written
```

## A collection of your own

An open that registers a class for a collection the database does not have creates the collection, in a migration the open runs. The class then describes it whole, including its references and its computed fields, as the class declares them. So that `shop` stays the sample database, this program opens a database of its own, `inventory`, which the server creates for `sa`, and drops it at the end on a connection to the server:

```csharp
using Mnemic.Client.Remote;
using Mnemic.Client.Shared.Query;

var url = Environment.GetEnvironmentVariable("MNEMIC_URL")!;
var inventory = new UriBuilder(url) { Path = "/inventory" }.Uri.AbsoluteUri;

await using (var database = await MnemicDatabaseExtensions.OpenRemoteAsync(
    inventory,
    options => options.Collection<Part>(
        "[Inventory].[Parts]",
        collection => collection.HasKey(part => part.Sku)))) {
    var parts = database.GetCollection<string, Part>("[Inventory].[Parts]");
    await parts.InsertAsync(new Part { Sku = "CAB-0420", Name = "USB-C cable", Price = 90m });
    Console.WriteLine($"[Inventory].[Parts] holds {await parts.AsQueryable().CountAsync()} part");
}

var server = new UriBuilder(url) { Path = "/" }.Uri.AbsoluteUri;
await using var admin = await MnemicDatabaseExtensions.OpenRemoteAsync(server, options => { });
await admin.ExecuteAsync("DROP DATABASE [inventory]");

public sealed class Part {
    public string Sku { get; set; } = "";
    public string Name { get; set; } = "";
    public decimal Price { get; set; }
}
```

It prints:

```text
[Inventory].[Parts] holds 1 part
```

The user who opens it needs a role that may change the schema, such as `Admin`. An open with the same class later finds the collection and checks the class against it ([new and existing collections](types.md#new-and-existing-collections)).

## Computed fields

A property marked `[MnemicComputed]` holds a value the database computes from the document's other fields with an MQL expression, and the client never writes it. The open that creates the collection declares the computed field, here in the `inventory` database again:

```csharp
using System.Globalization;
using Mnemic.Client.Remote;
using Mnemic.Client.Shared.Attributes;

var url = Environment.GetEnvironmentVariable("MNEMIC_URL")!;
var inventory = new UriBuilder(url) { Path = "/inventory" }.Uri.AbsoluteUri;

await using (var database = await MnemicDatabaseExtensions.OpenRemoteAsync(
    inventory,
    options => options.Collection<PricedPart>(
        "[Inventory].[PricedParts]",
        collection => collection.HasKey(part => part.Sku)))) {
    var parts = database.GetCollection<string, PricedPart>("[Inventory].[PricedParts]");
    await parts.InsertAsync(new PricedPart { Sku = "PSU-0100", Price = 340m });
    var supply = await parts.GetAsync("PSU-0100");
    Console.WriteLine(supply!.Body.PriceWithVat?.ToString(CultureInfo.InvariantCulture));
}

var server = new UriBuilder(url) { Path = "/" }.Uri.AbsoluteUri;
await using var admin = await MnemicDatabaseExtensions.OpenRemoteAsync(server, options => { });
await admin.ExecuteAsync("DROP DATABASE [inventory]");

public sealed class PricedPart {
    public string Sku { get; set; } = "";
    public decimal Price { get; set; }

    [MnemicComputed("[Price] * 1.25")]
    public decimal? PriceWithVat { get; set; }
}
```

It prints:

```text
425.00
```

The value is computed when the document is read, unless `Stored = true` keeps it with the document, where an index can use it ([computed columns](../../MqlReference/ddl.md#computed-columns)). A computed property is nullable. `collection.Computed(part => part.PriceWithVat, "[Price] * 1.25")` in the registration gives a property its expression without an attribute, and wins over an attribute on it. The client leaves a computed property out of every document it writes.

## Attribution

A collection can keep, with each version of a document, who wrote it: `Meta.CreatedBy`, which a write names with `CREATEDBY` ([SET CREATEDBY](../../MqlReference/maintenance.md#set-createdby)). The database's policy, which `[Mnemic].[CreatedBy]` reads, says what an actor is, and a migration sets it once. The sample database has no policy, so this program sets one in the `inventory` database and drops that database at the end.

`EnableCreatedBy()` on a registration turns attribution on for its collection, and `WithCreatedBy` returns a handle whose every write names the actor given:

```csharp
using System.Text;
using Mnemic.Client.Remote;

var url = Environment.GetEnvironmentVariable("MNEMIC_URL")!;
var inventory = new UriBuilder(url) { Path = "/inventory" }.Uri.AbsoluteUri;

await using (var setup = await MnemicDatabaseExtensions.OpenRemoteAsync(
    inventory,
    options => { })) {
    await setup.ExecuteAsync($"""
        BEGIN MIGRATION {setup.SchemaLevel};
        SET CREATEDBY EXTERNAL 64;
        COMMIT MIGRATION;
        """);
}

await using (var audited = await MnemicDatabaseExtensions.OpenRemoteAsync(
    inventory,
    options => options.Collection<Note>(
        "[Inventory].[Notes]",
        collection => collection.HasKey(note => note.Id).EnableCreatedBy()))) {
    var notes = audited.GetCollection<int, Note>("[Inventory].[Notes]");

    var astrid = notes.WithCreatedBy("astrid");
    await astrid.InsertAsync(new Note { Id = 1, Text = "Restock the cables" });
    await notes.WithCopiedCreatedBy().ReplaceAsync(
        1,
        new Note { Id = 1, Text = "Restock the adapters" });

    var note = await notes.GetAsync(1);
    Console.WriteLine($"{note!.Body.Text}, by {Encoding.UTF8.GetString(note.CreatedBy!)}");
}

var server = new UriBuilder(url) { Path = "/" }.Uri.AbsoluteUri;
await using var admin = await MnemicDatabaseExtensions.OpenRemoteAsync(server, options => { });
await admin.ExecuteAsync("DROP DATABASE [inventory]");

public sealed class Note {
    public int Id { get; set; }
    public string Text { get; set; } = "";
}
```

It prints:

```text
Restock the adapters, by astrid
```

Under an `EXTERNAL` policy an actor is opaque bytes, given as a `byte[]` or as a `string`, which is its UTF-8. Under a `COLLECTION` policy it is the key of a document of the collection the policy names. `WithCopiedCreatedBy` keeps the actor of the version a write replaces. A collection with attribution requires an actor on every write, and one without refuses it.

## See also

- [Insert, update and delete](../../MqlReference/dml.md) in the MQL reference: `INSERT`, `UPDATE`, `REPLACE`, `UPSERT` and `DELETE`.
- [Editing arrays](../../MqlReference/arrays.md#editing-arrays) in the MQL reference.
- [Your own types](types.md): the classes these writes take.
- [Transactions](transactions.md): several writes that commit together.
