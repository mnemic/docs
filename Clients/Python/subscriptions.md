# Subscriptions

Be told when a document changes: `subscribe` runs a `SUBSCRIBE` statement and delivers a notification for each change that commits to the documents it names.

These examples run on the sample database your [README](README.md#the-examples-collections) created.

## Watch for changes

This watcher subscribes to one product, changes it twice from a second connection and reads the two notifications. `get(timeout=10)` waits at most ten seconds for each, and raises `TimeoutError` when none came, which ends the program with an error:

```python
import os

import mnemic

url = os.environ["MNEMIC_URL"]
with mnemic.connect(url) as shop, mnemic.connect(url) as writer:
    watch = "SUBSCRIBE TO [Shop].[Products] WHERE [Sku] = @sku"
    with shop.subscribe(watch, {"sku": "ELE-2001"}) as changes:
        for stock in (11, 12):
            writer.execute(
                """
                UPDATE [Shop].[Products]
                SET ([Stock]: @stock)
                WHERE [Sku] = @sku
                """,
                {"stock": stock, "sku": "ELE-2001"},
            )
        for _ in range(2):
            change = changes.get(timeout=10)
            print(change.change_type.name, change.collection, change.key)
```

It prints:

```text
UPDATE [Shop].[Products] ELE-2001
UPDATE [Shop].[Products] ELE-2001
```

A notification carries the changed document's collection, its key and the kind of change, and `timestamp` says when it committed. It does not carry the document, which you read when you need it. `key` has the type of the collection's primary key, which `key_type` names.

`change_type` is a `mnemic.ChangeType`:

- `INSERT`, `UPDATE` and `DELETE`;
- `SEAL` and `UNSEAL`;
- in a temporal collection, also `INSERT_VERSION`, `TEMPORAL_END`, `VERSION_ACTIVATED` and `VERSION_EXPIRED`.

Notifications are a signal, not a log: one sent while a connection is down is not sent again ([subscriptions](../../MqlReference/subscriptions.md)).

## What a subscription names

The statement is MQL as any other, its values parameters. One connection can hold several subscriptions:

```python
import os
from decimal import Decimal

import mnemic

url = os.environ["MNEMIC_URL"]
by_sku = "SUBSCRIBE TO [Shop].[Products] WHERE [Sku] = @sku"
by_price = "SUBSCRIBE TO [Shop].[Products] WHERE [Price] < @limit"
with mnemic.connect(url) as shop, mnemic.connect(url) as writer:
    with (
        shop.subscribe(by_sku, {"sku": "ELE-2001"}),
        shop.subscribe(by_price, {"limit": Decimal(1000)}) as cheap,
    ):
        writer.execute(
            """
            UPDATE [Shop].[Products]
            SET ([Stock]: [Stock] + 1)
            WHERE [Sku] = 'CMP-1102'
            """
        )
        print(cheap.get(timeout=10).key, cheap.kind.name)
        # Put the stock back.
        writer.execute(
            """
            UPDATE [Shop].[Products]
            SET ([Stock]: [Stock] - 1)
            WHERE [Sku] = 'CMP-1102'
            """
        )
```

It prints:

```text
CMP-1102 CHANGE
```

- `SUBSCRIBE TO [Shop].[Products]` names every document of the collection. A `WHERE` names the documents its condition matches, before or after the change, and a primary key's equality names one document.
- `SUBSCRIBE TO DEPENDENCY [Shop].[Reviews] WHERE …` names one document by its primary key and is told when a document it references changes ([dependencies](#dependencies)).
- `SUBSCRIBE TO PLUGIN @plugin CHANNEL @channel` receives a plugin's events ([plugin channels](#plugin-channels)).

`kind` says which of the three the server made, as a `mnemic.SubscriptionKind`, and `id` is the identifier the server named the subscription by.

### Details

- `subscribe` runs only a statement whose first word is `SUBSCRIBE`, in any case, past comments and the white space MQL skips, U+0020 and U+0009 to U+000D ([a statement's first word](../conventions.md#a-statements-first-word)).
- The word ends as MQL ends a keyword, at any character but an ASCII letter, a digit or `_`.
- Any other statement raises `ValueError` before it is sent, and `pool.subscribe` raises it before it leases a connection. Among them are `SUBSCRIBED …`, `SUBSCRIBE1 …` and `UNSUBSCRIBE @id`.
- A statement that begins with any other white space, such as a no-break space, begins with no word, and is refused the same way.
- A statement the server answers without a subscription raises `InterfaceError`.

## Dependencies

A dependency subscription names one document, by its primary key in a `WHERE`. It is told when a document it references changes, through a reference, a pinned reference or an array of them, rather than when the document itself does. The sample database's reviews each reference the product they review:

```python
import os
import uuid

import mnemic

review = uuid.UUID("40000000-0000-4000-8000-000000000001")
watch = "SUBSCRIBE TO DEPENDENCY [Shop].[Reviews] WHERE [Id] = @id"
with mnemic.connect(os.environ["MNEMIC_URL"]) as shop:
    with shop.subscribe(watch, {"id": review}) as reviewed:
        shop.execute(
            """
            UPDATE [Shop].[Products]
            SET ([Stock]: [Stock] + 1)
            WHERE [Sku] = 'ELE-2001'
            """
        )
        change = reviewed.get(timeout=10)
        assert isinstance(change, mnemic.ChangeNotification)
        print(reviewed.kind.name, change.collection, change.key)
        print(change.change_type.name, change.source_collection, change.source_key)
    # Put the stock back.
    shop.execute(
        """
        UPDATE [Shop].[Products]
        SET ([Stock]: [Stock] - 1)
        WHERE [Sku] = 'ELE-2001'
        """
    )
```

It prints:

```text
DEPENDENCY [Shop].[Reviews] 40000000-0000-4000-8000-000000000001
UPDATE [Shop].[Products] ELE-2001
```

The notification's `collection` and `key` name the review. Its `source_collection` and `source_key` name the product whose change reached it, and its `change_type` and `timestamp` are the product's change. A dependency subscription always takes a `WHERE`. The review's own changes reach a change subscription to it, `SUBSCRIBE TO [Shop].[Reviews] WHERE [Id] = @id`.

## Plugin channels

A plugin running on the server can publish events on channels it names, and a plugin-channel subscription receives those of one channel. `SUBSCRIBE TO PLUGIN @plugin CHANNEL @channel` names the plugin by the `uuid.UUID` that `LIST PLUGINS` lists as its `Id`, and the channel by its name, compared exactly:

```python
import os
import uuid

import mnemic

workflow = uuid.UUID("0f8c6e2a-5b1d-4a3e-9c7f-2d4b6a8e1c30")
watch = "SUBSCRIBE TO PLUGIN @plugin CHANNEL @channel"
with mnemic.connect(os.environ["MNEMIC_URL"]) as shop:
    with shop.subscribe(watch, {"plugin": workflow, "channel": "task_ready"}) as tasks:
        try:
            task = tasks.get(timeout=1)
        except TimeoutError:
            print(tasks.kind.name, "subscription: no task became ready")
        else:
            assert isinstance(task, mnemic.PluginNotification)
            print(task.plugin_id, task.channel, task.payload.decode())
```

It prints:

```text
PLUGIN subscription: no task became ready
```

The subscription's `kind` is `SubscriptionKind.PLUGIN`, and each notification is a `mnemic.PluginNotification`. It carries the `plugin_id`, the `channel` and the `payload`, the bytes the plugin published, which the client hands on as they are. A plugin's documentation names its channels and what their payloads hold.

The server makes the subscription whether or not the plugin runs on it, or ever publishes on the channel, so a subscription that receives nothing is no error. A server without the plugin, as a server is unless its operator installed one, prints the line above.

## Reading notifications

A subscription is an iterator of its notifications, in the order they arrived, and `for change in changes` waits as long as the next one takes. `get(timeout)` reads the next one and raises `TimeoutError` when none arrived in time, so a program that must not wait for ever reads with it:

```python
import os

import mnemic

url = os.environ["MNEMIC_URL"]
with mnemic.connect(url) as shop, mnemic.connect(url) as writer:
    with shop.subscribe("SUBSCRIBE TO [Shop].[Products]") as changes:
        writer.execute(
            """
            UPDATE [Shop].[Products]
            SET ([Stock]: [Stock] + 1)
            WHERE [Sku] = 'HOM-3001'
            """
        )
        change = changes.get(timeout=10)
        print(change.change_type.name, change.key)
    # Put the stock back.
    writer.execute(
        """
        UPDATE [Shop].[Products]
        SET ([Stock]: [Stock] - 1)
        WHERE [Sku] = 'HOM-3001'
        """
    )
```

It prints:

```text
UPDATE HOM-3001
```

Notifications wait in the subscription until you read them:

- Once `max_unread_notifications` of them wait unread, 1,024 by default, the connection stops reading the socket while it has no statement awaiting its answer. The server then holds the rest until you take them, and the connection reads on once a quarter of the bound is left unread.
- While a statement on the connection awaits its answer, the connection reads on past the bound, since that answer arrives behind the notifications.
- The server ends a session that leaves more notifications unread than it holds ([unread pushes](../../Protocol/push.md#unread-pushes)).

So a subscription whose notifications nobody reads keeps its connection from reading anything but the answers to its own statements.

## How a subscription ends

A subscription you end ends without an error: the iteration stops, `get()` returns `None`, and the notifications you have not read are dropped. You end it by any of these:

- `close()` or leaving the `with` block, which sends `UNSUBSCRIBE` with the subscription's identifier;
- `reset()`, which ends every subscription of the session;
- closing the connection;
- returning the lease it was made on.

A subscription also ends on its own, and the iteration then raises the end once the notifications that arrived before it are read:

- The server ends it when a drop commits that removes its collection, or a relation its condition reads: `UserError`, code [`COLLECTION_NOT_FOUND`](../../MqlReference/errors.md#collection_not_found).
- A connection that fails ends its subscriptions with its failure, such as `ConnectionLostError`. The client does not subscribe again on its own: when you connect again, subscribe again and read what you may have missed.

Closing a subscription that already ended sends nothing.

## Subscriptions on a pool

`pool.subscribe` leases a connection to the subscription alone, which no other caller gets while the subscription lives. It returns the connection, through a reset, once the subscription is closed or ended:

```python
import os

import mnemic

with mnemic.ConnectionPool(os.environ["MNEMIC_URL"]) as pool:
    with pool.subscribe("SUBSCRIBE TO [Shop].[Products]") as changes:
        pool.execute(
            """
            UPDATE [Shop].[Products]
            SET ([Stock]: [Stock] + 1)
            WHERE [Sku] = 'ELE-2001'
            """
        )
        print(changes.get(timeout=10).key, pool.leased_count)
    print(pool.leased_count)
    # Put the stock back.
    pool.execute(
        """
        UPDATE [Shop].[Products]
        SET ([Stock]: [Stock] - 1)
        WHERE [Sku] = 'ELE-2001'
        """
    )
```

It prints:

```text
ELE-2001 1
0
```

A subscription made with a lease's `subscribe` ends without an error when the lease is given back, since the pool resets the session.

## asyncio

`AsyncConnection.subscribe` and `AsyncConnectionPool.subscribe` return an `AsyncSubscription`. Read it with `async for` or `await get(timeout)`, and close it with `async with` or `aclose()`:

```python
import asyncio
import os

import mnemic


async def main() -> None:
    async with await mnemic.AsyncConnection.connect(os.environ["MNEMIC_URL"]) as shop:
        watch = "SUBSCRIBE TO [Shop].[Products] WHERE [Sku] = @sku"
        async with await shop.subscribe(watch, {"sku": "ELE-2001"}) as changes:
            await shop.execute(
                """
                UPDATE [Shop].[Products]
                SET ([Stock]: [Stock] + 1)
                WHERE [Sku] = 'ELE-2001'
                """
            )
            change = await changes.get(timeout=10)
            print(change.change_type.name, change.key)
        # Put the stock back.
        await shop.execute(
            """
            UPDATE [Shop].[Products]
            SET ([Stock]: [Stock] - 1)
            WHERE [Sku] = 'ELE-2001'
            """
        )


asyncio.run(main())
```

It prints:

```text
UPDATE ELE-2001
```

## See also

- [Subscriptions](../../MqlReference/subscriptions.md) — `SUBSCRIBE` in MQL.
- [Subscriptions](../conventions.md#subscriptions) — the rules every client's subscriptions share.
- [The pool](pooling.md) — leases and the reset that ends a lease's subscriptions.
