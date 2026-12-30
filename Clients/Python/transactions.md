# Transactions

Run several statements as one transaction with `run_transaction`, which commits when your function returns and runs it again when the transaction collides with another.

These examples run on the sample database your [README](README.md#the-examples-collections) created.

## Run a transaction

`run_transaction` begins a transaction, calls your function with it and commits when the function returns. When the function raises, nothing it wrote commits. When the transaction collides with another, the client runs the whole function again:

```python
import os
import uuid
from decimal import Decimal

import mnemic


def place(tx: mnemic.Transaction) -> uuid.UUID:
    order = uuid.uuid4()
    tx.execute(
        "INSERT INTO [Shop].[Orders] ([Id]: @order, [CustomerId]: @customer)",
        {"order": order, "customer": 2},
    )
    tx.execute(
        """
        INSERT INTO [Shop].[Lines] (
          [OrderId]: @order, [Sku]: @sku, [Quantity]: @quantity, [UnitPrice]: @price)
        """,
        {"order": order, "sku": "CMP-1101", "quantity": 1, "price": Decimal(1490)},
    )
    tx.execute(
        """
        UPDATE [Shop].[Products]
        SET ([Stock]: [Stock] - @quantity)
        WHERE [Sku] = @sku
        """,
        {"sku": "CMP-1101", "quantity": 1},
    )
    return order


with mnemic.connect(os.environ["MNEMIC_URL"]) as shop:
    order = shop.run_transaction(place)
    (line,) = shop.query(
        """
        FROM [Shop].[Lines]
        WHERE [OrderId] = @order
        SELECT [Sku], [Quantity]
        """,
        {"order": order},
    )
    print(f"Placed an order of {line['Quantity']} {line['Sku']}")
    # Cancel the order, which puts the keyboard back in stock.
    shop.execute(
        """
        DELETE FROM [Shop].[Lines]
        WHERE [OrderId] = @order
        """,
        {"order": order},
    )
    shop.execute(
        """
        DELETE FROM [Shop].[Orders]
        WHERE [Id] = @order
        """,
        {"order": order},
    )
    shop.execute(
        """
        UPDATE [Shop].[Products]
        SET ([Stock]: [Stock] + 1)
        WHERE [Sku] = 'CMP-1101'
        """
    )
```

It prints:

```text
Placed an order of 1 CMP-1101
```

`run_transaction` returns what the function returned. The function makes a new order id each time it runs, so the program places a new order every time it runs, and a failed attempt leaves nothing behind. Every statement the function sent is answered before the `COMMIT`, including a query whose rows it left unread, which stay readable after `run_transaction` returned.

A transaction reads at `SNAPSHOT`, the default: every read sees one snapshot pinned at `BEGIN`, plus the transaction's own writes ([what a server transaction gets](../../MqlReference/transactions.md#what-a-server-transaction-gets)). A reader that falls too far behind fails with [`SNAPSHOT_TOO_OLD`](../../MqlReference/errors.md#snapshot_too_old), a `ConflictError` that `run_transaction` runs again.

## When transactions collide

Two transactions that write the same data at once cannot both commit. The second fails with a `ConflictError`, such as [`TX_CONFLICT_FWW`](../../MqlReference/errors.md#tx_conflict_fww), and the client runs the whole function again after a short random wait. One failure decides each attempt, as in every Mnemic client ([retrying transactions](../conventions.md#retrying-transactions)):

| What decides the attempt | What `run_transaction` does |
|---|---|
| The function returns and the `COMMIT` succeeds | Returns what the function returned. |
| A `ConflictError`, `TransientError` or `ResourcePressureError` | Rolls back and runs the function again, up to five attempts by default, then raises the last failure. |
| Any other `ServerError`, such as a `UserError` | Rolls back and raises it at once. |
| The function raises an exception of its own | Rolls back and raises it at once. |
| A `ConnectionLostError` while the `COMMIT` awaits its answer | Raises it without running again, since the transaction may have committed. A pool of several servers [asks what became of it](several-servers.md#when-another-server-takes-over) first. |
| The server answers the `ROLLBACK` after a failure with an error | Closes the connection and raises a `RollbackFailedError`, an `ExceptionGroup` that `except*` matches by either failure's type. |

### Details

- The failure that decides is the first failure of a statement the function sent, in sending order, whether or not the function caught it or read it.
- A statement fails with an error the server answered, including a cancellation it answered. It also fails when the connection ends under it, before its answer or while its rows arrive, including through a [SessionTerminated](../../Protocol/push.md#sessionterminated) notice.
- A statement that fails makes the transaction abort-only. So a function that catches a `ConflictError` and goes on to a statement the aborted transaction refuses with [`TX_ABORTED`](../../MqlReference/errors.md#tx_aborted), a `UserError`, still runs again.
- The same holds for a function whose query's rows end in a `Conflict` that it reads only after that refusal, or never reads.
- A query whose rows the function closes before they run out is cancelled. When the server answers that cancellation with its error, that error is the query's failure, which runs nothing again.
- Where no statement failed, the failure that ended the attempt decides: its `BEGIN TRANSACTION`'s, the function's own or its `COMMIT`'s.
- A statement the client refuses before sending it never reached the server and aborts nothing. Why the client refused it says what its failure is.
- One refused for what it holds, such as a value it cannot send, decides as the function's own failure when the function lets it out, and runs nothing again. It decides nothing when the function catches it, also when the connection had ended meanwhile.
- One refused because the connection had already ended, with `ConnectionClosedError` or the `SessionTerminatedError` of a session the server ended, decides as the connection's end when the function lets it out. It decides nothing when the function catches it.
- A statement the connection's end kept from being written decides the same way, since it never reached the server either. A request is written once the client handed it to its socket, whatever the client reads meanwhile.
- A `COMMIT` that was written and never answered, because the connection ended first, has an unknown outcome, so the function is never run again for it. A `COMMIT` committed nothing when the server refused it, when a SessionTerminated notice failed it, or when the connection's end kept it from being written.
- The client sends the `ROLLBACK` that ends a failed attempt only while the session still holds the transaction, as the last answer reports it ([session state](../../Protocol/requests.md#session-state)).
- A refused `COMMIT` already ended the transaction, and a session that ended before the `ROLLBACK` was written rolled it back. So neither is followed by a `ROLLBACK`, and neither is a failed one.
- A `ROLLBACK` the server answers with an error is a failed one. The session may then still hold the transaction, so nothing runs again, and the client closes the connection, whose end rolls the transaction back.
- A `ROLLBACK` lost with its connection, which ended before the answer or by a SessionTerminated notice, is no failed one: the end of the session rolled the transaction back. The attempt ends as its own failure says, and a pool runs it again on another connection.
- `RollbackFailedError` holds the attempt's failure and the rollback's, in that order, also as its `failure` and its `rollback`. Its `error_class` and `code` are the attempt's failure's, `None` when that is no error of the server's, and `RetryPolicy.retries` tells whether a retry could cure it.
- Nothing runs again after a statement of the attempt, including its `ROLLBACK`, failed with [`ROLLBACK_CLEANUP_FAILED`](../../MqlReference/health.md), a fault of the engine's health, since the database then refuses ordinary statements until it is reopened.
- The function may end the transaction itself, with the transaction's `commit` or `rollback` or with a `COMMIT` or `ROLLBACK` statement. `run_transaction` then sends no `COMMIT` of its own and never runs the function again, whatever fails after it, and returns or raises what the function did.

## Isolation and retries

The function may run more than once, so read what it decides on inside the transaction. What it writes over another connection, such as a batch run on the pool, is no part of the transaction: it stays saved, and is written again. Leave such writes, and effects outside the database such as sending an email, until `run_transaction` returned:

```python
import os

import mnemic


def reserve(tx: mnemic.Transaction) -> bool:
    (product,) = tx.query(
        """
        FROM [Shop].[Products]
        WHERE [Sku] = @sku
        SELECT [Stock]
        """,
        {"sku": "CMP-1102"},
    )
    if product["Stock"] < 1:
        return False
    tx.execute(
        """
        UPDATE [Shop].[Products]
        SET ([Stock]: @stock)
        WHERE [Sku] = @sku
        """,
        {"stock": product["Stock"] - 1, "sku": "CMP-1102"},
    )
    return True


retry = mnemic.RetryPolicy(attempts=10, initial_delay=0.02, max_delay=0.5)
with mnemic.connect(os.environ["MNEMIC_URL"]) as shop:
    reserved = shop.run_transaction(reserve, isolation=mnemic.Isolation.SERIALIZABLE, retry=retry)
    print(f"Reserved: {reserved}")
    # Put the reserved mouse back.
    shop.execute(
        """
        UPDATE [Shop].[Products]
        SET ([Stock]: [Stock] + 1)
        WHERE [Sku] = 'CMP-1102'
        """
    )
```

It prints:

```text
Reserved: True
```

`isolation` is `Isolation.SNAPSHOT` or `Isolation.SERIALIZABLE`. It is `None` unless you give one, and the transaction then begins with `BEGIN TRANSACTION`, which gives `SNAPSHOT`, the default ([what a server transaction gets](../../MqlReference/transactions.md#what-a-server-transaction-gets)). A serializable transaction's `COMMIT` can also fail with a `Conflict` when another transaction wrote what it read, which a retry cures ([isolation levels](../../MqlReference/transactions.md#isolation-levels)). A `RetryPolicy` waits a random time from zero up to its ceiling after each failed attempt, with every Mnemic client's defaults ([defaults](../conventions.md#defaults)):

| Field | Default | What it does |
|---|---|---|
| `attempts` | 5 | The most attempts it makes. |
| `initial_delay` | 0.02 s | The wait's ceiling after the first failed attempt. |
| `multiplier` | 2 | How much the ceiling grows after each further failed attempt. |
| `max_delay` | 1 s | The largest ceiling. |
| `error_classes` | `Transient`, `Conflict` and `ResourcePressure` | The error classes it retries. |

`retries(error)` tells whether a policy retries an error, and `retry=None` runs the function once.

## Transactions on a pool

On a pool, `run_transaction` runs on a leased connection ([the pool](pooling.md)). It runs the function again on another connection, within the same attempts, in two cases:

- The failure that decides is the end of that connection before the transaction's `COMMIT` was written, including a SessionTerminated notice that failed a statement or the `COMMIT`. A session that ends rolls its transaction back, and the notice fails only requests the session never started, so nothing of it committed.
- An error of a retryable class decides, and the connection ended after it.

A connection that ended after any other failure runs nothing again. A function that caught a `UserError` before the connection ended raises, and so does one that failed on its own without a statement failing. On a connection or a lease, which has no other connection to run the function on, a connection that ends raises at once, and every statement sent on it meanwhile belongs to the transaction.

A pool of several servers counts fewer failures among the attempts, and goes on for longer while its servers change ([when another server takes over](several-servers.md#when-another-server-takes-over)).

`AsyncConnection.run_transaction` takes an `async` function, which it awaits.

## A transaction step by step

`with connection.transaction() as tx:` begins a transaction, commits it when the block ends and rolls it back when the block raises, without running anything again:

```python
import os

import mnemic

with mnemic.connect(os.environ["MNEMIC_URL"]) as shop:
    with shop.transaction() as tx:
        tx.execute(
            """
            UPDATE [Shop].[Products]
            SET ([Stock]: [Stock] + 5)
            WHERE [Sku] = 'ELE-2001'
            """
        )
    print(f"Still active: {tx.active}")
    # Take the five back.
    shop.execute(
        """
        UPDATE [Shop].[Products]
        SET ([Stock]: [Stock] - 5)
        WHERE [Sku] = 'ELE-2001'
        """
    )
```

It prints:

```text
Still active: False
```

- `commit()` and `rollback()` end the transaction before the block does.
- When the block raises and its `ROLLBACK` was written and failed, the client closes the connection, whose end rolls the transaction back. The block then raises a `RollbackFailedError` of the block's exception and the rollback's failure, as `run_transaction` does. Nothing runs again here, so a `ROLLBACK` lost with its connection is reported so too.
- An exception that is no `Exception`, such as `KeyboardInterrupt`, goes on with a note that names the rollback's failure.
- A transaction that ended, `tx.active` then `False`, runs no further statement. `tx.execute`, `tx.query` and `tx.commit()` raise `InterfaceError` before anything is sent, while the connection runs statements as before.
- End it with `commit()` or `rollback()`, never with a `COMMIT` or `ROLLBACK` sent as text. On a connection that other callers share, another transaction may have begun since, and the handle could then end that one. Give each caller a lease of its own ([the pool](pooling.md#leasing-a-connection)).
- A transaction a lease made ends when the lease is given back ([the pool](pooling.md#leasing-a-connection)).

## Batches

`batch` runs a list of statements as one transaction in about three round trips: `BEGIN TRANSACTION` and its answer, then every statement sent at once, then `COMMIT` once every one of them succeeded. A statement is text, a t-string, or text with its mapping of parameters:

```python
import os

import mnemic

with mnemic.connect(os.environ["MNEMIC_URL"]) as shop:
    outcomes = shop.batch([
        """
        UPDATE [Shop].[Products]
        SET ([Stock]: [Stock] + 5)
        WHERE [Sku] = 'ELE-2001'
        """,
        (
            """
            UPDATE [Shop].[Products]
            SET ([Stock]: [Stock] + @more)
            WHERE [Sku] = @sku
            """,
            {"more": 10, "sku": "CMP-1102"},
        ),
    ])
    print([outcome.affected_count for outcome in outcomes])

    try:
        shop.batch([
            """
            UPDATE [Shop].[Products]
            SET ([Stock]: 0)
            WHERE [Sku] = 'CMP-1101'
            """,
            """
            INSERT INTO [Shop].[Products]
              ([Sku]: 'CMP-1101', [Name]: 'Again', [Price]: 1, [Stock]: 1)
            """,
        ])
    except mnemic.BatchError as error:
        print(f"Statement {error.index} failed with {error.error.code}, so nothing committed")
    (keyboard,) = shop.query(
        """
        FROM [Shop].[Products]
        WHERE [Sku] = 'CMP-1101'
        SELECT [Stock]
        """
    )
    print(f"The keyboard is still in stock: {keyboard['Stock'] > 0}")
    # Take back what the first batch added.
    shop.execute(
        """
        UPDATE [Shop].[Products]
        SET ([Stock]: [Stock] - 5)
        WHERE [Sku] = 'ELE-2001'
        """
    )
    shop.execute(
        """
        UPDATE [Shop].[Products]
        SET ([Stock]: [Stock] - @more)
        WHERE [Sku] = @sku
        """,
        {"more": 10, "sku": "CMP-1102"},
    )
```

It prints:

```text
[1, 1]
Statement 1 failed with UNIQUE_VIOLATION, so nothing committed
The keyboard is still in stock: True
```

- The first statement that fails stops the batch. The client cancels the statements still unanswered, rolls the transaction back and raises `BatchError`.
- `BatchError`'s `index` names the failing statement, its `outcomes` hold the answers before it, and its `error`, also its cause, is the failure.
- A `BEGIN TRANSACTION` or `COMMIT` of the client's that fails raises its own error, unless a `COMMIT` among your statements had succeeded.
- An empty batch returns an empty list and sends nothing, not even its `BEGIN TRANSACTION`.

A `COMMIT`, a `ROLLBACK` or a `BEGIN TRANSACTION` among your statements is sent only once every statement before it succeeded, and nothing behind it before it succeeded too. When your statements ended the transaction themselves, `batch` sends no `COMMIT` of its own. Once a `COMMIT` of yours succeeded, its work stays saved. Whatever stops the batch later raises a `BatchError` with the outcomes up to there, also a timeout or a cancellation, which is then its `error`. So do not run the whole batch again ([the rule](../conventions.md#batches-that-end-their-transaction-themselves)).

A batch does not run again on its own, except on a pool of [several servers](several-servers.md#when-another-server-takes-over), which sends one again that certainly had no effect. That holds for a batch whose statements all begin with `FROM`, `WITH`, `INSERT`, `UPDATE`, `REPLACE`, `DELETE`, `SEAL` or `UNSEAL`. Any other statement may save something by itself, as a `COMMIT` or a `GRANT` among them does, so such a batch is sent again only when nothing of it was written. What it saved itself stays, also when it raises a `BatchError` ([what is sent again](../server-groups.md#what-is-sent-again)).

## Distributed transactions

A transaction can span connections. One connection begins it, and others of the same user join it with `JOIN TRANSACTION` and its id. Every statement of every connection then belongs to the one transaction, until the connection that began it commits it or rolls it back ([distributed transactions](../../MqlReference/transactions.md#distributed-cross-connection-transactions)).

The id is the transaction's identity, a `uuid.UUID`: a transaction's `tx_id` once it began, and the `tx_id` of the `Outcome` of `BEGIN TRANSACTION` and of `JOIN TRANSACTION`. `JOIN TRANSACTION @id` takes it as a parameter, which a `uuid.UUID` binds as a `GUID`:

```python
import os
import uuid
from decimal import Decimal

import mnemic

url = os.environ["MNEMIC_URL"]
order = uuid.uuid4()
with mnemic.connect(url) as creator, mnemic.connect(url) as joiner:
    with creator.transaction() as tx:
        tx.execute(
            "INSERT INTO [Shop].[Orders] ([Id]: @order, [CustomerId]: 3)", {"order": order}
        )
        joined = joiner.execute("JOIN TRANSACTION @id", {"id": tx.tx_id})
        print(joined.tx_id == tx.tx_id, joiner.session_state.name)
        joiner.execute(
            """
            INSERT INTO [Shop].[Lines] (
              [OrderId]: @order, [Sku]: 'CMP-1102', [Quantity]: 1, [UnitPrice]: @price)
            """,
            {"order": order, "price": Decimal(690)},
        )
    joiner.reset()
    lines = creator.query(
        """
        FROM [Shop].[Lines]
        WHERE [OrderId] = @order
        """,
        {"order": order},
    )
    print(f"{len(list(lines))} line committed, joiner {joiner.session_state.name}")
    # Delete the order and its line, so the sample stays as the README made it.
    creator.execute(
        """
        DELETE FROM [Shop].[Lines]
        WHERE [OrderId] = @order
        """,
        {"order": order},
    )
    creator.execute(
        """
        DELETE FROM [Shop].[Orders]
        WHERE [Id] = @order
        """,
        {"order": order},
    )
```

It prints:

```text
True JOINED_TRANSACTION
1 line committed, joiner NONE
```

- Only the connection that began the transaction commits it or rolls it back. A joiner's `COMMIT` or `ROLLBACK` while the transaction runs is refused with [`INVALID_TRANSACTION_STATE`](../../MqlReference/errors.md#invalid_transaction_state).
- A joiner's session reports `SessionState.JOINED_TRANSACTION` while it is bound to the transaction.
- Once the creator ended it, the joiner's next statement, including a `ROLLBACK`, raises `UserError` with [`INVALID_TRANSACTION_STATE`](../../MqlReference/errors.md#invalid_transaction_state), naming whether the transaction committed or rolled back. Every later one raises [`TX_ABORTED`](../../MqlReference/errors.md#tx_aborted) until a `ROLLBACK`.
- `reset()` frees the joiner's session at once, as the example does and as a pool's reset does when a lease comes back, and so does closing the connection. A joiner that closes its connection leaves the transaction as it was.
- `run_transaction` begins its own transaction on the connection it runs on and joins none.

## Unknown commit outcomes

A `mnemic.TransactionOutcomeUnknownError` says that a commit may have committed: running the work again may apply it twice. It has the class and the code the server answered, and is an exception of that class too, such as a `CancellationError`. Its `tx_id` names the transaction. The client raises it for a `COMMIT` answered with [`COMMIT_OUTCOME_UNKNOWN`](../../MqlReference/errors.md#commit_outcome_unknown), a batch's among them, and for an error the server marked with the transaction it left in doubt. A statement asks for that mark with `RequestOptions(report_commit_outcome=True)`. No transaction function runs its work again after one ([unknown commit outcomes](../conventions.md#unknown-commit-outcomes)).

A `COMMIT` written whose answer never came, as when the connection ended, raises `ConnectionLostError`. Pass `report_unknown_commit_outcomes=True` to `connect`, `AsyncConnection.connect` or a pool, and it raises a `TransactionOutcomeUnknownError` instead. Its class is `Cancellation`, its code `COMMIT_OUTCOME_UNKNOWN`, and its `__cause__` the connection's failure. A pool that follows [several servers](several-servers.md) always raises it so, without the option. Servers of the 1.0 releases refuse the requests the option sends with [`MALFORMED_REQUEST`](../../MqlReference/errors.md#malformed_request), so set it only against a server of a later release.

A batch raises that failure too, never a `BatchError`. Its message says that the outcome of the commit is unknown and that running the batch again may apply it twice. When the statements end the batch's transaction themselves and begin another, `tx_id` names the one the last `COMMIT` was sent into. What the server says of it speaks of that transaction alone: when it did not commit, what an earlier `COMMIT` of yours saved is saved all the same. A `COMMIT` among the statements whose answer never came names none, so it raises `ConnectionLostError` with the option too ([batches](../conventions.md#batches)).

With the option, every request asks the server whether its failure left a commit in doubt. Every statement you send outside a transaction also names a fresh transaction, unless another request of the same connection still awaits its answer, since that one could begin or end a transaction before the statement runs. So a write outside a transaction whose connection ended before its whole answer arrived is reported by the transaction it named, also when some of its rows had arrived and however you read them. One sent beside another request is reported by the connection's failure.

A read whose connection ended is reported as unknown as well, since the client does not tell reads from writes. No commit carries its id.

On a server without a commit participant, the id is for correlation and logs: no row carries it. To learn whether the write took effect, check your data by an idempotency key of your own ([unknown commit outcomes](../conventions.md#unknown-commit-outcomes)).

## See also

- [Transactions](../../MqlReference/transactions.md) — `BEGIN`, `COMMIT`, isolation and distributed transactions in MQL.
- [Retrying transactions](../conventions.md#retrying-transactions) — the retry rule every client shares.
- [Errors](errors.md) — the exception classes and what to retry.
- [Cancellation](cancellation.md) — timeouts on a transaction's statements.
