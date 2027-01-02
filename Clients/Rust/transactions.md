# Transactions

Run several statements as one transaction, which the client runs again when another transaction wrote the same data first.

These examples run on the sample database your [README](README.md#the-examples-collections) created.

## Run a transaction

`transaction` runs an async closure's statements as one transaction. It commits when the closure returns `Ok`, rolls back when it returns `Err`, and runs the closure again when the transaction collides with another. This one places an order with one line and takes the line off the product's stock:

```rust title="src/main.rs"
use std::env;

use mnemic::{Connection, TransactionOptions, Uuid, mql};

#[tokio::main]
async fn main() -> Result<(), Box<dyn std::error::Error>> {
    let shop = Connection::connect(&env::var("MNEMIC_URL")?).await?;

    let (customer, sku, quantity) = (2, "CMP-1102", 1);
    let order = shop
        .transaction(
            TransactionOptions::default(),
            async |tx| -> mnemic::Result<Uuid> {
                let placed = tx
                    .execute(mql!(
                        "INSERT INTO [Shop].[Orders] ([CustomerId]: {customer})
                         RETURNING [Id]"
                    ))
                    .await?;
                let order: Uuid = placed.rows()[0].get("Id")?;
                tx.execute(mql!(
                    "INSERT INTO [Shop].[Lines]
                     ([OrderId]: {order}, [Sku]: {sku},
                      [Quantity]: {quantity}, [UnitPrice]: 690)"
                ))
                .await?;
                tx.execute(mql!(
                    "UPDATE [Shop].[Products]
                     SET ([Stock]: [Stock] - {quantity})
                     WHERE [Sku] = {sku}"
                ))
                .await?;
                Ok(order)
            },
        )
        .await?;

    let lines = shop
        .execute(mql!(
            "FROM [Shop].[Lines]
             WHERE [OrderId] = {order}
             SELECT [Sku], [Quantity]"
        ))
        .await?;
    for line in lines.rows() {
        println!(
            "placed: {} x{}",
            line.get::<String>("Sku")?,
            line.get::<i32>("Quantity")?
        );
    }

    // Cancel the order, which puts the mouse back in stock.
    shop.batch([
        mql!(
            "DELETE FROM [Shop].[Lines]
             WHERE [OrderId] = {order}"
        ),
        mql!(
            "DELETE FROM [Shop].[Orders]
             WHERE [Id] = {order}"
        ),
        mql!(
            "UPDATE [Shop].[Products]
             SET ([Stock]: [Stock] + {quantity})
             WHERE [Sku] = {sku}"
        ),
    ])
    .await?;
    shop.close().await?;
    Ok(())
}
```

It prints:

```text
placed: CMP-1102 x1
```

The server gives each order a fresh `Id`, which `RETURNING` hands back, so the program places a new order each time it runs. Its last statements cancel the order as one [batch](#batches), so the sample stays as your README made it. Every program on this page puts back what it changes.

## When transactions collide

Two transactions that write the same data at once cannot both commit: the second is refused with an error of class `Conflict`, such as [`TX_CONFLICT_FWW`](../../MqlReference/errors.md#tx_conflict_fww). The client then rolls the attempt back and runs the whole closure again, so the closure decides afresh on every run. One failure decides each attempt:

| The failure that decides | What `transaction` does |
|---|---|
| None: the closure returned `Ok` and `COMMIT` succeeded | Returns the closure's value. |
| An error of class `Conflict`, `Transient` or `ResourcePressure`, which `is_retryable()` reports | Runs the closure again after a short random wait, up to 5 attempts by default, and then returns the last failure. |
| The connection ending before `COMMIT` was written, including a `SESSION_TERMINATED` notice | On a pool, runs the closure again on a new lease, as one of the same attempts. On a connection, returns the `Error::Connection` or the `Error::Server`. |
| Any other error, including one of the program's own type | Rolls back and returns it. |
| The connection ending after `COMMIT` was written and before its answer | Returns the `Error::Connection`. The outcome is unknown, since the transaction may have committed, so nothing runs again. |
| A `ROLLBACK` the server answers with an error, after a failed attempt | Closes the connection and returns an `Error::RollbackFailed`, whose `failure()` is the attempt's and `rollback()` the rollback's. |

A `ROLLBACK` lost with its connection is no failure of its own, since the end of a session rolls its transaction back. The attempt then ends as its own failure says: a pool runs the closure again on a new lease after a `Conflict`, and a connection returns the `Conflict`.

A pool that works with [several servers](several-servers.md#when-another-server-takes-over) goes on in two more cases. It counts no attempt that ended because its server changed or went away, and it asks what became of a `COMMIT` that got no answer.

Every Mnemic client retries by this rule ([retrying transactions](../conventions.md#retrying-transactions)). A transaction reads at `SNAPSHOT`, the default: every read sees one snapshot pinned at `BEGIN`, plus the transaction's own writes ([what a server transaction gets](../../MqlReference/transactions.md#what-a-server-transaction-gets)). A reader that falls too far behind fails with [`SNAPSHOT_TOO_OLD`](../../MqlReference/errors.md#snapshot_too_old), a `Conflict` that `transaction` runs again.

The closure may run more than once, so read what it decides on inside the transaction and set what it hands back afresh on every run. What it writes over another connection, such as a batch run on the pool, is no part of the transaction: it stays saved, and is written again. Leave such writes, and effects outside the database such as sending an email, until `transaction` returned.

`TransactionOptions` chooses the isolation, how often the closure runs, how long the client waits between attempts, and the time for all of it together:

```rust title="src/main.rs"
use std::env;
use std::time::Duration;

use mnemic::{Connection, Isolation, RetryPolicy, TransactionOptions, mql};

#[tokio::main]
async fn main() -> Result<(), Box<dyn std::error::Error>> {
    let shop = Connection::connect(&env::var("MNEMIC_URL")?).await?;

    let options = TransactionOptions::default()
        .with_isolation(Isolation::Serializable)
        .with_retry(
            RetryPolicy::default()
                .with_max_attempts(10)
                .with_initial_delay(Duration::from_millis(20))
                .with_max_delay(Duration::from_millis(500)),
        )
        .with_timeout(Duration::from_secs(30));
    let sku = "CMP-1101";
    let reserved = shop
        .transaction(options, async |tx| -> mnemic::Result<bool> {
            let read = tx
                .execute(mql!(
                    "FROM [Shop].[Products]
                     WHERE [Sku] = {sku}
                     SELECT [Stock]"
                ))
                .await?;
            let stock: i32 = read.rows()[0].get("Stock")?;
            if stock < 1 {
                return Ok(false);
            }
            let left = stock - 1;
            tx.execute(mql!(
                "UPDATE [Shop].[Products]
                 SET ([Stock]: {left})
                 WHERE [Sku] = {sku}"
            ))
            .await?;
            Ok(true)
        })
        .await?;
    println!("reserved one keyboard: {reserved}");

    // Give the keyboard back to the stock.
    if reserved {
        shop.execute(mql!(
            "UPDATE [Shop].[Products]
             SET ([Stock]: [Stock] + 1)
             WHERE [Sku] = {sku}"
        ))
        .await?;
    }
    shop.close().await?;
    Ok(())
}
```

It prints:

```text
reserved one keyboard: true
```

### Details

- `Isolation::Default` begins the transaction at the default, `SNAPSHOT` ([what a server transaction gets](../../MqlReference/transactions.md#what-a-server-transaction-gets)), `Isolation::Snapshot` names `SNAPSHOT`, and `Isolation::Serializable` asks for serializable isolation. A serializable `COMMIT` can also fail with a `Conflict`, which a retry cures ([isolation levels](../../MqlReference/transactions.md#isolation-levels)).
- A `RetryPolicy` waits a random time up to its initial delay, 20 ms by default, after the first failed attempt. The ceiling doubles after each attempt up to its maximum delay, 1 second by default.
- Its attempts, 5 by default, count the first run, so `with_max_attempts(1)` runs the closure once.
- `TransactionOptions::with_timeout` bounds the attempts and the waits together. When it passes, the statement that runs is cancelled, the transaction is rolled back, and `transaction` fails with an `Error::Cancelled` whose `reason()` is the timeout. It never cuts a `COMMIT` short, so nothing is left in doubt by it.
- The first failure of a statement the closure sent decides, handled or not, since a statement that fails makes the transaction abort-only. A closure that handles a `Conflict` and returns its own error still runs again. Where no statement failed, the failure of `BEGIN TRANSACTION`, of the closure or of `COMMIT` decides.
- First is by the order the statements were sent. A query whose rows end in a `Conflict` decides before a statement sent after it, also when the closure reads the rows only after that statement failed, or never reads them.
- A statement the client refuses before sending it reached no session and aborts nothing. One refused for what it holds, such as a value it cannot bind, is the closure's own failure when the closure returns it. One refused because the connection had ended decides as the end of the connection when the closure returns it.
- The closure's error type is your own: any type that holds no borrow, converts from `mnemic::Error` and converts into a boxed error, such as `mnemic::Error` or a `Box<dyn std::error::Error + Send + Sync>`.
- The client reads the closure's error when it is a `mnemic::Error` or a boxed error that holds one. So a `Conflict` the closure meets on another connection and returns runs it again too. An error of another type, such as an enum of your own, runs nothing again, whatever it holds.
- A statement whose future or rows the closure drops keeps the transaction from committing once it was written. One that still waited to be written is withdrawn and never sent.
- The client ends a failed attempt with `ROLLBACK` only while the session holds the transaction, as the answer it read last reports ([session state](../../Protocol/requests.md#session-state)). A refused `COMMIT` already ended the transaction, and a session that ended rolled it back.
- `ROLLBACK_CLEANUP_FAILED` from any statement of the attempt stops it, since the database then refuses ordinary statements until it is reopened ([health](../../MqlReference/health.md)).
- Dropping the future of `transaction` stops it, and rolls back the transaction it was in.
- On a connection, every statement other tasks send on it meanwhile belongs to the transaction.
- Each run begins with the values the closure was given. It cannot change a variable of its caller, so return what the program needs to know.
- `mnemic::blocking::Connection::transaction` takes a closure that returns its result directly, and that may change its caller's variables.
- The closure may end the transaction itself, with a `COMMIT` or `ROLLBACK` statement. The client then sends no `COMMIT` of its own and never runs the closure again, whatever fails after it, and returns what the closure returned.

### In a task of its own

The closure may borrow what its caller holds, also in a task that `tokio::spawn` runs, as a web server's handlers are. Here each task takes one item off the stock, through a pool the tasks share:

```rust title="src/main.rs"
use std::env;

use mnemic::{Pool, TransactionOptions, mql};

/// Changes the stock of a product, and returns what is left.
async fn change(pool: &Pool, sku: &str, by: i32) -> mnemic::Result<i32> {
    pool.transaction(
        TransactionOptions::default(),
        async |tx| -> mnemic::Result<i32> {
            let changed = tx
                .execute(mql!(
                    "UPDATE [Shop].[Products]
                     SET ([Stock]: [Stock] + {by})
                     WHERE [Sku] = {sku}
                     RETURNING [Stock]"
                ))
                .await?;
            changed.rows()[0].get("Stock")
        },
    )
    .await
}

#[tokio::main]
async fn main() -> Result<(), Box<dyn std::error::Error>> {
    let pool = Pool::new(&env::var("MNEMIC_URL")?)?;

    let skus = ["CMP-1101", "CMP-1102"].map(String::from);
    let tasks = skus.clone().map(|sku| {
        let pool = pool.clone();
        tokio::spawn(async move { change(&pool, &sku, -1).await })
    });
    let mut taken = 0;
    for task in tasks {
        task.await??;
        taken += 1;
    }
    println!("took {taken} items");

    // Give both back to the stock.
    for sku in &skus {
        change(&pool, sku, 1).await?;
    }
    pool.close().await;
    Ok(())
}
```

It prints:

```text
took 2 items
```

## A transaction step by step

`begin` begins a transaction at the server's default isolation, `begin_with(isolation)` one of an `Isolation`, and `commit` and `rollback` end it. Nothing runs again:

```rust title="src/main.rs"
use std::env;

use mnemic::Connection;

#[tokio::main]
async fn main() -> Result<(), Box<dyn std::error::Error>> {
    let shop = Connection::connect(&env::var("MNEMIC_URL")?).await?;

    let tx = shop.begin().await?;
    println!("began a transaction: {}", tx.id().is_some());
    tx.execute(
        "UPDATE [Shop].[Products]
         SET ([Stock]: [Stock] + 5)
         WHERE [Sku] = 'HOM-3002'",
    )
    .await?;
    tx.commit().await?;

    let tx = shop.begin().await?;
    let again = tx.execute(
        "INSERT INTO [Shop].[Products]
           ([Sku]: 'ELE-2001', [Name]: 'Again', [Price]: 1, [Stock]: 1)",
    );
    println!("{}", again.await.unwrap_err().code().unwrap_or_default());
    println!(
        "{}",
        tx.commit().await.unwrap_err().code().unwrap_or_default()
    );

    // Take the five mugs off the stock again.
    shop.execute(
        "UPDATE [Shop].[Products]
         SET ([Stock]: [Stock] - 5)
         WHERE [Sku] = 'HOM-3002'",
    )
    .await?;
    shop.close().await?;
    Ok(())
}
```

It prints:

```text
began a transaction: true
UNIQUE_VIOLATION
UNIQUE_VIOLATION
```

- The transaction's statements are sent only behind its successful `BEGIN`.
- `commit` sends `COMMIT` only once every statement succeeded. After a failed statement it rolls back instead and returns that failure.
- When the `ROLLBACK` it writes there, or after a `COMMIT` that failed, fails too, it closes the connection and returns an `Error::RollbackFailed`. Here that is also so for a `ROLLBACK` lost with its connection.
- `commit` and `rollback` consume the transaction, so nothing is sent on it once it ended, and a transaction dropped while open is rolled back.
- End it with `commit` or `rollback`, never with a `COMMIT` or `ROLLBACK` sent as text. On a connection that other callers share, another transaction may have begun since, and the handle could then end that one. Give each caller a lease of its own ([the pool](pooling.md#leasing-a-connection)).
- `query` returns its rows as they stream. The transaction commits only once they were read to their end, and rows dropped before that keep it from committing.
- A lease's `begin` and `begin_with` return a transaction that borrows the lease ([the pool](pooling.md#leasing-a-connection)).

## Batches

`batch` runs a list of statements as one transaction in about three round trips: `BEGIN TRANSACTION` and its answer, then every statement sent at once, then `COMMIT` once every one of them succeeded. Each statement is anything a `Statement` is made from, text or `mql!`:

```rust title="src/main.rs"
use std::env;

use mnemic::{BatchStep, Connection, Error, mql};

#[tokio::main]
async fn main() -> Result<(), Box<dyn std::error::Error>> {
    let shop = Connection::connect(&env::var("MNEMIC_URL")?).await?;

    let (more, sku) = (10, "CMP-1102");
    let outcomes = shop
        .batch([
            mql!(
                "INSERT INTO [Shop].[Products]
                   ([Sku]: 'CAB-0001', [Name]: 'USB-C cable', [Price]: 99, [Stock]: 100)
                 ON CONFLICT DO NOTHING"
            ),
            mql!(
                "UPDATE [Shop].[Products]
                 SET ([Stock]: [Stock] + {more})
                 WHERE [Sku] = {sku}"
            ),
        ])
        .await?;
    println!("{} statements committed together", outcomes.len());

    let stopped = shop
        .batch([
            "INSERT INTO [Shop].[Products]
               ([Sku]: 'CAB-0003', [Name]: 'Adapter', [Price]: 59, [Stock]: 5)",
            "INSERT INTO [Shop].[Products]
               ([Sku]: 'ELE-2001', [Name]: 'Again', [Price]: 1, [Stock]: 1)",
        ])
        .await;
    if let Err(error) = &stopped
        && let Error::Batch(batch) = error
        && let BatchStep::Statement(at) = batch.step()
    {
        println!(
            "statement {at} failed, so nothing committed: {:?}",
            error.code()
        );
    }

    // Take the cable and the mice off again, in one batch too.
    shop.batch([
        mql!(
            "DELETE FROM [Shop].[Products]
             WHERE [Sku] = 'CAB-0001'"
        ),
        mql!(
            "UPDATE [Shop].[Products]
             SET ([Stock]: [Stock] - {more})
             WHERE [Sku] = {sku}"
        ),
    ])
    .await?;
    shop.close().await?;
    Ok(())
}
```

It prints:

```text
2 statements committed together
statement 1 failed, so nothing committed: Some("UNIQUE_VIOLATION")
```

- Every statement is checked before anything is sent. The first statement that fails stops the batch: the client cancels the statements still unanswered, rolls the transaction back and returns an `Error::Batch`.
- Its `step()` is `BatchStep::Statement` with the failing statement's position, `BatchStep::Begin` when `BEGIN TRANSACTION` failed or `BatchStep::Commit` when `COMMIT` did. Its `outcomes()` hold the answers before it, and its `error()` is the failure, which `code()` and `class()` read through.
- Its `rollback()` is the failure of the `ROLLBACK` when the server answered that one with an error, and otherwise `None`.
- A batch does not run again on its own, except on a pool of [several servers](several-servers.md#when-another-server-takes-over) when it certainly had no effect. `batch_with` takes its `Isolation`.
- Leave `COMMIT`, `ROLLBACK` and what commits by itself, such as `GRANT`, out of a batch. A failure after such a statement does not take back what it saved.
- A `COMMIT`, a `ROLLBACK` or a `BEGIN TRANSACTION` that stands in one all the same is sent only once every statement before it succeeded, and nothing behind it before it succeeded too. When the statements ended the transaction themselves, `batch` sends no `COMMIT` of its own. Once a `COMMIT` of yours succeeded, its work stays saved. The `Error::Batch` of whatever stops the batch later holds the answers up to there, and its `is_retryable()` says no. So do not run the whole batch again ([the rule](../conventions.md#batches-that-end-their-transaction-themselves)).
- An empty batch returns an empty `Vec` and sends nothing, not even its `BEGIN TRANSACTION`.

## Unknown commit outcomes

`Error::TransactionOutcomeUnknown` says that a commit may have committed: running the work again may apply it twice. Its `code()` and `class()` are the ones the server answered, so code that decides by the code goes on doing so. Its `transaction_id()` names the transaction. The client reports it for a `COMMIT` answered with [`COMMIT_OUTCOME_UNKNOWN`](../../MqlReference/errors.md#commit_outcome_unknown), and for an error the server marked with the transaction it left in doubt. A statement asks for that mark with `Statement::with_commit_outcome`. A batch reports it in place of its `Error::Batch`, which says that nothing committed. `transaction` never runs its work again after one, and `is_retryable()` says no.

A `COMMIT` written whose answer never came, as when the connection ended, is an `Error::Connection` whose `outcome()` is `RequestOutcome::Unknown`. Give the `Config` `with_unknown_commit_outcomes(true)`, and it is an `Error::TransactionOutcomeUnknown` instead. Its class is `Cancellation`, its code `COMMIT_OUTCOME_UNKNOWN`, and its `cause()` the connection's failure. Servers of the 1.0 releases refuse the requests the option sends with [`MALFORMED_REQUEST`](../../MqlReference/errors.md#malformed_request), so set it only against a server of a later release. A pool that works with [several servers](several-servers.md#when-another-server-takes-over) reports so without the option, and its `transaction` asks first what became of the `COMMIT`.

A batch gives that error too, never an `Error::Batch`. Its message says that the outcome of the commit is unknown and that running the batch again may apply it twice. When the statements end the batch's transaction themselves and begin another, `transaction_id()` names the one the last `COMMIT` was sent into. What the server says of it speaks of that transaction alone: when it did not commit, what an earlier `COMMIT` of yours saved is saved all the same. A `COMMIT` among the statements whose answer never came names none, so it gives the `Error::Connection` with the option too ([batches](../conventions.md#batches)).

With the option, every request asks the server whether its failure left a commit in doubt. Every statement you send outside a transaction also names a fresh transaction, unless another request of the same connection still awaits its answer, since that one could begin or end a transaction before the statement runs.

So a write outside a transaction whose connection ended before its answer, or among the rows of its `RETURNING`, is reported by the transaction it named. It is so whether `execute` collects the rows or `query` streams them, and the rows you were handed stay yours. A write sent beside another request is reported by the connection's failure. A read whose connection ended is reported as unknown as well, since the client does not tell reads from writes. No commit carries its id.

On a server without a commit participant, the id is for correlation and logs: no row carries it. To learn whether the write took effect, check your data by an idempotency key of your own ([unknown commit outcomes](../conventions.md#unknown-commit-outcomes)).

## Distributed transactions

A transaction can span several connections of one user ([distributed transactions](../../MqlReference/transactions.md#distributed-cross-connection-transactions)). `BEGIN TRANSACTION` answers with the transaction's identifier, a GUID, which another connection names in `JOIN TRANSACTION` to run its statements in the same transaction. Only the connection that began it commits it, once for all of them. Each side is a session of its own, so each runs on a connection or a lease of its own:

```rust title="src/main.rs"
use std::env;

use mnemic::{Connection, SessionState, Uuid, mql};

#[tokio::main]
async fn main() -> Result<(), Box<dyn std::error::Error>> {
    let url = env::var("MNEMIC_URL")?;
    let creator = Connection::connect(&url).await?;
    let joiner = Connection::connect(&url).await?;

    let tx = creator.begin().await?;
    let placed = tx
        .execute(
            "INSERT INTO [Shop].[Orders] ([CustomerId]: 2)
             RETURNING [Id]",
        )
        .await?;
    let order: Uuid = placed.rows()[0].get("Id")?;

    let id = tx.id().expect("BEGIN TRANSACTION names its transaction");
    let joined = joiner.execute(mql!("JOIN TRANSACTION {id}")).await?;
    let held = joiner.session_state();
    println!(
        "joined: {}, holds it: {}",
        joined.transaction_id() == Some(id),
        held.contains(SessionState::JOINED_TRANSACTION)
    );
    joiner
        .execute(
            "UPDATE [Shop].[Products]
             SET ([Stock]: [Stock] - 1)
             WHERE [Sku] = 'CMP-1102'",
        )
        .await?;

    tx.commit().await?;
    joiner.reset().await?;
    println!("after the reset: {}", joiner.holds_session_state());

    // Cancel the order, and give the mouse back to the stock.
    creator
        .batch([
            mql!(
                "DELETE FROM [Shop].[Orders]
                 WHERE [Id] = {order}"
            ),
            mql!(
                "UPDATE [Shop].[Products]
                 SET ([Stock]: [Stock] + 1)
                 WHERE [Sku] = 'CMP-1102'"
            ),
        ])
        .await?;
    joiner.close().await?;
    creator.close().await?;
    Ok(())
}
```

It prints:

```text
joined: true, holds it: true
after the reset: false
```

- The identifier is how the server names the transaction in `[Mnemic].[Transactions]` and `[Mnemic].[Locks]`, and in the messages of `TX_CONFLICT_SERIALIZABLE` and `DEADLOCK` errors.
- A `Transaction`'s `id()` returns it, including the one `transaction` hands its closure, whose every attempt is a new transaction with an identifier of its own. `Outcome::transaction_id()` returns it for a `BEGIN TRANSACTION` or a `JOIN TRANSACTION` that `execute` ran.
- `JOIN TRANSACTION` takes it as a parameter, which a `Uuid` binds as a `GUID`.
- Only the creator ends the transaction. A joiner's `COMMIT` or `ROLLBACK` is refused with `INVALID_TRANSACTION_STATE`, and a write that fails on a joining connection makes the transaction abort-only for every connection, so the creator's `commit` is refused.
- Once the creator committed or rolled back, the joiner's next statement fails with `INVALID_TRANSACTION_STATE`, saying which, and the ones after it with `TX_ABORTED`, until the joiner leaves the transaction.
- `reset()` leaves it, as above, without ending it when the creator has not, and so does giving back a lease that joined one, whose pool resets its connection.
- A joiner that disconnects leaves the transaction to its creator, and a creator that disconnects rolls it back.

## See also

- [Transactions](../../MqlReference/transactions.md) — isolation levels and what a transaction sees
- [Client conventions](../conventions.md#retrying-transactions) — the retry rule every client follows
- [Errors](errors.md) — the variants a transaction fails with
- [The pool](pooling.md) — transactions on leased connections
