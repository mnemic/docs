# Several servers

Keep one `MnemicPool` for the life of your application, and let it find the server that takes writes among several that hold the same data.

These examples run on the sample database your [README](README.md#the-examples-collections) created, on the one server the quickstart started. A pool works with one server as it does with several, so the same program runs in both places.

What every client does with several servers, and the options of a URL that names them, are in [several servers](../server-groups.md). This page is what is particular to .NET.

## One pool for the application

`MnemicPool.Create` takes a connection URL and opens nothing before the first call. Each call leases a connection, runs and gives the connection back:

```csharp
using Mnemic.Client.Remote;

var url = Environment.GetEnvironmentVariable("MNEMIC_URL")!;
await using var pool = MnemicPool.Create(url);

var changed = await pool.ExecuteAsync("""
    UPDATE [Shop].[Products]
    SET ([Stock]: @stock)
    WHERE [Sku] = @sku
    """, new { stock = 8, sku = "HOM-3001" });
Console.WriteLine($"Changed: {changed}");

const string BySku = """
    FROM [Shop].[Products]
    WHERE [Sku] = @sku
    SELECT [Name], [Stock]
    """;
var products = await pool.QueryAsync<Product>(BySku, new { sku = "HOM-3001" });
Console.WriteLine($"{products[0].Name}: {products[0].Stock} in stock");

var name = await pool.RunTransactionAsync(async (shop, token) => {
    var rows = await shop.QueryAsync<Product>(BySku, new { sku = "HOM-3002" }, token);

    return rows[0].Name;
});
Console.WriteLine(name);

public sealed class Product {
    public string Name { get; set; } = "";
    public int Stock { get; set; }
}
```

It prints:

```text
Changed: 1
Pour-over coffee set: 8 in stock
Ceramic mug set
```

| Method | What it runs |
|---|---|
| `ExecuteAsync` | One statement, on the server that takes writes. |
| `ExecuteBatchAsync` | A batch as one transaction, on the server that takes writes. |
| `RunTransactionAsync` | A function as one transaction. It may run more than once, so it changes nothing outside the database. |
| `QueryAsync` | One query, whose rows are returned once all have arrived. |
| `StreamAsync` | One query, whose rows are returned as they arrive. |
| `RunAsync` | A function that gets the `MnemicDatabase` of one connection, for LINQ and typed collections. |
| `ReadAsync` | The same for a function that only reads. |
| `AcquireAsync` | Nothing. It leases one connection until you dispose the database it returns. |

A pool is safe to use from many threads. In a dependency injection container, register it as a singleton, which the container disposes: `services.AddSingleton(_ => MnemicPool.Create(url, options => options.Reads = Reads.PreferReadOnly))`.

Typed collections are registered in `MnemicPoolOptions.ConfigureDatabase`, as in the callback of `OpenRemoteAsync`. The pool creates those the database lacks before its first call that may write.

## Read from the other servers

A query goes to the server that takes writes until you say otherwise, for the pool in `MnemicPoolOptions.Reads` and `Staleness`, or for one call:

```csharp
using Mnemic.Client.Remote;

var url = Environment.GetEnvironmentVariable("MNEMIC_URL")!;
await using var pool = MnemicPool.Create(url);

var recent = new PoolRead {
    Reads = Reads.PreferReadOnly,
    Staleness = TimeSpan.FromSeconds(5)
};
var count = await pool.QueryAsync<ProductCount>("""
    FROM [Shop].[Products]
    SELECT COUNT(*) AS [Products]
    """, read: recent);
Console.WriteLine($"{count[0].Products} products");

public sealed class ProductCount {
    public long Products { get; set; }
}
```

It prints:

```text
5 products
```

`PoolRead` converts from a `Reads` value, so `read: Reads.Nearest` is enough where the age does not matter. A read with a `Staleness` still sees every write this pool made before it, unless `MnemicPoolOptions.OwnWrites` is `false`.

To read a write another process made, send that process's `pool.Position` along as text, and give it as `PoolRead.After`.

## When no server fits

A call waits up to `MnemicPoolOptions.SelectTimeout`, 15 seconds by default, for a server that fits. Then it throws `NoServerException`, whose `Code` is one of the [codes](../server-groups.md#errors) every client has:

```csharp
using Mnemic.Client.Remote;

await using var pool = MnemicPool.Create(
    "tcp://app:secret@127.0.0.1:1,127.0.0.1:2/shop",
    options => options.SelectTimeout = TimeSpan.FromSeconds(1));

try {
    await pool.ExecuteAsync("DELETE FROM [Shop].[Products]");
} catch (NoServerException failure) {
    Console.WriteLine($"{failure.Code}, retryable: {failure.Retryable}");
    foreach (var server in failure.Servers)
        Console.WriteLine($"{server.Address}: {server.State}");
}
```

It prints:

```text
NO_SERVER_ANSWERED, retryable: True
127.0.0.1:1: Down
127.0.0.1:2: Down
```

Its `InnerException` is the last failure of the call, or else of one of the servers. `pool.Servers` gives the same view at any time, and `pool.ServersChanged` is raised when it changes. The pool runs one handler at a time.

With one address and no group, a call opens the address itself, and its failure is the one `OpenRemoteAsync` throws ([errors](errors.md)).

## When the outcome is unknown

The pool sends a statement again only when it can know that the first had no effect. When the answer to a write is lost, the call throws `TransactionOutcomeUnknownException`, whose `TransactionId` names the transaction. `RunTransactionAsync` asks what became of its transaction by itself, for up to `MnemicPoolOptions.SettleTimeout`.

While another server takes over, the pool sends such work again for as long as `SelectTimeout` allows, counted from the end of the first attempt. So your calls see nothing of a change made for maintenance, and nothing of a server that died when the next one takes over in time. `TransactionOptions.MaxAttempts` counts only conflicts and a lack of resources here, and `MaxAttempts = 1` still runs a function once ([how often](../server-groups.md#how-often-it-is-sent-again)).

For a lone statement, ask with `pool.TransactionOutcomeAsync(id, age)`. The `age` is how long ago the statement was sent, and must never be too short: with one that is, the server may answer `PoolTransactionState.NotCommitted` for a transaction it has forgotten ([a lost COMMIT](../server-groups.md#a-lost-commit)). On a server without a group it fails with [`FEATURE_NOT_SUPPORTED`](../../MqlReference/errors.md#feature_not_supported).

A function given to `RunAsync` runs again only when it sent one statement. After two, only you can tell whether the first may run twice.

## Work that needs a session of its own

Subscriptions, `SET` and a transaction begun by hand belong to one session. Lease one with `AcquireAsync`. The lease stays on the server chosen when it began, and nothing that runs on it is sent again. Dispose it to give the connection back.

`OpenRemoteAsync` takes a URL with several addresses too. It opens one connection to a server that fits, stays there and does not follow the others. When that connection ends before the `COMMIT` of its `RunTransactionAsync` was sent, the function runs again on a new one, to a server chosen anew. To say how long it may look for a server, give it `MnemicPoolOptions` with a `SelectTimeout` in place of the URL. Each such open looks for the server anew, so an application that opens often uses a pool.

## Closing

`await using` or `DisposeAsync` closes every connection, the leased ones too, and calls that wait fail with `ObjectDisposedException`. Nothing of the pool runs once it has returned.

## See also

- [Several servers](../server-groups.md) — where reads go, what is sent again and every rule the pool follows.
- [Transactions](transactions.md) — transaction functions and unknown outcomes.
- [The pool](pooling.md) — the connections `OpenRemoteAsync` shares.
- [Telemetry](telemetry.md) — the spans of a call, also of one that found no server, and what a pool measures of its servers.
