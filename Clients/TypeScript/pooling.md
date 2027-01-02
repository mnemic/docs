# The pool

Run calls at once: a client made with `createClient` keeps a pool of connections to its database and lends one to each call.

These examples run on the sample database your [README](README.md#the-examples-collections) created.

## Run work on a pool

```ts
import { createClient } from '@mnemic/client';

await using shop = createClient(process.env['MNEMIC_URL'] ?? '', { pool: { maxConnections: 8 } });

const [customers, reviews] = await Promise.all([
  shop.query(`FROM [Shop].[Customers]
SELECT COUNT(*) AS [Count]`).all(),
  shop.query(`FROM [Shop].[Reviews]
SELECT COUNT(*) AS [Count]`).all(),
]);
const count = (rows: typeof customers): string => String(rows[0]?.['Count']);
console.log(`${count(customers)} customers, ${count(reviews)} reviews`);
console.log(`${shop.stats.leased} leased of at most ${shop.stats.maxConnections}`);
```

It prints:

```text
3 customers, 3 reviews
0 leased of at most 8
```

`query`, `execute`, `transaction` and `batch` on a client each lease a connection for their call and give it back when the answer ended. `subscribe` keeps its lease for as long as the subscription lives ([subscriptions](subscriptions.md)). So calls made at once run at once on different connections. Every connection of a client has the same database, user, TLS setup and [session parameters](#session-parameters), and two clients never share one. They go to one server, or to each of [several servers](several-servers.md) that hold the same data.

## Leasing a connection

A session's state, such as a migration, `SET` and a transaction begun with `BEGIN TRANSACTION`, belongs to one connection, so statements that share it run on one lease. `acquire` leases a connection to its holder alone until the lease is released, which `await using` does at the end of the block:

```ts
import { createClient } from '@mnemic/client';

await using shop = createClient(process.env['MNEMIC_URL'] ?? '');

{
  await using session = await shop.acquire();
  await session.execute("SET STATEMENT TIMEOUT '5s'");
  const count = `FROM [Shop].[Customers]
SELECT COUNT(*) AS [Count]`;
  console.log(await session.query(count).all());
}
```

It prints:

```text
[ { Count: 3n } ]
```

A returned connection whose session holds state, such as a transaction, a migration, settings or subscriptions, is reset first. The reset rolls back what was left open and clears what `SET` changed, so the next holder gets a session like a new one. A connection that cannot be reset, whose session the server ended, that broke, or that still runs a statement when it is returned is closed instead.

A lease runs what a connection runs: `query`, `execute`, `transaction`, `batch`, `subscribe`, `ping` and `reset`. It hands out no connection, so nothing outlives it. It reports its session:

- `sessionState`, the session-state byte, and `holdsSessionState`, whether the session holds state the client resets when the lease is released.
- `database`, `schemaLevel` and `serverVersion`.

A released lease refuses every call with a `TypeError` before anything is sent, including a read of its session, since its connection may already be the next holder's. `released` tells that it was released, and `closed` that it can run nothing more, which is also true once its connection ended. Releasing it again does nothing more:

```ts
import { createClient } from '@mnemic/client';

await using shop = createClient(process.env['MNEMIC_URL'] ?? '');

const lease = await shop.acquire();
await lease.release();
try {
  await lease.execute(`FROM [Shop].[Customers]
SELECT COUNT(*) AS [Count]`);
} catch (error) {
  console.log(error instanceof TypeError, (error as Error).message);
}
console.log(`released: ${String(lease.released)}, closed: ${String(lease.closed)}`);
```

It prints:

```text
true The lease was released; its connection belongs to the pool again.
released: true, closed: true
```

A transaction run on a lease ends with it. Released while its function runs, the transaction sends nothing more:

- Its statements and its `COMMIT` are refused the same way.
- No `ROLLBACK` is sent, since the pool's reset rolled the transaction back.
- The function does not run again, and `transaction` throws the failure that decided the attempt.

A batch run on a lease refuses the statement or the `COMMIT` it would send next in the same way.

## Session parameters

`createClient` takes the `sessionParameters` option `connect` takes, and every connection of its pool starts its session with them ([session parameters at connect](connecting.md#session-parameters-at-connect)). The reset of a returned connection returns each parameter to that value, whatever `SET` the last holder ran, so the next holder starts where every connection of the pool starts. A `SET` lasts as long as the lease it ran on. A session parameter is never a credential, so put no secret in one.

## Sizing and waiting

| Option | Default | What it does |
|---|---|---|
| `maxConnections` | 16 | The most connections the pool holds to a server, leased and idle together. |
| `acquireTimeout` | 10,000 | Milliseconds a lease waits for a connection when all are leased. 0 fails at once. |
| `idleTimeout` | 300,000 | Milliseconds an idle connection is kept. 0 never closes one for being idle. |
| `healthCheckOnAcquire` | `true` | Whether an idle connection is sent a ping before it is leased. |
| `healthCheckBypassWindow` | 500 | Milliseconds after the server last sent anything within which the ping is skipped. |
| `healthCheckTimeout` | 2,000 | Milliseconds the ping's answer may take before the connection is replaced. |
| `evictionInterval` | 60,000 | Milliseconds between passes that close idle and ended connections. |
| `resetTimeout` | 5,000 | Milliseconds a returned connection's reset may take before it is closed. |

Leases wait in the order they asked. One that waits longer than `acquireTimeout` fails with `MnemicPoolExhaustedError`, which names the server, the database and `maxConnections`. Nothing reached the server, so it reports connections the application holds, not a slow server:

```ts
import { createClient, MnemicPoolExhaustedError } from '@mnemic/client';

await using shop = createClient(process.env['MNEMIC_URL'] ?? '', {
  pool: { maxConnections: 1, acquireTimeout: 100 },
});

await using held = await shop.acquire();
try {
  await shop.acquire();
} catch (error) {
  if (!(error instanceof MnemicPoolExhaustedError)) {
    throw error;
  }
  console.log(`${error.maxConnections} connection, all leased`);
}
```

It prints:

```text
1 connection, all leased
```

A `signal` stops a lease's wait, and the opening of a connection for it, when it aborts: `acquire({ signal })` then rejects with the signal's reason. A client's `query`, `execute`, `transaction`, `batch` and `subscribe` do the same, whose own `signal` covers their lease too:

```ts
import { createClient } from '@mnemic/client';

await using shop = createClient(process.env['MNEMIC_URL'] ?? '', { pool: { maxConnections: 1 } });

await using held = await shop.acquire();
try {
  await shop.acquire({ signal: AbortSignal.timeout(100) });
} catch (error) {
  console.log((error as Error).name);
}
```

It prints:

```text
TimeoutError
```

## Closing

`close()` refuses leases still waiting, closes the idle connections and waits for every lease to be released, closing each connection as it returns. `await using` calls it at the end of the block. `stats` reports the pool's `size`, `idle`, `leased` and `pending` leases at any moment, with its `maxConnections`.

## See also

- [Connection pools](../conventions.md#connection-pools) — what every client's pool does.
- [Connecting](connecting.md) — the connection string a client's connections share.
- [Transactions](transactions.md) — the lease a transaction runs on.
