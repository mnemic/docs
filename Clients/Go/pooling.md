# The pool

Keep connections to one database and lend one to each unit of work, so work done at once runs at once on the server.

These examples run on the sample database your [README](README.md#the-examples-collections) created.

## Run work on a pool

A `*mnemic.Pool` keeps connections to one database. `Query`, `Exec`, `RunTx`, `Batch` and `Subscribe` on the pool each lease a connection for one call, so work done at once runs at once on different connections:

```go title="main.go"
package main

import (
	"context"
	"errors"
	"fmt"
	"log"
	"os"
	"sync"

	mnemic "mnemic.io/go"
)

func main() {
	pool, err := mnemic.NewPool(os.Getenv("MNEMIC_URL"))
	if err != nil {
		log.Fatal(err)
	}
	defer pool.Close()

	ctx := context.Background()
	collections := []string{"[Shop].[Customers]", "[Shop].[Reviews]"}
	counts := make([][]int64, len(collections))
	errs := make([]error, len(collections))
	var wg sync.WaitGroup
	for i, collection := range collections {
		wg.Go(func() {
			query := "FROM " + collection + `
				SELECT COUNT(*) AS [Count]`
			counts[i], errs[i] = mnemic.QueryAs[int64](ctx, pool, query)
		})
	}
	wg.Wait()
	if err := errors.Join(errs...); err != nil {
		log.Fatal(err)
	}
	fmt.Println(counts, "on a pool of at most", pool.Stats().MaxConnections)
}
```

It prints:

```text
[[3] [3]] on a pool of at most 16
```

- A query's lease is held until its rows run out or are closed, and a subscription's until it ends ([subscriptions](subscriptions.md)).
- Every connection of a pool has the same server, database, user, TLS setup and [session parameters](#session-parameters), and two pools never share one. A pool of [several servers](several-servers.md) keeps connections to each.
- A pool is safe for concurrent use. It opens connections as leases need them, each open bounded by the TCP open, the TLS handshake and the `Connect` answer together ([timeouts](connecting.md#timeouts-and-the-heartbeat)).

## Leasing a connection

A session's state, such as a migration, `SET` and a transaction begun with `BEGIN TRANSACTION`, belongs to one connection. So statements that share it run on one lease. `Acquire` leases a connection to the caller alone, and `Release` gives it back:

```go title="main.go"
package main

import (
	"context"
	"fmt"
	"log"
	"os"

	mnemic "mnemic.io/go"
)

func main() {
	pool, err := mnemic.NewPool(os.Getenv("MNEMIC_URL"))
	if err != nil {
		log.Fatal(err)
	}
	defer pool.Close()

	ctx := context.Background()
	session, err := pool.Acquire(ctx)
	if err != nil {
		log.Fatal(err)
	}
	if _, err := session.Exec(ctx, "SET STATEMENT TIMEOUT '5s'"); err != nil {
		log.Fatal(err)
	}
	holds, err := session.HoldsSessionState()
	if err != nil {
		log.Fatal(err)
	}
	counts, err := mnemic.QueryAs[int64](ctx, session, `
		FROM [Shop].[Customers]
		SELECT COUNT(*) AS [Count]`)
	if err != nil {
		log.Fatal(err)
	}
	session.Release()

	names, err := mnemic.QueryAs[string](ctx, pool, `
		FROM [Shop].[Customers]
		ORDER BY [Id]
		SELECT [Name]`)
	if err != nil {
		log.Fatal(err)
	}
	fmt.Println(holds, counts, names)
}
```

It prints:

```text
true [3] [Ada Lindqvist Bruno Costa Chen Wei]
```

A returned connection whose session holds state, a transaction, a migration, settings or subscriptions, is reset first. The reset rolls back what was left open and clears what `SET` changed, so the next holder gets a session like a new one.

### Details

- A connection returned while a statement still awaits its answer is closed, so nothing one holder sent reaches the next. So is one whose reset fails or takes too long, at once and with nothing more sent on it.
- A connection whose session the server ended, that broke or that used up its request identifiers is never leased again.
- A lease runs what a connection runs: `Exec`, `Query`, `Begin`, `RunTx`, `Batch`, `Subscribe`, `Ping` and `Reset`. It reports its session: `SessionState`, `HoldsSessionState` (whether the session holds state the release resets), `Database`, `SchemaLevel` and `ServerVersion`.
- A lease hands out no connection, so nothing outlives it. Once released, it refuses each of these with `mnemic.ErrLeaseReleased` before anything is sent, since its connection may already be the next holder's.
- `Released` tells that the lease was released, and `Closed` that it can run nothing more, also once its connection ended.
- A statement another goroutine sends on the lease while `Release` runs either reached the connection first, and is this holder's, or is refused the same way. So is one sent on a transaction, a batch or a subscription the lease made. `Release` waits for no statement's answer.

A transaction begun on a lease ends when the lease is released, since the pool's reset rolls it back and the connection may already be the next holder's. Its `Exec`, `Query` and `Commit` return `mnemic.ErrLeaseReleased` before anything is sent. Its `Rollback` sends nothing and returns `mnemic.ErrTxDone`, so a deferred `Rollback` is safe. A lease's `RunTx` released while its function runs sends nothing more and runs the function no further time, returning the failure that decided the attempt. A lease's `Batch` refuses the statement or the `COMMIT` it would send next.

## Session parameters

A `PoolConfig`'s embedded `Config` holds the `SessionParameters` every connection of the pool starts its session with ([session parameters at connect](connecting.md#session-parameters-at-connect)). The reset of a returned connection returns each parameter to that value, whatever `SET` the last holder ran, so the next holder starts where every connection of the pool starts. A value one unit of work needs is set with `SET` on its lease. A session parameter is never a credential, so put no secret in one.

## Sizing and waiting

`mnemic.ParsePoolConfig(url)` reads a URL into a `*mnemic.PoolConfig`, whose embedded `Config` is how each connection connects ([connecting](connecting.md)). `NewPoolConfig` makes the pool from it:

| Field | Default | What it does |
|---|---|---|
| `MaxConnections` | 16 | The most connections the pool holds to one server, leased and idle together. |
| `AcquireTimeout` | 10 s | How long a lease waits for a connection when all are leased. A negative value fails at once. |
| `IdleTimeout` | 5 min | How long an idle connection is kept. A negative value keeps it. |
| `DisableHealthCheck` | false | Leases an idle connection without sending it a ping first. |
| `HealthCheckBypass` | 500 ms | How recently the server must have sent something for the ping to be skipped. A negative value always pings. |
| `HealthCheckTimeout` | 2 s | How long the ping's answer may take before the connection is replaced. |
| `ResetTimeout` | 5 s | How long a returned connection's reset may take before it is closed. |
| `EvictionInterval` | 1 min | How often idle connections past their time, and those the server ended, are closed. |
| `Name` | host:port/database | The pool's name in its metrics ([telemetry](telemetry.md)). |

Leases wait in the order they asked, and the context `Acquire` is given bounds the wait as well. One that waits longer than `AcquireTimeout` fails with a `*mnemic.PoolExhaustedError`, which names the `Address`, `Database` and `MaxConnections`. Nothing reached the server, so it reports connections your program holds, not a slow server:

```go title="main.go"
package main

import (
	"context"
	"errors"
	"fmt"
	"log"
	"os"
	"time"

	mnemic "mnemic.io/go"
)

func main() {
	cfg, err := mnemic.ParsePoolConfig(os.Getenv("MNEMIC_URL"))
	if err != nil {
		log.Fatal(err)
	}
	cfg.MaxConnections = 1
	cfg.AcquireTimeout = 100 * time.Millisecond
	pool, err := mnemic.NewPoolConfig(cfg)
	if err != nil {
		log.Fatal(err)
	}
	defer pool.Close()

	ctx := context.Background()
	held, err := pool.Acquire(ctx)
	if err != nil {
		log.Fatal(err)
	}
	defer held.Release()
	_, err = pool.Acquire(ctx)
	var exhausted *mnemic.PoolExhaustedError
	if errors.As(err, &exhausted) {
		fmt.Printf("%d connection, all leased\n", exhausted.MaxConnections)
	}
}
```

It prints:

```text
1 connection, all leased
```

## Closing

`Close()` refuses new leases, fails the leases still waiting with `mnemic.ErrPoolClosed`, and closes the idle connections and the pool's own subscriptions. It returns once every lease was given back and its connection closed. `Stats()` reports the pool at any moment: its `Idle` and `Leased` connections, those `Opening` and `Returning`, the `Pending` leases and `MaxConnections`.

## See also

- [Connection pools](../conventions.md#connection-pools) — the pool rules every client shares
- [Connecting](connecting.md) — how each connection connects
- [Several servers](several-servers.md) — **Enterprise.** A pool that finds the server that takes writes.
- [Transactions](transactions.md) — `RunTx` on a pool
