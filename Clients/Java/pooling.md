# The pool

Keep connections to one database in a `ConnectionPool`, which lends one to each unit of work.

These examples run on the sample database your [README](README.md#the-examples-collections) created.

## Run work on a pool

`Mnemic.pool` makes a pool from a URL. Work done at once on the pool runs at once on different connections:

```java title="src/main/java/Main.java"
import io.mnemic.client.ConnectionPool;
import io.mnemic.client.Mnemic;
import java.util.List;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.Future;

public class Main {
    public static void main(String[] args) throws Exception {
        try (ConnectionPool pool = Mnemic.pool(System.getenv("MNEMIC_URL"));
                ExecutorService threads = Executors.newVirtualThreadPerTaskExecutor()) {
            List<Future<Object>> counts = List.of(
                    threads.submit(() -> count(pool, "[Shop].[Products]")),
                    threads.submit(() -> count(pool, "[Shop].[Customers]")));
            System.out.println(
                    counts.get(0).get() + " products, " + counts.get(1).get() + " customers");
        }
    }

    static Object count(ConnectionPool pool, String collection) {
        return pool.execute("FROM " + collection + " SELECT COUNT(*) AS [Count]")
                .rows()
                .getFirst()
                .get("Count");
    }
}
```

It prints:

```text
5 products, 3 customers
```

`query`, `execute`, `runTransaction`, `batch` and `subscribe` on the pool each lease a connection for one call. A query's lease is held until its rows run out or are closed, and a subscription's until it ends ([subscriptions](subscriptions.md)). A batch of no statements sends nothing and so leases none ([batches](transactions.md#batches)).

Every connection of a pool has the URL's database, user and TLS setup, and the `ConnectionOptions` that `PoolOptions.connection` gives. Two pools never share one. A pool is safe to share between threads, and opens connections as leases need them. They go to one server, or to each of [several servers](several-servers.md) that hold the same data.

## Leasing a connection

A session's state, such as a migration, `SET` and a transaction begun with `BEGIN TRANSACTION`, belongs to one connection, so statements that share it run on one lease. `acquire()` leases a connection to the caller alone, a `Connection` like any other, and closing it gives it back:

```java title="src/main/java/Main.java"
import io.mnemic.client.Connection;
import io.mnemic.client.ConnectionPool;
import io.mnemic.client.Mnemic;

public class Main {
    public static void main(String[] args) {
        try (ConnectionPool pool = Mnemic.pool(System.getenv("MNEMIC_URL"))) {
            try (Connection lease = pool.acquire()) {
                lease.execute("SET STATEMENT TIMEOUT '30s'");
                System.out.println("settings held: " + lease.sessionState().holdsSettings());
            }
            try (Connection lease = pool.acquire()) {
                boolean clean = lease.sessionState().isEmpty();
                System.out.println("the next lease starts clean: " + clean);
            }
        }
    }
}
```

It prints:

```text
settings held: true
the next lease starts clean: true
```

The pool keeps these promises to every lease ([connection pools](../conventions.md#connection-pools)):

- A connection whose session changed state, by a transaction, a migration, a `SET` or a subscription, is reset before another lease gets it. One whose reset fails or does not answer within the reset timeout, 5 seconds by default, is closed instead.
- A connection given back while a statement on it still awaits its answer is closed, so nothing one lease sent reaches the next.
- A connection that read nothing from its server for longer than the health-check bypass, 500 milliseconds, is probed with a ping before it is leased. It is replaced when no answer comes within the health-check timeout, 2 seconds.
- A connection that failed, or that the server ended, is never leased again.

### Details

- A lease is a `Connection` that hands out no connection of its own, so nothing outlives it. It runs statements, transactions, batches and subscriptions, pings and resets.
- It reports its session's `sessionState()` and `holdsSessionState()`, whether the session holds state the pool resets when the lease comes back, and its `database()`, `schemaLevel()` and `serverVersion()`.
- A lease used after it was given back is refused with an `IllegalStateException`, including a read of its session, since its connection may already be the next holder's. Its `isOpen()` is `false`.
- A statement another thread sends on the lease, or on a transaction, a batch or a subscription it made, while it is given back either reached the connection first, and is this holder's, or is refused the same way. Giving it back waits for no statement's answer.
- A transaction begun on a lease ends when the lease is given back, since the pool's reset rolls it back. Its `execute`, `query` and `commit()` then throw the same `IllegalStateException` before anything is sent, `isOpen()` is `false`, and `rollback()` and `close()` send nothing.
- A lease's `runTransaction` given back while its work runs sends nothing more and runs the work no further time, throwing the failure that decided the attempt. A lease's `batch` refuses the statement or the `COMMIT` it would send next.

## Session parameters

The `ConnectionOptions` that `PoolOptions.connection` gives hold the session parameters every connection of the pool starts its session with ([session parameters at connect](connecting.md#session-parameters-at-connect)). The reset of a returned connection returns each parameter to that value, whatever `SET` the last holder ran, so the next holder starts where every connection of the pool starts. A value one unit of work needs is set with `SET` on its lease. A session parameter is never a credential, so put no secret in one.

## Sizing and waiting

An `acquire` that opens a new connection takes as long as opening one does, at most the connect, handshake and Connect answer timeouts of its connection options together ([timeouts](connecting.md#timeouts-and-the-heartbeat)). An `acquire` beyond the pool's size waits for a lease to come back, in the order the acquires arrived. When it waits longer than the acquire timeout, it fails with a `PoolExhaustedException` naming the server and the size. `PoolOptions` changes each bound:

| Option | Default | What it bounds |
|---|---|---|
| `maxSize` | 16 | The connections the pool holds to a server. |
| `acquireTimeout` | 10 s | How long an `acquire` waits for a lease to come back. Zero fails at once when every connection is leased. |
| `idleTimeout` | 5 min | How long an idle connection stays open. Zero keeps idle connections. |
| `evictionInterval` | 1 min | How often the pool closes the idle connections past their timeout, and idle connections the server ended. |
| `resetTimeout` | 5 s | How long a returned connection's reset may take. |
| `healthCheckBypass` | 500 ms | How long a connection may read nothing before it is probed for a lease. Zero probes every idle connection before it is leased again. |
| `healthCheckTimeout` | 2 s | How long the probe's ping may take. |
| `closeTimeout` | 30 s | How long `close()` waits for leases still out. |

```java title="src/main/java/Main.java"
import io.mnemic.client.Connection;
import io.mnemic.client.ConnectionPool;
import io.mnemic.client.Mnemic;
import io.mnemic.client.PoolExhaustedException;
import io.mnemic.client.PoolOptions;
import java.time.Duration;

public class Main {
    public static void main(String[] args) {
        PoolOptions options = PoolOptions.builder()
                .maxSize(1)
                .acquireTimeout(Duration.ofMillis(200))
                .idleTimeout(Duration.ofMinutes(1))
                .evictionInterval(Duration.ofSeconds(15))
                .resetTimeout(Duration.ofSeconds(2))
                .healthCheckBypass(Duration.ofSeconds(1))
                .healthCheckTimeout(Duration.ofSeconds(1))
                .closeTimeout(Duration.ofSeconds(10))
                .name("shop-web")
                .build();
        try (ConnectionPool pool = Mnemic.pool(System.getenv("MNEMIC_URL"), options);
                Connection held = pool.acquire()) {
            try (Connection second = pool.acquire()) {
                System.out.println("unexpected " + second);
            } catch (PoolExhaustedException exhausted) {
                System.out.println("exhausted: " + exhausted.maxSize() + " connection, held: "
                        + held.isOpen());
            }
        }
    }
}
```

It prints:

```text
exhausted: 1 connection, held: true
```

`statistics()` counts the idle and used connections and the acquires waiting. `name` is the pool's name in [telemetry](telemetry.md), `host:port/database` by default.

## Closing

`close()` refuses new acquires, waits for the leases still out for at most the close timeout, and closes every connection, including the leases that did not come back in time. `close(timeout)` waits as long as it says.

## See also

- [Connection pools](../conventions.md#connection-pools)
- [Several servers](several-servers.md) — **Enterprise.** A pool that finds the server that takes writes.
- [Connecting](connecting.md)
- [Transactions](transactions.md)
- [Telemetry](telemetry.md)
