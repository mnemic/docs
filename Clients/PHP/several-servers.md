# Several servers

Available in: **Mnemic Enterprise**, license capability `cluster`.

Give one pool the addresses of several servers that hold the same data, and let it find the one that takes writes.

Only the servers need Mnemic Enterprise, which makes them a server group: one of them takes the writes, and the others hold the same data. When that server fails, another takes over by itself. The PHP client works with a server group as it is, and needs no other package. The license is the servers' alone.

What every client does with several servers, and the parts of a URL that names them, are in [several servers](../server-groups.md). Reads on the servers that take no writes also need the license capability `follower-reads` ([where reads go](../server-groups.md#choose-where-reads-go)). This page is what is particular to PHP. Its examples run on the sample database your [README](README.md#the-examples-collections) created, on the one server the quickstart started: a pool works with one server as it does with several, so the same program runs in both places.

## One pool for the servers

A URL may name several servers, separated by commas:

```text
tcps://app:secret@db1.example.com,db2.example.com:5151/shop
```

Each call on the pool goes to a server that fits it:

```php title="several.php"
<?php

declare(strict_types=1);

use Mnemic\Pool;
use Mnemic\Protocol\RequestOptions;

require __DIR__ . '/vendor/autoload.php';

$pool = new Pool((string) getenv('MNEMIC_URL'));

// A write goes to the server that takes writes.
$pool->execute(
    'UPDATE [Shop].[Products]
    SET ([Stock]: @stock)
    WHERE [Sku] = @sku',
    ['stock' => 45, 'sku' => 'CMP-1102'],
);

// This query may go to a server that only reads, and its data may be five seconds old.
$mice = $pool->query(
    'FROM [Shop].[Products]
    WHERE [Sku] = @sku
    SELECT [Name], [Stock]',
    ['sku' => 'CMP-1102'],
    new RequestOptions(reads: 'prefer-read-only', staleness: 5.0),
);
foreach ($mice as $mouse) {
    echo $mouse['Name'], ': ', $mouse['Stock'], " in stock\n";
}
$pool->close();
```

```shell
php several.php
```

It prints:

```text
Ergonomic mouse: 45 in stock
```

The query sees the write before it, though its data may be old: a pool reads its own writes unless `ownWrites` is `false`.

| Call | Where it runs |
|---|---|
| `query` | Where `reads` says, in its own `RequestOptions` or the pool's options. The server that takes writes by default. |
| `execute` | On the server that takes writes, unless `reads` is given for this call. The pool's own `reads` does not move it. |
| `runTransaction`, `batch`, `subscribe` | On the server that takes writes. |
| `acquire` | On the server that takes writes, or where the `reads` of its `$options` says. Every `query` on such a lease only reads. |

The server refuses a statement that writes when `reads` sent it elsewhere. So a `query` with an `INSERT … RETURNING` needs `new RequestOptions(reads: 'writable')` on a pool whose `reads` is another.

### Options

These are options of `ConnectionOptions`, beside its others. All but `selectTimeout` and `serverMemory` may stand in the URL instead, and one given in both is the same in both, or the client refuses it with a [`ValueException`](errors.md).

| Option | Default | What it does |
|---|---|---|
| `addresses` | The URL's | The servers to begin with, each `host` or `host:port`, when the URL names only one of them. |
| `reads` | `'writable'` | Where a query goes ([the values](../server-groups.md#choose-where-reads-go)). |
| `staleness` | None: data is current | How many seconds old the data of a read may be, from 0.001 to 3600. |
| `direct` | `false` | Stay on the one address given, whatever its group. |
| `group` | None | Refuse the servers of any other group than this one, a GUID. |
| `selectTimeout` | 15 | Seconds a call waits for a server that fits. |
| `serverMemory` | `true` | Whether, and where, a process leaves word for the next one of [which address served last](#under-fpm). |

And these are options of `PoolOptions`:

| Option | Default | What it does |
|---|---|---|
| `ownWrites` | `true` | Whether a read whose data may be old still holds what this pool wrote. |
| `settleTimeout` | 30 | Seconds `runTransaction` spends finding out what became of a `COMMIT` whose answer was lost. |
| `onServersChanged` | None | A closure the pool calls with its `servers()` when they changed. |

`maxConnections` holds for each server, and `stats()` counts the connections to all of them. Once the pool knows that its servers are a group, the `timeout` of a call covers the choice of a server, the pauses and every repeat together.

### Certificates

The URL's scheme, user and password hold for every server, also for one the pool was told of. So use `tcps`, and give a [fingerprint](connecting.md#a-servers-own-certificate) unless an authority issued the certificates. One is enough when the servers tell each other's. Otherwise the URL's `fingerprint` takes several, separated by commas, and so does `TlsOptions`, as an array. The name a certificate must carry is the host of the address the pool connects to, or the `serverName` of the `TlsOptions` for every server when you set one.

## Under FPM

A process per request knows nothing of the request before it, so each one begins with the addresses it is given:

- **It asks one address first**, and signs in there. When that server takes writes, the request works on that connection and costs one sign-in, as with a single server.
- **Otherwise that server names the one that takes writes**, and the request signs in to it too.
- **A server that is frozen costs a second.** Its process was stopped or its machine hangs, so it takes the connection and never answers. After 1 second without an answer the request asks the next address beside it, and works with the first server that answers. A host that is gone without a word, so that nothing refuses the connection, costs the same. Each such address before the one that answers costs a second more.
- **A server that freezes while a call awaits its answer costs more.** Without an event loop nothing tells the call that another server took over. So it waits as it does with a single server, up to 15 seconds, and up to 25 when the server froze while a long statement was on its way there. Give the call a shorter `timeout` when that is too long. With the [Revolt waiter](connecting.md#blocking-or-fibers) the pool gives the server up 2 seconds after another took over.

That second would hit every request until the server is back. So a process leaves word of the address to begin with, in the shared memory of the [APCu extension](https://www.php.net/apcu) when that is on: the one that served it, or the next one when none did. One request then finds the server gone, and those after it do not. It is only an order: which server takes writes is asked anew each time, and nothing but an address your program gives itself is ever used. Without APCu, give a `Mnemic\ServerMemory` over a cache of your own, or `false` for none.

Give the address of every server, since a process learns of others only once one answered.

A worker that lives on, such as RoadRunner's or FrankenPHP's, keeps its pool and what the pool knows. Under the default waiter nothing runs between its requests, so it notices a change when a call meets it: from an answer, from a connection that ended, or by asking a server again that said nothing for ten seconds. A server that froze between two calls costs one call the second, and later calls ask it last.

With the [Revolt waiter](connecting.md#blocking-or-fibers) the pool keeps one more connection to each server, on which it is told of a change at once. When another server takes over, it asks the one before whether it still answers, and gives up what waits there after 2 seconds of silence.

## Read what another process wrote

A pool reads its own writes, but not those of another process, when a read's data may be old. Send that process's `position` along, as text, and give it as `after`:

```php title="after.php"
<?php

declare(strict_types=1);

use Mnemic\ConnectionOptions;
use Mnemic\Pool;
use Mnemic\PoolOptions;
use Mnemic\Protocol\RequestOptions;

require __DIR__ . '/vendor/autoload.php';

$url = (string) getenv('MNEMIC_URL');
$writer = new Pool($url);
$reader = new Pool($url, new PoolOptions(new ConnectionOptions(reads: 'nearest', staleness: 60.0)));

$position = $writer->execute(
    'UPDATE [Shop].[Products]
    SET ([Stock]: @stock)
    WHERE [Sku] = @sku',
    ['stock' => 30, 'sku' => 'CMP-1101'],
)->position;

$keyboards = $reader->query(
    "FROM [Shop].[Products]
    WHERE [Sku] = 'CMP-1101'
    SELECT [Stock]",
    options: new RequestOptions(after: $position),
);
foreach ($keyboards as $keyboard) {
    echo $keyboard['Stock'], " in stock\n";
}
$writer->close();
$reader->close();
```

```shell
php after.php
```

It prints:

```text
30 in stock
```

A server that belongs to no group tells no position, so `position` is `null` there and there is nothing to wait for. `$pool->position()` is the highest position the pool has seen.

## When no server fits

A call waits up to `selectTimeout` for a server that fits and then fails with a `NoServerException`, whose `errorCode` is one of the [codes](../server-groups.md#errors) every client has:

```php title="no-server.php"
<?php

declare(strict_types=1);

use Mnemic\ConnectionOptions;
use Mnemic\Exception\NoServerException;
use Mnemic\Pool;
use Mnemic\PoolOptions;

require __DIR__ . '/vendor/autoload.php';

$options = new PoolOptions(new ConnectionOptions(selectTimeout: 5.0));
$pool = new Pool((string) getenv('MNEMIC_URL'), $options);
try {
    $pool->execute(
        'DELETE FROM [Shop].[Reviews]
        WHERE [Stars] = 0',
    );
    echo "Deleted\n";
} catch (NoServerException $error) {
    echo $error->errorCode, ', retryable: ', $error->isRetryable() ? 'yes' : 'no', "\n";
    foreach ($error->servers as $server) {
        echo $server->address, ' ', $server->state->value, "\n";
    }
}
$pool->close();
```

```shell
php no-server.php
```

It prints:

```text
Deleted
```

While no server answers, the same program prints this for two addresses:

```text generated
NO_SERVER_ANSWERED, retryable: yes
db1.example.com:5150 Down
db2.example.com:5151 Down
```

`$pool->servers()` gives the servers as the pool knows them at any time, each a `ServerInfo` with its `id`, `address`, `state`, whether it `takesWrites`, its `epoch`, `staleness`, `reason` and `roundTrip`, and its `lastFailure`. `onServersChanged` is called with the same list. The pool calls it once at a time and passes over what changed meanwhile.

With one address and no group, a call opens the address itself and fails as `Connection::connect` does ([errors](errors.md)).

## When the outcome is unknown

The pool sends a statement again only when it knows that the first had no effect ([what is sent again](../server-groups.md#what-is-sent-again)). When the server that takes writes goes away or another takes over, it does so for up to `selectTimeout`, and at once where another server fits ([how often](../server-groups.md#how-often-it-is-sent-again)). `runTransaction` runs its function again as long. Its `RetryPolicy` holds for attempts that ended in a `Conflict` or a `ResourcePressure`, but with one attempt a function that ran never runs again.

When the answer to a write is lost, the call fails with a `TransactionOutcomeUnknownException`, whose `transactionId` names the transaction. `runTransaction` asks what became of its own by itself, for up to `settleTimeout`, and then returns the closure's value, runs it again or fails the same way.

For any other, ask with `transactionOutcome`. For up to `settleTimeout` it waits for a server that takes writes, and asks again when the answer is lost. Then it fails with a `TransactionOutcomeUnknownException` of that transaction. Its `age` is how many seconds ago the transaction began. It must never be too short, since the server may then answer `not-committed` for one it has forgotten:

```php title="outcome.php"
<?php

declare(strict_types=1);

use Mnemic\Exception\TransactionOutcomeUnknownException;
use Mnemic\Pool;
use Mnemic\TransactionOutcome;

require __DIR__ . '/vendor/autoload.php';

$pool = new Pool((string) getenv('MNEMIC_URL'));
$began = microtime(true);
try {
    $pool->execute(
        'UPDATE [Shop].[Products]
        SET ([Stock]: @stock)
        WHERE [Sku] = @sku',
        ['stock' => 12, 'sku' => 'ELE-2001'],
    );
    echo "Saved\n";
} catch (TransactionOutcomeUnknownException $error) {
    $age = microtime(true) - $began + 1.0;
    $state = $pool->transactionOutcome($error->transactionId, $age)->state;
    echo $state === TransactionOutcome::COMMITTED ? 'Saved' : 'Not known to be saved', "\n";
}
$pool->close();
```

```shell
php outcome.php
```

It prints:

```text
Saved
```

`state` is `committed`, `not-committed`, `running` or `unknown`. A server that belongs to no group refuses the question.

## What stays on one server

A lease, a subscription and a connection opened with `Connection::connect` stay on the server chosen when they began, and nothing that runs on them is sent again.

- **A lease** that outlives its server fails, and the next `acquire()` gets a connection to the server that took over.
- **A subscription** ends with its server's error, and the pool never subscribes again by itself: what changed in between would be lost without a word.
- **`Connection::connect`** takes a URL of several addresses too. It opens one connection to a server that fits and does not follow the others. Each such call looks for the server anew, so an application that opens often uses a pool.

## See also

- [Several servers](../server-groups.md) — where reads go, what is sent again and every rule the client follows.
- [Transactions](transactions.md) — functions that run again, and batches.
- [The pool](pooling.md) — the connections a pool keeps to each server.
- [Telemetry](telemetry.md) — the spans of a call, each attempt one of its own.
