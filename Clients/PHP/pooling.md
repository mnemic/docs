# The pool

Keep connections to one database in a `Mnemic\Pool`, which lends one to each unit of work and resets it when it comes back.

These examples run on the sample database your [README](README.md#the-examples-collections) created.

## Run work on a pool

`execute`, `query`, `runTransaction`, `batch` and `subscribe` on the pool each lease a connection for one call and give it back:

```php title="pool.php"
<?php

declare(strict_types=1);

use Mnemic\Pool;

require __DIR__ . '/vendor/autoload.php';

$pool = new Pool((string) getenv('MNEMIC_URL'));
foreach (['[Shop].[Products]', '[Shop].[Customers]'] as $collection) {
    $rows = $pool->query(
        "FROM {$collection}
        SELECT COUNT(*) AS [Count]",
    )->toList();
    echo $collection, ': ', $rows[0]['Count'], "\n";
}
echo $pool->stats()->idle, " connection idle, reused by the second query\n";
$pool->close();
```

```shell
php pool.php
```

It prints:

```text
[Shop].[Products]: 5
[Shop].[Customers]: 3
1 connection idle, reused by the second query
```

A query's lease is held until its rows settled, read to their end or closed, or until they are dropped, and a subscription's until it ends ([subscriptions](subscriptions.md)). Every connection of a pool has the same server, database, user, password, TLS setup and [session parameters](#session-parameters), those of its URL and its options, and two pools never share one. A pool opens nothing until a lease needs a connection. Opening one is bounded by the TCP open, the TLS handshake and the Connect answer together ([timeouts](connecting.md#timeouts-and-the-heartbeat)).

## Under FPM and in workers

A pool lives in its process, and PHP decides how long that is:

- Under PHP-FPM, and in any setup that runs a process per request, a pool lives one request. It opens connections as the request needs them, reuses them for the request's later statements, and closes them when the request ends and the pool goes with it.
- An FPM application gains the lease guarantees and the reuse within a request, not reuse across requests, and a request that runs one statement after another needs one connection. The client keeps no persistent socket across requests, since a later request could not know the session its connection holds.
- A long-running worker, such as FrankenPHP's worker mode, a RoadRunner worker, a queue consumer or an AMPHP or ReactPHP server, makes its pool once, outside the code that serves each request, and keeps it across requests.
- A worker that serves one request at a time leaves the pool on the default waiter. One that runs an event loop gives its pool's connections the Revolt waiter ([blocking or fibers](connecting.md#blocking-or-fibers)), so its fibers' leases run at once on different connections.
- A command that starts child processes with `pcntl_fork` closes its pool before the fork, and makes one in each child, before an event loop runs there. The connections a parent keeps over a fork stay its own: a pool opens new ones in the child, and a connection or a lease fails there before anything is sent. But over `tcps`, PHP ends the parent's TLS sessions as the child ends, so the parent's next call may fail.

The Revolt waiter needs the `revolt/event-loop` package:

```shell
composer require revolt/event-loop
```

Here two fibers each lease a connection of one pool:

```php title="workers.php"
<?php

declare(strict_types=1);

use Mnemic\ConnectionOptions;
use Mnemic\Pool;
use Mnemic\PoolOptions;
use Mnemic\Transport\RevoltWaiter;
use Revolt\EventLoop;

require __DIR__ . '/vendor/autoload.php';

$options = new PoolOptions(new ConnectionOptions(waiter: new RevoltWaiter()));
$pool = new Pool((string) getenv('MNEMIC_URL'), $options);
$collections = ['[Shop].[Products]', '[Shop].[Customers]'];
$counts = [];
foreach ($collections as $collection) {
    EventLoop::queue(static function () use ($pool, $collection, &$counts): void {
        $rows = $pool->query(
            "FROM {$collection}
            SELECT COUNT(*) AS [Count]",
        )->toList();
        $counts[$collection] = $rows[0]['Count'];
    });
}
EventLoop::run();
foreach ($collections as $collection) {
    echo $collection, ': ', $counts[$collection], "\n";
}
echo $pool->stats()->idle, " connections idle, one for each fiber\n";
$pool->close();
```

```shell
php workers.php
```

It prints:

```text
[Shop].[Products]: 5
[Shop].[Customers]: 3
2 connections idle, one for each fiber
```

Under the default waiter nothing runs between the program's calls, so the pool closes its idle connections past their time as it is used. An acquire that finds every connection leased fails at once with a `PoolExhaustedException`, since no other code could give one back while the process waits ([sizing and waiting](#sizing-and-waiting)). Under the Revolt waiter, an unreferenced timer closes idle connections every eviction interval, and an acquire waits for a connection another fiber gives back.

## Leasing a connection

A session's state, such as a migration, `SET` and a transaction begun with `BEGIN TRANSACTION`, belongs to one connection, so statements that share it run on one lease. `acquire` leases a connection to the caller alone, and `release` gives it back, which a lease dropped unreleased does too:

```php title="lease.php"
<?php

declare(strict_types=1);

use Mnemic\Pool;

require __DIR__ . '/vendor/autoload.php';

$pool = new Pool((string) getenv('MNEMIC_URL'));
$session = $pool->acquire();
try {
    $session->execute("SET STATEMENT TIMEOUT '5s'");
    $rows = $session->query(
        'FROM [Shop].[Customers]
        SELECT COUNT(*) AS [Count]',
    )->toList();
    $holds = $session->holdsSessionState() ? 'yes' : 'no';
    echo $rows[0]['Count'], ' customers, the session holding state: ', $holds, "\n";
} finally {
    $session->release();
}
$reset = $pool->acquire();
echo 'The next lease holds state: ', $reset->holdsSessionState() ? 'yes' : 'no', "\n";
$reset->release();
$pool->close();
```

```shell
php lease.php
```

It prints:

```text
3 customers, the session holding state: yes
The next lease holds state: no
```

A `Lease` runs statements as a connection does. A returned connection whose session holds state, a transaction, a migration, settings or subscriptions, is reset first. The reset rolls back what was left open and clears what `SET` changed, so the next holder gets a session like a new one.

### Details

- Giving a lease back reads nothing, since a lease dropped unreleased gives it back from its destructor. The reset is written then, and the pool reads its answer before it leases the connection again: under the Revolt waiter at once, and under the default waiter as it next leases a connection.
- A connection returned while a statement still awaits its answer, such as rows dropped unread or a dropped transaction's `ROLLBACK`, is closed, so nothing one holder sent reaches the next. So is one whose reset fails or takes too long, at once and with nothing more sent on it.
- A connection whose session the server ended, that faulted, whose stream ended or that used up its request identifiers is never leased again.
- A reused connection is probed with a Ping before it is leased, unless the server sent it something within the last 500 ms, and replaced when no Pong answers in time.
- A lease gives out no handle to its connection. Besides running statements, transactions, batches and subscriptions, `ping()` and `reset()`, it reports the session's `sessionState()`, `holdsSessionState()`, `database()`, `schemaLevel()` and `serverVersion()`.
- Once released, a lease refuses every one of these with an `InvalidOperationException` before anything is sent, since the connection may already be the next holder's. `isReleased()` and `isClosed()` still answer, the latter `true` once it was released, or once its connection closed, failed or had its session ended while it was held.
- A transaction begun on a lease holds the lease, so a lease no variable holds goes back to the pool only once the transaction is dropped. It ends when the lease is released, since the pool's reset rolls it back: its `execute`, `query` and `commit` then throw an `InvalidOperationException` before anything is sent, `isActive()` is `false`, and `rollback`, and dropping it, send nothing.
- A lease's `runTransaction` released while its work runs sends nothing more and runs the work no further time, throwing the failure that decided the attempt. A lease's `batch` refuses the statement or the `COMMIT` it would send next.

## Session parameters

The `ConnectionOptions` a pool's `PoolOptions` hold give the session parameters every connection of the pool starts its session with, beside the `set.` parameters of its URL ([session parameters at connect](connecting.md#session-parameters-at-connect)). The reset of a returned connection returns each parameter to that value, whatever `SET` the last holder ran, so the next holder starts where every connection of the pool starts. A value one unit of work needs is set with `SET` on its lease. A session parameter is never a credential, so put no secret in one.

## Sizing and waiting

`PoolOptions` sets how a pool sizes, checks and retires its connections, and its first argument, a `ConnectionOptions`, is how each connection connects ([connecting](connecting.md)):

| Option | Default | What it does |
|---|---|---|
| `maxConnections` | 16 | The most connections the pool holds, leased and idle together, to each server when there are [several](several-servers.md). |
| `acquireTimeout` | 10 | Seconds a lease waits for a connection when all are leased, under a waiter that runs other fibers. |
| `idleTimeout` | 300 | Seconds an idle connection is kept before it is closed. `0` keeps idle connections open. |
| `healthCheck` | `true` | Whether an idle connection is sent a Ping before it is leased. |
| `healthCheckBypass` | 0.5 | Seconds after the server last sent anything within which the Ping is skipped. |
| `healthCheckTimeout` | 2 | Seconds the Ping's answer may take before the connection is replaced. |
| `resetTimeout` | 5 | Seconds a returned connection's reset may take before it is closed. |
| `evictionInterval` | 60 | Seconds between the checks that close idle connections past their time. |
| `closeTimeout` | 30 | Seconds `close` waits for leases still out, under a waiter that runs other fibers. |
| `name` | `host:port/database` | The pool's name in its metrics ([telemetry](telemetry.md)). |

Leases wait in the order they asked, and `acquire` takes its own `timeout` and a `CancelHandle`. One that finds no connection fails with a `PoolExhaustedException`, which names the `address`, `database` and `maxConnections`. Nothing reached the server, so it reports connections the program holds, not a slow server:

```php title="exhausted.php"
<?php

declare(strict_types=1);

use Mnemic\Exception\PoolExhaustedException;
use Mnemic\Pool;
use Mnemic\PoolOptions;

require __DIR__ . '/vendor/autoload.php';

$pool = new Pool((string) getenv('MNEMIC_URL'), new PoolOptions(maxConnections: 1));
$held = $pool->acquire();
try {
    $pool->acquire();
} catch (PoolExhaustedException $error) {
    echo $error->maxConnections, " connection, all leased\n";
}
$held->release();
$pool->close();
```

```shell
php exhausted.php
```

It prints:

```text
1 connection, all leased
```

## Closing

`close()` refuses new leases and fails the leases still waiting, closes the idle connections and ends the pool's subscriptions, and closes every connection still leased. Under a waiter that runs other fibers, it closes each once it was given back or `closeTimeout` passed. `stats()` reports the pool at any moment, as a `PoolStats`: its `idle` and `leased` connections, those `opening` and `returning`, the `pending` leases and `maxConnections`.

## See also

- [Connection pools](../conventions.md#connection-pools) — the lease guarantees every client gives
- [Connecting](connecting.md) — the options each connection connects with
- [Transactions](transactions.md) — `runTransaction` on a pool
- [Telemetry](telemetry.md) — the pool's metrics
