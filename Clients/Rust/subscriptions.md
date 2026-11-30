# Subscriptions

Hear of each change that commits to the documents a `SUBSCRIBE` statement names, as it commits.

These examples run on the sample database your [README](README.md#the-examples-collections) created.

## Watch for changes

`subscribe` runs a `SUBSCRIBE` statement and returns its subscription, and `next()` waits for its next notification. This watcher waits at most 10 seconds for a change to the products, and exits with a failure when none comes or the subscription fails. Every change watcher on this page fails in the same way. A second connection writes the change, adding one to the headphones' stock, and takes it off again once the wait ended. Every program on this page puts back what it writes in this way, so the sample stays as your README made it:

```rust title="src/main.rs"
use std::env;
use std::process::ExitCode;
use std::time::Duration;

use mnemic::{Connection, Notification};

#[tokio::main]
async fn main() -> Result<ExitCode, Box<dyn std::error::Error>> {
    let url = env::var("MNEMIC_URL")?;
    let shop = Connection::connect(&url).await?;
    let writer = Connection::connect(&url).await?;

    let mut changes = shop.subscribe("SUBSCRIBE TO [Shop].[Products]").await?;
    writer
        .execute(
            "UPDATE [Shop].[Products]
             SET ([Stock]: [Stock] + 1)
             WHERE [Sku] = 'ELE-2001'",
        )
        .await?;
    let next = tokio::time::timeout(Duration::from_secs(10), changes.next()).await;
    // Take the extra headphones off the stock again, whatever the watcher heard.
    writer
        .execute(
            "UPDATE [Shop].[Products]
             SET ([Stock]: [Stock] - 1)
             WHERE [Sku] = 'ELE-2001'",
        )
        .await?;

    let Ok(Some(next)) = next else {
        eprintln!("no change came within 10 seconds");
        return Ok(ExitCode::FAILURE);
    };
    if let Notification::Change(change) = next? {
        println!(
            "{:?} of {} {:?}",
            change.change_type(),
            change.collection(),
            change.key()
        );
    }
    changes.unsubscribe().await?;
    writer.close().await?;
    shop.close().await?;
    Ok(ExitCode::SUCCESS)
}
```

It prints:

```text
Update of [Shop].[Products] String("ELE-2001")
```

- A `mnemic::Notification::Change` carries the changed document's `collection()`, its `key()`, a `mnemic::Key` of the collection's primary key's type, the `change_type()` and its `time()`, in UTC. It does not carry the document, which the program reads when it needs it.
- `time()` is when the change committed, or for `VersionActivated` and `VersionExpired` the temporal boundary at which the version took effect or ended.
- `change_type()` is a `mnemic::ChangeType`: `Insert`, `Update` or `Delete`, `Seal` or `Unseal`, and in a temporal collection also `InsertVersion`, `TemporalEnd`, `VersionActivated` and `VersionExpired`.
- Notifications are a signal, not a log: one sent while a connection is down is not sent again ([subscriptions](../../MqlReference/subscriptions.md)). A program that connects again subscribes again and reads what it may have missed.

## What a subscription names

The statement is MQL as any other, its values parameters:

```rust title="src/main.rs"
use std::env;
use std::process::ExitCode;
use std::time::Duration;

use mnemic::{Connection, Decimal, Notification, mql};

#[tokio::main]
async fn main() -> Result<ExitCode, Box<dyn std::error::Error>> {
    let shop = Connection::connect(&env::var("MNEMIC_URL")?).await?;

    let sku = "ELE-2001";
    let mut headphones = shop
        .subscribe(mql!(
            "SUBSCRIBE TO [Shop].[Products]
             WHERE [Sku] = {sku}"
        ))
        .await?;
    let limit = Decimal::from(1000);
    let mut cheap = shop
        .subscribe(mql!(
            "SUBSCRIBE TO [Shop].[Products]
             WHERE [Price] < {limit}"
        ))
        .await?;
    shop.execute(
        "UPDATE [Shop].[Products]
         SET ([Stock]: [Stock] + 1)
         WHERE [Sku] = 'CMP-1102'",
    )
    .await?;
    let next = tokio::time::timeout(Duration::from_secs(10), cheap.next()).await;
    shop.execute(
        "UPDATE [Shop].[Products]
         SET ([Stock]: [Stock] - 1)
         WHERE [Sku] = 'CMP-1102'",
    )
    .await?;

    let Ok(Some(next)) = next else {
        eprintln!("no change came within 10 seconds");
        return Ok(ExitCode::FAILURE);
    };
    if let Notification::Change(change) = next? {
        println!("{:?} told of {:?}", cheap.kind(), change.key());
    }
    headphones.unsubscribe().await?;
    cheap.unsubscribe().await?;
    shop.close().await?;
    Ok(ExitCode::SUCCESS)
}
```

It prints:

```text
Change told of String("CMP-1102")
```

- `SUBSCRIBE TO [Shop].[Products]` names every document of the collection, and a `WHERE` the documents its condition matches, before or after the change. A primary key's equality names one document.
- `SUBSCRIBE TO DEPENDENCY [Shop].[Reviews] WHERE …` names one document by its primary key and is told when a document it references changes ([dependencies](#dependencies)).
- `SUBSCRIBE TO PLUGIN @plugin CHANNEL @channel` receives a plugin's events ([plugin channels](#plugin-channels)).
- `kind()` says which of the three the server made, `SubscriptionKind::Change`, `Dependency` or `Plugin`, and `id()` is the identifier the server named the subscription by.
- A statement whose first word is not `SUBSCRIBE` in some case, such as `SUBSCRIBED`, `SUBSCRIBE1` or `UNSUBSCRIBE`, is refused with an `Error::Refused` before it is sent, and on a pool before it waits for a lease. The first word is read past comments and the white space MQL skips, U+0020 and U+0009 to U+000D ([a statement's first word](../conventions.md#a-statements-first-word)).
- A statement that begins with no word, as one does that begins with any other white space, such as U+00A0, is refused the same way.

## Dependencies

`SUBSCRIBE TO DEPENDENCY` names one document, by its primary key in a `WHERE`. It is told when a document it references changes, through a reference, a pinned reference or an array of them, rather than when the document itself does. A subscription to a review's dependencies is told when the product it reviews changes:

```rust title="src/main.rs"
use std::env;
use std::process::ExitCode;
use std::time::Duration;

use mnemic::{Connection, Notification, Uuid, mql};

#[tokio::main]
async fn main() -> Result<ExitCode, Box<dyn std::error::Error>> {
    let shop = Connection::connect(&env::var("MNEMIC_URL")?).await?;

    let review: Uuid = "40000000-0000-4000-8000-000000000001".parse()?;
    let mut reviewed = shop
        .subscribe(mql!(
            "SUBSCRIBE TO DEPENDENCY [Shop].[Reviews]
             WHERE [Id] = {review}"
        ))
        .await?;
    shop.execute(
        "UPDATE [Shop].[Products]
         SET ([Stock]: [Stock] + 1)
         WHERE [Sku] = 'ELE-2001'",
    )
    .await?;

    let next = tokio::time::timeout(Duration::from_secs(10), reviewed.next()).await;
    shop.execute(
        "UPDATE [Shop].[Products]
         SET ([Stock]: [Stock] - 1)
         WHERE [Sku] = 'ELE-2001'",
    )
    .await?;

    let Ok(Some(next)) = next else {
        eprintln!("no change came within 10 seconds");
        return Ok(ExitCode::FAILURE);
    };
    if let Notification::Change(change) = next?
        && let Some((collection, key)) = change.source()
    {
        println!("{} {:?}", change.collection(), change.key());
        println!("{:?} of {collection} {key:?}", change.change_type());
    }
    reviewed.unsubscribe().await?;
    shop.close().await?;
    Ok(ExitCode::SUCCESS)
}
```

It prints:

```text
[Shop].[Reviews] Guid(Uuid(40000000-0000-4000-8000-000000000001))
Update of [Shop].[Products] String("ELE-2001")
```

- Its notifications are `Notification::Change`s whose `collection()` and `key()` name the document the subscription names, here the review.
- Their `source()` names the referenced document that changed, its collection and its key, here `[Shop].[Products]` and `ELE-2001`. Their `change_type()` and `time()` are that document's change.
- The review's own changes reach a change subscription to it, `SUBSCRIBE TO [Shop].[Reviews] WHERE [Id] = @id`.

## Plugin channels

A plugin the server runs can emit events of its own on a named channel ([plugin-emitted notifications](../../MqlReference/subscriptions.md#plugin-emitted-notifications)). `SUBSCRIBE TO PLUGIN … CHANNEL …` receives the events of one plugin on one channel: the plugin named by its id, a `mnemic::Uuid` as `LIST PLUGINS` lists it, and the channel by its name, compared with its case. The server makes such a subscription for any plugin id and channel, so a reader that waits for an event bounds its wait, as this one does by a second:

```rust title="src/main.rs"
use std::env;
use std::time::Duration;

use mnemic::{Connection, Notification, Uuid, mql};

#[tokio::main]
async fn main() -> Result<(), Box<dyn std::error::Error>> {
    let shop = Connection::connect(&env::var("MNEMIC_URL")?).await?;

    let workflow: Uuid = "0f8c6e2a-5b1d-4a3e-9c7f-2d4b6a8e1c30".parse()?;
    let channel = "task_ready";
    let mut ready = shop
        .subscribe(mql!("SUBSCRIBE TO PLUGIN {workflow} CHANNEL {channel}"))
        .await?;
    match tokio::time::timeout(Duration::from_secs(1), ready.next()).await {
        Ok(Some(Ok(Notification::Plugin(event)))) => println!(
            "{} {} {}",
            event.plugin(),
            event.channel(),
            String::from_utf8_lossy(event.payload())
        ),
        Ok(Some(Err(error))) => return Err(error.into()),
        _ => println!("{:?}: no event came within a second", ready.kind()),
    }
    ready.unsubscribe().await?;
    shop.close().await?;
    Ok(())
}
```

It prints:

```text
Plugin: no event came within a second
```

- Its notifications are `Notification::Plugin`s, each a `mnemic::PluginEvent` holding the plugin's `plugin()`, the `channel()` and the event's `payload()`. The payload is bytes whose meaning is the plugin's, and the client hands them on as they are.
- A subscription on which no plugin emits receives nothing. On a server without the plugin, the program prints the line of the last arm. A server has a plugin only when its operator installed one.

## Reading notifications

`next()` returns the next notification, in the order they arrived, waiting until one does. A `tokio::time::timeout` around it bounds the wait and leaves the subscription open. A `Subscription` is also a `futures_core::Stream`, and the blocking API's an `Iterator`, whose `next_within(timeout)` waits at most that long:

```rust title="src/main.rs"
use std::env;
use std::process::ExitCode;
use std::time::Duration;

use mnemic::Notification;
use mnemic::blocking::Connection;

fn main() -> Result<ExitCode, Box<dyn std::error::Error>> {
    let shop = Connection::connect(&env::var("MNEMIC_URL")?)?;

    let mut changes = shop.subscribe(
        "SUBSCRIBE TO [Shop].[Products]
         WHERE [Sku] = 'CMP-1101'",
    )?;
    shop.execute(
        "UPDATE [Shop].[Products]
         SET ([Stock]: [Stock] + 1)
         WHERE [Sku] = 'CMP-1101'",
    )?;
    let next = changes.next_within(Duration::from_secs(10));
    shop.execute(
        "UPDATE [Shop].[Products]
         SET ([Stock]: [Stock] - 1)
         WHERE [Sku] = 'CMP-1101'",
    )?;

    match next {
        Some(Ok(Some(Notification::Change(change)))) => {
            println!("{:?} {:?}", change.change_type(), change.key());
        }
        Some(Err(error)) => return Err(error.into()),
        _ => {
            eprintln!("no change came within 10 seconds");
            return Ok(ExitCode::FAILURE);
        }
    }
    changes.unsubscribe()?;
    shop.close()?;
    Ok(ExitCode::SUCCESS)
}
```

It prints:

```text
Update String("CMP-1101")
```

- `next_within` returns `Some(Ok(None))` when no notification came in time, and the subscription stays open. It returns `Some(Err(…))` when a failure ends the subscription, and `None` after the subscription ended.
- Notifications wait in the subscription until the program reads them. Once `Config::with_subscription_buffer`, 1,024 by default, wait unread, the connection stops reading the socket, so the server holds the rest until the program takes them.
- While a statement on the connection awaits its answer, the connection reads on past the bound, so the answer never waits behind notifications nobody reads.
- A subscription whose notifications nobody reads otherwise keeps its connection from reading anything else. So read each subscription on a task of its own, or give it a connection of its own.
- The server holds only so many notifications a connection has not read, and ends the session of one that leaves more ([unread pushes](../../Protocol/push.md#unread-pushes)).

## How a subscription ends

When the program ends a subscription, it ends without an error: `next()` returns `None`, and the notifications it has not read are dropped. A subscription ends:

- by `unsubscribe()`, which sends `UNSUBSCRIBE` with the subscription's identifier and returns once the server answered
- by dropping it, which sends that `UNSUBSCRIBE` without waiting on a connection or a lease. Dropping one that `pool.subscribe` made gives its lease back, and the pool's reset of that lease ends it ([subscriptions on a pool](#subscriptions-on-a-pool)).
- by `reset()`, which ends every subscription of the session, by closing the connection, and by giving back the lease it was made on.

The subscription also ends on its own, and `next()` then returns the end once the notifications that arrived before it are read, and `None` after it:

- The server ends it when a drop commits that removes its collection, or a relation its condition reads: an `Error::Server` of class `User`, code [`COLLECTION_NOT_FOUND`](../../MqlReference/errors.md#collection_not_found).
- A connection that fails ends its subscriptions with its failure, such as an `Error::Connection`, and so does a session the server ends, with its `SESSION_TERMINATED` error. The client does not subscribe again on its own.

Unsubscribing a subscription that already ended sends nothing, and one whose `UNSUBSCRIBE` failed stays open and may be unsubscribed again.

## Subscriptions on a pool

`pool.subscribe` leases a connection to the subscription alone, which no other caller gets while the subscription lives. It gives the connection back, through a reset, once the subscription ended or is dropped:

```rust title="src/main.rs"
use std::env;
use std::process::ExitCode;
use std::time::Duration;

use mnemic::{Notification, Pool};

#[tokio::main]
async fn main() -> Result<ExitCode, Box<dyn std::error::Error>> {
    let pool = Pool::new(&env::var("MNEMIC_URL")?)?;

    let mut changes = pool.subscribe("SUBSCRIBE TO [Shop].[Products]").await?;
    pool.execute(
        "UPDATE [Shop].[Products]
         SET ([Stock]: [Stock] + 1)
         WHERE [Sku] = 'ELE-2001'",
    )
    .await?;
    let next = tokio::time::timeout(Duration::from_secs(10), changes.next()).await;
    let leased = pool.stats().used;
    pool.execute(
        "UPDATE [Shop].[Products]
         SET ([Stock]: [Stock] - 1)
         WHERE [Sku] = 'ELE-2001'",
    )
    .await?;

    let Ok(Some(next)) = next else {
        eprintln!("no change came within 10 seconds");
        return Ok(ExitCode::FAILURE);
    };
    if let Notification::Change(change) = next? {
        println!(
            "{:?} of {:?}, leases in use: {leased}",
            change.change_type(),
            change.key()
        );
    }
    changes.unsubscribe().await?;
    drop(changes);
    pool.close().await;
    Ok(ExitCode::SUCCESS)
}
```

It prints:

```text
Update of String("ELE-2001"), leases in use: 1
```

A subscription made with `subscribe` on a lease ends, without an error, when the lease is given back, since the pool resets the session. Closing the pool waits for its subscriptions' leases as for any other.

## See also

- [Subscriptions](../../MqlReference/subscriptions.md) — `SUBSCRIBE` and what each kind is told
- [Client conventions](../conventions.md#subscriptions) — how every client delivers notifications
- [The pool](pooling.md) — leases and how they are reset
