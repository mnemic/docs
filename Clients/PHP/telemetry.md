# Telemetry

Report a span and a duration for every statement, and the connections of each pool, to OpenTelemetry through `Mnemic\Telemetry\OpenTelemetry`.

These examples run on the sample database your [README](README.md#the-examples-collections) created.

## Report to OpenTelemetry

The OpenTelemetry API is an optional package, which the client loads only when your program makes an `OpenTelemetry`, so a program that does not loads no OpenTelemetry code:

```shell
composer require open-telemetry/api
```

A connection's `ConnectionOptions`, or a pool's through its connection options, takes it as its `telemetry`:

```php title="otel.php"
<?php

declare(strict_types=1);

use Mnemic\Connection;
use Mnemic\ConnectionOptions;
use Mnemic\Telemetry\OpenTelemetry;

require __DIR__ . '/vendor/autoload.php';

$options = new ConnectionOptions(telemetry: new OpenTelemetry());
$shop = Connection::connect((string) getenv('MNEMIC_URL'), $options);
$products = $shop->execute(
    'FROM [Shop].[Products]
    SELECT [Sku]',
);
echo $products->rowCount, " rows, one span\n";
$shop->close();
```

```shell
php otel.php
```

It prints:

```text
5 rows, one span
```

`OpenTelemetry` reports to the tracer and meter providers your program registers with OpenTelemetry's SDK, as every OpenTelemetry instrumentation does. A connection without one records nothing, at the cost of one comparison per statement. `new OpenTelemetry($tracerProvider, $meterProvider)` reports to other providers than the global ones `OpenTelemetry\API\Globals` holds, and `queryText: true` records each statement's text.

The tracer and the meter are the instrumentation scope `mnemic/client`, the package as Packagist names it. Its version is the client's release, `Mnemic\Version::VERSION`, and its schema URL names the semantic conventions the telemetry follows, version 1.45.0 ([telemetry](../conventions.md#telemetry)).

## Spans

Each statement is a client span, the child of the span current when the statement is sent. It is named by its operation and its target, the database, such as `INSERT shop`, or on a server-level connection the server as a URL writes it, such as `LIST db.example.com:5150` or `LIST [::1]:5150`. A statement that begins with no keyword is named by its target alone.

- A batch of two or more statements is one span, named `BATCH` and the keyword they all begin with, such as `BATCH INSERT shop`, or `BATCH shop` when their keywords differ.
- A batch of one statement is that statement's span, and an empty batch, which sends nothing, a `BATCH` of size 0.
- A transaction's `BEGIN TRANSACTION`, statements and `COMMIT` are spans of their own.

The attributes follow OpenTelemetry's semantic conventions for database clients:

| Attribute | Value |
|---|---|
| `db.system.name` | `mnemic` |
| `db.namespace` | The database. A server-level connection has none. |
| `db.operation.name` | The statement's leading keyword, in the case the statement writes it ([a statement's first word](../conventions.md#a-statements-first-word)). That is the ASCII letters and `_` its first word begins with, past comments and the white space MQL skips, U+0020 and U+0009 to U+000D. So it is `FROM`, `insert` or `BEGIN`, and `SUBSCRIBE` for `SUBSCRIBE1`. A batch of two or more statements has `BATCH` and their shared keyword, or `BATCH` alone. A statement that begins with no word has none, as one that begins with a digit or with any other white space does, including a no-break space and an ideographic space. The server refuses such a statement. |
| `db.operation.batch.size` | The number of statements of a batch of two or more, and `0` for an empty batch. Only the span carries it. |
| `server.address`, `server.port` | The host as the URL writes it, an IPv6 address without its brackets, and the port of the URL. |
| `error.type` | A failed statement's error class and code, such as `Conflict/TX_CONFLICT_FWW` or `Cancellation/CANCELLED`, or for a failure the server did not answer one of the values below. |
| `db.response.status_code` | A failed statement's error code, when the server answered with one. |
| `db.query.text` | The statement's text, only with `queryText: true`. It holds the parameters' names, never their values. A batch's is the text all its statements share, or their texts joined by `; `. |

| `error.type` | The failure |
|---|---|
| `Cancelled` | The program cancelled the statement, by its `CancelHandle` or by leaving its rows early, and the client settled it without a server error: it was withdrawn before it was written, or its query's rows stopped. |
| `Timeout` | A bound of the client's passed: on opening the connection, its TLS handshake, the Connect answer, a cancelled statement's grace, a probe or a reset. Such a failure holds a `TimeoutException` among its previous exceptions. It is also the statement's own `timeout`, when the client settled the statement without a server error, as a `RequestTimeoutException`. A statement sent after such a bound made the client close the connection reports it too. |
| `ConnectionFailed` | The connection could not be opened, or it ended before the answer, as when the rows held after a cancel passed their bound and the client closed it. It is also a statement on a connection that had ended by no fault, notice or bound of the client's, which the client refuses with a `ConnectionClosedException`. |
| `ProtocolFault` | The client faulted the connection on a frame the protocol forbids, before the answer or before the statement. |
| `PoolExhausted` | The pool leased no connection within its wait. |
| `Refused` | The client refused the statement or a value before sending it. That is a value it cannot bind, text that is not strict UTF-8, a statement too long for one frame, or a statement given to `subscribe` that is no `SUBSCRIBE`. It is also a statement on a connection that used every request identifier, on a released lease or a transaction it began, on a closed pool or on a transaction that ended. The statement is an operation all the same, with its span and its duration. |
| `_OTHER` | Any other failure. |

### Details

- A span ends when the statement's answer ends, including the last row of a query, and a failed one has the status `Error`.
- A statement, a batch or a transaction function on a pool that leases no connection is measured as that statement, that batch or the function's `BEGIN TRANSACTION`, which it never sent. Its `error.type` is `PoolExhausted` for a pool that leased none and `Refused` for a closed one, and an empty batch leases none and succeeds.
- A statement on a connection that already ended reports how it ended. After a SessionTerminated notice, whatever came after it, that is `Cancellation/SESSION_TERMINATED`, its status code `SESSION_TERMINATED`. After the client faulted the connection it is `ProtocolFault`.
- It is `Timeout` after the client closed the connection because one of its bounds passed, such as a cancelled statement's grace or a reset's `timeout`. After any other end it is `ConnectionFailed`: the server's stream ending, a reset or a written `ROLLBACK` the server answered with an error, the rows held after a cancel passing their bound, or the program's `close`.
- `Mnemic\Telemetry\ErrorType::of($error)` gives the `error.type` and the code of any failure, for a program's own records.

## Metrics

| Metric | Unit | What it measures |
|---|---|---|
| `db.client.operation.duration` | s | Each statement, a batch as one, with the span's attributes but `db.query.text` and `db.operation.batch.size`, in the buckets the conventions advise. |
| `db.client.connection.count` | {connection} | A pool's connections by `db.client.connection.state`: `idle`, or `used` for one leased, being probed for a lease or being reset on its return. One being opened counts in neither. |
| `db.client.connection.limit` | {connection} | The pool's `maxConnections`. |
| `db.client.connection.pending_requests` | {request} | Leases waiting for a connection. |
| `db.client.connection.timeouts` | {timeout} | Leases that gave up waiting. |
| `db.client.connection.create_time` | s | Opening a connection. |
| `db.client.connection.wait_time` | s | Obtaining a lease. |
| `db.client.connection.use_time` | s | Holding a lease. |
| `mnemic.client.server.wait_time` | s | How long a call of a pool of [several servers](several-servers.md) waited until one fitted it, without the opening of a connection. `mnemic.client.access` is `read` for a declared read and `write` for everything else. A call that found none has the `error.type` `NoServer`. |
| `mnemic.client.server.moves` | {move} | How often a call went on at another server than its attempt before. |
| `mnemic.client.server.writable_changes` | {change} | How often the pool saw another server take over the writes. |
| `mnemic.client.unknown_outcomes` | {call} | Calls that failed without anybody knowing whether their work took effect. |

A pool's metrics carry `db.client.connection.pool.name`, by default the host, port and database, or the `PoolOptions`' `name`. They carry `db.system.name` and the `db.namespace`, `server.address` and `server.port` of the pool's connections too. The `mnemic.client.*` metrics carry only `db.system.name`, since the servers of a group come and go. The counts of connections are read when an observer asks:

```php title="metrics.php"
<?php

declare(strict_types=1);

use Mnemic\ConnectionOptions;
use Mnemic\Pool;
use Mnemic\PoolOptions;
use Mnemic\Telemetry\OpenTelemetry;

require __DIR__ . '/vendor/autoload.php';

$telemetry = new OpenTelemetry(queryText: true);
$options = new PoolOptions(new ConnectionOptions(telemetry: $telemetry), name: 'shop');
$pool = new Pool((string) getenv('MNEMIC_URL'), $options);
$rows = $pool->execute(
    'FROM [Shop].[Products]
    SELECT [Sku]',
)->rowCount;
echo $rows, " rows, in the pool shop's metrics\n";
$pool->close();
```

```shell
php metrics.php
```

It prints:

```text
5 rows, in the pool shop's metrics
```

## Telemetry of your own

`OpenTelemetry` implements `Mnemic\Telemetry\Telemetry`, an interface a program implements to report elsewhere. `startOperation` receives each operation as an `Operation`, holding the conventions' values, and returns the call that ends it with its failure, or `null`. `pool` begins a pool's measurements:

```php title="printed.php"
<?php

declare(strict_types=1);

use Mnemic\Connection;
use Mnemic\ConnectionOptions;
use Mnemic\Exception\UserException;
use Mnemic\Telemetry\ErrorType;
use Mnemic\Telemetry\Operation;
use Mnemic\Telemetry\PoolInfo;
use Mnemic\Telemetry\PoolTelemetry;
use Mnemic\Telemetry\Telemetry;

require __DIR__ . '/vendor/autoload.php';

final class PrintedTelemetry implements Telemetry
{
    public function startOperation(Operation $operation): Closure
    {
        return static function (?Throwable $failure) use ($operation): void {
            $outcome = $failure === null ? 'ok' : ErrorType::of($failure)[0];
            echo $operation->name, ': ', $outcome, "\n";
        };
    }

    public function pool(PoolInfo $pool, Closure $stats): PoolTelemetry
    {
        throw new LogicException('This program makes no pool.');
    }
}

$options = new ConnectionOptions(telemetry: new PrintedTelemetry());
$shop = Connection::connect((string) getenv('MNEMIC_URL'), $options);
$shop->execute(
    "FROM [Shop].[Products]
    WHERE [Sku] = 'HOM-3001'",
);
try {
    $shop->execute(
        "INSERT INTO [Shop].[Products]
        ([Sku]: 'ELE-2001', [Name]: 'Again', [Price]: 1, [Stock]: 0)",
    );
} catch (UserException $error) {
    echo 'Refused: ', $error->errorCode, "\n";
}
$shop->close();
```

```shell
php printed.php
```

It prints:

```text
FROM: ok
INSERT: User/UNIQUE_VIOLATION
Refused: UNIQUE_VIOLATION
```

## See also

- [Telemetry](../conventions.md#telemetry) — the names and values every client reports
- [The pool](pooling.md) — the connections a pool's metrics count
- [Errors](errors.md) — the failures `error.type` names
