# The pool

Open a database for each unit of work, and let the process's connection pool reuse its connections.

These examples run on the sample database your [README](README.md#the-examples-collections) created.

## Reuse connections

Every `OpenRemoteAsync` takes its connection from a pool the process shares, `TcpTransportPool.Default`, and disposing the database gives it back. So a database opened for each request costs no TCP connection, TLS handshake or sign-in once the pool holds a connection for it:

```csharp
using Mnemic.Client.Remote;

var url = Environment.GetEnvironmentVariable("MNEMIC_URL")!;

for (var request = 1; request <= 3; request++) {
    await using var shop = await MnemicDatabaseExtensions.OpenRemoteAsync(url, options => { });

    var count = await shop.QueryAsync<ProductCount>("""
        FROM [Shop].[Products]
        SELECT COUNT(*) AS [Products]
        """);
    Console.WriteLine($"Request {request}: {count[0].Products} products");
}

public sealed class ProductCount {
    public long Products { get; set; }
}
```

It prints:

```text
Request 1: 5 products
Request 2: 5 products
Request 3: 5 products
```

The pool keeps connections apart by everything a connection is opened with: the scheme, the host, the port, the database, the user, the password, the TLS settings and the [session parameters](#session-parameters). The TLS settings are the fingerprint, the revocation check, the client certificate and a validator callback's instance. An open takes only a connection opened with its own settings.

## Leasing a connection

An open database holds its connection alone until it is disposed, so its session is its own: a transaction, a migration, settings made with `SET` and subscriptions belong to it ([how long to keep a database open](connecting.md#how-long-to-keep-a-database-open)). Disposing the database gives the connection back to the pool:

- A connection whose session holds state, such as a transaction, a migration, settings or subscriptions, is reset first. The reset rolls back what was left open and clears what `SET` changed, so the next open gets a session like a new one. A reset that fails or does not answer within 5 seconds closes the connection.
- The reset returns each session parameter to the value the connection's open gave ([session parameters](#session-parameters)), or else to its default.
- A connection that still runs a statement when the database is disposed is closed instead, so nothing the database sent reaches the next one. So is a connection that faulted, whose session the server ended, or that used every request identifier.
- From the moment its disposal begins, the database and everything it handed out refuse every call with `ObjectDisposedException` before anything is sent.

The pool sends a reused connection a `Ping` before an open takes it, unless the connection heard from its server within the last 500 milliseconds. A connection that does not answer within 2 seconds is replaced, so an open seldom gets a connection the server already closed. One the pool finds closed, or whose session the server ended while it was idle, is replaced at once.

## Session parameters

Session parameters given at connect ([connecting](connecting.md#session-parameters-at-connect)) are part of a connection's settings. An open takes only a connection that gave the same parameters, with the same values. A value one request sets with `SET` lasts until the database is disposed:

```csharp
using Mnemic.Abstractions.Storage;
using Mnemic.Client.Remote;

var url = Environment.GetEnvironmentVariable("MNEMIC_URL")!;
var parameters = ConnectSessionParameters.Empty.With("slow_query_threshold", "250ms");

for (var request = 1; request <= 2; request++) {
    await using var shop = await MnemicDatabaseExtensions.OpenRemoteAsync(
        url,
        options => { },
        transport => transport.SessionParameters = parameters);

    var threshold = await shop.QueryAsync<SessionParameter>("SHOW slow_query_threshold");
    Console.WriteLine($"Request {request}: {threshold[0].Value}, from {threshold[0].Source}");

    await shop.ExecuteAsync("SET slow_query_threshold = '10ms'");
}

public sealed class SessionParameter {
    public string Name { get; set; } = "";
    public string Value { get; set; } = "";
    public string Source { get; set; } = "";
    public string Description { get; set; } = "";
}
```

It prints:

```text
Request 1: 250ms, from connect
Request 2: 250ms, from connect
```

The first request's `SET` made its session hold a setting, so the pool reset the connection when the database was disposed. The second request got the connection back with the value its open gave.

## Sizing and waiting

Make a pool of your own with `TcpTransportPoolOptions` and pass it to `OpenRemoteAsync`, for a part of the application that should not share connections with the rest, or for a test:

| Option | Default | What it does |
|---|---|---|
| `MaxConnectionsPerKey` | 16 | The most connections the pool holds for one set of settings, in use and idle together. |
| `AcquireTimeout` | 10 seconds | How long an open waits for a connection when all are in use. `TimeSpan.Zero` fails at once. |
| `ConnectTimeout` | 5 seconds | How long opening a new connection's TCP connection may take, resolving the host's name and trying every address it resolves to. |
| `ConnectAnswerTimeout` | 30 seconds | How long a new connection waits for the server's answer to its `Connect`, the server's own deadline for authenticating a connection. |
| `IdleTimeout` | 5 minutes | How long an idle connection is kept. `TimeSpan.Zero` keeps it. |
| `HealthCheckOnAcquire` | `true` | Whether a reused connection is sent a `Ping` before an open takes it. |
| `HealthCheckBypassWindow` | 500 milliseconds | How recently the connection must have heard from its server to be taken without a `Ping`. `TimeSpan.Zero` sends one every time. |
| `EvictionInterval` | 60 seconds | How often idle connections and connections the server closed are closed. |
| `TimeProvider` | `TimeProvider.System` | The clock the pool measures its waits and timeouts on. |

Opens wait in the order they asked. One that waits longer than `AcquireTimeout` throws `ConnectionPoolExhaustedException` (`Mnemic.Client.Shared`), which names the host, the port, the database, the pool's capacity and how long it waited. Nothing reached the server, so it reports connections the application holds, not a server that did not answer:

```csharp
using Mnemic.Client.Remote;
using Mnemic.Client.Shared;

var url = Environment.GetEnvironmentVariable("MNEMIC_URL")!;
await using var pool = new TcpTransportPool(new TcpTransportPoolOptions {
    MaxConnectionsPerKey = 1,
    AcquireTimeout = TimeSpan.FromMilliseconds(100),
});

await using var held = await MnemicDatabaseExtensions.OpenRemoteAsync(
    url,
    options => { },
    null,
    pool);

try {
    await using var waiting = await MnemicDatabaseExtensions.OpenRemoteAsync(
        url,
        options => { },
        null,
        pool);
} catch (ConnectionPoolExhaustedException exhausted) {
    Console.WriteLine($"{exhausted.Capacity} connection to {exhausted.Database}, all in use");
}
```

It prints:

```text
1 connection to shop, all in use
```

Opening a new connection has bounds of its own, which `AcquireTimeout` does not count. `ConnectTimeout` bounds the TCP connection, `ClientTlsOptions.HandshakeTimeout` the TLS handshake, and `ConnectAnswerTimeout` the server's answer to the `Connect` ([timeouts](connecting.md#timeouts-and-the-heartbeat)). When one passes, the pool closes the connection and the open throws `TimeoutException`, because the network or the server did not answer. So an open throws `ConnectionPoolExhaustedException` only while it waits for a connection, and `TimeoutException` only while it opens one.

The pool reports its connections, the opens waiting and how long they wait through the client's metrics ([telemetry](telemetry.md#metrics)).

### Run the pool on a clock of your own

The pool measures each of its waits and timeouts on its `TimeProvider`:

- `AcquireTimeout`.
- `ConnectTimeout`, `ClientTlsOptions.HandshakeTimeout` and `ConnectAnswerTimeout`.
- The `Ping` of a reused connection: its `HealthCheckBypassWindow` and its 2-second wait.
- `IdleTimeout` and `EvictionInterval`.

A test that gives the pool a fake clock, such as `FakeTimeProvider` from the `Microsoft.Extensions.TimeProvider.Testing` package, sees each of them pass when it advances the clock, and never before. A connection's heartbeat, the grace of a cancelled statement and the reset of a connection given back run on the system clock.

## Closing

Disposing a pool of your own closes its idle connections and every connection given back to it from then on, and refuses the opens still waiting. The default pool lives as long as the process and closes its connections when the process exits.

## See also

- [Connection pools](../conventions.md#connection-pools) in the client conventions.
- [Connecting](connecting.md): the settings a pooled connection is opened with.
- [Telemetry](telemetry.md#metrics): the pool's metrics.
