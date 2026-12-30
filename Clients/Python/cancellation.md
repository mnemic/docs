# Cancellation

Stop a statement that runs too long with its `timeout`, or from another thread or task with a `CancelHandle`.

These examples run on the sample database your [README](README.md#the-examples-collections) created.

## Give a statement a timeout

`timeout` is in seconds and bounds the whole answer, including a query's rows. When it runs out, the client cancels the statement on the server, and the connection carries on with the next statement:

```python
import os

import mnemic

endless = """
    FROM SERIES 0 TO 2000000000 [s]
    WHERE [Value] < 0
    SELECT COUNT(*) AS [Count]
"""
with mnemic.connect(os.environ["MNEMIC_URL"]) as shop:
    try:
        shop.execute(endless, timeout=0.2)
    except mnemic.RequestTimeoutError as error:
        print(type(error).__name__, error.code)
    print(f"Still connected: {shop.ping() >= 0}")
```

It prints:

```text
RequestTimeoutError CANCELLED
Still connected: True
```

## Cancel from another thread

A `CancelHandle` cancels on demand, from any thread, every statement it was given:

```python
import os
import threading

import mnemic

endless = """
    FROM SERIES 0 TO 2000000000 [s]
    WHERE [Value] < 0
    SELECT COUNT(*) AS [Count]
"""
handle = mnemic.CancelHandle()
with mnemic.connect(os.environ["MNEMIC_URL"]) as shop:
    threading.Timer(0.2, handle.cancel).start()
    try:
        shop.execute(endless, cancel=handle)
    except mnemic.CancellationError as error:
        print(error.code)
```

It prints:

```text
CANCELLED
```

A statement given a handle that is already cancelled is never sent. `rows.cancel()` cancels a query whose rows are being read, from any thread.

## A write that completed is not cancelled

A cancel can reach the server after a statement ran to completion. The server then answers with the statement's outcome, and the client reports that outcome rather than the cancellation. A write that committed returns its `Outcome`, and a `RETURNING`'s rows arrive as rows, so a committed write is never reported cancelled. A query's rows stop with the cancellation, and the rows read before it are not a result.

- A cancelled statement whose answer does not arrive within the connection's `cancel_grace`, 5 seconds by default, closes the connection, since nothing then tells what the statement did. It raises `ConnectionLostError`.
- So does a cancelled statement whose rows pile up unread before its answer ends, past the connection's `cancel_row_bytes`, 1 MiB of row frames by default. Rows you read as they arrive are not held, so this bounds rows that arrive while another request reads the connection or while nothing reads the rows.

## asyncio

An `AsyncConnection`'s statements take a `timeout` and a `cancel` handle as a `Connection`'s do, and `AsyncRows.cancel()` cancels a query whose rows are being read. A handle's `cancel()` and the rows' run on the connection's event loop when another task calls them, and are handed to it from any other thread. Either way, a write that completed is reported as completed:

```python
import asyncio
import os

import mnemic

endless = """
    FROM SERIES 0 TO 2000000000 [s]
    WHERE [Value] < 0
    SELECT COUNT(*) AS [Count]
"""


async def main() -> None:
    async with await mnemic.AsyncConnection.connect(os.environ["MNEMIC_URL"]) as shop:
        handle = mnemic.CancelHandle()
        asyncio.get_running_loop().call_later(0.2, handle.cancel)
        try:
            await shop.execute(endless, cancel=handle)
        except mnemic.CancellationError as error:
            print(error.code)
        print(f"Still connected: {await shop.ping(timeout=5) >= 0}")


asyncio.run(main())
```

It prints:

```text
CANCELLED
Still connected: True
```

Cancelling the task that awaits a statement cancels the statement too, and so does `asyncio.timeout` around it, which cancels the task:

```python
import asyncio
import os

import mnemic

endless = """
    FROM SERIES 0 TO 2000000000 [s]
    WHERE [Value] < 0
    SELECT COUNT(*) AS [Count]
"""


async def main() -> None:
    async with await mnemic.AsyncConnection.connect(os.environ["MNEMIC_URL"]) as shop:
        try:
            async with asyncio.timeout(0.2):
                await shop.execute(endless)
        except TimeoutError:
            print("Cancelled")
        print(f"Still connected: {await shop.ping() >= 0}")


asyncio.run(main())
```

It prints:

```text
Cancelled
Still connected: True
```

A cancelled task raises `CancelledError` whatever the statement did, so give a write whose outcome matters its own `timeout` or `cancel` handle, either of which reports a completed write as completed. The same holds for a result nobody reads to its end, a `Rows` or `AsyncRows` dropped unread. The connection cancels its statement and reads the answer to its end in the background, within `cancel_grace`, so the connection stays usable, and what the statement did is lost to the application.

What a cancelled task's statement began is ended for you: a transaction, a migration or a subscription. A cancelled `JOIN TRANSACTION` closes the connection.

## Transactions and batches

`batch` takes a `timeout` and a `cancel` handle, and so does each statement of a transaction, in either API. A batch that is cancelled cancels the statement running, rolls the transaction back and raises the cancellation. When a `COMMIT` among your own statements had succeeded, its work is saved, and the batch raises a [`BatchError`](transactions.md#batches) whose `error` is the cancellation. A batch whose last `COMMIT`, the client's, still succeeded returns its outcomes, and one with a `COMMIT` that got no answer raises [that failure](transactions.md#unknown-commit-outcomes).

## Statement timeouts

A `timeout` is your own deadline. The server enforces one as well: `SET STATEMENT TIMEOUT` on a session, or `OPTION (TIMEOUT …)` on a statement, ends a statement that runs too long with an error of class `Cancellation` ([statement timeouts](../../MqlReference/cancellation.md)).

## See also

- [Timeouts and cancellation](../../MqlReference/cancellation.md) — the server's statement timeouts.
- [Cancellation](../conventions.md#cancellation) — the cancellation rules every client shares.
- [Errors](errors.md) — `CancellationError` and `RequestTimeoutError`.
