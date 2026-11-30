# Subscriptions

Hear about each change to a collection's documents as it commits, and to what a document refers to.

These examples run on the sample database your [README](README.md#the-examples-collections) created.

## Watch for changes

`OnChangeAsync` on a collection subscribes to its changes. The server sends a notification for each change that commits, with the document's key, the kind of change and when it happened, but not the document itself. Read the document when you need it.

This watcher waits for one notification, for at most 10 seconds, and fails when none comes:

```csharp
using System.Threading.Channels;
using Mnemic.Abstractions.ChangeTracking;
using Mnemic.Client.Remote;
using Mnemic.Client.Shared;
using Mnemic.Client.Shared.Attributes;

await using var shop = await MnemicDatabaseExtensions.OpenRemoteAsync(
    Environment.GetEnvironmentVariable("MNEMIC_URL")!,
    options => options.Collection<Product>(
        "[Shop].[Products]",
        collection => collection.HasKey(product => product.Sku)));

var products = shop.GetCollection<string, Product>("[Shop].[Products]");
var changes = Channel.CreateUnbounded<DocumentChangeEvent<string>>();

await using var subscription = await products.OnChangeAsync(
    change => changes.Writer.TryWrite(change));

await products.UpdateAsync("HOM-3001", update => update.Set(product => product.Stock, 8));

using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(10));
await foreach (var change in changes.Reader.ReadAllAsync(timeout.Token)) {
    Console.WriteLine($"{change.ChangeType} {change.DocumentId}");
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
Update HOM-3001
```

When no notification comes within the 10 seconds, `ReadAllAsync` throws `OperationCanceledException`, and the program ends with it, its exit code not zero. The update sets HOM-3001's stock to the 8 it has had since the README's first program inserted it, so the program prints the same when it runs again.

### Details

`ChangeType` says what happened:

| `ChangeType` | When |
|---|---|
| `Insert`, `Update`, `Delete` | A document was inserted, updated or deleted. |
| `Seal`, `Unseal` | A document was sealed against changes or unsealed again ([SEAL and UNSEAL](../../MqlReference/dml.md#seal-and-unseal)). |
| `InsertVersion`, `TemporalEnd` | A [temporal collection](temporal.md) gained a version, or a document's current version ended. |
| `VersionActivated`, `VersionExpired` | A scheduled version took effect, or a version's end was reached. `Timestamp` is then the instant the version starts or ends, not the moment a write committed. |

Notifications are a signal, not a log: one sent while a connection is down is not sent again.

## What a subscription names

`OnChangeAsync` with a key hears about one document only. `SubscribeWhereAsync` on the remote client hears about the documents that match a condition in MQL, before or after the change, with the condition's values as parameters:

```csharp
using System.Threading.Channels;
using Mnemic.Abstractions.ChangeTracking;
using Mnemic.Client.Remote;
using Mnemic.Client.Shared;
using Mnemic.Client.Shared.Attributes;

await using var shop = await MnemicDatabaseExtensions.OpenRemoteAsync(
    Environment.GetEnvironmentVariable("MNEMIC_URL")!,
    options => options.Collection<Product>(
        "[Shop].[Products]",
        collection => collection.HasKey(product => product.Sku)));

var products = shop.GetCollection<string, Product>("[Shop].[Products]");
var mugs = Channel.CreateUnbounded<DocumentChangeEvent<string>>();
var cheap = Channel.CreateUnbounded<DocumentChangeEvent>();
var remote = (RemoteClient)await shop.GetClientAsync();

await using var one = await products.OnChangeAsync(
    "HOM-3002",
    change => mugs.Writer.TryWrite(change));
await using var matching = await remote.SubscribeWhereAsync(
    "[Shop].[Products]",
    "[Price] < @limit",
    change => cheap.Writer.TryWrite(change),
    new Dictionary<string, object?> { ["limit"] = 1000m });

await products.UpdateAsync("HOM-3002", update => update.Set(product => product.Stock, 0));

using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(10));
var mug = await mugs.Reader.ReadAsync(timeout.Token);
var match = await cheap.Reader.ReadAsync(timeout.Token);

Console.WriteLine($"{mug.ChangeType} {mug.DocumentId}");
Console.WriteLine($"{match.ChangeType} in {match.CollectionName}");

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
Update HOM-3002
Update in [Shop].[Products]
```

`SubscribeWhereAsync`'s notification is the untyped `DocumentChangeEvent` (`Mnemic.Abstractions.ChangeTracking`), whose document key is in its encoded form. An embedded database has no counterpart: its session refuses `SUBSCRIBE`, and its collections' `OnChangeAsync` tells it about their changes.

## Dependencies

A dependency subscription names one document by its key. It hears when a document that one references changes, through a reference, a pinned reference or an array of them, rather than when the document itself does. A review references the product it reviews ([references](types.md#references)), so `OnDependencyChangeAsync` on a review's key hears when that product changes:

```csharp
using System.Threading.Channels;
using Mnemic.Abstractions.ChangeTracking;
using Mnemic.Client.Remote;
using Mnemic.Client.Shared;
using Mnemic.Client.Shared.Attributes;

await using var shop = await MnemicDatabaseExtensions.OpenRemoteAsync(
    Environment.GetEnvironmentVariable("MNEMIC_URL")!,
    options => {
        options.Collection<Product>("[Shop].[Products]", products => products.HasKey(p => p.Sku));
        options.Collection<Review>("[Shop].[Reviews]", reviews => reviews.HasKey(r => r.Id));
    });

var products = shop.GetCollection<string, Product>("[Shop].[Products]");
var reviews = shop.GetCollection<Guid, Review>("[Shop].[Reviews]");
var review = Guid.Parse("40000000-0000-4000-8000-000000000001");
var changes = Channel.CreateUnbounded<DependencyChangeEvent<Guid, string>>();

await using var reviewed = await reviews.OnDependencyChangeAsync<string>(
    review,
    change => changes.Writer.TryWrite(change));

await products.UpdateAsync("ELE-2001", update => update.Set(product => product.Price, 2490m));

using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(10));
var dependency = await changes.Reader.ReadAsync(timeout.Token);

Console.WriteLine($"{dependency.CollectionName} {dependency.DocumentId}");
Console.WriteLine(
    $"{dependency.ChangeType} of {dependency.SourceCollectionName} {dependency.SourceDocumentId}");

public sealed class Review {
    public Guid Id { get; set; }

    [MnemicReferences("[Shop].[Products]")]
    public string Sku { get; set; } = "";

    public int Stars { get; set; }
    public string? Text { get; set; }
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
[Shop].[Reviews] 40000000-0000-4000-8000-000000000001
Update of [Shop].[Products] ELE-2001
```

A `DependencyChangeEvent<TKey, TSourceKey>` is a notification about the watched document. Its `CollectionName` and `DocumentId` name the review. Its `SourceCollectionName` and `SourceDocumentId`, typed as `TSourceKey`, name the product whose change reached it. Its `ChangeType` and `Timestamp` are the product's change, and the review's own changes reach `OnChangeAsync` with its key.

## Plugin channels

A plugin on the server can publish notifications of its own on a channel, a name it chooses. `SubscribeToPluginChannelAsync` on the remote client subscribes to one by the plugin's identity, the GUID `LIST PLUGINS` lists, and the channel's name, matched exactly. The server accepts a subscription to any plugin and channel, and one no plugin publishes on stays silent, as this one does:

```csharp
using System.Threading.Channels;
using Mnemic.Abstractions.ChangeTracking;
using Mnemic.Client.Remote;

await using var shop = await MnemicDatabaseExtensions.OpenRemoteAsync(
    Environment.GetEnvironmentVariable("MNEMIC_URL")!,
    options => { });

var remote = (RemoteClient)await shop.GetClientAsync();
var workflowPlugin = Guid.Parse("0f8c6e2a-5b1d-4a3e-9c7f-2d4b6a8e1c30");
var notifications = Channel.CreateUnbounded<PluginNotification>();

await using var ready = await remote.SubscribeToPluginChannelAsync(
    workflowPlugin,
    "task_ready",
    notification => notifications.Writer.TryWrite(notification));

using var wait = new CancellationTokenSource(TimeSpan.FromSeconds(1));
try {
    var notification = await notifications.Reader.ReadAsync(wait.Token);
    Console.WriteLine($"{notification.Channel}: {notification.Payload.Length} bytes");
} catch (OperationCanceledException) {
    Console.WriteLine("No notification on task_ready within a second");
}
```

It prints:

```text
No notification on task_ready within a second
```

A `PluginNotification` holds the plugin's `PluginId`, the `Channel` and the `Payload`, bytes whose meaning the plugin defines and the server does not check. A plugin's documentation says what it publishes on which channel ([plugin-emitted notifications](../../MqlReference/subscriptions.md#plugin-emitted-notifications)).

## Handlers

The client runs every handler on the connection's own reader, so the next notification and the answers to the database's statements wait until the handler returns. So a handler hands the change on, as the channel above does, and the work it calls for is done elsewhere. A server whose notifications the client leaves unread past its bound ends the session ([unread pushes](../../Protocol/push.md#unread-pushes)).

Disposing the subscription, or the database that holds it, stops its handler. The disposal completes only once a handler already running has returned, so no handler runs after it. A disposal called from within the handler returns to it at once, uncompleted, and finishes once the handler returned, so a handler that waits for it synchronously deadlocks.

A subscription belongs to the session of the database it was made on, and ends when that database is disposed. So a database that delivers notifications stays open for as long as they are wanted.

The server also ends a subscription when its collection, or a collection its condition reads, is dropped. The subscription's `Completion` then fails with an `MqlException` of code [`COLLECTION_NOT_FOUND`](../../MqlReference/errors.md#collection_not_found), and with the session's failure when the session ends. `Completion` completes without a failure once the subscription is disposed, and disposing one that ended sends nothing.

## See also

- [Subscriptions](../../MqlReference/subscriptions.md) in the MQL reference: the conditions a subscription takes and how the server delivers notifications.
- [Subscriptions](../conventions.md#subscriptions) in the client conventions.
- [Push frames](../../Protocol/push.md) in the protocol: a notification on the wire.
