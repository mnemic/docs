# Telemetry

With the OpenTelemetry API installed, the client records a span and a duration for every statement, and a client's pool reports its connections.

These examples run on the sample database your [README](README.md#the-examples-collections) created. Install the API, and for this page's first example the SDK's tracing package too:

```shell
npm install @opentelemetry/api @opentelemetry/sdk-trace-base
```

## Report to OpenTelemetry

The client finds `@opentelemetry/api` when the application has it and records nothing without it, at no cost. It reports to the tracer and meter providers the application registers, as every OpenTelemetry instrumentation does:

```ts
import { trace } from '@opentelemetry/api';
import {
  BasicTracerProvider,
  InMemorySpanExporter,
  SimpleSpanProcessor,
} from '@opentelemetry/sdk-trace-base';
import { createClient } from '@mnemic/client';

const exporter = new InMemorySpanExporter();
const provider = new BasicTracerProvider({ spanProcessors: [new SimpleSpanProcessor(exporter)] });
trace.setGlobalTracerProvider(provider);

await using shop = createClient(process.env['MNEMIC_URL'] ?? '');
await shop.query(`FROM [Shop].[Products]
SELECT [Sku]`).all();

for (const span of exporter.getFinishedSpans()) {
  console.log(span.name, span.attributes['db.operation.name'], span.attributes['db.namespace']);
}
```

It prints:

```text
FROM shop FROM shop
```

## Spans

Each operation is a client span, the child of the context active when it is sent. Its name is its operation and its database, such as `INSERT shop`. On a server-level connection it is its operation and the server's address and port, such as `LIST db.example.com:5150`, with an IPv6 address in brackets, such as `LIST [::1]:5150`. Its attributes follow OpenTelemetry's semantic conventions for database clients, version 1.45.0, as every Mnemic client sets them ([client conventions](../conventions.md#telemetry)):

| Attribute | Value |
|---|---|
| `db.system.name` | `mnemic` |
| `db.namespace` | The database. It is absent on a server-level connection. |
| `db.operation.name` | The statement's leading keyword as the statement writes it, in its own case, such as `FROM`, `insert` or `BEGIN`. It is read past comments and the white space MQL skips, U+0020 and U+0009 to U+000D ([a statement's first word](../conventions.md#a-statements-first-word)). It is the run of ASCII letters and `_` its first word begins with, so `SUBSCRIBE1` is `SUBSCRIBE`. Absent for a statement that begins with no word, as one does that begins with a digit or with any other white space, such as U+00A0 or U+3000. |
| `db.operation.batch.size` | The number of statements of a batch of two or more, and `0` for an empty batch. |
| `server.address`, `server.port` | The host as the connection string writes it, an IPv6 address without its brackets, and its port. |
| `error.type` | Why the operation failed ([what `error.type` holds](#what-errortype-holds)). |
| `db.response.status_code` | A failed statement's error code, `SESSION_TERMINATED` for one the server's termination notice failed. |
| `db.query.text` | The statement's text, only with `telemetry: { captureQueryText: true }`. It holds the parameters' names, never their values. A batch's is the text all its statements have, or their texts separated by `; `. |

The instrumentation scope is `@mnemic/client`, with the client's release as its version.

### What `error.type` holds

| `error.type` | When |
|---|---|
| The server error's class and code, such as `Conflict/TX_CONFLICT_FWW` | The server failed the statement, including a cancellation it answered, `Cancellation/CANCELLED`, and its termination notice, `Cancellation/SESSION_TERMINATED`. |
| `Cancelled` | The application cancelled the statement, and the client settled it itself. |
| `Timeout` | A `TimeoutError` signal of the application's, such as `AbortSignal.timeout()`, ended the statement, or a bound of the client's passed. |
| `ConnectionFailed` | A `MnemicConnectionError` for any other reason: the connection could not be opened, or it ended. |
| `ProtocolFault` | A `MnemicProtocolError`: a server frame broke the protocol. |
| `PoolExhausted` | The pool leased no connection within `acquireTimeout`. |
| `NoServer` | None of several servers fitted the call within `selectTimeoutMs`. |
| `Refused` | The client refused the statement or a value before sending it, for what it holds, for a limit or on a handle the application finished. |
| `_OTHER` | Any other failure. |

### When a span ends

A span ends when the statement's answer ends, including the last row of a query. A query whose loop the application left early ends as `Cancelled` when the client withdrew it before sending it, or when its answer marked the rows read a prefix. It ends with the server's class and code when the server answered the cancel with an error.

### Statements the client refuses

A statement the client refuses before it is sent is an operation like any other, with a span and a duration ([client conventions](../conventions.md#telemetry)). One refused for what it holds, for a limit or on a handle the application finished ends as `Refused`:

- A `SUBSCRIBE` that `subscribe` cannot run.
- A value outside its type's range, or text that is not strict UTF-8.
- A frame longer than the protocol's limit.
- A statement on a connection that used every request identifier, which has not ended but takes no further request.
- A statement on a client the application closed, on a lease it gave back, including a transaction or a batch run on it, or on a transaction that ended.

One whose signal aborted before it was sent ends as `Cancelled`, or as `Timeout` for a `TimeoutError`.

### Statements on a connection that ended

A statement on a connection that had already ended reports that end, whatever ended it:

| What ended the connection | The span ends as |
|---|---|
| The server's termination notice, whatever came after it: the stream's end, a failing socket, a further frame or the application closing the connection | `Cancellation/SESSION_TERMINATED`, with `SESSION_TERMINATED` as its status code |
| The client, faulting the connection on a frame the protocol forbids | `ProtocolFault` |
| The client, closing it because a cancelled statement's grace passed | `Timeout` |
| Any other end: the server's stream ending, the socket failing, a reset the server refused, the rows of a cancelled statement passing `cancelledRowsLimit`, or the application closing the connection | `ConnectionFailed` |

### Calls the pool leases no connection for

A client's call that the pool leases no connection for is an operation too. It ends as `PoolExhausted` when every connection stayed leased past `acquireTimeout`, as `Refused` once the application closed the client, or with the failure of the connection the pool opened for it. For a client's `transaction`, that operation is its `BEGIN TRANSACTION`.

With [several servers](several-servers.md), each attempt at a statement is an operation of its own, and `server.address` and `server.port` name the server it ran on. Each server has a pool of its own in the metrics, named by its address unless `poolName` names them all.

### Batches

A [batch](transactions.md#batches) of two or more statements is one operation: one span from its `BEGIN TRANSACTION` to its `COMMIT` or `ROLLBACK`, and no span for each statement inside it. Its span is named `BATCH` and the keyword every statement begins with, such as `BATCH INSERT shop`, or `BATCH shop` when they differ. A batch of one statement is reported as that statement. An empty batch, which sends nothing and leases no connection, is reported as a `BATCH` of size 0.

## Metrics

| Metric | Unit | What it measures |
|---|---|---|
| `db.client.operation.duration` | s | Each operation, a batch as one, with the span's attributes but the query text and the batch size. |
| `db.client.connection.count` | {connection} | A client's connections by `db.client.connection.state`, `idle` or `used`. A connection leased, probed for a lease or being reset on its return is `used`, and one being opened is neither. |
| `db.client.connection.limit` | {connection} | The pool's `maxConnections`. |
| `db.client.connection.pending_requests` | {request} | Leases waiting for a connection. |
| `db.client.connection.timeouts` | {timeout} | Leases that gave up waiting. |
| `db.client.connection.create_time` | s | Opening a connection. |
| `db.client.connection.wait_time` | s | Obtaining a lease. |
| `db.client.connection.use_time` | s | Holding a lease. |
| `mnemic.client.server.wait_time` | s | How long a call of a client of [several servers](several-servers.md) waited until one fitted it, without the opening of a connection. `mnemic.client.access` is `read` for a declared read and `write` for everything else. A call that found none has the `error.type` `NoServer`. |
| `mnemic.client.server.moves` | {move} | How often a call went on at another server than its attempt before. |
| `mnemic.client.server.writable_changes` | {change} | How often the client saw another server take over the writes. |
| `mnemic.client.unknown_outcomes` | {call} | Calls that failed without anybody knowing whether their work took effect. |

The pool's metrics carry `db.client.connection.pool.name`, the host, port and database by default, or `telemetry.poolName`, with `db.system.name`, and the `db.namespace`, `server.address` and `server.port` of the pool's connections. The `mnemic.client.*` metrics carry only `db.system.name`, since the servers of a group come and go.

## Options

`telemetry: { api: false }` turns telemetry off. A Cloudflare Worker, whose bundle has no package to find at run time, passes the API instead:

```ts
import * as api from '@opentelemetry/api';
import { createClient } from '@mnemic/client';

await using shop = createClient(process.env['MNEMIC_URL'] ?? '', {
  telemetry: { api, captureQueryText: true, poolName: 'shop' },
});
const customers = await shop.query(`FROM [Shop].[Customers]
SELECT [Name]`).all();
console.log(customers.length);
```

It prints:

```text
3
```

## See also

- [Telemetry in every client](../conventions.md#telemetry) — the spans and metrics every client records.
- [The pool](pooling.md) — the connections the pool's metrics count.
