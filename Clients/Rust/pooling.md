# The pool

Keep connections to one database in a `mnemic::Pool`, which lends one to each unit of work and resets it when it comes back.

These examples run on the sample database your [README](README.md#the-examples-collections) created.

## Run work on a pool

`Pool::new(url)` makes a pool, and its `execute`, `query`, `transaction`, `batch` and `subscribe` each lease a connection for one call. Work done at once runs at once on different connections:

```rust title="src/main.rs"
use std::env;

use mnemic::Pool;

#[tokio::main]
async fn main() -> Result<(), Box<dyn std::error::Error>> {
    let pool = Pool::new(&env::var("MNEMIC_URL")?)?;

    let counts = ["[Shop].[Customers]", "[Shop].[Reviews]"].map(|collection| {
        let pool = pool.clone();
        tokio::spawn(async move {
            let counted = pool
                .execute(format!(
                    "FROM {collection}
                     SELECT COUNT(*) AS [Count]"
                ))
                .await?;
            counted.rows()[0].get::<i64>("Count")
        })
    });
    for count in counts {
        println!("{}", count.await??);
    }
    println!("at most {} connections", pool.stats().max);
    pool.close().await;
    Ok(())
}
```

It prints:

```text
3
3
at most 16 connections
```

- A query's lease is held until its rows run out or are dropped, and a subscription's until it ends ([subscriptions](subscriptions.md)).
- A statement the client refuses, such as one with a value it cannot bind, is refused before the call waits for a lease. So a pool whose connections are all leased, or a server that is down, never hides the refusal.
- Every connection of a pool opens with the same `Config`, with the same server, database, user, password, TLS settings and [session parameters](#session-parameters), and two pools never share one. A pool of [several servers](several-servers.md) keeps connections to each.
- A `Pool` is a handle that clones cheaply, and it opens connections as leases need them.
- With one server, a statement or a batch is sent once, and `transaction` runs its closure again by [its rule](transactions.md#when-transactions-collide). A pool of [several servers](several-servers.md#when-another-server-takes-over) sends again what certainly had no effect.
- A pool is made inside a tokio runtime, whose tasks give leases back and close idle connections. `mnemic::blocking::Pool` is the same for the blocking API, with a thread of its own for that.

## Leasing a connection

A session's state, such as a migration, `SET` and a transaction begun with `BEGIN TRANSACTION`, belongs to one connection, so statements that share it run on one lease. `acquire` leases a connection to the caller alone, and `release`, or dropping the lease, gives it back:

```rust title="src/main.rs"
use std::env;

use mnemic::Pool;

#[tokio::main]
async fn main() -> Result<(), Box<dyn std::error::Error>> {
    let pool = Pool::new(&env::var("MNEMIC_URL")?)?;

    let session = pool.acquire().await?;
    session.execute("SET STATEMENT TIMEOUT '5s'").await?;
    let counted = session
        .execute(
            "FROM [Shop].[Customers]
             SELECT COUNT(*) AS [Count]",
        )
        .await?;
    println!(
        "{} customers, the session holds state: {}",
        counted.rows()[0].get::<i64>("Count")?,
        session.holds_session_state()
    );
    session.release().await;

    let again = pool.acquire().await?;
    println!(
        "the next lease holds state: {}",
        again.holds_session_state()
    );
    again.release().await;
    pool.close().await;
    Ok(())
}
```

It prints:

```text
3 customers, the session holds state: true
the next lease holds state: false
```

- A connection given back whose session holds state, a transaction, a migration, settings or subscriptions, is reset first. The reset rolls back what was left open and clears what `SET` changed, so the next holder gets a session like a new one.
- A connection given back while a statement on it still awaits its answer is closed, so nothing one holder sent reaches the next. So is one whose reset fails or takes too long, at once and with nothing more sent on it.
- A connection whose session the server ended, that broke or that used up its request identifiers is never leased again.
- A reused connection is probed with a Ping before it is leased, unless it read a frame from the server a short while before, and replaced when the Pong is late.
- `release` consumes the lease, so nothing can be sent on it afterwards. Dropping a lease gives it back the same way, on a task of the pool's.
- A transaction begun on a lease borrows it, as its `transaction` and `batch` do while they run. A program that releases or drops the lease before its transaction ends does not compile, and a transaction dropped first sends its `ROLLBACK` before the lease goes back.

## Session parameters

A `PoolConfig`'s `Config` holds the session parameters every connection of the pool starts its session with ([session parameters at connect](connecting.md#session-parameters-at-connect)). The reset of a returned connection returns each parameter to that value, whatever `SET` the last holder ran, so the next holder starts where every connection of the pool starts. A value one unit of work needs is set with `SET` on its lease. A session parameter is never a credential, so put no secret in one.

## Sizing and waiting

`mnemic::PoolConfig` holds the `Config` every connection opens with ([connecting](connecting.md)) and the pool's own settings, and `Pool::with_config` makes the pool from it:

| `PoolConfig` method | Default | What it does |
|---|---|---|
| `with_max_connections` | 16 | The most connections the pool holds to one server, leased and idle together. |
| `with_acquire_timeout` | 10 s | How long a lease waits for a connection when every one is leased. Zero fails at once. |
| `with_idle_timeout` | 5 min | How long an idle connection is kept. `None` keeps it. |
| `with_health_check` | on | Whether a reused connection is probed with a Ping before it is leased. |
| `with_health_check_bypass` | 500 ms | How recently the server must have sent something for the probe to be skipped. |
| `with_health_check_timeout` | 2 s | How long the probe's Pong may take before the connection is replaced. |
| `with_reset_timeout` | 5 s | How long a returned connection's reset may take before it is closed. |
| `with_eviction_interval` | 1 min | How often idle connections past their time, and those the server ended, are closed. |
| `with_name` | host:port/database | The pool's name in its metrics ([telemetry](telemetry.md)). |

Leases wait in the order they asked. One that waits longer than its acquire timeout fails with an `Error::PoolExhausted`, which names the server's `address()`, the `database()` and the `max_connections()`. Nothing reached the server, so it reports connections the program holds, not a slow server:

```rust title="src/main.rs"
use std::env;
use std::time::Duration;

use mnemic::{Config, Error, Pool, PoolConfig};

#[tokio::main]
async fn main() -> Result<(), Box<dyn std::error::Error>> {
    let config = Config::parse(&env::var("MNEMIC_URL")?)?;
    let pool = Pool::with_config(
        PoolConfig::new(config)
            .with_max_connections(1)
            .with_acquire_timeout(Duration::from_millis(100)),
    )?;

    let held = pool.acquire().await?;
    match pool.acquire().await {
        Err(Error::PoolExhausted(exhausted)) => {
            println!("{} connection, all leased", exhausted.max_connections())
        }
        Err(error) => return Err(error.into()),
        Ok(_) => println!("a connection was free"),
    }
    held.release().await;
    pool.close().await;
    Ok(())
}
```

It prints:

```text
1 connection, all leased
```

Opening a new connection for a lease is bounded by the configuration's own bounds, for the TCP connection, its TLS handshake and the Connect's answer, not by the lease's wait.

## Closing

- `close()` refuses new leases, fails the leases still waiting and closes the idle connections. It returns once every lease was given back and its connection closed, including the leases of the pool's subscriptions.
- `stats()` reports the pool at any moment as a `mnemic::telemetry::PoolStats`: its `idle` and `used` connections, those `opening`, the `pending` leases and `max`.
- Dropping the last handle of a pool closes its idle connections.

## See also

- [Client conventions](../conventions.md#connection-pools) — the pool every client keeps
- [Connecting](connecting.md) — the `Config` each connection opens with
- [Several servers](several-servers.md) — **Enterprise.** A pool that finds the server that takes writes.
- [Transactions](transactions.md) — transactions on leased connections
