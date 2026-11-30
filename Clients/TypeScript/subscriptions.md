# Subscriptions

Hear of every change committed to a collection: `subscribe` runs a `SUBSCRIBE` statement, and `for await` reads its notifications as they arrive.

These examples run on the sample database your [README](README.md#the-examples-collections) created.

## Watch for changes

This watcher subscribes to the orders, places one, and stops at the first notification, or after ten seconds with exit code 1:

```ts
import { createClient, guid, mql } from '@mnemic/client';

await using shop = createClient(process.env['MNEMIC_URL'] ?? '');

await using orders = await shop.subscribe('SUBSCRIBE TO [Shop].[Orders]');
const order = guid(crypto.randomUUID());
await shop.execute(mql`INSERT INTO [Shop].[Orders]
  ([Id]: ${order}, [CustomerId]: ${3})`);

// Ending the subscription after ten seconds ends the loop.
const timer = setTimeout(() => {
  orders.unsubscribe().catch(console.error);
}, 10_000);
let seen = 0;
for await (const change of orders) {
  if (change.kind === 'change') {
    console.log(change.changeType, change.collection, change.key.type);
    seen++;
    break;
  }
}
clearTimeout(timer);
if (seen === 0) {
  console.error('No notification came within ten seconds.');
  process.exitCode = 1;
}

// Delete the order, so the sample stays as the README made it.
await shop.execute(mql`DELETE FROM [Shop].[Orders]
WHERE [Id] = ${order}`);
```

It prints:

```text
Insert [Shop].[Orders] GUID
```

A notification carries the changed document's collection, its primary key with the key's type, the kind of change and its time. It does not carry the document itself, which you read when you need it. Notifications are a signal, not a log: one sent while no connection was there to receive it is never sent again ([subscriptions](../../MqlReference/subscriptions.md)).

## What a notification holds

| Member | What it is |
|---|---|
| `kind` | `change` for `SUBSCRIBE TO …`, `dependency` for `SUBSCRIBE TO DEPENDENCY …`, `plugin` for `SUBSCRIBE TO PLUGIN …`. |
| `collection` | The changed document's collection, as the catalog names it when the change commits, such as `[Shop].[Orders]`. |
| `key` | The document's primary key: its `type`, such as `GUID` or `INT64`, and its `value`, a `string` for a `GUID` or a `STRING`, a `bigint` for an `INT64`, a `number` for a narrower integer and a `Uint8Array` for `BYTES`. |
| `changeType` | `Insert`, `Update`, `Delete`, `Seal` or `Unseal`, and in a temporal collection also `InsertVersion`, `TemporalEnd`, `VersionActivated` and `VersionExpired`. |
| `timestamp` | When the change committed, or for `VersionActivated` and `VersionExpired` the temporal boundary at which the version took effect or ended, a `DateTime` in UTC. |
| `source` | For a dependency subscription, the referenced document whose change reached this one, its `collection` and `key`. It is `null` for every other kind. |
| `subscriptionId` | The subscription the notification reached. |

## What a subscription names

A `WHERE` on the primary key is told about one document only. Any other condition is told about the documents that match it before or after the change. Values travel as parameters, as in every statement. Each subscription here stops at its first notification, and both stop after ten seconds with exit code 1:

```ts
import { createClient, mql } from '@mnemic/client';

await using shop = createClient(process.env['MNEMIC_URL'] ?? '');

const sku = 'ELE-2001';
await using headphones = await shop.subscribe(mql`SUBSCRIBE TO [Shop].[Products]
WHERE [Sku] = ${sku}`);
await using lowStock = await shop.subscribe(mql`SUBSCRIBE TO [Shop].[Products]
WHERE [Stock] < ${5}`);

await shop.execute(mql`UPDATE [Shop].[Products]
SET ([Stock]: ${3})
WHERE [Sku] = ${sku}`);

// Ending both subscriptions after ten seconds ends the loops.
const timer = setTimeout(() => {
  for (const subscription of [headphones, lowStock]) {
    subscription.unsubscribe().catch(console.error);
  }
}, 10_000);
let seen = 0;
for (const subscription of [headphones, lowStock]) {
  for await (const change of subscription) {
    if (change.kind === 'change') {
      console.log(`${change.changeType} ${String(change.key.value)}`);
      seen++;
      break;
    }
  }
}
clearTimeout(timer);
if (seen < 2) {
  console.error('Not every subscription was told within ten seconds.');
  process.exitCode = 1;
}

// Put the headphones' stock back.
await shop.execute(mql`UPDATE [Shop].[Products]
SET ([Stock]: ${12})
WHERE [Sku] = ${sku}`);
```

It prints:

```text
Update ELE-2001
Update ELE-2001
```

### Details

- `subscribe` reads `SUBSCRIBE` in any case, past comments and the white space MQL skips between tokens, U+0020 and U+0009 to U+000D ([a statement's first word](../conventions.md#a-statements-first-word)).
- A statement whose first word is another, such as `UNSUBSCRIBE`, `SUBSCRIBED` or `SUBSCRIBE1`, is refused with a `TypeError` before it is sent. So is one that begins with no word, as one does that begins with any other white space, such as U+00A0.
- On a client, the refusal comes before a connection is leased for the statement. `execute` runs every other statement.

## Dependencies

`SUBSCRIBE TO DEPENDENCY` names one document by its primary key. It is told when a document it references changes, through a reference, a pinned reference or an array of them, rather than when the document itself does. Its notifications' `kind` is `dependency`: their `collection` and `key` name the document the subscription names, and their `source` the referenced document that changed.

Each of the sample's reviews references the product it reviews, so a subscription to a review's dependencies is told when that product changes. This one is told of a restock, and stops at its first notification, or after ten seconds with exit code 1:

```ts
import { createClient, guid, mql } from '@mnemic/client';

await using shop = createClient(process.env['MNEMIC_URL'] ?? '');

const review = guid('40000000-0000-4000-8000-000000000001');
await using reviewed = await shop.subscribe(mql`SUBSCRIBE TO DEPENDENCY [Shop].[Reviews]
WHERE [Id] = ${review}`);
await shop.execute(mql`UPDATE [Shop].[Products]
SET ([Stock]: [Stock] + 1)
WHERE [Sku] = ${'ELE-2001'}`);

// Ending the subscription after ten seconds ends the loop.
const timer = setTimeout(() => {
  reviewed.unsubscribe().catch(console.error);
}, 10_000);
let seen = 0;
for await (const change of reviewed) {
  if (change.kind === 'dependency') {
    const { source } = change;
    const from = `${source?.collection ?? ''} ${String(source?.key.value)}`;
    const to = `${change.collection} ${String(change.key.value)}`;
    console.log(`${to}: ${change.changeType} of ${from}`);
    seen++;
    break;
  }
}
clearTimeout(timer);
if (seen === 0) {
  console.error('No notification came within ten seconds.');
  process.exitCode = 1;
}

// Put the stock back.
await shop.execute(`UPDATE [Shop].[Products]
SET ([Stock]: [Stock] - 1)
WHERE [Sku] = 'ELE-2001'`);
```

It prints:

```text
[Shop].[Reviews] 40000000-0000-4000-8000-000000000001: Update of [Shop].[Products] ELE-2001
```

## Plugin channels

A plugin the server runs can emit events of its own on a named channel. `SUBSCRIBE TO PLUGIN … CHANNEL …` receives the events of one plugin on one channel: the plugin named by its id, a `guid` as `LIST PLUGINS` lists it, and the channel by its name, compared with its case ([plugin-emitted notifications](../../MqlReference/subscriptions.md#plugin-emitted-notifications)). Their notifications' `kind` is `plugin`, and each holds the plugin's `pluginId`, the `channel` and the event's `payload`, bytes whose meaning is the plugin's.

The server makes such a subscription for any plugin id and channel, and one on which no plugin emits receives nothing. So a reader that waits for an event bounds its wait, as this one does by ending the subscription after a second:

```ts
import { createClient, guid, mql } from '@mnemic/client';

await using shop = createClient(process.env['MNEMIC_URL'] ?? '');

const workflow = guid('0f8c6e2a-5b1d-4a3e-9c7f-2d4b6a8e1c30');
await using ready = await shop.subscribe(mql`SUBSCRIBE TO PLUGIN ${workflow}
CHANNEL ${'task_ready'}`);

// Ending the subscription ends the loop, so it reads the events of one second.
const second = setTimeout(() => {
  ready.unsubscribe().catch(console.error);
}, 1_000);
let received = 0;
for await (const event of ready) {
  if (event.kind === 'plugin') {
    received++;
    console.log(event.channel, new TextDecoder().decode(event.payload));
  }
}
clearTimeout(second);
console.log(received === 0 ? 'No event came within a second.' : `${received} events came.`);
```

It prints:

```text
No event came within a second.
```

## Reading notifications

Notifications wait in the subscription until the loop reads them. Once `bufferSize` of them wait, 1,024 by default, the connection stops reading, so the server's own flow control holds the next ones back.

While another statement on the same connection awaits its answer, the connection reads on past `bufferSize`, so the answer never waits behind notifications nobody read. The server bounds what it keeps unread meanwhile, and a client's subscription has a connection of its own:

```ts
import { createClient } from '@mnemic/client';

await using shop = createClient(process.env['MNEMIC_URL'] ?? '');

const options = { bufferSize: 64 };
await using orders = await shop.subscribe('SUBSCRIBE TO [Shop].[Orders]', undefined, options);
console.log(`${orders.kind} subscription, active: ${String(orders.active)}`);
```

It prints:

```text
change subscription, active: true
```

A `signal` in the same options cancels the `SUBSCRIBE` itself. A subscription the server made all the same is ended with `UNSUBSCRIBE` before the call rejects with the signal's reason.

## How a subscription ends

Leaving a `for await` loop early, `unsubscribe()` and the end of an `await using` block send `UNSUBSCRIBE`. Notifications stop at once, those not read yet are dropped, and the call settles once the server answered. An `unsubscribe()` that fails can be called again, and one of a subscription that already ended sends nothing.

A subscription also ends without `UNSUBSCRIBE`. The loop then ends, or throws:

- When the server ends it, because a committed drop removed its collection or a relation its condition reads, the loop throws a `MnemicError` of class `User` and code [`COLLECTION_NOT_FOUND`](../../MqlReference/errors.md#collection_not_found), once the notifications that came before are read.
- When its connection fails or the server ends the session, the loop throws that failure, a `MnemicConnectionError` or the [`SESSION_TERMINATED`](../../MqlReference/errors.md#session_terminated) error.
- When the application ends it otherwise, by `reset()` on the connection, closing the connection or the client, or giving its lease back, the loop ends without an error. The notifications not read yet are dropped, as `unsubscribe()` drops them.

`ended` settles once the subscription ended, whichever way. It resolves when the application ended it, and rejects with the server's error or the connection's failure:

```ts
import { createClient, MnemicError, type Subscription } from '@mnemic/client';

await using shop = createClient(process.env['MNEMIC_URL'] ?? '');

async function watch(subscription: Subscription): Promise<void> {
  try {
    for await (const change of subscription) {
      console.log(change.kind);
    }
  } catch (error) {
    if (error instanceof MnemicError && error.code === 'COLLECTION_NOT_FOUND') {
      console.log('The collection was dropped.');
    } else {
      throw error;
    }
  }
}

const orders = await shop.subscribe('SUBSCRIBE TO [Shop].[Orders]');
const watching = watch(orders);
await orders.unsubscribe();
await watching;
await orders.ended;
console.log(`active: ${String(orders.active)}`);
```

It prints:

```text
active: false
```

## Subscriptions on a pool

A subscription belongs to the session of the connection that made it. `subscribe` on a client leases a connection for the subscription alone and keeps it out of the pool for as long as the subscription lives. Once it ended, whichever way, the connection goes back to the pool and is reset there, and closing the client ends the subscriptions it made. `subscribe` on a connection, or on a lease, makes the subscription part of that session, so a `reset()` of it, closing it or giving the lease back ends the subscription too.

Nothing is subscribed again on its own. After the loop threw a connection's failure, subscribe again on a new connection and read what you may have missed meanwhile, since no notification is replayed.

## See also

- [Subscriptions](../../MqlReference/subscriptions.md) — `SUBSCRIBE` and what each kind of subscription is told.
- [Subscriptions in every client](../conventions.md#subscriptions) — what every client does with notifications.
- [The pool](pooling.md) — the connection a client's subscription keeps.
