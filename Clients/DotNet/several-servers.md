# Several servers

Available in: **Mnemic Enterprise**, license capability `cluster`.

Keep one `MnemicPool` for the life of your application, and let it find the server that takes writes among several that hold the same data.

Only the servers need Mnemic Enterprise, which makes them a server group: one of them takes the writes, and the others hold the same data. When that server fails, another takes over by itself. The .NET client works with a server group as it is, and needs no other package. The license is the servers' alone. [Several servers](../server-groups.md) states the rules every client follows.

These examples run on the sample database your [README](README.md#the-examples-collections) created, on the one server the quickstart started. A pool works with one server as it does with several, so the same program runs in both places.

## Write to one server and read from the others

`MnemicPool.Create` takes a connection URL and opens nothing before the first call. Each call leases a connection, runs and gives the connection back. A write goes to the server that takes writes. A query goes there too, unless you say where it may read:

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
var recent = new PoolRead {
    Reads = Reads.PreferReadOnly,
    Staleness = TimeSpan.FromSeconds(5)
};
var products = await pool.QueryAsync<Product>(BySku, new { sku = "HOM-3001" }, recent);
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

The query may run on a server whose data is up to five seconds old. It still sees the `UPDATE` before it, since a pool reads its own writes ([read your own writes](#read-your-own-writes)).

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

## Give the addresses

Write the servers in one URL, separated by commas:

```text
tcps://app:secret@db1.example.com,db2.example.com:5151,[fd00::3]/shop?reads=prefer-read-only
```

One address that answers is enough, since a server tells the client of the others. A single address also follows the group it is told of. In a program, the same settings are properties of the `MnemicPoolOptions`, which the callback of `MnemicPool.Create` gets:

| Property | URL | Default | What it does |
|---|---|---|---|
| `Addresses` | the hosts | the URL's | The servers to begin at, as `ServerAddress` values, 1 to 64. |
| `Reads` | `reads` | `Reads.Writable` | Where the pool's queries go ([choose where reads go](#choose-where-reads-go)). |
| `Staleness` | `staleness` | none, current data | How old the data of a declared read may be, 1 ms to 1 h. |
| `Direct` | `direct` | `false` | Stays on the one address given, whatever its group. |
| `Group` | `group` | none | Refuses the servers of any other group. |
| `CertificateFingerprints` | `fingerprint` | none | The [fingerprints](connecting.md#a-servers-own-certificate) to trust, 1 to 64. A server's certificate must match one of them. |
| `OwnWrites` | none | `true` | Has a declared read wait until its server has what this pool wrote. |
| `SelectTimeout` | none | 15 s | How long a call waits for a server that fits, and how long it goes on while [another server takes over](#when-another-server-takes-over). |
| `SettleTimeout` | none | 30 s | How long `RunTransactionAsync` asks what became of a transaction whose `COMMIT` got no answer, and `TransactionOutcomeAsync` what became of any. |
| `ConfigureDatabase` | none | none | Registers typed collections, as the callback of `OpenRemoteAsync` does. The pool creates those the database lacks before its first call that may write. |

### Details

- `Pool.MaxConnectionsPerKey` bounds the connections to one server, 16 by default, so a pool of three servers may hold three times as many. The pool also keeps one connection to each server to watch it.
- With `tcps`, the client checks the certificate of each server by the host of the address it connects to. A `TargetHost` in the `Tls` options holds for every server instead.
- When you trust by fingerprint, one is enough for a group: the client also trusts the fingerprint the group's list names for a server, for that server only.
- With `tcp`, the password goes in clear to every server the group names, so use `tcps` in any network you do not trust.

## Choose where reads go

Available in: **Mnemic Enterprise**, license capabilities `cluster` and `follower-reads`.

A query that may go elsewhere than to the server that takes writes is a declared read. Say so for one call in a `PoolRead`, or for all of a pool's queries in `MnemicPoolOptions.Reads`:

| `Reads` | A query goes to |
|---|---|
| `Writable` | The server that takes writes. It is no declared read. |
| `PreferWritable` | The server that takes writes, or one that only reads while there is none. |
| `ReadOnly` | A server that only reads. |
| `PreferReadOnly` | A server that only reads, or the one that takes writes while there is none. |
| `Nearest` | Any of them, the fastest to answer. |

Without a `Staleness`, a declared read is current wherever it runs: its server waits until its data is. With one, the server may answer sooner, from data up to that age. `TimeSpan.Zero` in a `PoolRead` asks for current data where the pool's `Staleness` allows older. `PoolRead` converts from a `Reads` value, so `read: Reads.Nearest` is enough where the age does not matter.

The pool's `Reads` hold for `QueryAsync`, `StreamAsync` and `ReadAsync`. `ExecuteAsync`, `ExecuteBatchAsync`, `RunTransactionAsync` and `RunAsync` go to the server that takes writes. A server refuses a declared read that writes with [`INVALID_STATEMENT`](../../MqlReference/errors.md#invalid_statement) before it runs.

### Read your own writes

A pool remembers how far its own writes reached, and a declared read waits until its server has them. To read what another process wrote, send that process's `pool.Position` along, as text, and give it as `PoolRead.After`:

```csharp
using Mnemic.Client.Remote;

var url = Environment.GetEnvironmentVariable("MNEMIC_URL")!;
await using var writer = MnemicPool.Create(url);
await using var reader = MnemicPool.Create(url);

await writer.ExecuteAsync("""
    UPDATE [Shop].[Products]
    SET ([Stock]: 30)
    WHERE [Sku] = 'CMP-1101'
    """);
// The position is null on a server without a server group, and says nothing there.
var position = writer.Position;

var keyboards = await reader.QueryAsync<InStock>("""
    FROM [Shop].[Products]
    WHERE [Sku] = 'CMP-1101'
    SELECT [Stock]
    """, read: new PoolRead { Reads = Reads.Nearest, After = position });
Console.WriteLine($"{keyboards[0].Stock} in stock");

public sealed class InStock {
    public int Stock { get; set; }
}
```

It prints:

```text
30 in stock
```

`Position` is the highest position any answer told the pool. A position of another group or another database is refused with `ArgumentException` before anything is sent.

## Stay on one server

A lease chooses its server when it is acquired and then stays on it. `AcquireAsync` takes the server that takes writes. With a `PoolRead` it takes one that fits, and declares the lease's queries as reads:

```csharp
using Mnemic.Client.Remote;

var url = Environment.GetEnvironmentVariable("MNEMIC_URL")!;
await using var pool = MnemicPool.Create(url);
await using var shop = await pool.AcquireAsync(Reads.PreferReadOnly);

foreach (var collection in new[] { "[Shop].[Orders]", "[Shop].[Lines]" }) {
    var counted = await shop.QueryAsync<Counted>($"""
        FROM {collection}
        SELECT COUNT(*) AS [Count]
        """);
    Console.WriteLine($"{collection} {counted[0].Count}");
}

public sealed class Counted {
    public long Count { get; set; }
}
```

It prints:

```text
[Shop].[Orders] 4
[Shop].[Lines] 6
```

Subscriptions, `SET` and a transaction begun by hand belong to one session, so they need a lease. Dispose it to give the connection back. Nothing that runs on it is sent again.

`OpenRemoteAsync` takes a URL with several addresses too. It opens one connection to a server that fits, stays there and does not follow the others. When that connection ends before the `COMMIT` of its `RunTransactionAsync` was sent, the function runs again on a new one, to a server chosen anew. To say how long it may look for a server, give it `MnemicPoolOptions` with a `SelectTimeout` in place of the URL. Each such open looks for the server anew, so an application that opens often uses a pool.

## When another server takes over

A change of the server that takes writes stays hidden from your program's calls: they take longer, and succeed. The pool sends a statement again when the first sending certainly had no effect ([what is sent again](../server-groups.md#what-is-sent-again)). It goes to another server as soon as one fits, and to the one it failed on after a short random wait.

- `RunTransactionAsync` runs its function again in the same way. When the answer to its `COMMIT` is lost, it asks the servers what became of the transaction, and returns as if the answer had arrived.
- A batch with a `COMMIT`, a `ROLLBACK` or another statement of its own that may commit by itself is sent again only when nothing of it was written ([which batches those are](../server-groups.md#what-is-sent-again)).
- A function given to `RunAsync` runs again only when it sent one statement. After two, only you can tell whether the first may run twice.
- A call goes on for as long as `SelectTimeout` allows, counted from the end of the first attempt the change ended. So your calls see nothing of a change made for maintenance, and nothing of a server that died when the next one takes over in time.
- `TransactionOptions.MaxAttempts` counts only conflicts and a lack of resources here, and `MaxAttempts = 1` still runs a function once ([how often](../server-groups.md#how-often-it-is-sent-again)).
- A call you cancel between two attempts throws `OperationCanceledException`, whose `InnerException` is what the last attempt failed with.

### When the outcome is unknown

When the answer to a write is lost, the call throws `TransactionOutcomeUnknownException`, whose `TransactionId` names the transaction. `RunTransactionAsync` throws it when no server could tell within the `SettleTimeout`, also when you cancel it while it asks.

For a lone statement, ask with `pool.TransactionOutcomeAsync(id, age)`. The `age` is how long ago the statement was sent, and must never be too short: with one that is, the server may answer `PoolTransactionState.NotCommitted` for a transaction it has forgotten ([a lost COMMIT](../server-groups.md#a-lost-commit)). On a server without a group it fails with [`FEATURE_NOT_SUPPORTED`](../../MqlReference/errors.md#feature_not_supported).

> [!IMPORTANT]
> Never repeat a write whose outcome is unknown without asking first. It may have committed, and would then take effect twice.

A subscription stays on its server and ends with it. Subscribe again, and read what may have changed in between ([subscriptions](subscriptions.md)).

## When no server fits

A call that finds no server within the `SelectTimeout` throws `NoServerException`, whose `Code` is one of the [codes](../server-groups.md#errors) every client has:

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

## Closing

`await using` or `DisposeAsync` closes every connection, the leased ones too, and calls that wait fail with `ObjectDisposedException`. Nothing of the pool runs once it has returned.

## See also

- [Several servers](../server-groups.md) — where reads go, what is sent again and every rule the pool follows.
- [Transactions](transactions.md) — transaction functions and unknown outcomes.
- [The pool](pooling.md) — the connections `OpenRemoteAsync` shares.
- [Telemetry](telemetry.md) — the spans of a call, also of one that found no server, and what a pool measures of its servers.
