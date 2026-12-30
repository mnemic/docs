# Cancellation

Stop a statement when its `timeout` runs out, or when other code says so through a `CancelHandle`, and keep the connection for the next one.

These examples run on the sample database your [README](README.md#the-examples-collections) created.

## Give a statement a timeout

`timeout` is in seconds and bounds the whole answer, including a query's rows. When it runs out, the client cancels the statement on the server, reads its answer to the end, and the connection carries on with the next statement:

```php title="timeout.php"
<?php

declare(strict_types=1);

use Mnemic\Connection;
use Mnemic\Exception\RequestTimeoutException;

require __DIR__ . '/vendor/autoload.php';

$shop = Connection::connect((string) getenv('MNEMIC_URL'));
try {
    $shop->execute(
        'FROM SERIES 0 TO 2000000000 [s]
        WHERE [Value] < 0
        SELECT COUNT(*) AS [Count]',
        timeout: 0.2,
    );
} catch (RequestTimeoutException $error) {
    echo 'Timed out, ', $error->written ? 'cancelled on the server' : 'never sent', "\n";
}
printf("The connection carries on: %.1f ms\n", $shop->ping() * 1000);
$shop->close();
```

```shell
php timeout.php
```

It prints:

```text
Timed out, cancelled on the server
The connection carries on: <n> ms
```

A cancelled statement throws a `CancelledException`, and one its timeout cancelled the subclass `RequestTimeoutException`. `written` is `false` when the statement was withdrawn before it was written, and so had no effect. `server` holds the server's `CancellationException` when the server answered with one, of code [`CANCELLED`](../../MqlReference/errors.md#cancelled).

## Cancel from other code

A `CancelHandle` cancels every statement it is given that is still awaiting its answer, and every later one, when `cancel()` is called. Other code calls it: another fiber or a timer of an event loop, or a signal handler, which interrupts the default waiter's wait.

Here a timer of the [Revolt](connecting.md#blocking-or-fibers) event loop calls it. The Revolt waiter needs the `revolt/event-loop` package:

```shell
composer require revolt/event-loop
```

```php title="handle.php"
<?php

declare(strict_types=1);

use Mnemic\CancelHandle;
use Mnemic\Connection;
use Mnemic\ConnectionOptions;
use Mnemic\Exception\CancelledException;
use Mnemic\Transport\RevoltWaiter;
use Revolt\EventLoop;

require __DIR__ . '/vendor/autoload.php';

$options = new ConnectionOptions(waiter: new RevoltWaiter());
$shop = Connection::connect((string) getenv('MNEMIC_URL'), $options);
$handle = new CancelHandle();
EventLoop::delay(0.2, $handle->cancel(...));
try {
    $shop->execute(
        'FROM SERIES 0 TO 2000000000 [s]
        WHERE [Value] < 0
        SELECT COUNT(*) AS [Count]',
        cancel: $handle,
    );
} catch (CancelledException $error) {
    echo 'Cancelled: ', $error->server?->errorCode ?? 'withdrawn before it was sent', "\n";
}
$shop->close();
```

```shell
php handle.php
```

It prints:

```text
Cancelled: CANCELLED
```

A statement given a handle that is already cancelled is never sent. Leaving a query's loop early, by `break`, `return` or an exception, or `Rows::close()`, cancels the rest of its answer the same way ([streaming rows](queries.md#streaming-rows)).

## A write that completed is not cancelled

A cancel can reach the server after a statement ran to completion. The server then answers with the statement's outcome, and the client reports that outcome rather than the cancellation, so a committed write is never reported cancelled ([cancellation](../conventions.md#cancellation)):

- A write that committed returns its `Outcome`.
- A `RETURNING`'s rows arrive as rows, which `Rows::outcome()` reports as the statement's outcome.
- A query's rows stop with the cancellation, and the rows read before it are not a result.

Until that answer ends, the rows a cancelled statement's answer sends are held, undelivered, since they may be a completed write's `RETURNING`. The connection's `cancelledRowBytes`, 1 MiB by default, bounds them: past that bound the client closes the connection, so its memory stays bounded, and the statement fails with a `ConnectionLostException`, its outcome unknown. A cancelled statement whose answer does not arrive within the connection's `cancelGrace`, 5 seconds by default, closes the connection too. Nothing then tells what the statement did, so it fails with a `ConnectionLostException` whose previous exception is a `TimeoutException`.

Rows a program drops without reading them to their end or closing them are read to their terminal frame and dropped, without a cancel. Whichever call runs the connection next reads them, or the event loop under the Revolt waiter, within the cancellation grace from then, so the connection serves the statements behind them. Their outcome is lost. Nothing is read as they are dropped, so the rows of a pool's query dropped this way under the default waiter give their lease back at once, and the pool closes that connection, whose answer is still pending. Run a write whose outcome matters with a `timeout` or a `CancelHandle`, and read its outcome: the client then reports what the server did.

## Transactions and batches

Each statement of a transaction takes its own `timeout` and `CancelHandle`:

- The handle given to `runTransaction` cancels its `BEGIN TRANSACTION`, ends the wait between attempts and runs nothing again. An attempt whose handle was cancelled while it ran is rolled back rather than committed, with a `CancelledException`.
- `batch` takes a `timeout` and a `CancelHandle` after its statements. A batch that is cancelled cancels the statements still unanswered, the last first, rolls the transaction back and throws the `CancelledException`. When a `COMMIT` among your own statements had succeeded, its work is saved, and the batch throws a [`BatchException`](transactions.md#batches) whose previous exception is the cancellation. A batch whose last `COMMIT`, the client's, still succeeded returns its outcomes, and one with a `COMMIT` that got no answer throws [that failure](transactions.md#unknown-commit-outcomes).
- A Connect and a reset cannot be cancelled: a `reset()` whose answer does not arrive within its `timeout` closes the connection.

## Statement timeouts

A `timeout` is the program's own deadline. The server enforces one as well: `SET STATEMENT TIMEOUT` on a session, or `OPTION (TIMEOUT …)` on a statement, ends a statement that runs too long. It fails with a `CancellationException` of code [`CANCELLED`](../../MqlReference/errors.md#cancelled) ([statement timeouts](../../MqlReference/cancellation.md)).

## See also

- [Timeouts and cancellation](../../MqlReference/cancellation.md) — the server's statement timeouts and `CANCEL`
- [Cancellation](../conventions.md#cancellation) — the rule every client follows
- [Streaming rows](queries.md#streaming-rows) — leaving a loop early
- [Connecting](connecting.md#timeouts-and-the-heartbeat) — the grace and the row bound
