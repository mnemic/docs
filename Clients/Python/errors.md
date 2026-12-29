# Errors

Catch what the server refuses as `mnemic.ServerError`, and decide what to do by its error class and code.

These examples run on the sample database your [README](README.md#the-examples-collections) created.

## Catch a refused statement

A statement the server refuses raises `mnemic.ServerError`. Its `error_class`, an `ErrorClass`, says what kind of failure it is, and its `code` names the error ([errors](../../MqlReference/errors.md)):

```python
import os

import mnemic

with mnemic.connect(os.environ["MNEMIC_URL"]) as shop:
    try:
        shop.execute(
            """
            INSERT INTO [Shop].[Products]
              ([Sku]: 'ELE-2001', [Name]: 'Again', [Price]: 1, [Stock]: 1)
            """
        )
    except mnemic.ServerError as error:
        if error.code != "UNIQUE_VIOLATION":
            raise
        print(error.error_class.mql_name, error.code)
```

It prints:

```text
User UNIQUE_VIOLATION
```

The product `ELE-2001` exists, so the insert fails with [`UNIQUE_VIOLATION`](../../MqlReference/errors.md#unique_violation). Decide by `error_class` and `code`, never by `message`, the server's text for people. `session_state` is what the session held once the statement settled, `None` for an error of the whole session. `answered` is `False` for a cancellation the client settled without an error of the server's ([cancellation](cancellation.md)).

An error of each class is raised as that class's subclass of `ServerError`, so `except mnemic.ConflictError:` catches that class alone:

| Exception | What it reports |
|---|---|
| `UserError` | `User`: the request is wrong, such as a duplicate key or a missing privilege, and fails again unchanged. |
| `TransientError` | `Transient`: contention or backpressure that passes. A retried transaction runs again ([when transactions collide](transactions.md#when-transactions-collide)). |
| `ConflictError` | `Conflict`: a write conflict between transactions, such as [`TX_CONFLICT_FWW`](../../MqlReference/errors.md#tx_conflict_fww). A retried transaction runs again. |
| `CancellationError` | `Cancellation`: a statement the server's statement timeout ended or you cancelled ([cancellation](cancellation.md)). |
| `RequestTimeoutError` | A `CancellationError` that is also a `TimeoutError`: a statement cancelled because its `timeout` passed, which did not complete. |
| `SessionTerminatedError` | A `CancellationError` of code [`SESSION_TERMINATED`](../../MqlReference/errors.md#session_terminated): the server ended the session, because its database was dropped or closed or the server is stopping. Every later statement on the connection raises it too. |
| `ValidationError` | `Validation`: a schema or constraint validation failure. |
| `ResourcePressureError` | `ResourcePressure`: a memory, disk or connection budget was exceeded. A retried transaction runs again. |
| `StructuralCorruptionError` | `StructuralCorruption`: proven corruption of stored data, after which the database refuses ordinary statements until it is repaired. |
| `ContractViolationError` | `ContractViolation`: an engine invariant broke, a defect of the server. |
| `PluginFaultError` | `PluginFault`: a plugin hook failed or timed out. |
| `InternalError` | `Internal`: a failure no other class covers. |

## Catch a refused sign-in

A server that refuses the sign-in, for a wrong password or a user it does not know, answers the Connect with an error. So `connect` raises `UserError` with code [`AUTHENTICATION_FAILED`](../../MqlReference/errors.md#authentication_failed), not `ConnectionFailedError`: the server was reached, and it said no.

```python
import os

import mnemic

try:
    mnemic.connect(os.environ["MNEMIC_URL"], password="not-the-password")
except mnemic.UserError as error:
    print(error.error_class.mql_name, error.code)
```

It prints:

```text
User AUTHENTICATION_FAILED
```

## The client's exceptions

The client raises these itself:

| Exception | What it reports |
|---|---|
| `ConnectionFailedError` | A connection could not be opened: the server could not be reached, the TLS handshake failed, the certificate was refused or a bound of the opening passed ([timeouts](connecting.md#timeouts-and-the-heartbeat)). |
| `ConnectionLostError` | The connection ended while a statement awaited its answer, so whether a write it carried committed is unknown. |
| `TransactionOutcomeUnknownError` | Whether a commit took effect cannot be known. `tx_id` names the transaction. It is an exception of the class the server answered too ([unknown commit outcomes](transactions.md#unknown-commit-outcomes)). A pool of several servers raises it for every write and every commit whose answer was lost ([when another server takes over](several-servers.md#when-another-server-takes-over)). |
| `ConnectionClosedError` | A statement on a connection that was closed or had ended, one the connection's end kept from being written, or one the connection's close cut short. Its `__cause__` is how the connection ended. |
| `InterfaceError` | A call the client cannot make, such as a statement of a transaction that ended or on a lease given back ([the pool](pooling.md#leasing-a-connection)). `ConnectionClosedError` is one. |
| `PoolExhaustedError` | No connection of a pool came free within its wait. `host`, `port`, `db_name`, `max_size` and `waited` say which pool and how long ([sizing and waiting](pooling.md#sizing-and-waiting)). |
| `NoServerError` | A call found no server that fits it among [several servers](several-servers.md#when-no-server-fits). `code`, such as `NO_WRITABLE_SERVER`, says why, `retryable` whether waiting may help, `waited` how long the call waited, and `servers` what the client knew of each. |
| `BatchError` | A statement of a batch failed, so nothing committed but what its statements save by themselves. A batch whose last `COMMIT`, which the client sends, failed raises that failure itself. `index`, `outcomes` and `error` say which, what came before it and how it failed ([batches](transactions.md#batches)). |
| `RollbackFailedError` | The server answered the `ROLLBACK` after a transaction's failure with an error, so the connection was closed: an `ExceptionGroup` of the failure and the rollback's ([when transactions collide](transactions.md#when-transactions-collide)). |
| `ProtocolError` | The server sent bytes the protocol does not allow, and the connection is closed. |

- `ConnectionFailedError` and `ConnectionLostError` are `TransportError`s, and every exception of both tables is a `mnemic.MnemicError`.
- A value the client cannot send raises `TypeError` or `ValueError` before anything is sent ([binding values](values.md#binding-values)).
- A URL the client cannot read raises `mnemic.UrlError`, a `ValueError` ([the connection URL](connecting.md#the-connection-url)).
- A row of another shape than its type raises `mnemic.models.ShapeError`, a `ValueError` too ([when a row has another shape](types.md#when-a-row-has-another-shape)).

## What to retry

A `ConflictError`, a `TransientError` and a `ResourcePressureError` pass, so retry the whole transaction, as `run_transaction` does ([when transactions collide](transactions.md#when-transactions-collide)). Every other class fails again unchanged: fix the statement, or check the server's [health](../../MqlReference/health.md).

## See also

- [Errors](../../MqlReference/errors.md) — every code, by class.
- [Transactions](transactions.md) — the transactions that retry.
- [Cancellation](cancellation.md) — the errors a cancelled statement raises.
