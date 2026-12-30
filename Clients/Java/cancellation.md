# Cancellation

Stop a statement with a timeout in its `RequestOptions`, a `CancelHandle` another thread cancels, or an interrupt of the thread that waits for it.

These examples run on the sample database your [README](README.md#the-examples-collections) created.

## Give a statement a timeout

The timeout bounds the whole answer, including a query's rows. When it passes, the client cancels the statement on the server, and the connection carries on with the next statement:

```java title="src/main/java/Main.java"
import io.mnemic.client.CancelledException;
import io.mnemic.client.Connection;
import io.mnemic.client.Mnemic;
import io.mnemic.client.RequestOptions;
import io.mnemic.client.RequestTimeoutException;
import io.mnemic.client.Statement;
import java.time.Duration;

public class Main {
    public static void main(String[] args) {
        try (Connection shop = Mnemic.connect(System.getenv("MNEMIC_URL"))) {
            Statement slow = Statement.of("""
                    FROM SERIES 0 TO 2000000000 [s]
                    WHERE [Value] < 0
                    SELECT COUNT(*) AS [Count]""");
            RequestOptions briefly =
                    RequestOptions.builder().timeout(Duration.ofMillis(200)).build();
            try {
                shop.execute(slow, briefly);
            } catch (RequestTimeoutException timedOut) {
                System.out.println("timed out: " + (timedOut instanceof CancelledException));
            }
            shop.ping();
            System.out.println("the connection goes on");
        }
    }
}
```

It prints:

```text
timed out: true
the connection goes on
```

A cancelled statement throws a `CancelledException`, and a timed-out one its subclass `RequestTimeoutException`. One withdrawn before it was written was never sent, and so had no effect.

## Cancel on demand

A `CancelHandle` cancels on demand, from any thread, every request it is given and every request given it later:

```java title="src/main/java/Main.java"
import io.mnemic.client.CancelHandle;
import io.mnemic.client.CancelledException;
import io.mnemic.client.Connection;
import io.mnemic.client.Mnemic;
import io.mnemic.client.RequestOptions;
import io.mnemic.client.Statement;
import java.util.concurrent.Executors;
import java.util.concurrent.ScheduledExecutorService;
import java.util.concurrent.TimeUnit;

public class Main {
    public static void main(String[] args) {
        CancelHandle stop = new CancelHandle();
        Statement slow = Statement.of("""
                FROM SERIES 0 TO 2000000000 [s]
                WHERE [Value] < 0
                SELECT COUNT(*) AS [Count]""");
        try (Connection shop = Mnemic.connect(System.getenv("MNEMIC_URL"));
                ScheduledExecutorService timer = Executors.newSingleThreadScheduledExecutor()) {
            timer.schedule(stop::cancel, 200, TimeUnit.MILLISECONDS);
            shop.execute(slow, RequestOptions.builder().cancelHandle(stop).build());
        } catch (CancelledException cancelled) {
            System.out.println("cancelled: " + stop.isCancelled());
        }
    }
}
```

It prints:

```text
cancelled: true
```

A statement given a handle already cancelled is never sent.

## Interrupts

An interrupt is Java's own cancellation, the one an executor's `shutdownNow` and structured concurrency send. An interrupt of a thread that waits for a statement cancels the statement as a handle does, and the thread's interrupt status stays set:

```java title="src/main/java/Main.java"
import io.mnemic.client.CancelledException;
import io.mnemic.client.Connection;
import io.mnemic.client.Mnemic;

public class Main {
    public static void main(String[] args) throws Exception {
        String slow = """
                FROM SERIES 0 TO 2000000000 [s]
                WHERE [Value] < 0
                SELECT COUNT(*) AS [Count]""";
        try (Connection shop = Mnemic.connect(System.getenv("MNEMIC_URL"))) {
            Thread worker = Thread.ofVirtual().start(() -> {
                try {
                    shop.execute(slow);
                } catch (CancelledException cancelled) {
                    System.out.println("interrupted: " + Thread.currentThread().isInterrupted());
                }
            });
            Thread.sleep(200);
            worker.interrupt();
            worker.join();
            shop.ping();
            System.out.println("the connection goes on");
        }
    }
}
```

It prints:

```text
interrupted: true
the connection goes on
```

An interrupt also ends a wait for a pool's connection, for a transaction's next attempt or for a notification with a `CancelledException`, and closes a connection still being opened. A thread interrupted before it sends a statement sends nothing.

What the client owes the server to keep a connection usable runs even on an interrupted thread: the `ROLLBACK` of a transaction that failed, the reset of a pool's connection given back and the `UNSUBSCRIBE` of a subscription closed. So an interrupt never costs the connection. An interrupt that arrives while one of them runs, as another thread's can, waits for its end too, and stays set afterwards.

## A write that completed is not cancelled

A cancel can reach the server after a statement ran to completion. The server then answers with the statement's outcome, and the client reports that outcome rather than the cancellation. A write that committed returns its `Outcome`, and a `RETURNING`'s rows arrive as rows, so a committed write is never reported cancelled ([cancellation](../../Protocol/requests.md#cancellation)). A query's rows stop with the cancellation, and the rows read before it are not a result.

A cancelled statement whose answer does not arrive within the connection's cancellation grace, 5 seconds by default, closes the connection, since nothing then tells what the statement did. The statement fails with a `ConnectionException` whose outcome is `UNKNOWN`. Until that answer, the connection holds the rows the statement sent that you have not read, at most 1 MiB of them counted over their frames' bodies, which `ConnectionOptions.cancelledRowLimit` changes. Rows past it close the connection the same way.

Every call waits for its answer on the calling thread, so you stop waiting only by cancelling, by a timeout, a handle or an interrupt, and never leave an answer half read. Give a write whose outcome matters a timeout of its own: a cancelled write that completed reports its outcome, and one whose answer does not come within the grace reports an unknown one.

## Rows, transactions and batches

- Closing rows before they end cancels the rest of their query.
- Their `cancel()` cancels the statement from any thread. The thread that reads the rows then sees them end with a `CancelledException`, unless the statement had run to completion, whose rows are its outcome and are still read.
- A transaction's statements each take their own options, and `runTransaction` stops when its thread is interrupted.
- A batch given a timeout or a handle in its `BatchOptions`, or whose thread is interrupted, cancels the statements running, rolls the transaction back and throws the cancellation. When a `COMMIT` among your own statements had succeeded, its work is saved, and the batch throws a [`BatchException`](transactions.md#batches) whose `failure()` is the cancellation. A batch whose last `COMMIT`, the client's, still succeeded returns its outcomes, and one with a `COMMIT` that got no answer throws [that failure](transactions.md#unknown-commit-outcomes).

## Statement timeouts

A request's timeout is your own. The server enforces one as well: `SET STATEMENT TIMEOUT` on a session, or `OPTION (TIMEOUT …)` on a statement, ends a statement that runs too long with an error of class `Cancellation`. That is a `ServerException` whose `errorClass()` is `ErrorClass.CANCELLATION` ([statement timeouts](../../MqlReference/cancellation.md)).

## See also

- [Timeouts and cancellation](../../MqlReference/cancellation.md)
- [Cancellation](../conventions.md#cancellation)
- [Errors](errors.md)
- [Queries](queries.md#streaming-rows)
