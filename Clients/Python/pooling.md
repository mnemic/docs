# The pool

Run many units of work at once on a `ConnectionPool`, which keeps connections to one database and lends one to each unit of work.

These examples run on the sample database your [README](README.md#the-examples-collections) created.

## Run work on a pool

`with pool.connection() as db:` leases a connection to the block alone and gives it back when the block ends, so work done at once runs at once on different connections:

```python
import os
from concurrent.futures import ThreadPoolExecutor

import mnemic

with mnemic.ConnectionPool(os.environ["MNEMIC_URL"], max_size=8) as pool:

    def count(collection: str) -> int:
        with pool.connection() as db:
            (row,) = db.query(
                f"""
                FROM {collection}
                SELECT COUNT(*) AS [Count]
                """
            )
            return int(row["Count"])

    with ThreadPoolExecutor(max_workers=2) as threads:
        print(list(threads.map(count, ["[Shop].[Customers]", "[Shop].[Reviews]"])))
```

It prints:

```text
[3, 3]
```

`query`, `execute`, `transaction`, `run_transaction`, `batch` and `subscribe` on the pool each lease a connection for one call. A query's lease is held until its rows run out or are closed, and a subscription's until it ends ([subscriptions](subscriptions.md)). Every connection of a pool has the same server, database, user, TLS setup and [session parameters](#session-parameters), and two pools never share one. A pool of [several servers](several-servers.md) keeps connections to each.

`AsyncConnectionPool` is the same for asyncio:

```python
import asyncio
import os

import mnemic


async def main() -> None:
    async with mnemic.AsyncConnectionPool(os.environ["MNEMIC_URL"]) as pool:

        async def count(collection: str) -> int:
            async with pool.connection() as db:
                rows = await db.query(
                    f"""
                    FROM {collection}
                    SELECT COUNT(*) AS [Count]
                    """
                )
                return sum([int(row["Count"]) async for row in rows])

        print(await asyncio.gather(count("[Shop].[Customers]"), count("[Shop].[Reviews]")))


asyncio.run(main())
```

It prints:

```text
[3, 3]
```

## Leasing a connection

A session's state, such as a migration, `SET` and a transaction begun with `BEGIN TRANSACTION`, belongs to one connection, so statements that share it run in one lease:

```python
import os

import mnemic

with mnemic.ConnectionPool(os.environ["MNEMIC_URL"]) as pool:
    with pool.connection() as session:
        session.execute("SET STATEMENT TIMEOUT '5s'")
        (row,) = session.query(
            """
            FROM [Shop].[Customers]
            SELECT COUNT(*) AS [Count]
            """
        )
        print(row["Count"], session.session_state.name)
    with pool.query(
        """
        FROM [Shop].[Customers]
        ORDER BY [Id]
        SELECT [Id]
        """
    ) as rows:
        print([row["Id"] for row in rows])
```

It prints:

```text
3 SETTINGS
[1, 2, 3]
```

A `Lease` runs statements as a connection does, with `query`, `execute`, `transaction`, `run_transaction`, `batch`, `subscribe`, `ping` and `reset`. It reports the session's `session_state`, `needs_reset`, `db_name`, `schema_level` and `server_version`, and hands out no connection, so nothing outlives it.

When a lease is given back, the pool makes the connection ready for the next holder:

- A connection whose session holds state, a transaction, a migration, settings or subscriptions, is reset first. The reset rolls back what was left open and clears what `SET` changed, so the next holder gets a session like a new one.
- A connection given back while a statement still awaits its answer is closed, so nothing one holder sent reaches the next.
- A connection that cannot be reset, whose session the server ended, that broke or that used up its request identifiers, is closed instead and never leased again.

`acquire()` leases a connection outside a `with` block, and the lease's `release()` gives it back, as the lease's own `with` block does at its end. Releasing it again does nothing more. A lease given back refuses every call with `InterfaceError` before anything is sent, since its connection may already be the next holder's:

```python
import os

import mnemic

with mnemic.ConnectionPool(os.environ["MNEMIC_URL"]) as pool:
    lease = pool.acquire()
    lease.execute("SET STATEMENT TIMEOUT '5s'")
    lease.release()
    try:
        lease.execute(
            """
            FROM [Shop].[Customers]
            SELECT COUNT(*) AS [Count]
            """
        )
    except mnemic.InterfaceError:
        print(f"Refused, released {lease.released}, closed {lease.closed}")
```

It prints:

```text
Refused, released True, closed True
```

- The refusal covers a statement, a batch, including an empty one, a transaction, a subscription, a ping, a reset and a read of the session.
- `released` tells that the lease was given back, and `closed` that it can run nothing more, also once its connection ended.
- A statement another thread sends on the lease, or on a transaction, a batch or a subscription it made, while it is given back, either reached the connection first and is this holder's, or is refused the same way. Giving the lease back waits for no statement's answer.
- A transaction a lease made ends when the lease is given back, since the pool's reset rolls it back. It begins nowhere, its `execute`, `query` and `commit()` raise `InterfaceError` before anything is sent, and leaving its block sends no `ROLLBACK`.
- A lease's `run_transaction` given back while its function runs sends nothing more and runs the function no further time, raising the failure that decided the attempt.
- A lease's `batch` given back while it runs refuses the statement or the `COMMIT` it would send next.
- A subscription made on a lease ends the same way, without an error ([subscriptions](subscriptions.md#subscriptions-on-a-pool)).

## Session parameters

`ConnectionPool` and `AsyncConnectionPool` take the `session_parameters` argument `connect` takes, and every connection of the pool starts its session with them ([session parameters at connect](connecting.md#session-parameters-at-connect)). The reset of a returned connection returns each parameter to that value, whatever `SET` the last holder ran, so the next holder starts where every connection of the pool starts. A value one unit of work needs is set with `SET` on its lease. A session parameter is never a credential, so put no secret in one.

## Sizing and waiting

| Option | Default | What it does |
|---|---|---|
| `max_size` | 16 | The most connections the pool holds to one server, leased and idle together. |
| `acquire_timeout` | 10 | Seconds a lease waits for a connection when all are leased. 0 fails at once. |
| `idle_timeout` | 300 | Seconds an idle connection is kept. 0 keeps it. |
| `health_check` | `True` | Whether an idle connection is sent a ping before it is leased. |
| `health_check_bypass` | 0.5 | Seconds after the server last sent anything within which the ping is skipped. |
| `health_check_timeout` | 2 | Seconds the ping's answer may take before the connection is replaced. |
| `reset_timeout` | 5 | Seconds a returned connection's reset may take before it is closed. |
| `eviction_interval` | 60 | Seconds between passes that close idle connections past their time and those the server ended. |

The pool keeps these as its `options`, a frozen `mnemic.PoolOptions` with a field of each name. It refuses a value out of range with `ValueError` when the pool is made: a `max_size` below 1, a negative `acquire_timeout`, `idle_timeout` or `health_check_bypass`, and a `health_check_timeout`, `reset_timeout` or `eviction_interval` that is not positive.

The pool also takes what `connect` takes for each connection it opens, `user`, `password`, `tls`, `connect_timeout`, `connect_answer_timeout`, `heartbeat_interval`, `cancel_grace`, `cancel_row_bytes`, `max_unread_notifications` and `trace_query_text`, and a `name` for its metrics ([telemetry](telemetry.md)). It opens connections as leases need them. Opening one for a lease is bounded by the connection's own bounds together, `connect_timeout`, the TLS handshake's and `connect_answer_timeout`, not by `acquire_timeout`.

Leases wait in the order they asked. One that waits longer than `acquire_timeout` raises `PoolExhaustedError`, which names the `host`, `port`, `db_name` and `max_size`, and the seconds it `waited`. Nothing reached the server, so it reports connections the application holds, not a slow server. `acquire(timeout)` and `connection(timeout)` wait up to `timeout` seconds instead, 0 failing at once:

```python
import os

import mnemic

with mnemic.ConnectionPool(os.environ["MNEMIC_URL"], max_size=1) as pool:
    print(pool.options.max_size, pool.options.acquire_timeout)
    with pool.connection():
        try:
            pool.acquire(timeout=0.1)
        except mnemic.PoolExhaustedError as error:
            print(f"{error.max_size} connection, all leased for {error.waited:.1f} seconds")
```

It prints:

```text
1 10.0
1 connection, all leased for 0.1 seconds
```

## Closing

`close()` refuses new leases and the leases still waiting, and closes the idle connections. It then waits up to its `timeout`, 5 seconds by default, for every lease to be returned, closing each connection as it returns and any still out when the time is up. `with` and `async with` call it at the end of the block. `size`, `idle_count`, `leased_count` and `waiting` report the pool at any moment.

## See also

- [Connection pools](../conventions.md#connection-pools) — the pool rules every client shares.
- [Connecting](connecting.md) — the options each connection opens with.
- [Several servers](several-servers.md) — **Enterprise.** A pool that finds the server that takes writes.
- [Transactions on a pool](transactions.md#transactions-on-a-pool) — how a retried transaction moves to a new connection.
