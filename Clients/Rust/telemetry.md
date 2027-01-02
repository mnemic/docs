# Telemetry

Report a span and a duration for every statement, and the connections of each pool, to OpenTelemetry or to telemetry of your own.

These examples run on the sample database your [README](README.md#the-examples-collections) created.

## Report to OpenTelemetry

The crate `mnemic-opentelemetry` reports the client to OpenTelemetry. Add it with OpenTelemetry's API, and its SDK with the in-memory exporters these examples print from:

```shell
cargo add mnemic-opentelemetry opentelemetry
cargo add opentelemetry_sdk --features testing
```

`OpenTelemetry::new()` makes the `mnemic::telemetry::Telemetry` that `Config::with_telemetry` takes. It reports to the global tracer and meter providers the program set, as every OpenTelemetry instrumentation does:

```rust title="src/main.rs"
use std::env;

use mnemic::{Config, Connection};
use mnemic_opentelemetry::OpenTelemetry;
use opentelemetry_sdk::trace::{InMemorySpanExporter, SdkTracerProvider};

#[tokio::main]
async fn main() -> Result<(), Box<dyn std::error::Error>> {
    let exporter = InMemorySpanExporter::default();
    let tracer = SdkTracerProvider::builder()
        .with_simple_exporter(exporter.clone())
        .build();
    opentelemetry::global::set_tracer_provider(tracer);

    let config = Config::parse(&env::var("MNEMIC_URL")?)?.with_telemetry(OpenTelemetry::new());
    let shop = Connection::connect_with(&config).await?;
    shop.execute(
        "FROM [Shop].[Products]
         SELECT [Sku]",
    )
    .await?;
    shop.close().await?;

    for span in exporter.get_finished_spans()? {
        let operation = span.name.split(' ').next().unwrap_or_default();
        println!(
            "{operation} {:?} {}",
            span.span_kind,
            span.instrumentation_scope.name()
        );
    }
    Ok(())
}
```

It prints:

```text
FROM Client mnemic
```

- It is a crate of its own, so a program that does not depend on it builds no OpenTelemetry code.
- A `Config` without telemetry records nothing, at the cost of one comparison per statement.
- A pool reports through the telemetry of the `Config` it was made with.
- `OpenTelemetry::builder()` reports to other providers than the global ones, with `with_tracer_provider` and `with_meter_provider`, and `with_query_text(true)` records each statement's text.
- The tracer and the meter are the instrumentation scope `mnemic`, the client's crate as crates.io names it. Its version is the client's release, `mnemic::VERSION`, and its schema URL names the semantic conventions the telemetry follows, version 1.45.0 ([telemetry in every client](../conventions.md#telemetry)).

## Spans

Each statement is a client span, the child of the span current where the statement is sent. Its name is its operation and its target, the database, such as `INSERT shop`, or on a server-level connection the server's host and port as a URL writes them, such as `LIST db.example.com:5150` or `LIST [::1]:5150`. A statement that begins with no keyword is named by its target alone.

- A batch of two or more statements is one span, named `BATCH` and the keyword they all begin with, such as `BATCH INSERT shop`, or `BATCH shop` when their keywords differ. A batch of one statement is that statement's span, and an empty batch a `BATCH` of size 0.
- A transaction's `BEGIN TRANSACTION`, statements and `COMMIT` are spans of their own.
- On a pool, the span of a statement, of a batch and of the `BEGIN TRANSACTION` of each transaction attempt that takes a new lease starts before the pool leases a connection, so its duration holds the wait.
- Each is a span also when the pool leases none, with the pool's failure: `Refused` for a pool the program closed and `PoolExhausted` for one that leased no connection within its wait, its `BEGIN TRANSACTION` then never sent.
- A span ends when the statement's answer ends, including the last row of a query, and a failed one has the status `Error`.

The attributes follow OpenTelemetry's semantic conventions for database clients:

| Attribute | Value |
|---|---|
| `db.system.name` | `mnemic` |
| `db.namespace` | The database. Absent on a server-level connection. |
| `db.operation.name` | The statement's leading keyword as the statement writes it, in its own case: the run of ASCII letters and `_` its first word begins with, such as `FROM`, `insert` or `BEGIN`, and `SUBSCRIBE` for `SUBSCRIBE1`. The first word is read past comments and the white space MQL skips, U+0020 and U+0009 to U+000D ([a statement's first word](../conventions.md#a-statements-first-word)). For a batch of two or more statements, `BATCH` and their shared keyword, or `BATCH` alone. Absent for a statement that begins with no word, as one does that begins with a digit or with any other white space, such as a no-break space. |
| `db.operation.batch.size` | The number of statements of a batch of two or more, and `0` for an empty batch. On the span only. |
| `server.address`, `server.port` | The host as the URL writes it, an IPv6 address without its brackets, and the port. |
| `error.type` | A failed statement's error class and code, such as `Conflict/TX_CONFLICT_FWW` or `Cancellation/CANCELLED`, or for a failure the server did not answer one of the values below. A SessionTerminated notice's is `Cancellation/SESSION_TERMINATED`, which every statement after the notice reports too. |
| `db.response.status_code` | A failed statement's error code, when the server answered with one, and `SESSION_TERMINATED` for a statement a SessionTerminated notice failed or that was sent after it. |
| `db.query.text` | The statement's text, only with `with_query_text(true)`. It holds the parameters' names, never their values. A batch's is the text all its statements share, or their texts joined by `; `. |

| `error.type` | The failure |
|---|---|
| `Cancelled` | The program gave the statement up, dropping its future or its rows, and the client settled it without a server error. |
| `Timeout` | A bound passed without a server error: the statement's own timeout, opening the connection, its TLS handshake, the Connect's answer, a cancelled statement's grace, a pool's probe or reset. Or a cancelled statement's grace had closed the connection before the statement. |
| `ConnectionFailed` | The connection could not be opened, or it ended before the answer, as when the rows held after a cancel passed their bound. Or it had ended before the statement in any other way: its stream ending, the transport failing, a reset the server refused, those held rows, or the program closing it. |
| `ProtocolFault` | The client faulted the connection on a frame the protocol forbids, before the answer or before the statement. |
| `PoolExhausted` | The pool leased no connection within its wait. |
| `NoServer` | No server fits the call among [several servers](several-servers.md#when-no-server-fits). |
| `Refused` | The client refused the statement or a value before sending it: a value it cannot bind, a frame over the limit in force, a connection that used every request identifier and has not ended, or a closed pool. The statement is a span and a duration all the same. |
| `_OTHER` | Any other failure. |

`mnemic::telemetry::error_type(&error)` gives the `error.type` and the code of any failure, for a program's own records.

## Metrics

| Metric | Unit | What it measures |
|---|---|---|
| `db.client.operation.duration` | s | Each statement, a batch as one, with the span's attributes but `db.query.text` and `db.operation.batch.size`. |
| `db.client.connection.count` | {connection} | A pool's connections by `db.client.connection.state`: `idle`, or `used` for one leased, being probed for a lease or being reset on its return. One being opened counts in neither. |
| `db.client.connection.limit` | {connection} | The pool's most connections. |
| `db.client.connection.pending_requests` | {request} | Leases waiting for a connection. |
| `db.client.connection.timeouts` | {timeout} | Leases that gave up waiting. |
| `db.client.connection.create_time` | s | Opening a connection. |
| `db.client.connection.wait_time` | s | Obtaining a lease. |
| `db.client.connection.use_time` | s | Holding a lease. |

A pool that works with [several servers](several-servers.md) reports how its calls fared too:

| Metric | Unit | What it measures |
|---|---|---|
| `mnemic.client.server.wait_time` | s | How long each attempt of a call waited until a server fitted it, by `mnemic.client.access`: `read` for a declared read and `write` for everything else. One that found none has `error.type` `NoServer`. |
| `mnemic.client.server.moves` | {move} | Attempts that went on at another server than the one before them. |
| `mnemic.client.server.writable_changes` | {change} | Times another server took over the writes. |
| `mnemic.client.unknown_outcomes` | {call} | Calls that failed with an [unknown outcome](transactions.md#unknown-commit-outcomes), and rows that broke off with one, of a pool with one server too. A `COMMIT` the pool asked about and got an answer for is none. |

Beside those attributes they carry `db.system.name` alone, neither a server nor a database.

The metrics of a pool's connections carry `db.client.connection.pool.name`, by default the host, port and database, or the name `PoolConfig::with_name` gives. They also carry `db.system.name`, the `db.namespace` of its connections, and the `server.address` and `server.port` of the first server its `Config` names:

```rust title="src/main.rs"
use std::env;

use mnemic::{Config, Pool, PoolConfig};
use mnemic_opentelemetry::OpenTelemetry;
use opentelemetry_sdk::metrics::{InMemoryMetricExporter, PeriodicReader, SdkMeterProvider};

#[tokio::main]
async fn main() -> Result<(), Box<dyn std::error::Error>> {
    let exporter = InMemoryMetricExporter::default();
    let meters = SdkMeterProvider::builder()
        .with_reader(PeriodicReader::builder(exporter.clone()).build())
        .build();

    let telemetry = OpenTelemetry::builder()
        .with_meter_provider(&meters)
        .with_query_text(true)
        .build();
    let config = Config::parse(&env::var("MNEMIC_URL")?)?.with_telemetry(telemetry);
    let pool = Pool::with_config(PoolConfig::new(config).with_name("shop"))?;
    pool.execute(
        "FROM [Shop].[Products]
         SELECT [Sku]",
    )
    .await?;

    meters.force_flush()?;
    let mut names = Vec::new();
    for metrics in exporter.get_finished_metrics()? {
        for scope in metrics.scope_metrics() {
            for metric in scope.metrics() {
                names.push(format!("{} {}", scope.scope().name(), metric.name()));
            }
        }
    }
    names.sort();
    names.dedup();
    println!("{}", names.join("\n"));
    pool.close().await;
    Ok(())
}
```

It prints:

```text
mnemic db.client.connection.count
mnemic db.client.connection.create_time
mnemic db.client.connection.limit
mnemic db.client.connection.pending_requests
mnemic db.client.connection.use_time
mnemic db.client.connection.wait_time
mnemic db.client.operation.duration
```

## Telemetry of your own

`mnemic::telemetry::Telemetry` is the trait the client calls, which you implement to report to anything else. An implementation is `Send`, `Sync` and `'static`, since every connection and pool made with the `Config` shares it. It has two methods:

- `operation`, called once for each statement and batch, before it is sent, on the task or thread that sends it, and on a pool before the lease is waited for. So it can read the context the statement is sent in, as `mnemic-opentelemetry` reads the current span. Its `mnemic::telemetry::Operation` holds the attributes above, including `db.query.text`, which an implementation records only when its application opts in, and its `span_name()`.
- `operation` returns a `Box<dyn OperationRecord>`, whose `end` the client calls exactly once, on whichever thread its answer ended on. It passes `None` when the operation succeeded and its failure otherwise, and an operation the program gave up, by dropping its future or its rows, ends with an `Error::Cancelled`.
- `pool`, called once for each pool, with the `PoolInfo` that names it in metrics and a `PoolStatsSource`. That function reads the pool's `PoolStats` whenever a metric is collected, and returns `None` once the pool is gone.
- `pool` returns a `Box<dyn PoolRecord>`, which is told of each connection opened, with how long it took, each lease's wait and how long it held its connection, and each lease that gave up waiting. Its methods `server_waited`, `server_moved`, `writable_changed` and `outcome_unknown` are told what the metrics of several servers above measure. They do nothing unless you write them.

This one prints each statement's operation and how it ended:

```rust title="src/main.rs"
use std::env;
use std::time::Duration;

use mnemic::telemetry::{
    Operation, OperationRecord, PoolInfo, PoolRecord, PoolStatsSource, Telemetry, error_type,
};
use mnemic::{Config, Connection, Error};

/// Prints each operation as it ends.
struct Printed;

impl Telemetry for Printed {
    fn operation(&self, operation: &Operation<'_>) -> Box<dyn OperationRecord> {
        let name = operation.span_name();
        Box::new(Named(name.split(' ').next().unwrap_or_default().to_owned()))
    }

    fn pool(&self, _pool: &PoolInfo, _stats: PoolStatsSource) -> Box<dyn PoolRecord> {
        Box::new(NoPool)
    }
}

/// One operation, named by its leading keyword.
struct Named(String);

impl OperationRecord for Named {
    fn end(self: Box<Self>, error: Option<&Error>) {
        let ended = error.map_or_else(|| "ok".to_owned(), |e| error_type(e).0.into_owned());
        println!("{}: {ended}", self.0);
    }
}

/// Records nothing of a pool.
struct NoPool;

impl PoolRecord for NoPool {
    fn connection_created(&self, _took: Duration) {}
    fn lease_waited(&self, _waited: Duration) {}
    fn lease_used(&self, _held: Duration) {}
    fn lease_timed_out(&self) {}
}

#[tokio::main]
async fn main() -> Result<(), Box<dyn std::error::Error>> {
    let config = Config::parse(&env::var("MNEMIC_URL")?)?.with_telemetry(Printed);
    let shop = Connection::connect_with(&config).await?;
    shop.execute(
        "FROM [Shop].[Products]
         SELECT [Sku]",
    )
    .await?;
    let again = "INSERT INTO [Shop].[Products]
                   ([Sku]: 'ELE-2001', [Name]: 'Again', [Price]: 1, [Stock]: 1)";
    let _ = shop.execute(again).await;
    shop.close().await?;
    Ok(())
}
```

It prints:

```text
FROM: ok
INSERT: User/UNIQUE_VIOLATION
```

`mnemic::telemetry::error_type(&error)` gives a failure's `error.type` and `db.response.status_code`.

## See also

- [Client conventions](../conventions.md#telemetry) — the spans and metrics every client reports
- [The pool](pooling.md) — the connections a pool's metrics count
- [Errors](errors.md) — the failures `error.type` names
