# Several servers

Available in: **Mnemic Enterprise**, license capability `cluster`.

Connect a pool to several servers that hold the same data, and let it find the one that takes writes.

Only the servers need Mnemic Enterprise, which makes them a server group: one of them takes the writes, and the others hold the same data. When that server fails, another takes over by itself. The Python client works with a server group as it is, and needs no other package. The license is the servers' alone. [Several servers](../server-groups.md) states the rules every client follows.

These examples run on the sample database your [README](README.md#the-examples-collections) created. They run on a single server too, where every statement goes to that server.

## Write to one server and read from the others

A pool sends each statement to a server that fits it. `execute` goes to the server that takes writes. `query` goes there too, unless its `reads` says where else it may read:

```python
import os

import mnemic

with mnemic.ConnectionPool(os.environ["MNEMIC_URL"]) as pool:
    pool.execute(
        """
        UPDATE [Shop].[Products]
        SET ([Stock]: @stock)
        WHERE [Sku] = @sku
        """,
        {"sku": "CMP-1102", "stock": 45},
    )
    mice = pool.query(
        """
        FROM [Shop].[Products]
        WHERE [Sku] = @sku
        SELECT [Sku], [Stock]
        """,
        {"sku": "CMP-1102"},
        reads="prefer-read-only",
        staleness=5,
    )
    for mouse in mice:
        print(mouse["Sku"], mouse["Stock"])
```

It prints:

```text
CMP-1102 45
```

The query may run on a server whose data is up to five seconds old. It still sees the `UPDATE` before it, since a pool reads its own writes ([read your own writes](#read-your-own-writes)). `AsyncConnectionPool` does all of this page for asyncio, with the same names.

## Give the addresses

Write the servers in one URL, separated by commas:

```text
tcps://app:secret@db1.example.com,db2.example.com:5151,[fd00::3]/shop?reads=prefer-read-only
```

One address that answers is enough, since a server tells the client of the others. A single address also follows the group it is told of. In a program, the same settings are arguments of the pool:

| Argument | URL | Default | What it does |
|---|---|---|---|
| `addresses` | the hosts | the URL's | The servers to begin at, 1 to 64, each written as in a URL. |
| `reads` | `reads` | `"writable"` | Where the pool's queries go ([choose where reads go](#choose-where-reads-go)). |
| `staleness` | `staleness` | current data | How old the data of a declared read may be, in seconds, from 0.001 to 3600. |
| `direct` | `direct` | `False` | Stays on the one address given, whatever its group. |
| `group` | `group` | none | Refuses the servers of any other group than the one with this id. |
| `own_writes` | none | `True` | Has a declared read wait until its server has what this pool wrote. |
| `select_timeout` | none | 15 | How long a call waits for a server that fits, and how long it goes on while the servers change, in seconds. |
| `settle_timeout` | none | 30 | How long `run_transaction` asks what became of a transaction whose `COMMIT` got no answer, and how long `transaction_outcome` asks, in seconds. |
| `on_servers_changed` | none | none | Is told what the pool knows of its servers each time that changes. |

### Details

- `max_size` bounds the connections to one server, so a pool of three servers may hold three times as many. The pool also keeps one connection to each server to watch it.
- With `tcps`, a client checks the certificate of each server by the host of the address it connects to. A `server_name` in the `TlsOptions` holds for every server instead.
- When you trust by fingerprint, one is enough for a group: the client also trusts the fingerprint the group's list names for a server, for that server only. To name several yourself, give `certificate_fingerprints` in the `TlsOptions` in place of `fingerprint`, or several in the URL.
- With `tcp`, the password goes in clear to every server the group names, so use `tcps` in any network you do not trust.
- The password shows in no `repr`, log line or error of the client.
- A process that forks leaves its pool usable in the child, which finds the servers anew and knows nothing of the parent's writes. Give it the parent's `position` to read them ([read your own writes](#read-your-own-writes)).

## Choose where reads go

Available in: **Mnemic Enterprise**, license capabilities `cluster` and `follower-reads`.

A query that may go elsewhere than to the server that takes writes is a declared read. Say so for one call with `reads`, or for all of a pool's queries when you make the pool:

| `reads` | A query goes to |
|---|---|
| `"writable"` | The server that takes writes. It is no declared read. |
| `"prefer-writable"` | The server that takes writes, or one that only reads while there is none. |
| `"read-only"` | A server that only reads. |
| `"prefer-read-only"` | A server that only reads, or the one that takes writes while there is none. |
| `"nearest"` | Any of them, the fastest to answer. |

Without a `staleness`, a declared read is current wherever it runs: its server waits until its data is. With one, the server may answer sooner, from data up to that age. `staleness=0` on a call asks for current data where the pool allows older.

The pool's `reads` holds for `query` alone. `execute`, `transaction`, `run_transaction`, `batch` and `subscribe` go to the server that takes writes. An `execute` that only reads may say so with a `reads` of its own.

A server refuses a declared read that writes with [`INVALID_STATEMENT`](../../MqlReference/errors.md#invalid_statement) before it runs. So a pool whose `reads` send queries elsewhere runs an `INSERT` with `RETURNING` as `query(..., reads="writable")`.

### Read your own writes

A pool remembers how far its own writes reached, and a declared read waits until its server has them. To read what another process wrote, send that process's position along, as text, and give it as `after`:

```python
import os

import mnemic

url = os.environ["MNEMIC_URL"]
with mnemic.ConnectionPool(url) as writer, mnemic.ConnectionPool(url) as reader:
    writer.execute(
        """
        UPDATE [Shop].[Products]
        SET ([Stock]: 30)
        WHERE [Sku] = 'CMP-1101'
        """
    )
    # The position is None on a server without a server group, where every read is current.
    position = writer.position
    (keyboard,) = reader.query(
        """
        FROM [Shop].[Products]
        WHERE [Sku] = 'CMP-1101'
        SELECT [Stock]
        """,
        reads="nearest",
        after=position,
    )
    print(keyboard["Stock"])
```

It prints:

```text
30
```

A pool's `position` is the highest any answer told it, and the `position` of an `Outcome` that of one statement. A position of another group or another database is refused with `ValueError` before anything is sent.

## Stay on one server

A lease chooses its server when it is acquired and then stays on it. `connection()` and `acquire()` take the server that takes writes. With `reads`, `staleness` or `after` they take one that fits, and declare each statement sent on its own on the lease as a read:

```python
import os

import mnemic

with (
    mnemic.ConnectionPool(os.environ["MNEMIC_URL"]) as pool,
    pool.connection(reads="prefer-read-only") as lease,
):
    for collection in ("[Shop].[Orders]", "[Shop].[Lines]"):
        (row,) = lease.query(
            f"""
            FROM {collection}
            SELECT COUNT(*) AS [Count]
            """
        )
        print(collection, row["Count"])
```

It prints:

```text
[Shop].[Orders] 4
[Shop].[Lines] 6
```

`connect` with several addresses chooses one server in the same way, by its `reads` and `staleness`, and the connection stays on it. Nothing that runs on a lease, on a connection or in a `transaction()` block is sent again.

## When another server takes over

The calls of a pool ride out such a change: one that meets it takes longer and then succeeds. The pool sends a statement again when the first sending certainly had no effect, on another server that fits, or on the same one after a short pause ([what is sent again](../server-groups.md#what-is-sent-again)). A [batch](transactions.md#batches) counts as one statement, unless one of its statements may save something by itself. `run_transaction` runs its function again for the same reasons. Both go on for the `select_timeout`, counted from the first attempt the change ended, and not for a number of attempts.

When that time is over, the call raises what its last attempt failed with. It raises a `NoServerError` with that failure as its `__cause__` when no server fits it by then.

Two transactions that collide are another matter. The `attempts` and the waits of a `RetryPolicy` count only the attempts that ended in a conflict or in a lack of resources ([when transactions collide](transactions.md#when-transactions-collide)). With `attempts=1` or `retry=None` the function runs once, also during a change.

When the answer to the `COMMIT` of `run_transaction` is lost, the pool asks the servers what became of the transaction. It returns as if the answer had arrived when it committed, and runs the function again when it did not.

What stays unknown is a `TransactionOutcomeUnknownError`: a statement whose answer was lost, or a `COMMIT` no server could tell about within the `settle_timeout`. Ask about it later by the transaction's id and how many seconds ago it began:

```python no-run
import os
import time

import mnemic

with mnemic.ConnectionPool(os.environ["MNEMIC_URL"]) as pool:
    began = time.time()
    try:
        pool.execute(
            """
            UPDATE [Shop].[Products]
            SET ([Stock]: [Stock] - 1)
            WHERE [Sku] = 'ELE-2001'
            """
        )
    except mnemic.TransactionOutcomeUnknownError as unknown:
        # Never too short: a second more than the clock says.
        age = time.time() - began + 1
        answer = pool.transaction_outcome(unknown.tx_id, age)
        print(answer.outcome, answer.reason)
```

The answer's `outcome` is `committed`, `not-committed`, `running` or `unknown`, whose `reason` then says why. An age that is too short can make the answer wrong, since the server may take a transaction it forgot for one it never saw. Measure it with a clock that goes on while the machine sleeps, which `time.monotonic()` does not do everywhere. Without an age, the answer is `unknown` for a transaction the server has no trace of.

The question changes nothing, so `transaction_outcome` asks again when its own answer is lost or the server is busy. After the `settle_timeout` it raises a `TransactionOutcomeUnknownError` with the id you asked about, whatever its last question met. It raises a `NoServerError` when it found no server to ask within the `select_timeout`.

A task that is cancelled, or a program that is interrupted, while `run_transaction` waits for its `COMMIT` gets a `TransactionOutcomeUnknownError` too, not the cancellation, since the transaction may have committed. So does a call that still asks what became of a transaction when the pool closes.

Cancel the task to give up an asyncio `run_transaction`. A blocking one is given up by the `CancelHandle` you give the statements of its function: once it is cancelled, the next statement is refused, and the function does not run again.

> [!IMPORTANT]
> Never repeat a write whose outcome is unknown without asking first. It may have committed, and would then take effect twice.

A subscription stays on its server and ends with it. Subscribe again, and read what may have changed in between ([subscriptions](subscriptions.md)).

## When no server fits

A call that finds no server within the `select_timeout` raises a `NoServerError`. Its `code` says why, and `retryable` whether waiting may help:

| `code` | When |
|---|---|
| `NO_WRITABLE_SERVER` | Servers answer, and none takes writes. |
| `NO_READABLE_SERVER` | Servers answer, and none fits `reads` and `staleness`. |
| `NO_SERVER_ANSWERED` | None of the servers answers. |
| `SERVERS_NOT_ONE_GROUP` | The addresses lead to two groups, or to servers without one. The call fails at once. |

```python
import os

import mnemic

with mnemic.ConnectionPool(os.environ["MNEMIC_URL"], select_timeout=5) as pool:
    try:
        pool.execute(
            """
            DELETE FROM [Shop].[Reviews]
            WHERE [Stars] = 0
            """
        )
        print("Deleted")
    except mnemic.NoServerError as failure:
        print(failure.code, failure.retryable)
        for server in failure.servers:
            print(server.address, server.state.value)
```

It prints:

```text
Deleted
```

While neither of two servers answers, the same program prints this:

```text generated
NO_SERVER_ANSWERED True
db1.example.com:5150 Down
db2.example.com:5151 Down
```

`waited` says how many seconds the call waited, and `servers` holds what the client knew of each server, as the pool's `servers` does at any time. That is its `id`, `address`, `state`, whether it `takes_writes`, how old its data may be, its `round_trip` and its last `failure`. The error's text names them all, and ends with `Nothing was sent.` when nothing of the call reached a server. When an attempt of the call failed before, that failure is the error's `__cause__`.

Three limits can end a call that waits:

- The `select_timeout`, with a `NoServerError`.
- The pool's `acquire_timeout` while all its connections to the server are leased, with a `PoolExhaustedError`. So it is when the `select_timeout` ends there first.
- The call's own `timeout`, with a `RequestTimeoutError`. `acquire(timeout)` ends with a `NoServerError`.

To hear of each change, give the pool `on_servers_changed`. The blocking pool runs one call of it at a time, on a thread of its own, and the asyncio pool on its loop. Both pass over a view a newer one replaced.

## See also

- [Several servers](../server-groups.md) — the rules every client follows
- [The pool](pooling.md) — leasing, sizing and closing
- [Transactions](transactions.md) — what `run_transaction` runs again
- [Errors](errors.md) — every exception the client raises
