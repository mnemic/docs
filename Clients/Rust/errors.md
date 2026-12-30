# Errors

Tell a statement the server refused from a connection that failed by the variant of `mnemic::Error`, and decide by its code.

These examples run on the sample database your [README](README.md#the-examples-collections) created.

## Catch a refused statement

A statement the server refuses fails with an `Error::Server`. `code()` names the error, such as [`UNIQUE_VIOLATION`](../../MqlReference/errors.md#unique_violation), and `class()` says what kind of failure it is:

```rust title="src/main.rs"
use std::env;

use mnemic::Connection;

#[tokio::main]
async fn main() -> Result<(), Box<dyn std::error::Error>> {
    let shop = Connection::connect(&env::var("MNEMIC_URL")?).await?;

    let again = "INSERT INTO [Shop].[Products]
                   ([Sku]: 'ELE-2001', [Name]: 'Again', [Price]: 1, [Stock]: 1)";
    match shop.execute(again).await {
        Ok(outcome) => println!("inserted {:?}", outcome.affected_count()),
        Err(error) if error.code() == Some("UNIQUE_VIOLATION") => {
            println!(
                "That SKU exists: {:?}, retryable: {}",
                error.class(),
                error.is_retryable()
            );
        }
        Err(error) => return Err(error.into()),
    }
    shop.close().await?;
    Ok(())
}
```

It prints:

```text
That SKU exists: Some(User), retryable: false
```

Decide on a failure by its variant, code and class, never by its message, which is written for people and may change. [Errors](../../MqlReference/errors.md) describes every code and what to do about it.

## Catch a refused sign-in

A sign-in the server refuses fails `connect`, and a pool's call that opens a connection, with an `Error::Server` of class `User` and code [`AUTHENTICATION_FAILED`](../../MqlReference/errors.md#authentication_failed). It does not say whether the password was wrong, the user unknown or disabled, or there were too many failed attempts ([authentication](../../Protocol/connection.md#authentication)):

```rust title="src/main.rs"
use std::env;

use mnemic::{Config, Connection};

#[tokio::main]
async fn main() -> Result<(), Box<dyn std::error::Error>> {
    let config = Config::parse(&env::var("MNEMIC_URL")?)?.with_credentials("nobody", "nothing");

    match Connection::connect_with(&config).await {
        Ok(_) => println!("signed in"),
        Err(error) => println!("{:?} {}", error.class(), error.code().unwrap_or_default()),
    }
    Ok(())
}
```

It prints:

```text
Some(User) AUTHENTICATION_FAILED
```

A server that cannot be reached, a TLS handshake or a certificate fingerprint that refuses it, and a bound that passes fail the connection with an `Error::Connection` instead ([connecting](connecting.md)).

## The client's errors

Every failure is a `mnemic::Error`. Its variant says where the failure arose and holds a value whose members say what happened. Its `Display` is a message written for people:

| Variant | What failed | Members |
|---|---|---|
| `Error::Server` | The server refused the statement, or ended the session. | A `mnemic::ServerError`: `code()`, such as `UNIQUE_VIOLATION`, `class()`, such as `ErrorClass::Conflict` ([classes](../../MqlReference/errors.md)), and `message()`, the server's text for people. `session_state()` is the session-state byte the answer reported, and `None` for a notice that carries none, such as the one that ends a session. |
| `Error::SessionEnded` | A server plugin ended the session for a reason of its own, between statements. None of the statements it failed ran. | `reason`, the plugin's code, such as `MAINTENANCE`, and `error`, the server's error of class `Transient` and code `SESSION_ENDED`. |
| `Error::TransactionOutcomeUnknown` | A commit may have taken effect, and nothing says whether it did ([unknown commit outcomes](transactions.md#unknown-commit-outcomes)). A pool of [several servers](several-servers.md#when-another-server-takes-over) reports a lost answer so, and with one server any `Config` that sets `with_unknown_commit_outcomes` does. | `transaction_id()`, the transaction that may have committed. `server_error()`, the server's error, or one with the code `COMMIT_OUTCOME_UNKNOWN` when no answer came. `cause()`, the connection's failure then. |
| `Error::Cancelled` | The statement was cancelled ([cancellation](cancellation.md)), or the time of a [transaction](transactions.md#details) passed. | `reason()`, the timeout or the program giving it up, `was_sent()`, `server_error()`, the server's `Cancellation` error when it answered with one, and `session_state()`. |
| `Error::Connection` | The connection could not be opened or stopped working: the server could not be reached, the TLS handshake or the certificate fingerprint refused it, a bound passed, the socket failed, or the program closed it. | `message()`, `outcome()` and `is_timeout()`. `outcome()` is `RequestOutcome::NotSent` for a statement that was never written, and so had no effect, and otherwise `RequestOutcome::Unknown`. |
| `Error::Protocol` | A frame from the server broke the protocol, and the connection closed. | `category()`, the rule the frame broke, `message()`, and `outcome()` for the statement it failed. |
| `Error::Refused` | The client refused to do something before it sent anything for it ([what the client refuses](#what-the-client-refuses)). | `message()`, and `rule()`, the rule a URL or a name broke, such as `port` or `empty`. |
| `Error::PoolExhausted` | A pool leased no connection within its wait ([the pool](pooling.md#sizing-and-waiting)). | `address()`, `database()`, `max_connections()` and `waited()`. |
| `Error::NoServer` | A call found no server that fits it among [several servers](several-servers.md#when-no-server-fits). | `code()`, such as `NO_WRITABLE_SERVER`, and `kind()`, the same as an enum. `class()` and `is_retryable()`, whether waiting may help. `waited()`, and `servers()`, what the client knew of each. `source()`, the failure of the call's last attempt, when it had one. |
| `Error::Batch` | A batch stopped at its first failure ([batches](transactions.md#batches)). | `step()`, `outcomes()`, `error()`, and `rollback()`, the failure of its `ROLLBACK` when the server refused that too. |
| `Error::RollbackFailed` | A transaction's `ROLLBACK` failed after its attempt failed ([transactions](transactions.md#when-transactions-collide)). | `failure()`, the attempt's, and `rollback()`. |

`Error::code`, `Error::class` and `Error::is_retryable` read the server's error a failure holds, which `Error::server_error` returns:

- an `Error::Server`'s own
- a cancellation's, when the server answered with one
- the failure a batch stopped at
- the failure of the attempt an `Error::RollbackFailed` ended, which the error reports first, as its telemetry does.

An `Error::NoServer` holds none, and they return its own code and class. Every other failure holds none, and they return `None` and `false`.

## What the client refuses

An `Error::Refused` reached no server. The client refuses to:

- read a URL it cannot read, with `rule()` naming the rule it broke ([connecting](connecting.md#the-connection-url))
- bind a value it cannot hold, or write a name MQL reads as no name ([queries](queries.md))
- read a value as a type that would change it, or as a type of your own that refuses it with `Error::refused` ([enums](types.md#enums))
- read a row into a struct of another shape ([your own types](types.md#when-a-row-has-another-shape))
- send a statement on a connection that used every request identifier, or on a closed pool.

## What to retry

An error whose `is_retryable()` holds, of class `Conflict`, `Transient` or `ResourcePressure`, may succeed when the whole transaction runs again. `transaction` runs the whole transaction again for you, by the rule in [when transactions collide](transactions.md#when-transactions-collide). `execute` runs nothing again on one server, so run a single statement again yourself. On a pool of [several servers](several-servers.md#when-another-server-takes-over) it sends a statement again when the first sending certainly had no effect. Every other class needs a change to the statement, the data or the server first ([should I retry?](../../MqlReference/errors.md#should-i-retry)).

The error inside an `Error::Batch` is never retryable once part of the batch is saved, whatever its class. To test your own retry code against such an error, make one with `ServerError::with_batch_saved`, whose `is_retryable()` is then `false` ([batches](transactions.md#batches)).

## See also

- [Errors](../../MqlReference/errors.md) — every error code, its class and what to do
- [Transactions](transactions.md) — the failures a transaction runs again on
- [Cancellation](cancellation.md) — what a cancelled statement fails with
