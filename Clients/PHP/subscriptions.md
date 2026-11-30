# Subscriptions

Be told about each change that commits to the documents you name: `subscribe` runs a `SUBSCRIBE` statement and delivers its notifications.

These examples run on the sample database your [README](README.md#the-examples-collections) created.

## Watch for changes

Here one connection watches `[Shop].[Reviews]` while another adds a review. `next(10.0)` waits up to 10 seconds for the notification, and the program throws when none came, so a watcher that hears nothing exits with an error:

```php title="watch.php"
<?php

declare(strict_types=1);

use Mnemic\Connection;

require __DIR__ . '/vendor/autoload.php';

$shop = Connection::connect((string) getenv('MNEMIC_URL'));
$writer = Connection::connect((string) getenv('MNEMIC_URL'));

$reviews = $shop->subscribe('SUBSCRIBE TO [Shop].[Reviews]');
$writer->execute("INSERT INTO [Shop].[Reviews] ([Sku]: 'CMP-1101', [Stars]: 4)");
$change = $reviews->next(10.0) ?? throw new RuntimeException('Nothing arrived in 10 seconds.');
echo $change->changeType->value, ' ', $change->collection, ' ', $change->key, "\n";
// Delete the review, so the sample stays as the README made it.
$writer->execute(
    'DELETE FROM [Shop].[Reviews]
    WHERE [Id] = @id',
    ['id' => $change->key],
);
$reviews->close();
$writer->close();
$shop->close();
```

```shell
php watch.php
```

It prints:

```text
Insert [Shop].[Reviews] <uuid>
```

A `Mnemic\Protocol\ChangeNotification` names the changed document and how it changed, but it does not carry the document, which the program reads when it needs it. Notifications are a signal, not a log: one sent while a connection is down is not sent again ([subscriptions](../../MqlReference/subscriptions.md)).

### Details

- `collection` and `key` name the changed document, and `keyType` is the collection's primary key's MQL type.
- `changeType` is a `ChangeType`: `Insert`, `Update` or `Delete`, `Seal` or `Unseal`, and in a temporal collection also `InsertVersion`, `TemporalEnd`, `VersionActivated` and `VersionExpired`.
- `timestamp` is the instant the change committed, in UTC. For `VersionActivated` and `VersionExpired` it is the temporal boundary at which the version took effect or ended.

## What a subscription names

The statement is MQL as any other, its values parameters:

```php title="named.php"
<?php

declare(strict_types=1);

use Mnemic\Connection;
use Mnemic\Decimal;

require __DIR__ . '/vendor/autoload.php';

$shop = Connection::connect((string) getenv('MNEMIC_URL'));
$mug = $shop->subscribe(
    'SUBSCRIBE TO [Shop].[Products]
    WHERE [Sku] = @sku',
    ['sku' => 'HOM-3002'],
);
$cheap = $shop->subscribe(
    'SUBSCRIBE TO [Shop].[Products]
    WHERE [Price] < @limit',
    ['limit' => Decimal::fromInt(1000)],
);
$shop->execute(
    "UPDATE [Shop].[Products]
    SET ([Stock]: [Stock] + 1)
    WHERE [Sku] = 'HOM-3001'",
);
$change = $cheap->next(10.0) ?? throw new RuntimeException('Nothing arrived in 10 seconds.');
echo $change->key, ' changed, told by a ', $cheap->kind()->name, " subscription\n";
// Put the stock back.
$shop->execute(
    "UPDATE [Shop].[Products]
    SET ([Stock]: [Stock] - 1)
    WHERE [Sku] = 'HOM-3001'",
);
$mug->close();
$cheap->close();
$shop->close();
```

```shell
php named.php
```

It prints:

```text
HOM-3001 changed, told by a Change subscription
```

- `SUBSCRIBE TO [Shop].[Products]` names every document of the collection. A `WHERE` names the documents its condition matches, before or after the change, and a primary key's equality names one document.
- `SUBSCRIBE TO DEPENDENCY [Shop].[Reviews] WHERE …` names one document by its primary key, and is told when a document it references changes ([dependencies](#dependencies)).
- `SUBSCRIBE TO PLUGIN @plugin CHANNEL @channel` receives the events a plugin running on the server publishes on a channel ([plugin channels](#plugin-channels)).

`kind()` says which of the three the server made, `SubscriptionKind::Change`, `Dependency` or `Plugin`, and `id()` is the identifier the server named the subscription by.

### Details

A statement whose first word is no `SUBSCRIBE` is refused with a `ValueException` before it is sent, and on a pool before a connection is leased. The client reads that word in any case, past comments and the white space MQL skips, U+0020 and U+0009 to U+000D ([a statement's first word](../conventions.md#a-statements-first-word)). So `SUBSCRIBED`, `SUBSCRIBE1` and a `SUBSCRIBE` after any other white space, such as a no-break space, are refused, as the server would refuse them.

## Dependencies

A dependency subscription names one document, by its primary key in a `WHERE`. It is told when a document it references changes, through a reference, a pinned reference or an array of them, rather than when the document itself does. The sample's first review references the headphones it reviews:

```php title="dependency.php"
<?php

declare(strict_types=1);

use Mnemic\Connection;
use Mnemic\Uuid;

require __DIR__ . '/vendor/autoload.php';

$shop = Connection::connect((string) getenv('MNEMIC_URL'));
$review = Uuid::parse('40000000-0000-4000-8000-000000000001');
$reviewed = $shop->subscribe(
    'SUBSCRIBE TO DEPENDENCY [Shop].[Reviews]
    WHERE [Id] = @id',
    ['id' => $review],
);
$shop->execute(
    "UPDATE [Shop].[Products]
    SET ([Stock]: [Stock] + 1)
    WHERE [Sku] = 'ELE-2001'",
);
$change = $reviewed->next(10.0) ?? throw new RuntimeException('Nothing arrived in 10 seconds.');
echo $reviewed->kind()->name, ': ', $change->collection, ' ', $change->key, "\n";
$source = $change->sourceCollection . ' ' . $change->sourceKey;
echo 'reached by the ', $change->changeType->value, ' of ', $source, "\n";
// Put the stock back.
$shop->execute(
    "UPDATE [Shop].[Products]
    SET ([Stock]: [Stock] - 1)
    WHERE [Sku] = 'ELE-2001'",
);
$reviewed->close();
$shop->close();
```

```shell
php dependency.php
```

It prints:

```text
Dependency: [Shop].[Reviews] 40000000-0000-4000-8000-000000000001
reached by the Update of [Shop].[Products] ELE-2001
```

The notification's `collection` and `key` name the review. Its `sourceCollection` and `sourceKey`, with the key's MQL type in `sourceKeyType`, name the product whose change reached it, and its `changeType` and `timestamp` are the product's change. A change subscription's notifications have no source, all three `null`. A dependency subscription takes a `WHERE` always, and the review's own changes reach a change subscription to it, `SUBSCRIBE TO [Shop].[Reviews] WHERE [Id] = @id`.

## Plugin channels

A plugin running on the server can publish events on channels of its own, and a plugin-channel subscription receives those of one channel ([plugin-emitted notifications](../../MqlReference/subscriptions.md#plugin-emitted-notifications)). `SUBSCRIBE TO PLUGIN @plugin CHANNEL @channel` names the plugin by the `Uuid` that `LIST PLUGINS` lists as its `Id`, and the channel by its name, compared exactly. A plugin's documentation names its channels and what their payloads hold:

```php title="plugin.php"
<?php

declare(strict_types=1);

use Mnemic\Connection;
use Mnemic\Protocol\PluginNotification;
use Mnemic\Uuid;

require __DIR__ . '/vendor/autoload.php';

$shop = Connection::connect((string) getenv('MNEMIC_URL'));
$workflow = Uuid::parse('0f8c6e2a-5b1d-4a3e-9c7f-2d4b6a8e1c30');
$tasks = $shop->subscribe(
    'SUBSCRIBE TO PLUGIN @plugin CHANNEL @channel',
    ['plugin' => $workflow, 'channel' => 'task_ready'],
);
$task = $tasks->next(1.0);
if ($task instanceof PluginNotification) {
    echo $task->pluginId, ' ', $task->channel, ' ', $task->payload, "\n";
} else {
    echo $tasks->kind()->name, " subscription: no task became ready\n";
}
$tasks->close();
$shop->close();
```

```shell
php plugin.php
```

It prints:

```text
Plugin subscription: no task became ready
```

Its `kind()` is `SubscriptionKind::Plugin`, and each notification is a `Mnemic\Protocol\PluginNotification`. It carries the `pluginId`, the `channel` and the `payload`, the bytes the plugin published as a string, which the client hands on as they are. The server makes the subscription whether or not the plugin runs on it, or ever publishes on the channel. So a subscription that receives nothing is no error, and `next` returns `null` once its wait ends: a server without the plugin prints the line of the second branch.

## Reading notifications

`next($timeout)` returns the next notification, in the order they arrived, waiting up to `$timeout` seconds, or for ever without one. It returns `null` when the wait ended first, which leaves the subscription open, and a `CancelHandle` ends the wait the same way. Here the program reads the notifications of two new reviews, and throws when one does not come within 10 seconds:

```php title="loop.php"
<?php

declare(strict_types=1);

use Mnemic\Connection;

require __DIR__ . '/vendor/autoload.php';

$shop = Connection::connect((string) getenv('MNEMIC_URL'));
$changes = $shop->subscribe('SUBSCRIBE TO [Shop].[Reviews]');
$shop->execute(
    "INSERT INTO [Shop].[Reviews] (
      ([Sku]: 'HOM-3002', [Stars]: 5),
      ([Sku]: 'HOM-3002', [Stars]: 4)
    )",
);
for ($read = 1; $read <= 2; $read++) {
    $change = $changes->next(10.0) ?? throw new RuntimeException('Nothing arrived in 10 seconds.');
    echo $read, ': ', $change->changeType->value, ' of a review of HOM-3002', "\n";
}
// Delete the two reviews, so the sample stays as the README made it.
$shop->execute(
    "DELETE FROM [Shop].[Reviews]
    WHERE [Sku] = 'HOM-3002'",
);
$changes->close();
$shop->close();
```

```shell
php loop.php
```

It prints:

```text
1: Insert of a review of HOM-3002
2: Insert of a review of HOM-3002
```

A `foreach` over the subscription waits for each notification, with no bound, until the subscription ends, so a watcher that must stop reads with `next`. Leaving such a loop early, by `break`, `return` or an exception, closes the subscription ([how a subscription ends](#how-a-subscription-ends)).

### Details

- Notifications wait in the subscription until the program reads them, and are read from the connection only while a call waits on it, as everything the connection reads is.
- Once as many notifications wait unread as the connection's `subscriptionBuffer` allows, 1,024 by default, the connection stops reading its socket. The server then holds the rest until the program takes them.
- While a statement on the connection awaits its answer, the connection reads on past the bound, so the notifications never hold an answer up.
- The server in turn holds only so many notifications a connection has not read, and ends the session of one that leaves more ([unread pushes](../../Protocol/push.md#unread-pushes)).
- Under the Revolt waiter, one fiber reads a subscription while others run statements on the same connection.

## How a subscription ends

A subscription the program ends ends without an error: `next` returns `null`, a loop over it stops, and the notifications it has not read are dropped. The program ends it:

- by `close()`, which sends `UNSUBSCRIBE` with the subscription's identifier and returns once the server answered, within the cancellation grace, and can be called again after a failure;
- by leaving a loop over it early, which writes `UNSUBSCRIBE` and reads nothing: its answer is read by the statement that runs on the connection next, and one that fails closes the connection;
- by `reset()`, which ends every subscription of the session, and by closing the connection;
- by releasing the lease it was made on.

The subscription also ends on its own, and `next` and the loop then throw the end once the notifications that arrived before it are read:

- The server ends it when a drop commits that removes its collection, or a relation its condition reads: a `UserException` whose `errorCode` is [`COLLECTION_NOT_FOUND`](../../MqlReference/errors.md#collection_not_found).
- A connection that fails ends its subscriptions with its failure, such as a `ConnectionLostException`. When the server ends the session, they end with its `SessionTerminatedException`, of code [`SESSION_TERMINATED`](../../MqlReference/errors.md#session_terminated).

The client does not subscribe again on its own: a program that connects again subscribes again and reads what it may have missed. `isEnded()` says whether the subscription ended, and `error()` is then what ended it, `null` when the program did. Closing a subscription that already ended sends nothing.

## Subscriptions on a pool

`$pool->subscribe` leases a connection to the subscription alone, which no other caller gets while the subscription lives. The pool takes it back, through a reset, once the subscription is closed or ended:

```php title="pool-subscription.php"
<?php

declare(strict_types=1);

use Mnemic\Pool;

require __DIR__ . '/vendor/autoload.php';

$pool = new Pool((string) getenv('MNEMIC_URL'));
$changes = $pool->subscribe(
    'SUBSCRIBE TO [Shop].[Products]
    WHERE [Sku] = @sku',
    ['sku' => 'HOM-3001'],
);
$pool->execute(
    "UPDATE [Shop].[Products]
    SET ([Stock]: [Stock] + 1)
    WHERE [Sku] = 'HOM-3001'",
);
$change = $changes->next(10.0) ?? throw new RuntimeException('Nothing arrived in 10 seconds.');
echo $change->key, ' changed while ', $pool->stats()->leased, " connection was leased\n";
$changes->close();
echo $pool->stats()->leased, " leased once the subscription closed\n";
// Put the stock back.
$pool->execute(
    "UPDATE [Shop].[Products]
    SET ([Stock]: [Stock] - 1)
    WHERE [Sku] = 'HOM-3001'",
);
$pool->close();
```

```shell
php pool-subscription.php
```

It prints:

```text
HOM-3001 changed while 1 connection was leased
0 leased once the subscription closed
```

A subscription made with `subscribe` on a lease ends, without an error, when the lease is released, since the pool resets the session. Closing the pool ends its subscriptions the same way.

## See also

- [Subscriptions](../../MqlReference/subscriptions.md) — `SUBSCRIBE` in MQL
- [Subscriptions](../conventions.md#subscriptions) — the rule every client follows
- [Push frames](../../Protocol/push.md) — how notifications travel
- [The pool](pooling.md) — leases and their reset
