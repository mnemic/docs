# Telemetry

Record a span and a duration for every statement, and your pools' connections, with the OpenTelemetry API installed.

These examples run on the sample database your [README](README.md#the-examples-collections) created.

## Report to OpenTelemetry

Install the client's OpenTelemetry extra, and the SDK this example reports to:

```shell
pip install "mnemic[otel]" opentelemetry-sdk
```

`mnemic[otel]` installs `opentelemetry-api`, all the client needs. The client finds the API when your application has it, and records nothing without it, at no cost. It reports to the tracer and meter providers your application sets, as every OpenTelemetry instrumentation does, so what it records goes where your SDK sends it. This example keeps the spans in memory with `opentelemetry-sdk`, the reference SDK:

```python
import os

from opentelemetry import trace
from opentelemetry.sdk.trace import TracerProvider
from opentelemetry.sdk.trace.export import SimpleSpanProcessor
from opentelemetry.sdk.trace.export.in_memory_span_exporter import InMemorySpanExporter

import mnemic

exporter = InMemorySpanExporter()
provider = TracerProvider()
provider.add_span_processor(SimpleSpanProcessor(exporter))
trace.set_tracer_provider(provider)

with mnemic.connect(os.environ["MNEMIC_URL"]) as shop:
    rows = shop.query(
        """
        FROM [Shop].[Customers]
        SELECT [Id]
        """
    )
    list(rows)

for span in exporter.get_finished_spans():
    print(span.attributes["db.system.name"], span.attributes["db.operation.name"], span.kind.name)
```

It prints:

```text
mnemic FROM CLIENT
```

## Spans

The client's instrumentation scope is its package, `mnemic`, with the client's release as its version. Each statement is a client span, the child of the span current when the statement is sent:

- A span is named by its operation and its target, such as `INSERT shop`. The target is the database, or on a server-level connection the server as a URL writes it, `host:port`, with an IPv6 address in brackets, such as `LIST [::1]:5150`.
- The target alone names a statement that begins with no keyword.
- A batch of two or more statements is one span: `BATCH INSERT shop` when every statement begins with the keyword `INSERT`, written the same, and `BATCH shop` otherwise.
- A batch of one statement is that statement's span, and an empty batch, which sends nothing, is still a `BATCH` span of size 0.

The attributes follow OpenTelemetry's semantic conventions for database clients, version 1.45.0, as every Mnemic client names them ([telemetry](../conventions.md#telemetry)):

| Attribute | Value |
|---|---|
| `db.system.name` | `mnemic` |
| `db.namespace` | The database, absent on a server-level connection. |
| `db.operation.name` | The statement's leading keyword as the statement writes it, in its own case, past comments and the white space MQL skips, U+0020 and U+0009 to U+000D ([a statement's first word](../conventions.md#a-statements-first-word)). It is the ASCII letters and `_` its first word begins with, such as `FROM`, `insert` or `BEGIN`, and `SUBSCRIBE` for `SUBSCRIBE1`. It is absent for a statement that begins with no word, as one does that begins with a digit or with any other character, a no-break space or an ideographic space among them. A batch's is `BATCH`, or `BATCH` and its statements' keyword. |
| `db.operation.batch.size` | The number of statements of a batch of two or more, and `0` for an empty batch, on the span only. |
| `server.address`, `server.port` | The host as the URL writes it, an IPv6 address without its brackets, and the port of the URL. |
| `error.type` | `<Class>/<CODE>` for an error the server answered, including a SessionTerminated notice that failed the statement, such as `Conflict/TX_CONFLICT_FWW`, `Cancellation/CANCELLED` or `Cancellation/SESSION_TERMINATED`. Otherwise `Cancelled`, `Timeout`, `ConnectionFailed`, `ProtocolFault`, `PoolExhausted`, `NoServer`, `Refused` or `_OTHER`, as the conventions list them. |
| `db.response.status_code` | The code of an error the server answered, and `SESSION_TERMINATED` for a statement a SessionTerminated notice failed. |
| `db.query.text` | The statement's text, only with `trace_query_text=True`. It holds the parameters' names, never their values. A batch's is the text all its statements have, or their texts joined by `; `, and an empty batch has none. |

A span ends when the statement's answer ends, including the last row of a query.

### A statement the client refuses

A statement the client refuses before sending it is an operation like any other, a span and a duration, whose `error.type` says why the client refused it ([telemetry](../conventions.md#telemetry)):

- `Refused` for what it holds, for a limit, or on something the application finished. Examples are a value strict UTF-8 cannot carry or outside its type's range, and a connection that used every request identifier. Others are a pool the application closed, a lease it gave back, including the transaction a lease made, and a transaction that ended.
- How its connection ended, when it had ended before the statement. This includes the statement the connection's end kept from being written and a transaction's `COMMIT`.
- `Cancellation/SESSION_TERMINATED`, with `db.response.status_code` `SESSION_TERMINATED`, after a SessionTerminated notice, whatever ended the connection behind it.
- `ProtocolFault` after the client faulted the connection.
- `Timeout` after the client closed the connection: a cancelled request's answer did not arrive within the cancellation grace, a reset was not answered within its `timeout`, or a pool's probe or reset took longer than the pool's bound.
- `ConnectionFailed` after the server's stream ended, the network failed, a reset or a written `ROLLBACK` was answered with an error, after which the client closes the connection, or the rows a cancelled request held passed `cancel_row_bytes`.
- `ConnectionFailed` also after the application closed the connection, including a reset whose asyncio task was cancelled, inside an `asyncio.timeout` too, since the client cannot tell that from any other cancellation. Give the reset its `timeout` instead.

A statement whose connection was closed under it before its answer has the `error.type` `ConnectionFailed`. A statement, a batch or a transaction run on a pool that leases it no connection is an operation too, with the pool's failure. It is `Refused` for a pool the application closed, `PoolExhausted` for one that leased none within its wait, and `NoServer` when [no server fitted](several-servers.md#when-no-server-fits). A transaction's operation is then its `BEGIN TRANSACTION`, which it never sent.

An empty batch leases nothing, so it returns an empty list, a `BATCH` of size 0, on any pool. A lease given back refuses it, a `BATCH` of size 0 that is `Refused`, as it refuses every statement.

## Metrics

| Metric | Unit | What it measures |
|---|---|---|
| `db.client.operation.duration` | s | Each statement, and each batch as one operation, with the span's attributes but `db.query.text` and `db.operation.batch.size`. |
| `db.client.connection.count` | {connection} | A pool's connections by `db.client.connection.state`, `idle` or `used`. |
| `db.client.connection.limit` | {connection} | The pool's `max_size`. |
| `db.client.connection.pending_requests` | {request} | Leases waiting for a connection. |
| `db.client.connection.timeouts` | {timeout} | Leases that gave up waiting. |
| `db.client.connection.create_time` | s | Opening a connection. |
| `db.client.connection.wait_time` | s | Obtaining a lease. |
| `db.client.connection.use_time` | s | Holding a lease. |
| `mnemic.client.server.wait_time` | s | The wait of a pool's call until a server fitted it, without opening the connection. |
| `mnemic.client.server.moves` | {move} | Calls that went on at another server than their attempt before. |
| `mnemic.client.server.writable_changes` | {change} | Times a pool saw another server take over the writes. |
| `mnemic.client.unknown_outcomes` | {call} | A pool's calls that raised a `TransactionOutcomeUnknownError`. |

A pool's metrics carry `db.client.connection.pool.name`, by default the host, port and database, or the pool's `name`. They also carry the `db.system.name`, `db.namespace`, `server.address` and `server.port` of its connections:

```python
import os

import mnemic

with mnemic.ConnectionPool(os.environ["MNEMIC_URL"], name="shop", trace_query_text=True) as pool:
    customers = pool.execute(
        """
        FROM [Shop].[Customers]
        SELECT [Id]
        """
    )
    print(pool.name, customers.row_count)
```

It prints:

```text
shop 3
```

The `mnemic.client.*` metrics are those of a pool's servers, which matter with [several of them](several-servers.md). They carry `db.system.name` and name no server, no database and no pool:

- `mnemic.client.server.wait_time` has an attribute `mnemic.client.access`, `read` for a [declared read](several-servers.md#choose-where-reads-go) and `write` for everything else. A call that found no server has the `error.type` `NoServer`.
- `mnemic.client.unknown_outcomes` counts no `COMMIT` whose answer was lost and which the pool then [asked about](several-servers.md#when-another-server-takes-over) with success, and no question of your own by `transaction_outcome`.

## See also

- [Telemetry](../conventions.md#telemetry) — the names every client reports.
- [The pool](pooling.md) — the pools whose connections the metrics count.
