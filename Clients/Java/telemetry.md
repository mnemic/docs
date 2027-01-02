# Telemetry

Report a span and a duration for every statement, and the connections of each pool, to OpenTelemetry with `io.mnemic:mnemic-client-opentelemetry`.

These examples run on the sample database your [README](README.md#the-examples-collections) created.

## Report to OpenTelemetry

Add the artifact to the README's build, and here also the OpenTelemetry SDK and its in-memory exporters, which the examples report to:

```kotlin
dependencies {
    implementation("io.mnemic:mnemic-client-opentelemetry:1.0.0")
    implementation("io.opentelemetry:opentelemetry-sdk:1.68.0")
    implementation("io.opentelemetry:opentelemetry-sdk-testing:1.68.0")
}
```

`MnemicTelemetry.create(openTelemetry)` makes the `Instrumentation` that `ConnectionOptions.instrumentation` takes. It reports to the tracer and meter providers of the `OpenTelemetry` it is given, such as `GlobalOpenTelemetry.get()` or the SDK your application builds:

```java title="src/main/java/Main.java"
import io.mnemic.client.Connection;
import io.mnemic.client.ConnectionOptions;
import io.mnemic.client.Mnemic;
import io.mnemic.client.opentelemetry.MnemicTelemetry;
import io.opentelemetry.api.common.AttributeKey;
import io.opentelemetry.sdk.OpenTelemetrySdk;
import io.opentelemetry.sdk.testing.exporter.InMemorySpanExporter;
import io.opentelemetry.sdk.trace.SdkTracerProvider;
import io.opentelemetry.sdk.trace.data.SpanData;
import io.opentelemetry.sdk.trace.export.SimpleSpanProcessor;

public class Main {
    public static void main(String[] args) {
        InMemorySpanExporter exporter = InMemorySpanExporter.create();
        SdkTracerProvider tracing = SdkTracerProvider.builder()
                .addSpanProcessor(SimpleSpanProcessor.create(exporter))
                .build();
        try (OpenTelemetrySdk sdk = OpenTelemetrySdk.builder().setTracerProvider(tracing).build()) {
            ConnectionOptions options = ConnectionOptions.builder()
                    .instrumentation(MnemicTelemetry.create(sdk))
                    .build();
            try (Connection shop = Mnemic.connect(System.getenv("MNEMIC_URL"), options)) {
                shop.execute("""
                        FROM [Shop].[Products]
                        SELECT [Sku]""");
            }
            for (SpanData span : exporter.getFinishedSpanItems()) {
                AttributeKey<String> name = AttributeKey.stringKey("db.operation.name");
                String operation = span.getAttributes().get(name);
                System.out.println(span.getKind() + " span of " + operation);
            }
        }
    }
}
```

It prints:

```text
CLIENT span of FROM
```

The artifact is the module `io.mnemic.client.opentelemetry`, and the only one that depends on the OpenTelemetry API, so an application without it carries no OpenTelemetry code. A connection without an `Instrumentation` records nothing, at the cost of one comparison per statement. `MnemicTelemetry.builder(openTelemetry).recordQueryText(true).build()` also records each statement's text.

## Spans

Each statement is a client span, the child of the span current on the thread that sends it. It is named by its operation and its database, such as `FROM shop`, or by its operation and the server's address and port on a connection to no database.

A batch of several statements is one span, such as `BATCH INSERT shop`, and an empty batch one too. A batch of one statement is that statement's span. A span's attributes follow OpenTelemetry's semantic conventions for database clients, version 1.45.0, with the values [every Mnemic client](../conventions.md#telemetry) reports:

| Attribute | Value |
|---|---|
| `db.system.name` | `mnemic` |
| `db.namespace` | The database, absent on a connection to no database, which a URL whose database is empty or white space alone opens. |
| `db.operation.name` | The statement's first keyword as it writes it, such as `FROM`, `insert` or `BEGIN`. It is read past comments and the white space MQL skips between tokens, U+0020 and U+0009 to U+000D ([a statement's first word](../conventions.md#a-statements-first-word)). It is the run of ASCII letters and `_` its first word begins with, `SUBSCRIBE` for `SUBSCRIBE1`. There is none for a statement that begins with no word, as one does that begins with a digit or with other white space, such as U+00A0 or U+3000, which the server refuses there. A batch is `BATCH` and the keyword all its statements begin with, such as `BATCH INSERT`, or `BATCH` alone when their keywords differ, in case too, and an empty batch `BATCH`. |
| `db.operation.batch.size` | The number of statements of a batch of two or more, and `0` for an empty batch. |
| `server.address`, `server.port` | The host as the URL writes it, an IPv6 address without its brackets, and the port of the URL. A connection to no database names its span by them, such as `LIST [::1]:5150`. |
| `error.type` | The class and code of the error the server answered, including a cancellation it answered, such as `Conflict/TX_CONFLICT_FWW` or `Cancellation/CANCELLED`, or otherwise one of the values below the table. |
| `db.response.status_code` | The code of the error the server answered, and `SESSION_TERMINATED` for a statement a SessionTerminated notice failed or that the client refused after it. |
| `db.query.text` | The statement's text, only with `recordQueryText`. It holds the parameters' names, never their values. A batch's is the text all its statements have, or their texts joined by `; `, and an empty batch has none. |

Where the server answered no error, `error.type` is one of these ([telemetry](../conventions.md#telemetry)):

| Value | When |
|---|---|
| `Timeout` | A statement's or batch's own timeout the client settled without the server's answer, and a connection whose opening, handshake, connect answer or cancellation grace passed its bound. |
| `Cancelled` | A cancellation of your own, by a handle, an interrupt or closing the rows. |
| `ConnectionFailed` | A connection that could not be opened or ended, including rows held after a cancel past their bound. |
| `ProtocolFault` | A frame that broke the protocol. |
| `PoolExhausted` | A pool's statement that no connection was leased for within the acquire timeout. |
| `NoServer` | None of several servers fitted the call within the time to choose one. |
| `Refused` | A statement or value the client refused before sending it, for what it holds, for a limit or on a handle you finished. That is text that is not strict UTF-8 or a connection that used every request identifier. It is also a pool you closed, a lease you gave back, including a transaction made through it, or a transaction that already ended. |
| `_OTHER` | Any other failure. |

A statement refused because its connection had already ended reports that end: `Cancellation/SESSION_TERMINATED` after a SessionTerminated notice, and `ProtocolFault` after a fault. It reports `Timeout` when the client closed the connection because a bound passed, and `ConnectionFailed` after any other end, including your own close. A statement a pool runs that fails before a connection is leased for it, refused or with the pool exhausted, is a span and a duration as well, named as its connection would name it.

A span ends when the statement's answer ends, including the last row of a query, or when its rows are closed, and a failed one has the status `ERROR`. The instrumentation scope is `io.mnemic:mnemic-client`, the client's package as Maven Central lists it, with the client's release as its version, which the client's module or its jar's manifest records.

## Metrics

| Metric | Unit | What it measures |
|---|---|---|
| `db.client.operation.duration` | s | Each statement, with the span's attributes but the batch size and the text. |
| `db.client.connection.count` | {connection} | A pool's connections by `db.client.connection.state`, `idle` or `used`: a connection being opened counts in neither, one leased, probed for a lease or reset on its return as `used`. |
| `db.client.connection.limit` | {connection} | The pool's most connections. |
| `db.client.connection.pending_requests` | {request} | Acquires waiting for a connection. |
| `db.client.connection.timeouts` | {timeout} | Acquires that gave up waiting. |
| `db.client.connection.create_time` | s | Opening a connection. |
| `db.client.connection.wait_time` | s | Obtaining a lease. |
| `db.client.connection.use_time` | s | Holding a lease. |
| `mnemic.client.server.wait_time` | s | How long a call of a pool of [several servers](several-servers.md) waited until a server fitted it, without opening the connection. `mnemic.client.access` is `write`, or `read` for a query that may go to a server that only reads. `error.type` is `NoServer` for a call that found none. |
| `mnemic.client.server.moves` | {move} | How often a call went on at another server than its attempt before. |
| `mnemic.client.server.writable_changes` | {change} | How often a pool saw another server take over the writes. |
| `mnemic.client.unknown_outcomes` | {call} | Calls of a pool of several servers that failed with a `TransactionOutcomeUnknownException`. A lost `COMMIT` the pool [settled](several-servers.md#when-the-outcome-is-unknown) is none. |

With [several servers](several-servers.md), each attempt at a statement is an operation of its own, and the pool has the `db.client.connection.*` metrics for each server by itself. `server.address` and `server.port` name the server. The `mnemic.client.*` metrics carry `db.system.name` and name no server and no database. Pools whose attributes are all the same are one measurement, added up.

A pool's metrics carry `db.client.connection.pool.name`, by default the host, port and database, or the `PoolOptions`' `name`. They also carry `db.system.name`, `db.namespace`, `server.address` and `server.port`, and report to the `Instrumentation` of the pool's connection options:

```java title="src/main/java/Main.java"
import io.mnemic.client.ConnectionOptions;
import io.mnemic.client.ConnectionPool;
import io.mnemic.client.Mnemic;
import io.mnemic.client.PoolOptions;
import io.mnemic.client.opentelemetry.MnemicTelemetry;
import io.opentelemetry.sdk.OpenTelemetrySdk;
import io.opentelemetry.sdk.metrics.SdkMeterProvider;
import io.opentelemetry.sdk.metrics.data.MetricData;
import io.opentelemetry.sdk.testing.exporter.InMemoryMetricReader;

public class Main {
    public static void main(String[] args) {
        InMemoryMetricReader reader = InMemoryMetricReader.create();
        SdkMeterProvider metering = SdkMeterProvider.builder().registerMetricReader(reader).build();
        try (OpenTelemetrySdk sdk = OpenTelemetrySdk.builder().setMeterProvider(metering).build()) {
            ConnectionOptions connection = ConnectionOptions.builder()
                    .instrumentation(MnemicTelemetry.builder(sdk).recordQueryText(true).build())
                    .build();
            PoolOptions options = PoolOptions.builder().name("shop").connection(connection).build();
            try (ConnectionPool pool = Mnemic.pool(System.getenv("MNEMIC_URL"), options)) {
                pool.execute("""
                        FROM [Shop].[Products]
                        SELECT [Sku]""");
                reader.collectAllMetrics().stream()
                        .map(metric -> metric.getName() + " " + metric.getUnit())
                        .sorted()
                        .forEach(System.out::println);
            }
        }
    }
}
```

It prints:

```text
db.client.connection.count {connection}
db.client.connection.create_time s
db.client.connection.limit {connection}
db.client.connection.pending_requests {request}
db.client.connection.use_time s
db.client.connection.wait_time s
db.client.operation.duration s
```

## Telemetry of your own

`MnemicTelemetry` is one `Instrumentation`, the interface `ConnectionOptions.instrumentation` takes, which you implement to report elsewhere:

- The client calls `startOperation` on the thread that runs each statement, and each batch as one, with an `OperationInfo` holding the values above. Those are its `name()`, as `db.operation.name` names it, the `database()`, the `serverAddress()` and `serverPort()`, its `text()` and a batch's `batchSize()`.
- The `Operation` it returns is ended once, with the failure the application receives or `null`. It may be ended on another thread, since a query ends with its rows, so it keeps what it needs itself.
- `startPool` is called when a pool is made, and once for each other server it connects to, with a `PoolInfo` of its name, address, port, database, `maxSize()` and `counts()`, the pool's statistics when they are read.
- The `PoolInstruments` it returns hears each connection opened, each wait for a lease and each lease's use, and each acquire that timed out, until the pool closes it.
- `startServerGroup` is called when a pool is made too. The `ServerGroupInstruments` it returns hears what a pool of several servers measures of its choices, the four `mnemic.client.*` metrics above. It returns `null` by default.
- An implementation must not throw, since what it throws reaches the application.

```java title="src/main/java/Main.java"
import io.mnemic.client.Connection;
import io.mnemic.client.ConnectionOptions;
import io.mnemic.client.Instrumentation;
import io.mnemic.client.Mnemic;
import java.time.Duration;

public class Main {
    public static void main(String[] args) {
        Instrumentation printed = new Instrumentation() {
            @Override
            public Operation startOperation(OperationInfo operation) {
                long started = System.nanoTime();
                return failure -> {
                    String outcome = failure == null ? "done" : failure.getClass().getSimpleName();
                    long took = Duration.ofNanos(System.nanoTime() - started).toMillis();
                    System.out.println(operation.name() + ": " + outcome + " after " + took
                            + " ms");
                };
            }

            @Override
            public PoolInstruments startPool(PoolInfo pool) {
                return new PoolInstruments() {
                    @Override
                    public void connectionCreated(Duration time) {}

                    @Override
                    public void acquireWaited(Duration time) {}

                    @Override
                    public void connectionUsed(Duration time) {}

                    @Override
                    public void acquireTimedOut() {}

                    @Override
                    public void close() {}
                };
            }
        };
        ConnectionOptions options = ConnectionOptions.builder().instrumentation(printed).build();
        try (Connection shop = Mnemic.connect(System.getenv("MNEMIC_URL"), options)) {
            shop.execute("""
                    FROM [Shop].[Products]
                    SELECT [Sku]""");
        }
    }
}
```

It prints:

```text
FROM: done after <n> ms
```

## See also

- [Telemetry](../conventions.md#telemetry)
- [The pool](pooling.md)
- [Operations](../../operations.md)
