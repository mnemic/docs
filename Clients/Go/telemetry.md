# Telemetry

Report the client's statements to OpenTelemetry as spans and durations, and a pool's connections as metrics.

These examples run on the sample database your [README](README.md#the-examples-collections) created.

## Report to OpenTelemetry

The module `mnemic.io/go/otel` reports the client to OpenTelemetry. Add it to your module, with the OpenTelemetry SDK, whose in-memory exporter and manual reader these examples report to:

```shell
go get mnemic.io/go/otel go.opentelemetry.io/otel/sdk go.opentelemetry.io/otel/sdk/metric
```

`mnemic.io/go/otel` is a module of its own, so a program that does not import it pulls no OpenTelemetry code. `New()` makes the `mnemic.Telemetry` a `Config` or a `PoolConfig` takes. It reports to the tracer and meter providers your program sets, as every OpenTelemetry instrumentation does, here the SDK's:

```go title="main.go"
package main

import (
	"context"
	"fmt"
	"log"
	"os"

	"go.opentelemetry.io/otel"
	sdktrace "go.opentelemetry.io/otel/sdk/trace"
	"go.opentelemetry.io/otel/sdk/trace/tracetest"

	mnemic "mnemic.io/go"
	mnemicotel "mnemic.io/go/otel"
)

func main() {
	exporter := tracetest.NewInMemoryExporter()
	otel.SetTracerProvider(sdktrace.NewTracerProvider(sdktrace.WithSyncer(exporter)))

	cfg, err := mnemic.ParseConfig(os.Getenv("MNEMIC_URL"))
	if err != nil {
		log.Fatal(err)
	}
	cfg.Telemetry = mnemicotel.New()

	ctx := context.Background()
	shop, err := mnemic.ConnectConfig(ctx, cfg)
	if err != nil {
		log.Fatal(err)
	}
	defer shop.Close()
	_, err = mnemic.QueryAs[string](ctx, shop, `
		FROM [Shop].[Products]
		SELECT [Sku]`)
	if err != nil {
		log.Fatal(err)
	}

	for _, span := range exporter.GetSpans() {
		for _, attribute := range span.Attributes {
			if attribute.Key == "db.operation.name" {
				fmt.Println(span.SpanKind, attribute.Value.AsString())
			}
		}
	}
}
```

It prints:

```text
client FROM
```

A `Config` without telemetry records nothing, at the cost of one comparison per statement. `WithTracerProvider` and `WithMeterProvider` report to other providers than the global ones, and `WithQueryText` records each statement's text.

The tracer and the meter are the instrumentation scope `mnemic.io/go`, the client's module as Go's module registry lists it. The scope's version is the client's release as your program's build records it, `mnemic.Version()`. Its schema URL names the semantic conventions the telemetry follows, version 1.45.0 ([telemetry](../conventions.md#telemetry)).

## Spans

Each statement is a client span, the child of the span in the context the statement is given. It is named by its operation and its target, the database, such as `INSERT shop`. On a server-level connection the target is the server as a URL writes it, such as `LIST db.example.com:5150` or `LIST [::1]:5150`. A statement that begins with no keyword is named by its target alone, and `Operation.SpanName` gives the name.

A batch of two or more statements is one span, named `BATCH` and the keyword they all begin with, such as `BATCH INSERT shop`, or `BATCH shop` when their keywords differ. A batch of one statement is that statement's span, and an empty batch a `BATCH` of size 0. The attributes follow OpenTelemetry's semantic conventions for database clients:

| Attribute | Value |
|---|---|
| `db.system.name` | `mnemic` |
| `db.namespace` | The database. Absent on a server-level connection. |
| `db.operation.name` | The statement's leading keyword, in its own case, such as `FROM`, `insert` or `BEGIN`: the ASCII letters and `_` its first word begins with, past comments and the white space MQL skips ([a statement's first word](../conventions.md#a-statements-first-word)). `SUBSCRIBE` for `SUBSCRIBE1`. For a batch of two or more statements, `BATCH` and their shared keyword, or `BATCH` alone. |
| `db.operation.batch.size` | The number of statements of a batch of two or more, and `0` for an empty batch. On the span only. |
| `server.address`, `server.port` | The host as the URL writes it, an IPv6 address without its brackets, and the port of the URL. |
| `error.type` | A failed statement's error class and code, such as `Conflict/TX_CONFLICT_FWW` or `Cancellation/CANCELLED`, or for a failure the server did not answer one of the values below. |
| `db.response.status_code` | A failed statement's error code, when the server answered with one, and `SESSION_TERMINATED` or `SESSION_ENDED` for a statement the notice that ended the session failed, also one sent after it. |
| `db.query.text` | The statement's text, only with `WithQueryText`. It holds the parameters' names, never their values. A batch's is the text all its statements share, or their texts joined by `; `. |

`db.operation.name` is absent for a statement that begins with no word, as one does that begins with a digit, or with other white space such as a no-break space, which the server refuses.

| `error.type` | The failure |
|---|---|
| `Cancelled` | The program cancelled the statement's context, and the client settled it without a server error: it was withdrawn before it was written, or its query's rows stopped. |
| `Timeout` | A bound of the client's passed: opening the connection, its TLS handshake, the `Connect` answer or a cancelled statement's grace, a failure for which `errors.Is(err, mnemic.ErrTimeout)` holds. Or the deadline of the statement's context passed and the client settled it without a server error. Or such a bound, or a `Reset`'s deadline, had closed the connection before the statement. |
| `ConnectionFailed` | The connection could not be opened, or it ended before the answer. Or it had ended before the statement by no fault, notice or bound. That is the server's stream ending, the transport failing, a reset the server refused, or a failed `ROLLBACK`, which closes it. It is also the rows held after a cancel passing their bound, or the program closing it. |
| `ProtocolFault` | The client faulted the connection on a frame the protocol forbids, before the answer or before the statement. |
| `PoolExhausted` | The pool leased no connection within its wait. |
| `NoServer` | The pool found no server that fits the call ([when no server fits](several-servers.md#when-no-server-fits)). |
| `Refused` | The client refused the statement or a value before sending it ([what Refused covers](#what-refused-covers)). |
| `_OTHER` | Any other failure. |

### What Refused covers

The client refuses these before sending them, and each is an operation all the same, with its span and its duration:

- an argument that is no parameter, or text that is not strict UTF-8;
- a statement too long for one frame, also on a connection that ended;
- a statement on a connection that used every request identifier;
- a statement given to `Subscribe` that is no `SUBSCRIBE`;
- a statement on a closed pool, a released lease or a transaction it began, or on a transaction that ended;
- an isolation that is none.

A `Rollback` after the transaction ended, as a deferred one after `Commit`, sends nothing and is no operation. A statement on a connection whose session the server ended, by a SessionTerminated or SessionEnded notice, fails with that notice's `*mnemic.Error`, whatever ended the connection behind it, and is `Cancellation/SESSION_TERMINATED`. A span ends when the statement's answer ends, including the last row of a query, and a failed one has the status `Error`. `mnemic.ErrorType(err)` gives the `error.type` and the code of any failure, for your program's own records.

## Metrics

| Metric | Unit | What it measures |
|---|---|---|
| `db.client.operation.duration` | s | Each statement, a batch as one, with the span's attributes but `db.query.text` and `db.operation.batch.size`. |
| `db.client.connection.count` | {connection} | A pool's connections by `db.client.connection.state`: `idle`, or `used` for one leased, being probed for a lease or being reset on its return. One being opened counts in neither. |
| `db.client.connection.limit` | {connection} | The pool's `MaxConnections`. |
| `db.client.connection.pending_requests` | {request} | Leases waiting for a connection. |
| `db.client.connection.timeouts` | {timeout} | Leases that gave up waiting. |
| `db.client.connection.create_time` | s | Opening a connection. |
| `db.client.connection.wait_time` | s | Obtaining a lease. |
| `db.client.connection.use_time` | s | Holding a lease. |
| `mnemic.client.server.wait_time` | s | How long a pool's call waited until a server fitted it, without opening the connection, by `mnemic.client.access`: `read` for a [declared read](several-servers.md#choose-where-reads-go), `write` for everything else. A call that found none has the `error.type` `NoServer`. |
| `mnemic.client.server.moves` | {move} | Calls that went on at another server than their attempt before. |
| `mnemic.client.server.writable_changes` | {change} | How often a pool saw another server take over the writes. |
| `mnemic.client.unknown_outcomes` | {call} | A pool's calls that failed with an [unknown outcome](transactions.md#unknown-commit-outcomes). A lost `COMMIT` the pool settled is none. |

A pool's `db.client.connection.*` metrics carry `db.client.connection.pool.name`, by default the host, port and database, or the `PoolConfig`'s `Name`. They carry `db.system.name` too, and the `db.namespace`, `server.address` and `server.port` of the pool's connections. The `mnemic.client.*` metrics carry `db.system.name` and name no server, database or pool, since the servers of a group come and go. This program lists what one statement on a pool reports:

```go title="main.go"
package main

import (
	"context"
	"fmt"
	"log"
	"os"

	"go.opentelemetry.io/otel/sdk/metric"
	"go.opentelemetry.io/otel/sdk/metric/metricdata"

	mnemic "mnemic.io/go"
	mnemicotel "mnemic.io/go/otel"
)

func main() {
	reader := metric.NewManualReader()
	meters := metric.NewMeterProvider(metric.WithReader(reader))

	cfg, err := mnemic.ParsePoolConfig(os.Getenv("MNEMIC_URL"))
	if err != nil {
		log.Fatal(err)
	}
	cfg.Name = "shop"
	cfg.Telemetry = mnemicotel.New(mnemicotel.WithMeterProvider(meters), mnemicotel.WithQueryText())
	pool, err := mnemic.NewPoolConfig(cfg)
	if err != nil {
		log.Fatal(err)
	}
	defer pool.Close()

	ctx := context.Background()
	_, err = pool.Exec(ctx, `
		FROM [Shop].[Products]
		SELECT [Sku]`)
	if err != nil {
		log.Fatal(err)
	}
	var collected metricdata.ResourceMetrics
	if err := reader.Collect(ctx, &collected); err != nil {
		log.Fatal(err)
	}
	for _, scope := range collected.ScopeMetrics {
		for _, m := range scope.Metrics {
			fmt.Println(scope.Scope.Name, m.Name)
		}
	}
}
```

It prints:

```text
mnemic.io/go db.client.operation.duration
mnemic.io/go mnemic.client.server.wait_time
mnemic.io/go db.client.connection.count
mnemic.io/go db.client.connection.limit
mnemic.io/go db.client.connection.pending_requests
mnemic.io/go db.client.connection.create_time
mnemic.io/go db.client.connection.wait_time
mnemic.io/go db.client.connection.use_time
```

`db.client.connection.timeouts` and the other `mnemic.client.*` metrics appear once there is something to count.

## Telemetry of your own

`mnemic.Telemetry` is an interface of two methods, which `mnemic.io/go/otel` implements. Implement it yourself for another tracing or metrics library, or a log of your own:

- `StartOperation(ctx, op)` is called as each operation begins: a statement or a batch, on a connection, a lease or a pool, including a statement the client refused before sending it. It returns the function the client calls once, with the operation's error or `nil`, when the operation ends: when its answer ended, including the last row of a query.
- `Pool(info, stats)` is called once as a pool with this telemetry is made. It gets the pool's `mnemic.PoolInfo`, its `Name` and its connections' `Namespace`, `Address` and `Port`, and `stats`, which reads its `mnemic.PoolStats` whenever your program asks. It returns a `mnemic.PoolTelemetry`.

An operation's `op` is a `mnemic.Operation`, the conventions' attributes:

- `Name`, the `db.operation.name`, empty for a statement that begins with no keyword;
- `Namespace`, the database, empty on a server-level connection;
- `Address` and `Port`;
- `Text`, the statement's text, holding parameters' names and never their values, which only a program that opted in records;
- `Batch` and `BatchSize`, for a batch of two or more statements or of none.

`op.SpanName()` is the span's name, and `mnemic.ErrorType(err)` the `error.type` and the status code of the error the end receives. A `mnemic.PoolTelemetry`'s `Created`, `Waited` and `Used` receive how long a connection took to open, a lease to obtain one and a holder to give it back. Its `TimedOut` receives each lease that gave up waiting, and `Close` the pool's close. `ServerWaited`, `ServerMoved`, `WritableServerChanged` and `OutcomeUnknown` are the four `mnemic.client.*` metrics.

The client calls them, and the functions `StartOperation` returns, on the goroutines that run its operations, several at once. So an implementation is safe for concurrent use and returns quickly:

```go title="main.go"
package main

import (
	"context"
	"fmt"
	"log"
	"os"
	"sync"
	"time"

	mnemic "mnemic.io/go"
)

// recorder keeps a line and a duration for each operation that ended.
type recorder struct {
	mu        sync.Mutex
	lines     []string
	durations []time.Duration
}

func (r *recorder) StartOperation(ctx context.Context, op mnemic.Operation) func(error) {
	started := time.Now()
	return func(err error) {
		errorType, _ := mnemic.ErrorType(err)
		r.mu.Lock()
		defer r.mu.Unlock()
		r.lines = append(r.lines, fmt.Sprintf("%s %q", op.Name, errorType))
		r.durations = append(r.durations, time.Since(started))
	}
}

func (r *recorder) Pool(info mnemic.PoolInfo, stats func() mnemic.PoolStats) mnemic.PoolTelemetry {
	return poolRecorder{}
}

// poolRecorder records nothing of a pool.
type poolRecorder struct{}

func (poolRecorder) Created(time.Duration) {}
func (poolRecorder) Waited(time.Duration)  {}
func (poolRecorder) Used(time.Duration)    {}
func (poolRecorder) TimedOut()             {}
func (poolRecorder) Close()                {}

func (poolRecorder) ServerWaited(d time.Duration, read, found bool) {}
func (poolRecorder) ServerMoved()                                   {}
func (poolRecorder) WritableServerChanged()                         {}
func (poolRecorder) OutcomeUnknown()                                {}

func main() {
	cfg, err := mnemic.ParseConfig(os.Getenv("MNEMIC_URL"))
	if err != nil {
		log.Fatal(err)
	}
	record := &recorder{}
	cfg.Telemetry = record

	ctx := context.Background()
	shop, err := mnemic.ConnectConfig(ctx, cfg)
	if err != nil {
		log.Fatal(err)
	}
	defer shop.Close()
	_, err = mnemic.QueryAs[string](ctx, shop, `
		FROM [Shop].[Products]
		SELECT [Sku]`)
	if err != nil {
		log.Fatal(err)
	}
	_, err = shop.Exec(ctx, `
		INSERT INTO [Shop].[Products]
			([Sku]: 'ELE-2001', [Name]: 'Again', [Price]: 1, [Stock]: 1)`)
	fmt.Println(err != nil)

	record.mu.Lock()
	defer record.mu.Unlock()
	for _, line := range record.lines {
		fmt.Println(line)
	}
}
```

It prints:

```text
true
FROM ""
INSERT "User/UNIQUE_VIOLATION"
```

A `Config` and a `PoolConfig` without telemetry call neither, at the cost of one comparison per operation.

## See also

- [Telemetry](../conventions.md#telemetry) — the spans, attributes and metrics every client reports
- [Errors](errors.md) — the failures behind `error.type`
- [The pool](pooling.md) — the connections the pool metrics count
