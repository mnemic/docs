# Several servers

Available in: **Mnemic Enterprise**, license capability `cluster`.

Connect a pool to several servers that hold the same data, and let it find the one that takes writes.

Only the servers need Mnemic Enterprise, which makes them a server group: one of them takes the writes, and the others hold the same data. When that server fails, another takes over by itself. The Rust client works with a server group as it is, and needs no other crate. The license is the servers' alone. [Several servers](../server-groups.md) states the rules every client follows.

These examples run on the sample database your [README](README.md#the-examples-collections) created. They run on a single server too, where every statement goes to that server.

## Write to one server and read from the others

A pool sends each statement to a server that fits it. A write goes to the server that takes writes. A query goes there too, unless its statement says where it may read:

```rust title="src/main.rs"
use std::env;
use std::time::Duration;

use mnemic::{Pool, Reads, mql};

#[tokio::main]
async fn main() -> Result<(), Box<dyn std::error::Error>> {
    let pool = Pool::new(&env::var("MNEMIC_URL")?)?;

    let (sku, stock) = ("CMP-1102", 45);
    pool.execute(mql!(
        "UPDATE [Shop].[Products]
         SET ([Stock]: {stock})
         WHERE [Sku] = {sku}"
    ))
    .await?;

    let query = mql!(
        "FROM [Shop].[Products]
         WHERE [Sku] = {sku}
         SELECT [Sku], [Stock]"
    )
    .with_reads(Reads::PreferReadOnly)
    .with_staleness(Duration::from_secs(5));
    let mut mice = pool.query(query).await?;
    while let Some(mouse) = mice.next().await {
        let mouse = mouse?;
        let sku: String = mouse.get("Sku")?;
        println!("{sku} {}", mouse.get::<i32>("Stock")?);
    }
    pool.close().await;
    Ok(())
}
```

It prints:

```text
CMP-1102 45
```

The query may run on a server whose data is up to five seconds old. It still sees the `UPDATE` before it, since a pool reads its own writes ([read your own writes](#read-your-own-writes)). `mnemic::blocking::Pool` does the same for the blocking API, with the same methods.

## Give the addresses

Write the servers in one URL, separated by commas:

```text
tcps://app:secret@db1.example.com,db2.example.com:5151,[fd00::3]/shop?reads=prefer-read-only
```

One address that answers is enough, since a server tells the client of the others. A single address also follows the group it is told of. In a program, the same settings are methods of the `Config`, which a `PoolConfig` holds:

| `Config` method | URL | Default | What it does |
|---|---|---|---|
| `with_addresses` | the hosts | the URL's | The servers to begin at, as `mnemic::ServerAddress` values, 1 to 64. |
| `with_reads` | `reads` | `Reads::Writable` | Where the pool's queries go ([choose where reads go](#choose-where-reads-go)). |
| `with_staleness` | `staleness` | none, current data | How old the data of a declared read may be, 1 ms to 1 h. |
| `with_direct` | `direct` | false | Stays on the one address given, whatever its group. |
| `with_group` | `group` | none | Refuses the servers of any other group. |
| `with_certificate_fingerprints` | `fingerprint` | none | The [fingerprints](connecting.md#a-servers-own-certificate) to trust. A server's certificate must match one of them. |
| `with_select_timeout` | none | 15 s | How long a call waits for a server that fits, and how long it goes on while [another server takes over](#when-another-server-takes-over). |

These are methods of the `PoolConfig` alone:

| `PoolConfig` method | Default | What it does |
|---|---|---|
| `with_own_writes` | true | Has a declared read wait until its server has what this pool wrote. |
| `with_settle_timeout` | 30 s | How long `transaction` asks what became of a transaction whose `COMMIT` got no answer. |
| `with_servers_changed` | none | A closure that is told what the pool knows of its servers each time that changes. |

### Details

- `with_max_connections` bounds the connections to one server, so a pool of three servers may hold three times as many. The pool also keeps one connection to each server to watch it.
- With `tcps`, the client checks the certificate of each server by the host of the address it connects to.
- When you trust by fingerprint, one is enough for a group: the client also trusts the fingerprint the group's list names for a server, for that server only.
- With `tcp`, the password goes in clear to every server the group names, so use `tcps` in any network you do not trust.

## Choose where reads go

Available in: **Mnemic Enterprise**, license capabilities `cluster` and `follower-reads`.

A query that may go elsewhere than to the server that takes writes is a declared read. Say so for one statement with `Statement::with_reads`, or for all of a pool's queries with `Config::with_reads`:

| `Reads` | A query goes to |
|---|---|
| `Writable` | The server that takes writes. It is no declared read. |
| `PreferWritable` | The server that takes writes, or one that only reads while there is none. |
| `ReadOnly` | A server that only reads. |
| `PreferReadOnly` | A server that only reads, or the one that takes writes while there is none. |
| `Nearest` | Any of them, the fastest to answer. |

Without a staleness, a declared read is current wherever it runs: its server waits until its data is. With one, the server may answer sooner, from data up to that age.

`execute`, `transaction` and `batch` go to the server that takes writes, whatever the pool's `Config` says. A statement whose own `with_reads` lets it go elsewhere is a declared read in `execute` too. A server refuses a declared read that writes with [`INVALID_STATEMENT`](../../MqlReference/errors.md#invalid_statement) before it runs. A statement of a transaction or a batch that says where to read is refused before anything is sent.

### Read your own writes

A pool remembers how far its own writes reached, and a declared read waits until its server has them. To read what another process wrote, send that process's position along, as text, and give it to `with_after`:

```rust title="src/main.rs"
use std::env;

use mnemic::{Pool, Reads, Statement};

#[tokio::main]
async fn main() -> Result<(), Box<dyn std::error::Error>> {
    let writer = Pool::new(&env::var("MNEMIC_URL")?)?;
    let reader = Pool::new(&env::var("MNEMIC_URL")?)?;

    writer
        .execute(
            "UPDATE [Shop].[Products]
             SET ([Stock]: 30)
             WHERE [Sku] = 'CMP-1101'",
        )
        .await?;

    let mut query = Statement::new(
        "FROM [Shop].[Products]
         WHERE [Sku] = 'CMP-1101'
         SELECT [Stock]",
    )
    .with_reads(Reads::Nearest);
    // A server without a server group tells no position.
    if let Some(position) = writer.position() {
        query = query.with_after(position.to_string());
    }
    for row in reader.query(query).await?.collect().await? {
        println!("{}", row.get::<i32>("Stock")?);
    }
    writer.close().await;
    reader.close().await;
    Ok(())
}
```

It prints:

```text
30
```

`Pool::position` is the highest position any answer told the pool, and `Outcome::position` that of one statement. A position of another group or another database is refused before anything is sent.

## Stay on one server

A lease chooses its server when it is acquired and then stays on it. `acquire` takes the server that takes writes. `acquire_read` takes one that fits the `Reads` you give it, and declares the lease's queries as reads:

```rust title="src/main.rs"
use std::env;

use mnemic::{Pool, Reads};

#[tokio::main]
async fn main() -> Result<(), Box<dyn std::error::Error>> {
    let pool = Pool::new(&env::var("MNEMIC_URL")?)?;

    let lease = pool.acquire_read(Reads::PreferReadOnly).await?;
    for collection in ["[Shop].[Orders]", "[Shop].[Lines]"] {
        let counted = lease
            .query(format!(
                "FROM {collection}
                 SELECT COUNT(*) AS [Count]"
            ))
            .await?;
        for row in counted.collect().await? {
            println!("{collection} {}", row.get::<i64>("Count")?);
        }
    }
    lease.release().await;
    pool.close().await;
    Ok(())
}
```

It prints:

```text
[Shop].[Orders] 4
[Shop].[Lines] 6
```

- `Lease::server_address` says which server a lease is on, as a `ServerAddress`.
- `Connection::connect` with several addresses chooses one server by the `Config`'s `Reads` in the same way, and the connection stays on it.
- Nothing that runs on a lease, on a connection or in a transaction begun with `begin` goes to another server. A lease's or a connection's `transaction` runs its closure again where it is, as [with one server](transactions.md#when-transactions-collide).

## When another server takes over

A pool hides the change from your calls. Its `transaction`, its declared reads and the writes a server refused wait until another server takes writes, and go on there at once. A change that is over within the select timeout, 15 s, shows as a call that took longer, and not as an error:

- A statement or a batch is sent again when the first sending certainly had no effect ([what is sent again](../server-groups.md#what-is-sent-again)). `transaction` runs its closure again.
- A batch with a statement that may commit by itself, such as `COMMIT`, `GRANT` or an online `CREATE INDEX`, is sent again only when nothing of it was written. Otherwise it fails, and a part of it may be saved. A batch is safe when each of its statements begins with `FROM`, `WITH`, `INSERT`, `UPDATE`, `REPLACE`, `DELETE`, `SEAL` or `UNSEAL`.
- When the answer to the `COMMIT` of `transaction` is lost, the pool asks the servers what became of it, and returns as if the answer had arrived.
- The attempts and the waits of a `RetryPolicy` are for transactions that collide, and a change uses up none of them. With `with_max_attempts(1)`, a closure that ran never runs again, for a change neither.
- When the change takes longer, the call fails with an [`Error::NoServer`](#when-no-server-fits), whose `source()` is the failure of its last attempt. When a server fits again but keeps failing the call, it fails with that failure itself.
- When the server before froze or was cut off, the pool asks it whether it is still there as soon as it hears of the new one. After 2 seconds without an answer it gives up what is under way there, which then goes on as above.
- A time limit of your own ends a call whatever time is left. So give `Statement::with_timeout` and `TransactionOptions::with_timeout` more time than a change takes.

What stays unknown is an `Error::TransactionOutcomeUnknown`: a statement whose answer was lost or whose rows broke off, or a `COMMIT` no server could tell about within the settle timeout. A declared read is never one, since it can be repeated. Ask about an unknown outcome later by the transaction's id and how long ago it began:

```rust title="src/main.rs"
use std::env;
use std::time::{Duration, Instant};

use mnemic::{Error, Pool, TransactionOutcome};

#[tokio::main]
async fn main() -> Result<(), Box<dyn std::error::Error>> {
    let pool = Pool::new(&env::var("MNEMIC_URL")?)?;

    let began = Instant::now();
    let written = pool
        .execute(
            "UPDATE [Shop].[Products]
             SET ([Stock]: 45)
             WHERE [Sku] = 'CMP-1102'",
        )
        .await;
    let saved = match written {
        Ok(_) => true,
        Err(Error::TransactionOutcomeUnknown(unknown)) => {
            // Never too short: a second more than the clock says.
            let age = began.elapsed() + Duration::from_secs(1);
            let id = unknown.transaction_id();
            match pool.transaction_outcome(id, Some(age)).await? {
                TransactionOutcome::Committed(_) => true,
                TransactionOutcome::NotCommitted => false,
                other => return Err(format!("nobody knows yet: {other:?}").into()),
            }
        }
        Err(error) => return Err(error.into()),
    };
    println!("saved: {saved}");
    pool.close().await;
    Ok(())
}
```

It prints:

```text
saved: true
```

The answer is a `TransactionOutcome`: `Committed`, `NotCommitted`, `Running`, or `Unknown` with the server's reason. An age that is too short can make the answer wrong, since the server may take a transaction it forgot for one it never saw. With `None`, the answer is `Unknown` for a transaction the server has no trace of.

The pool repeats a question whose answer is lost until the settle timeout ends, also while an answer is on its way, and then fails with an `Error::TransactionOutcomeUnknown` that names the same transaction. Closing the pool ends a question at once with the same error, whether the application asked it or the pool itself after a lost `COMMIT`. On a pool that is closed already, `transaction_outcome` fails as every call does, with an `Error::Refused`.

> [!IMPORTANT]
> Never repeat a write whose outcome is unknown without asking first. It may have committed, and would then take effect twice.

A subscription stays on its server and ends with it. Subscribe again, and read what may have changed in between ([subscriptions](subscriptions.md)).

### Futures you drop

Dropping the future of a call, as a timeout around it does, leaves nothing behind in the pool: its connection is reset or closed, and its transaction is rolled back. A write that was already sent may still have committed, and so may a transaction dropped during its `COMMIT`, and no error tells you so. The pool takes both for writes that may have happened, so its next declared read runs on current data. To learn what became of a write you stop waiting for, give the statement a time limit with `Statement::with_timeout` instead ([cancellation](cancellation.md)).

## When no server fits

A call that finds no server within the select timeout fails with an `Error::NoServer`. Its `code()` says why, its `kind()` is the same as an enum, and `is_retryable()` says whether waiting may help. Its `source()` is the failure of the call's last attempt, when it had one:

| `code()` | When |
|---|---|
| `NO_WRITABLE_SERVER` | Servers answer, and none takes writes. |
| `NO_READABLE_SERVER` | Servers answer, and none fits the `Reads` and the staleness. |
| `NO_SERVER_ANSWERED` | None of the servers answers. |
| `SERVERS_NOT_ONE_GROUP` | The addresses lead to two groups, or to servers without one. The call fails at once. |

`waited()` says how long the call waited. `servers()` holds what the client knew of each server, as `Pool::servers` does at any time: its `id()`, `address()`, `state()`, whether it `takes_writes()`, its `epoch()`, how old its data may be, its `reason()`, its `round_trip()` and its `last_failure()`. The error's text, one line, names them all:

```text
No server takes writes: db1.example.com:5150 reads only (MAINTENANCE),
db2.example.com:5151 did not answer (no connection could be opened, 12 s ago).
Waited 15 s. Nothing was sent.
```

To hear of each change, give the `PoolConfig` a closure with `with_servers_changed`. The pool runs one call of it at a time, away from your statements, and passes over a view a newer one replaced. A panic in it ends that call alone.

When every connection to the server that fits is leased, the call fails with an `Error::PoolExhausted` instead, since the pool's own size held it back.

## See also

- [Several servers](../server-groups.md) — the rules every client follows
- [The pool](pooling.md) — leasing, sizing and closing
- [Transactions](transactions.md) — what `transaction` runs again
- [Errors](errors.md) — every error the client returns
