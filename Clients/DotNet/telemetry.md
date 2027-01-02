# Telemetry

Collect a span and a duration for every operation, and the connection pool's metrics, with OpenTelemetry or any other listener.

These examples run on the sample database your [README](README.md#the-examples-collections) created.

## Export spans and metrics

The client records its signals through .NET's own `System.Diagnostics`: an `ActivitySource` and a `Meter`, both named `Mnemic.Client.Shared`, with the client's release, such as `1.0.0`, as their version. The client installs nothing for it, and while nothing listens an operation costs one check.

OpenTelemetry's .NET SDK collects them by those names. Add its console exporter:

```shell
dotnet add package OpenTelemetry.Exporter.Console
```

Then this program writes the spans and the metrics of its operations to the console:

```csharp
using Mnemic.Client.Remote;
using Mnemic.Client.Shared.Telemetry;
using OpenTelemetry;
using OpenTelemetry.Metrics;
using OpenTelemetry.Trace;

using var tracing = Sdk.CreateTracerProviderBuilder()
    .AddSource(MnemicTelemetry.ActivitySourceName)
    .AddConsoleExporter()
    .Build();
using var metering = Sdk.CreateMeterProviderBuilder()
    .AddMeter(MnemicTelemetry.MeterName)
    .AddConsoleExporter()
    .Build();

await using var shop = await MnemicDatabaseExtensions.OpenRemoteAsync(
    Environment.GetEnvironmentVariable("MNEMIC_URL")!,
    options => { });

var count = await shop.QueryAsync<ProductCount>("""
    FROM [Shop].[Products]
    SELECT COUNT(*) AS [Products]
    """);

Console.WriteLine($"{count[0].Products} products");

public sealed class ProductCount {
    public long Products { get; set; }
}
```

The exporter writes each span and each metric over several lines of its own, around the program's line. It prints:

```text
...
Activity.DisplayName:        FROM shop
...
5 products
...
```

`MnemicTelemetry` is in `Mnemic.Client.Shared.Telemetry`, which both clients reference.

## Spans

Each operation is a span of kind `Client`, the child of `Activity.Current` when the operation starts. It is named by its operation and its database, such as `INSERT shop`. On a [connection to the server](connecting.md#a-connection-to-the-server), it is named by its operation and the server, such as `LIST db.example.com:5150`, an IPv6 address in brackets, as `LIST [::1]:5150`.

A call the client refuses is an operation too:

- A statement the client refuses before sending it, such as one with a parameter that is not strict UTF-8, has a span and a duration with `error.type` `Refused`.
- So does a call a database refuses with `SessionClosedException` after a [failed rollback](transactions.md#when-a-rollback-fails) closed its session, or a server plugin ended it.
- A call for which such a database failed to open a new session carries what the open failed with, such as `ConnectionFailed` or `PoolExhausted`, and begins when the call was made.
- Fetching the client with `GetClientAsync` sends nothing and is no operation. The statement then sent through the client it returns is one.

A span's attributes follow OpenTelemetry's semantic conventions for database clients, with the values [every client](../conventions.md#telemetry) gives them:

| Attribute | Value |
|---|---|
| `db.system.name` | `mnemic` |
| `db.namespace` | The database. |
| `db.operation.name` | The statement's first keyword as the statement writes it, such as `FROM`, `insert` or `BEGIN`, past comments and the white space MQL skips, U+0020 and U+0009 to U+000D ([a statement's first word](../conventions.md#a-statements-first-word)). It is absent for a statement that begins with any other character, such as a no-break space. A batch's is `BATCH` and the keyword all its statements begin with, such as `BATCH INSERT`, or `BATCH`. |
| `db.operation.batch.size` | The number of statements of a batch of two or more, or `0` for an empty one. |
| `server.address`, `server.port` | The host as the connection string writes it, an IPv6 address without its brackets, and the port. |
| `error.type` | A failed operation's error class and code when the server answered it, such as `Conflict/TX_CONFLICT_FWW` or `Cancellation/CANCELLED`. Otherwise it is the client value every Mnemic client reports for the failure, such as `Cancelled`, `ConnectionFailed` or `PoolExhausted` ([client conventions](../conventions.md#telemetry)). |
| `db.response.status_code` | A failed operation's error code. |
| `db.query.text` | The statement's text, only for a database opened with `RecordQueryText`. It holds the parameters' names, never their values. A batch's is the text all its statements have, or their texts separated by `; `. |

A failed operation's span also has the status `Error`, with the exception's message as its description.

A span ends when the operation's answer ends. A query whose rows [stream](queries.md#reading-a-large-result) ends when its last row was read, when reading them fails, or when you stop reading them.

A batch (`ExecuteBatchAsync`) of two or more statements is one operation: one span, such as `BATCH INSERT shop`, from its `BEGIN TRANSACTION` to its `COMMIT` or `ROLLBACK`, and no span for each statement inside it. A batch of one statement is reported as that statement, `INSERT shop`, and an empty batch, which sends nothing, as `BATCH shop` of size 0.

## Metrics

| Metric | Unit | What it measures |
|---|---|---|
| `db.client.operation.duration` | s | Each operation, with the span's attributes but `db.query.text` and `db.operation.batch.size`, in the buckets the conventions advise, from a millisecond to 10 seconds. |
| `db.client.connection.count` | {connection} | A pool's connections by `db.client.connection.state`, `idle` or `used`. A connection still being opened counts in neither, and one being reset as it is given back counts as `used`. |
| `db.client.connection.limit` | {connection} | The pool's `MaxConnectionsPerKey`. |
| `db.client.connection.pending_requests` | {request} | Opens waiting for a connection. |
| `db.client.connection.timeouts` | {timeout} | Opens that found no connection within `AcquireTimeout` and threw `ConnectionPoolExhaustedException`. |
| `db.client.connection.create_time` | s | Opening and authenticating a connection. |
| `db.client.connection.wait_time` | s | Obtaining a connection from the pool, including opening one. |
| `db.client.connection.use_time` | s | From obtaining a connection to giving it back. |
| `mnemic.client.server.wait_time` | s | How long a call of a `MnemicPool` waited until a server fitted it, without opening the connection. `mnemic.client.access` is `write`, or `read` for a declared read. `error.type` is `NoServer` for a call that found none. |
| `mnemic.client.server.moves` | {move} | How often a call went on at another server than its attempt before. |
| `mnemic.client.server.writable_changes` | {change} | How often a pool saw another server take over the writes. |
| `mnemic.client.unknown_outcomes` | {call} | Calls of a `MnemicPool` that failed without anybody knowing whether their work took effect. A lost `COMMIT` the pool settled is none. |

The pool's metrics carry `db.client.connection.pool.name`: the user, host, port and database a pooled connection is shared between, as `app@db.example.com:5150/shop` or `app@[::1]:5150/shop`. They also carry `db.system.name`, `db.namespace`, `server.address` and `server.port`. Every pool reports them, including the default one `OpenRemoteAsync` uses ([connecting](connecting.md)).

## The text of a statement

A statement's text can hold what an application does not mean to export. So spans carry it only for a database whose options ask for it, with `RecordQueryText`, and for the sessions it opens, and for no other database of the process. Here an `ActivityListener`, the listener `System.Diagnostics` offers, prints the text a span carries:

```csharp
using System.Diagnostics;
using Mnemic.Client.Remote;
using Mnemic.Client.Shared.Telemetry;

using var listener = new ActivityListener {
    ShouldListenTo = source => source.Name == MnemicTelemetry.ActivitySourceName,
    Sample = (ref ActivityCreationOptions<ActivityContext> _) => ActivitySamplingResult.AllData,
    ActivityStopped = span => Console.WriteLine(span.GetTagItem("db.query.text")),
};
ActivitySource.AddActivityListener(listener);

await using var recorded = await MnemicDatabaseExtensions.OpenRemoteAsync(
    Environment.GetEnvironmentVariable("MNEMIC_URL")!,
    options => options.RecordQueryText = true);

await recorded.ExecuteAsync("SET STATEMENT TIMEOUT '30s'");
```

It prints:

```text
...
SET STATEMENT TIMEOUT '30s'
...
```

A value the client sends as a parameter, as every typed operation and LINQ query sends the values it carries, is never in the text.

## See also

- [Telemetry](../conventions.md#telemetry) in the client conventions: the names and values every client reports.
- [The pool](pooling.md): the connections the pool's metrics count.
- [Operations](../../operations.md): the server's own metrics.
