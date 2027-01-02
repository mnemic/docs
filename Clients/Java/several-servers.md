# Several servers

Available in: **Mnemic Enterprise**, license capability `cluster`.

Give one pool the addresses of several servers that hold the same data, and let it find the one that takes writes.

Only the servers need Mnemic Enterprise, which makes them a server group: one of them takes the writes, and the others hold the same data. When that server fails, another takes over by itself. The Java client works with a server group as it is, and needs no other package. The license is the servers' alone.

What every client does with several servers, and the parts of a URL that names them, are in [several servers](../server-groups.md). Reads on the servers that take no writes also need the license capability `follower-reads` ([where reads go](../server-groups.md#choose-where-reads-go)). This page is what is particular to Java and Kotlin. Its examples run on the sample database your [README](README.md#the-examples-collections) created, on the one server the quickstart started: a pool works with one server as it does with several, so the same program runs in both places.

## One pool for the application

A URL may name several servers, separated by commas:

```text
tcps://app:secret@db1.example.com,db2.example.com:5151/shop
```

Make one pool and keep it for the life of the application. Each call goes to a server that fits it:

```java title="src/main/java/Main.java"
import io.mnemic.client.ConnectionPool;
import io.mnemic.client.Mnemic;
import io.mnemic.client.Reads;
import io.mnemic.client.RequestOptions;
import io.mnemic.client.Row;
import io.mnemic.client.Rows;
import io.mnemic.client.Statement;
import java.time.Duration;
import java.util.Map;

public class Main {
    public static void main(String[] args) {
        try (ConnectionPool pool = Mnemic.pool(System.getenv("MNEMIC_URL"))) {
            // A write goes to the server that takes writes.
            pool.execute("""
                    UPDATE [Shop].[Products]
                    SET ([Stock]: @stock)
                    WHERE [Sku] = @sku
                    """, Map.of("stock", 45, "sku", "CMP-1102"));

            // This query may go to a server that only reads, and its data may be five seconds old.
            RequestOptions elsewhere = RequestOptions.builder()
                    .reads(Reads.PREFER_READ_ONLY)
                    .staleness(Duration.ofSeconds(5))
                    .build();
            Statement mice = Statement.of("""
                    FROM [Shop].[Products]
                    WHERE [Sku] = @sku
                    SELECT [Name], [Stock]
                    """, Map.of("sku", "CMP-1102"));
            try (Rows rows = pool.query(mice, elsewhere)) {
                for (Row row : rows) {
                    System.out.println(row.get("Name") + ": " + row.get("Stock") + " in stock");
                }
            }
        }
    }
}
```

It prints:

```text
Ergonomic mouse: 45 in stock
```

The query sees the write before it, though its data may be old: a pool reads its own writes unless `ownWrites` is `false`.

| Call | Where it runs |
|---|---|
| `query` | Where `reads` says, in its own options or the pool's. The server that takes writes by default. |
| `execute` | On the server that takes writes, unless its own options give `reads`. The pool's do not move it. |
| `runTransaction`, `batch`, `subscribe`, `acquire` | On the server that takes writes. |
| `acquireRead` | Where `reads` says, in its options or the pool's. Every statement on such a lease only reads. |

The server refuses a statement that writes when `reads` sent it elsewhere, so `query` with an `INSERT … RETURNING` needs `Reads.WRITABLE` in its options on a pool whose `reads` is another.

### Options

`PoolOptions` takes these beside [its others](pooling.md#sizing-and-waiting). Those the URL knows may stand there instead, and one given in both must be the same in both, or `Mnemic.pool` throws an `IllegalArgumentException`.

| Option | In the URL | Default | What it does |
|---|---|---|---|
| `addresses` | The hosts | The URL's | The servers to begin with, each `host` or `host:port`. Where the URL names one, it is among them. |
| `reads` | `reads` | `Reads.WRITABLE` | Where a query goes ([the values](../server-groups.md#choose-where-reads-go)). |
| `staleness` | `staleness` | None: data is current | How old the data of a read may be, at most 1 hour. |
| `direct` | `direct` | `false` | Stay on the one address given, whatever its group. |
| `group` | `group` | None | Refuse the servers of any other group than this `UUID`. |
| `selectTimeout` | – | 15 s | How long a call waits for a server that fits. |
| `ownWrites` | – | `true` | Whether a read whose data may be old still holds what this pool wrote. |
| `settleTimeout` | – | 30 s | How long `runTransaction` spends finding out what became of a `COMMIT` whose answer was lost. |
| `onServersChanged` | – | None | Called with the new `servers()` when they changed, on a virtual thread, one call at a time. |

`maxSize` holds for each server, and `statistics()` counts the connections to all of them. `acquireTimeout` and `selectTimeout` run together, so a full pool fails with a `PoolExhaustedException` when the first of them ends.

### Certificates

The URL's scheme, user and password hold for every server, also for one the pool was told of. So use `tcps`, and give a [fingerprint](connecting.md#a-servers-own-certificate) unless an authority issued the certificates. One is enough when the servers tell each other's. Otherwise the URL's `fingerprint` takes several, separated by commas, as does `TlsOptions.Builder.fingerprints`. The host of each address is the name its certificate must carry.

### Host names whose address changes

The JVM keeps the address it found for a host name for 30 seconds by default. A server that comes back under the same name with a new address, as a container often does, is found again only after that. Until then the client reaches the old address, where TLS refuses any server that is not yours.

To find it sooner, set the security property `networkaddress.cache.ttl` to fewer seconds before the program looks up its first host name. Call `java.security.Security.setProperty("networkaddress.cache.ttl", "5")` first in `main`, or set the property in the JDK's `conf/security/java.security`. It is no system property, so `-Dnetworkaddress.cache.ttl` has no effect.

## Read what another process wrote

A pool reads its own writes, but not those of another process, when a read's data may be old. Send that process's position along, as text, and give it as `after`:

```java title="src/main/java/Main.java"
import io.mnemic.client.ConnectionPool;
import io.mnemic.client.Mnemic;
import io.mnemic.client.Outcome;
import io.mnemic.client.PoolOptions;
import io.mnemic.client.Reads;
import io.mnemic.client.RequestOptions;
import io.mnemic.client.Rows;
import io.mnemic.client.Statement;
import java.time.Duration;

public class Main {
    public static void main(String[] args) {
        String url = System.getenv("MNEMIC_URL");
        PoolOptions nearest = PoolOptions.builder()
                .reads(Reads.NEAREST)
                .staleness(Duration.ofMinutes(1))
                .build();
        try (ConnectionPool writer = Mnemic.pool(url);
                ConnectionPool reader = Mnemic.pool(url, nearest)) {
            Outcome saved = writer.execute("""
                    UPDATE [Shop].[Products]
                    SET ([Stock]: 30)
                    WHERE [Sku] = 'CMP-1101'
                    """);

            RequestOptions.Builder after = RequestOptions.builder();
            saved.position().ifPresent(after::after);
            Statement keyboards = Statement.of("""
                    FROM [Shop].[Products]
                    WHERE [Sku] = 'CMP-1101'
                    SELECT [Stock]
                    """);
            try (Rows rows = reader.query(keyboards, after.build())) {
                System.out.println(rows.toList().getFirst().get("Stock") + " in stock");
            }
        }
    }
}
```

It prints:

```text
30 in stock
```

A server that belongs to no group tells no position, so `position()` is empty there and there is nothing to wait for. `pool.position()` is the highest position the pool has seen.

## When no server fits

A call waits up to `selectTimeout` for a server that fits and then fails with a `NoServerException`, whose `code()` is one of the [codes](../server-groups.md#errors) every client has:

```java title="src/main/java/Main.java"
import io.mnemic.client.ConnectionPool;
import io.mnemic.client.Mnemic;
import io.mnemic.client.NoServerException;
import io.mnemic.client.PoolOptions;
import io.mnemic.client.PoolServer;
import java.time.Duration;

public class Main {
    public static void main(String[] args) {
        PoolOptions options =
                PoolOptions.builder().selectTimeout(Duration.ofSeconds(5)).build();
        try (ConnectionPool pool = Mnemic.pool(System.getenv("MNEMIC_URL"), options)) {
            pool.execute("""
                    DELETE FROM [Shop].[Reviews]
                    WHERE [Stars] = 0
                    """);
            System.out.println("Deleted");
        } catch (NoServerException none) {
            System.out.println(none.code() + ", retryable: " + none.isRetryable());
            for (PoolServer server : none.servers()) {
                System.out.println(server.address() + " " + server.state());
            }
        }
    }
}
```

It prints:

```text
Deleted
```

While none of two servers answers, the same program prints this:

```text generated
NO_SERVER_ANSWERED, retryable: true
db1.example.com:5150 DOWN
db2.example.com:5151 DOWN
```

`pool.servers()` gives the servers as the pool knows them at any time: for each its `id()`, `address()`, `state()`, whether it `takesWrites()`, its `epoch()`, `staleness()`, `reason()` and `roundTrip()`, and its `lastFailure()`. `onServersChanged` gets the same list, and passes over a list a newer one replaced.

With one address and no group, a call opens the address itself and fails as `Mnemic.connect` does ([errors](errors.md)).

## When the outcome is unknown

The pool sends a statement again only when it knows that the first had no effect ([what is sent again](../server-groups.md#what-is-sent-again)). When the answer to a write is lost, the call fails with a `TransactionOutcomeUnknownException`, whose `transactionId()` names the transaction. `runTransaction` asks what became of its own by itself, for up to `settleTimeout`, and then returns the work's value, runs the work again or fails the same way.

While the servers change, a call goes on for up to `selectTimeout`, 15 seconds by default, however many attempts that takes. It then fails with what ended its last attempt, or with a `NoServerException` whose cause that is. After a conflict it makes [five attempts](transactions.md#when-transactions-collide), as with one server.

For any other, ask with `transactionOutcome`. It asks again while no answer comes, for up to `settleTimeout`, and then fails with a `TransactionOutcomeUnknownException` that names the same transaction. Its second argument is how long ago the transaction began. It must never be too short, since the server may then answer `NOT_COMMITTED` for one it has forgotten:

```java title="src/main/java/Main.java"
import io.mnemic.client.ConnectionPool;
import io.mnemic.client.Mnemic;
import io.mnemic.client.PoolTransactionOutcome;
import io.mnemic.client.TransactionOutcomeUnknownException;
import java.time.Duration;

public class Main {
    public static void main(String[] args) {
        try (ConnectionPool pool = Mnemic.pool(System.getenv("MNEMIC_URL"))) {
            long began = System.nanoTime();
            try {
                pool.execute("""
                        UPDATE [Shop].[Products]
                        SET ([Stock]: 12)
                        WHERE [Sku] = 'ELE-2001'
                        """);
                System.out.println("Saved");
            } catch (TransactionOutcomeUnknownException unknown) {
                Duration age = Duration.ofNanos(System.nanoTime() - began).plusSeconds(1);
                PoolTransactionOutcome outcome =
                        pool.transactionOutcome(unknown.transactionId(), age);
                System.out.println(
                        outcome.state() == PoolTransactionOutcome.State.COMMITTED
                                ? "Saved"
                                : "Not known to be saved: " + outcome.state());
            }
        }
    }
}
```

It prints:

```text
Saved
```

- `state()` is `COMMITTED`, `NOT_COMMITTED`, `RUNNING` or `UNKNOWN`. A server that belongs to no group refuses the question with [`FEATURE_NOT_SUPPORTED`](../../MqlReference/errors.md#feature_not_supported).
- `System.nanoTime` stands still on some systems while the machine sleeps. Where it may sleep between the two, take the longer of this time and the one by the wall clock, as `runTransaction` does.
- An interrupt while a `COMMIT` waits for its answer leaves the outcome unknown too, unless the server answers the cancellation in time. The thread's interrupt flag stays set, and the pool asks nothing more.

## What stays on one server

A lease, a subscription and a connection opened with `Mnemic.connect` stay on the server chosen when they began, and nothing that runs on them is sent again.

- **A lease** that outlives its server fails, and the next `acquire()` gets a connection to the server that took over.
- **A subscription** ends with its server's error, and the pool never subscribes again by itself: what changed in between would be lost without a word.
- **`Mnemic.connect`** takes a URL of several addresses too, and its `reads`. It opens one connection to a server that fits and does not follow the others. Each such call looks for the server anew, so an application that opens often uses a pool.

## Kotlin

The [coroutine functions](kotlin.md) of a pool choose servers and send work again as the calls above do. `awaitAcquireRead` and `awaitTransactionOutcome` are `acquireRead` and `transactionOutcome` as suspending functions. A coroutine cancelled while its `COMMIT` waits for its answer gets the `TransactionOutcomeUnknownException`, not the cancellation, since the work may be saved.

## See also

- [Several servers](../server-groups.md) — where reads go, what is sent again and every rule the pool follows.
- [Transactions](transactions.md) — functions that run again, and batches.
- [The pool](pooling.md) — the connections a pool keeps to each server.
- [Telemetry](telemetry.md) — the spans of a call, each attempt one of its own.
