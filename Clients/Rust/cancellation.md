# Cancellation

Give a statement a timeout, or drop its future or its rows, and the client cancels it on the server.

These examples run on the sample database your [README](README.md#the-examples-collections) created.

## Give a statement a timeout

`Statement::with_timeout` bounds the whole answer, including a query's rows. When the timeout passes, the client cancels the statement on the server, and the connection carries on with the next statement:

```rust title="src/main.rs"
use std::env;
use std::time::Duration;

use mnemic::{Connection, Error, Statement};

#[tokio::main]
async fn main() -> Result<(), Box<dyn std::error::Error>> {
    let shop = Connection::connect(&env::var("MNEMIC_URL")?).await?;

    let slow = Statement::new(
        "FROM SERIES 0 TO 2000000000 [s]
         WHERE [Value] < 0
         SELECT COUNT(*) AS [Count]",
    )
    .with_timeout(Duration::from_millis(200));
    match shop.execute(slow).await {
        Err(Error::Cancelled(cancelled)) => {
            println!("{}, sent: {}", cancelled.reason(), cancelled.was_sent());
        }
        Err(error) => return Err(error.into()),
        Ok(outcome) => println!("finished first: {:?}", outcome.kind()),
    }
    shop.ping().await?;
    println!("the connection still answers");
    shop.close().await?;
    Ok(())
}
```

It prints:

```text
its timeout of 200ms passed, sent: true
the connection still answers
```

- A cancelled statement fails with an `Error::Cancelled`, whose `reason()` is `CancelReason::Timeout` with the timeout.
- `was_sent()` is false when the statement was withdrawn before it was written, and so had no effect.
- `server_error()` holds the server's `Cancellation` error when the server answered with one.
- `TransactionOptions::with_timeout` bounds a whole transaction, with every run of its closure ([transactions](transactions.md#details)).
- The blocking API takes the same timeouts.

## Dropping a future or rows

A future of `execute` or `query` dropped before it finished cancels its statement, and so does `Rows` dropped before the rows ran out. A `tokio::time::timeout`, a `select!` or an aborted task drops it:

```rust title="src/main.rs"
use std::env;
use std::time::Duration;

use mnemic::Connection;

#[tokio::main]
async fn main() -> Result<(), Box<dyn std::error::Error>> {
    let shop = Connection::connect(&env::var("MNEMIC_URL")?).await?;

    let slow = shop.execute(
        "FROM SERIES 0 TO 2000000000 [s]
         WHERE [Value] < 0
         SELECT COUNT(*) AS [Count]",
    );
    let gave_up = tokio::time::timeout(Duration::from_millis(200), slow)
        .await
        .is_err();
    shop.ping().await?;
    println!("gave up: {gave_up}, and the connection still answers");
    shop.close().await?;
    Ok(())
}
```

It prints:

```text
gave up: true, and the connection still answers
```

A dropped future has nobody left to tell its outcome. The client reads the statement's answer to its end in the background, within the cancellation grace, and drops it, and the connection stays usable for the next statement. A timeout reports the outcome, so give a write whose outcome matters a timeout instead.

## A write that completed is not cancelled

A cancel can reach the server after a statement ran to completion. The server then answers with the statement's outcome, and the client reports that outcome rather than the cancellation:

- A write whose timeout passed after it committed returns its `Outcome`, and a `RETURNING`'s rows arrive as rows, so a committed write is never reported cancelled.
- A query's rows stop with the cancellation, and the rows read before it are not a result.
- Until that answer ends, the client holds the rows that arrive for the cancelled statement up to `Config::with_cancelled_rows_bytes`, 1 MiB by default, since they are the outcome when the statement completed.
- A cancelled statement closes the connection when its answer does not end within `Config::with_cancel_grace`, 5 seconds by default, or its rows pass that bound. Nothing then tells what the statement did, so it fails with an `Error::Connection` whose `outcome()` is `RequestOutcome::Unknown`.

## Statement timeouts

A statement's timeout is the program's own. The server enforces one as well: `SET STATEMENT TIMEOUT` on a session, or `OPTION (TIMEOUT …)` on a statement, ends a statement that runs too long with an `Error::Server` of class `ErrorClass::Cancellation` ([statement timeouts](../../MqlReference/cancellation.md)).

## See also

- [Timeouts and cancellation](../../MqlReference/cancellation.md) — statement timeouts and `CANCEL QUERY` on the server
- [Client conventions](../conventions.md#cancellation) — how every client cancels a statement
- [Errors](errors.md) — `Error::Cancelled` and what it holds
