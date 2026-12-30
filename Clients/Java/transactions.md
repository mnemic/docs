# Transactions

Run several statements as one transaction with `runTransaction`, which commits them together and runs them again when another transaction wrote first.

These examples run on the sample database your [README](README.md#the-examples-collections) created.

## Run a transaction

`runTransaction` runs a function's statements as one transaction. It commits when the function returns, rolls back when it throws, and runs the function again when the transaction collides with another. This one places an order and its line, which commit together or not at all:

```java title="src/main/java/Main.java"
import io.mnemic.client.Connection;
import io.mnemic.client.Mnemic;
import java.math.BigDecimal;
import java.util.Map;
import java.util.UUID;

public class Main {
    public static void main(String[] args) {
        try (Connection shop = Mnemic.connect(System.getenv("MNEMIC_URL"))) {
            UUID order = UUID.randomUUID();
            shop.runTransaction(transaction -> {
                transaction.execute(
                        "INSERT INTO [Shop].[Orders] ([Id]: @id, [CustomerId]: @customer)",
                        Map.of("id", order, "customer", 3));
                return transaction.execute("""
                        INSERT INTO [Shop].[Lines]
                          ([OrderId]: @order, [Sku]: @sku, [Quantity]: 1, [UnitPrice]: @price)""",
                        Map.of("order", order, "sku", "CMP-1102", "price", new BigDecimal("690")));
            });
            String count = """
                    FROM [Shop].[Lines]
                    WHERE [OrderId] = @order
                    SELECT COUNT(*) AS [Count]""";
            Object lines = shop.execute(count, Map.of("order", order))
                    .rows()
                    .getFirst()
                    .get("Count");
            System.out.println("placed " + order + " with " + lines + " line");
            // Delete the order and its line, so the sample stays as the README made it.
            shop.execute("""
                    DELETE FROM [Shop].[Lines]
                    WHERE [OrderId] = @order""",
                    Map.of("order", order));
            shop.execute("""
                    DELETE FROM [Shop].[Orders]
                    WHERE [Id] = @order""",
                    Map.of("order", order));
        }
    }
}
```

It prints:

```text
placed <uuid> with 1 line
```

The client sends `BEGIN TRANSACTION` and calls the function with the `Transaction` once the server answered it. It sends `COMMIT` once the function returned, and `runTransaction` returns what the function returned. When the function throws, the client sends `ROLLBACK`, and `runTransaction` throws that exception, with nothing the function wrote committed.

A statement that failed inside the transaction rolls it back too, even when the function caught its exception, since the server's transaction can then only roll back ([pipelining and transactions](../../Protocol/requests.md#pipelining-and-transactions)). Its failure is then what `runTransaction` throws, or it is suppressed in what the function threw when the function threw another exception.

A transaction reads at `SNAPSHOT`, the default: every read sees one snapshot pinned at `BEGIN`, plus the transaction's own writes ([what a server transaction gets](../../MqlReference/transactions.md#what-a-server-transaction-gets)). A reader that falls too far behind fails with [`SNAPSHOT_TOO_OLD`](../../MqlReference/errors.md#snapshot_too_old), a `Conflict` that `runTransaction` runs again.

## When transactions collide

Two transactions that write the same data at once cannot both commit: the second is refused with an error of class `Conflict`, such as [`TX_CONFLICT_FWW`](../../MqlReference/errors.md#tx_conflict_fww). `runTransaction` then runs the whole function again after a short random wait. One failure decides each attempt, as in every Mnemic client ([retrying transactions](../conventions.md#retrying-transactions)):

| The failure that decides | What `runTransaction` does |
|---|---|
| A `ServerException` of class `Conflict`, `Transient` or `ResourcePressure` | Runs the function again, up to five attempts in all, then throws the last failure. |
| Any other `ServerException`, or an exception the function throws | Rolls back and throws it at once. |
| A `ConnectionException` before the `COMMIT` was written | Throws it on a connection. On a pool, runs the function again on a new lease. |
| A `ConnectionException` after the `COMMIT` was written | Throws it and never runs the function again, since the transaction may have committed. |
| A `ROLLBACK` the server answers with an error, or [`ROLLBACK_CLEANUP_FAILED`](../../MqlReference/health.md) | Closes the connection, whose end rolls the transaction back, and throws the failure with the rollback's suppressed in it. |

The function's work outside the database runs again with it, so write it to be repeatable. What it writes over another connection, such as a batch run on the pool, is no part of the transaction: it stays saved, and is written again. `RetryPolicy` and `TransactionOptions` change the attempts and the isolation:

```java title="src/main/java/Main.java"
import io.mnemic.client.Connection;
import io.mnemic.client.Mnemic;
import io.mnemic.client.RetryPolicy;
import io.mnemic.client.TransactionOptions;
import java.time.Duration;

public class Main {
    public static void main(String[] args) {
        RetryPolicy three = new RetryPolicy(
                3,
                Duration.ofMillis(50),
                Duration.ofMillis(500),
                RetryPolicy.DEFAULT.errorClasses());
        TransactionOptions options = TransactionOptions.defaults()
                .isolation(TransactionOptions.Isolation.SERIALIZABLE)
                .retry(three);
        try (Connection shop = Mnemic.connect(System.getenv("MNEMIC_URL"))) {
            long customers = shop.runTransaction(options, transaction -> {
                String count = """
                        FROM [Shop].[Customers]
                        SELECT COUNT(*) AS [Count]""";
                Object counted = transaction.execute(count)
                        .rows()
                        .getFirst()
                        .get("Count");
                return ((Number) counted).longValue();
            });
            System.out.println(customers + " customers, read in at most " + three.attempts()
                    + " attempts");
        }
    }
}
```

It prints:

```text
3 customers, read in at most 3 attempts
```

### Details

- `SERIALIZABLE` can also fail its `COMMIT` with a `Conflict` that a retry cures ([isolation levels](../../MqlReference/transactions.md#isolation-levels)).
- A `RetryPolicy` counts the first run among its attempts, so `RetryPolicy.attempts(1)` and `RetryPolicy.NONE` run the function once.
- It waits a random time below a ceiling that starts at its initial delay, 20 milliseconds by default, and doubles after each attempt up to its maximum, 1 second.
- An interrupt of the waiting thread ends the wait with a `CancelledException` ([cancellation](cancellation.md)).
- An attempt after an error of a retryable class runs on the same connection, its session going on as it was.
- The function may end the transaction itself, with a `COMMIT` or `ROLLBACK` statement. `runTransaction` then sends no `COMMIT` of its own and never runs the function again, whatever fails after it, and returns or throws what the function did. The `Transaction` a function gets refuses `commit()` and `rollback()` with an `IllegalStateException`.

### Which statement decides

A statement that fails makes the transaction abort-only. So the first statement of the function that failed decides the attempt, even when the function caught its failure, and not what the function threw after it. That is a statement the server refused, or one under which the connection ended, before its answer or while the function read its rows. Where no statement failed, the failure that ended the attempt decides: its `BEGIN TRANSACTION`'s, the function's own or its `COMMIT`'s.

A statement the client refused before sending it aborts nothing, and why the client refused it says what it is:

- One refused for what it holds, such as a value outside its type's range, or one cancelled before it was written, is the function's own failure when the function throws it, and nothing when the function catches it.
- One refused because the connection had already ended reports that end: a `ConnectionException`, including after you closed the connection, or the `SessionTerminatedException` the client throws for every request once the server ended the session. It decides as the connection's end when the function throws it, and is nothing when the function catches it.

A `COMMIT` that was written and never answered, because the connection ended before its answer arrived, has an unknown outcome, since it may have committed. The function never runs again for it. A pool of [several servers](several-servers.md#when-the-outcome-is-unknown) asks first what became of it.

### Rollbacks

The client sends the `ROLLBACK` that ends a failed attempt only while the session holds the transaction, as the last answer reports it ([session state](../../Protocol/requests.md#session-state)). A refused `COMMIT` already ended the transaction, and a connection that ended before the `ROLLBACK` was written rolled it back, so neither is followed by one.

A `ROLLBACK` the server answers with an error stops the retries, whatever failure decided, since the session may still hold the transaction. One whose answer never came, because the connection or the session ended, stops nothing: that end rolled the transaction back. The function then goes on as the failure that decides says, and nothing is said of the `ROLLBACK`. After `ROLLBACK_CLEANUP_FAILED` the database refuses ordinary statements until it is reopened ([health](../../MqlReference/health.md)).

### On a pool

On a pool, `runTransaction` runs on a leased connection, which it keeps for every attempt while it lives. It runs the function again on a new lease, within the same attempts, in two cases:

- the failure that decides is the end of that connection before the transaction's `COMMIT` was written, including a `SessionTerminatedException` that failed a statement or the `COMMIT`, since a session that ends rolls its transaction back;
- an error of a retryable class decides and the connection ended after it.

On a connection, which has no other to run the function on, that failure is thrown instead. Every statement other threads send on the connection meanwhile belongs to the transaction.

A pool of [several servers](several-servers.md) counts only the attempts that ended in a `Conflict` or a `ResourcePressure`, with the waits of the `RetryPolicy` between them. After a `Transient` error, or when the server went away or stopped taking writes, it runs the function again without a count, for up to `selectTimeout` from the first such end on. A `RetryPolicy` of one attempt runs the function once there too, whatever ended it.

## A transaction step by step

`begin()` begins a transaction and returns it once the server answered, and `commit()` and `rollback()` end it, without running anything again. A `Transaction` is `AutoCloseable`, and closing one still open rolls it back, so a `try` block commits only what it commits explicitly:

```java title="src/main/java/Main.java"
import io.mnemic.client.Connection;
import io.mnemic.client.Mnemic;
import io.mnemic.client.Transaction;
import java.util.Map;

public class Main {
    public static void main(String[] args) {
        try (Connection shop = Mnemic.connect(System.getenv("MNEMIC_URL"))) {
            String restock = """
                    UPDATE [Shop].[Products]
                    SET ([Stock]: @stock)
                    WHERE [Sku] = 'ELE-2001'""";
            try (Transaction transaction = shop.begin()) {
                transaction.execute(restock, Map.of("stock", 12));
                transaction.commit();
                System.out.println(
                        "committed " + transaction.id() + ", open: " + transaction.isOpen());
            }
            try (Transaction abandoned = shop.begin()) {
                abandoned.execute(restock, Map.of("stock", 0));
            }
            System.out.println(shop.execute("""
                    FROM [Shop].[Products]
                    WHERE [Sku] = 'ELE-2001'""")
                    .rows()
                    .getFirst()
                    .get("Stock"));
        }
    }
}
```

It prints:

```text
committed <uuid>, open: false
12
```

- The transaction's statements are sent only behind its successful `BEGIN`.
- `commit()` sends `COMMIT` only once every one of them succeeded. After a failed statement it rolls back instead and throws that failure, which `failure()` also holds.
- When the `ROLLBACK` it writes then, or after a `COMMIT` that failed, fails too, it closes the connection and throws the failure with the rollback's suppressed in it, as `runTransaction` does.
- `rollback()` of a transaction that ended does nothing. A `ROLLBACK` the server fails throws its failure and closes the connection, whose end rolls the transaction back.
- End it with `commit()` or `rollback()`, never with a `COMMIT` or `ROLLBACK` sent as text. On a connection that other callers share, another transaction may have begun since, and the handle could then end that one. Give each caller a lease of its own ([the pool](pooling.md#leasing-a-connection)).
- A transaction begun on a lease ends when the lease is given back ([the pool](pooling.md#leasing-a-connection)).
- `id()` is the transaction's identifier, which another connection joins it by ([distributed transactions](#distributed-transactions)).

## Batches

`batch` runs a list of statements as one transaction in about three round trips: `BEGIN TRANSACTION` and its answer, then every statement sent at once, then `COMMIT` once every one of them succeeded. It returns their outcomes in order:

```java title="src/main/java/Main.java"
import io.mnemic.client.BatchException;
import io.mnemic.client.Connection;
import io.mnemic.client.Mnemic;
import io.mnemic.client.Outcome;
import io.mnemic.client.Statement;
import java.util.List;
import java.util.Map;
import java.util.UUID;

public class Main {
    public static void main(String[] args) {
        try (Connection shop = Mnemic.connect(System.getenv("MNEMIC_URL"))) {
            UUID order = UUID.randomUUID();
            List<Outcome> outcomes = shop.batch(List.of(
                    Statement.of(
                            "INSERT INTO [Shop].[Orders] ([Id]: @id, [CustomerId]: 3)",
                            Map.of("id", order)),
                    Statement.of("""
                            INSERT INTO [Shop].[Lines]
                              ([OrderId]: @order, [Sku]: 'HOM-3002',
                               [Quantity]: 2, [UnitPrice]: 290)""",
                            Map.of("order", order))));
            System.out.println(outcomes.get(0).affectedCount() + " order, "
                    + outcomes.get(1).affectedCount() + " line");
            String clear = """
                    UPDATE [Shop].[Products]
                    SET ([Stock]: 0)
                    WHERE [Sku] = 'CMP-1101'""";
            try {
                shop.batch(List.of(
                        Statement.of(clear),
                        Statement.of("""
                                INSERT INTO [Shop].[Products]
                                  ([Sku]: 'ELE-2001', [Name]: 'Again', [Price]: 1,
                                   [Stock]: 1)""")));
            } catch (BatchException failed) {
                System.out.println("statement " + failed.index() + " failed with "
                        + failed.failure().getClass().getSimpleName() + ", "
                        + failed.outcomes().size() + " outcome before it, nothing committed");
            }
            // Delete the order and its line, so the sample stays as the README made it.
            shop.execute("""
                    DELETE FROM [Shop].[Lines]
                    WHERE [OrderId] = @order""",
                    Map.of("order", order));
            shop.execute("""
                    DELETE FROM [Shop].[Orders]
                    WHERE [Id] = @order""",
                    Map.of("order", order));
        }
    }
}
```

It prints:

```text
1 order, 1 line
statement 1 failed with ServerException, 1 outcome before it, nothing committed
```

At the first failure the statements not sent yet are withdrawn, those sent are cancelled and their answers read, and the transaction is rolled back. So nothing of the batch commits but what a statement [commits by itself](../server-groups.md#what-is-sent-again), such as a `COMMIT` or a `GRANT` in the batch.

A `COMMIT`, a `ROLLBACK` or a `BEGIN TRANSACTION` among your statements is sent only once every statement before it succeeded, and nothing behind it before it succeeded too. When your statements ended the transaction themselves, `batch` sends no `COMMIT` of its own. Once a `COMMIT` of yours succeeded, its work stays saved. Whatever stops the batch later throws a `BatchException` with the outcomes up to there, also a timeout or a cancellation, which is then its `failure()`. So do not run the whole batch again ([the rule](../conventions.md#batches-that-end-their-transaction-themselves)).

### Details

- The `BatchException` says which statement failed, as `index()`: -1 for the `BEGIN`, and the number of statements for the `COMMIT`. It holds the `outcomes()` before it and the `failure()`.
- `BatchOptions` gives a batch its isolation, a timeout and a `CancelHandle`. A batch that times out or is cancelled throws a `RequestTimeoutException` or a `CancelledException`, unless a statement of it saved something, or may have. That is a `COMMIT` of yours that succeeded, or a statement outside a transaction that succeeded or was never answered. Then it throws the `BatchException`.
- A batch of no statements sends nothing and returns no outcomes, and telemetry reports it as a batch of size 0.
- On a pool, a batch runs on one lease, and a batch of no statements on none. So it returns no outcomes at once, also on a pool you closed or whose every connection is leased.
- A pool of [several servers](several-servers.md) sends a batch again when it failed before its `COMMIT` was written and another attempt can help, for as long as it does a statement. That holds for a batch whose every statement begins with `FROM`, `WITH`, `INSERT`, `UPDATE`, `REPLACE`, `DELETE`, `SEAL` or `UNSEAL`. Any other, such as one with a `COMMIT` or a `GRANT`, may have saved something by then, so it is sent again only when nothing of it was written, not even its `BEGIN`.

## Unknown commit outcomes

A `TransactionOutcomeUnknownException` says that a commit may have committed: running the work again may apply it twice. It is a `ServerException` with the class and the code the server answered, so code that decides by the code goes on doing so. Its `transactionId()` names the transaction. The client throws it for a `COMMIT` answered with [`COMMIT_OUTCOME_UNKNOWN`](../../MqlReference/errors.md#commit_outcome_unknown), and for an error the server marked with the transaction it left in doubt. A statement asks for that mark with `RequestOptions`' `reportCommitOutcome()`. A batch throws it in place of its `BatchException`, which says that nothing committed. `runTransaction` never runs its work again after one, and `isRetryable()` says no.

A `COMMIT` written whose answer never came, as when the connection ended, throws a `ConnectionException` whose `outcome()` is `UNKNOWN`. Build the `ConnectionOptions` with `reportUnknownCommitOutcomes(true)`, and it throws a `TransactionOutcomeUnknownException` instead. Its class is `Cancellation`, its code `COMMIT_OUTCOME_UNKNOWN`, and its cause the connection's failure. Servers of the 1.0 releases refuse the requests the option sends with [`MALFORMED_REQUEST`](../../MqlReference/errors.md#malformed_request), so set it only against a server of a later release.

A batch throws that exception too, never a `BatchException`. Its message says that the outcome of the commit is unknown and that running the batch again may apply it twice. When the statements end the batch's transaction themselves and begin another, `transactionId()` names the one the last `COMMIT` was sent into. What the server says of it speaks of that transaction alone: when it did not commit, what an earlier `COMMIT` of yours saved is saved all the same. A `COMMIT` among the statements whose answer never came names none, so it throws the `ConnectionException` with the option too ([batches](../conventions.md#batches)).

With the option, every request asks the server whether its failure left a commit in doubt. Every statement you send outside a transaction also names a fresh transaction, unless another request of the same connection still awaits its answer, since that one could begin or end a transaction before the statement runs. So a write outside a transaction whose connection ended before its answer, or in the middle of its rows, is reported by the transaction it named, whether you read the rows with `query` or `execute`. One sent beside another request is reported by the connection's failure.

A read whose connection ended is reported as unknown as well, since the client does not tell reads from writes. No commit carries its id.

On a server without a commit participant, the id is for correlation and logs: no row carries it. To learn whether the write took effect, check your data by an idempotency key of your own ([unknown commit outcomes](../conventions.md#unknown-commit-outcomes)).

## Distributed transactions

A transaction can span several connections of one user ([distributed transactions](../../MqlReference/transactions.md#distributed-cross-connection-transactions)). The connection that begins it is its creator. Another joins it with `JOIN TRANSACTION` and the transaction's identifier. The statements of both then belong to the one transaction, which commits once, when the creator commits it:

```java title="src/main/java/Main.java"
import io.mnemic.client.Connection;
import io.mnemic.client.Mnemic;
import io.mnemic.client.Outcome;
import io.mnemic.client.Transaction;
import java.util.Map;
import java.util.UUID;

public class Main {
    public static void main(String[] args) {
        String url = System.getenv("MNEMIC_URL");
        try (Connection creator = Mnemic.connect(url);
                Connection joiner = Mnemic.connect(url)) {
            UUID order = UUID.randomUUID();
            try (Transaction transaction = creator.begin()) {
                transaction.execute(
                        "INSERT INTO [Shop].[Orders] ([Id]: @id, [CustomerId]: 3)",
                        Map.of("id", order));
                UUID id = transaction.id();
                Outcome joined = joiner.execute("JOIN TRANSACTION @id", Map.of("id", id));
                System.out.println("joined: " + joined.transactionId().orElseThrow().equals(id)
                        + ", holds it: " + joiner.sessionState().holdsJoinedTransaction());
                joiner.execute("""
                        INSERT INTO [Shop].[Lines]
                          ([OrderId]: @order, [Sku]: 'CMP-1101',
                           [Quantity]: 1, [UnitPrice]: 1490)""",
                        Map.of("order", order));
                transaction.commit();
            }
            joiner.reset();
            boolean holds = joiner.sessionState().holdsJoinedTransaction();
            System.out.println("after the reset: " + holds);
            // Delete the order and its line, so the sample stays as the README made it.
            creator.execute("""
                    DELETE FROM [Shop].[Lines]
                    WHERE [OrderId] = @order""",
                    Map.of("order", order));
            creator.execute("""
                    DELETE FROM [Shop].[Orders]
                    WHERE [Id] = @order""",
                    Map.of("order", order));
        }
    }
}
```

It prints:

```text
joined: true, holds it: true
after the reset: false
```

`id()` of a `Transaction`, the one `begin()` returns and the one `runTransaction` gives its function, is the identifier, a `UUID`. `transactionId()` of the `Outcome` of a `BEGIN TRANSACTION` or a `JOIN TRANSACTION` holds the same. `JOIN TRANSACTION @id` takes the identifier as a parameter, which a `UUID` binds as a `GUID`.

The identifier also names the transaction in `[Mnemic].[Transactions]`, `[Mnemic].[Locks]` and the messages of `TX_CONFLICT_SERIALIZABLE` and `DEADLOCK` errors. An attempt `runTransaction` runs again is a new transaction, with an identifier of its own.

### Details

- The joiner's session holds the joined transaction once its `JOIN TRANSACTION` answered, which `sessionState().holdsJoinedTransaction()` reports.
- Only the creator ends the transaction: a joiner's `COMMIT` or `ROLLBACK` is refused with [`INVALID_TRANSACTION_STATE`](../../MqlReference/errors.md#invalid_transaction_state).
- A write that fails on a joining connection makes the transaction abort-only for every connection, so the creator's `commit()` is refused.
- Once the creator committed or rolled back, the joiner's next statement fails with `INVALID_TRANSACTION_STATE`, saying which, and the ones after it with [`TX_ABORTED`](../../MqlReference/errors.md#tx_aborted), until the joiner leaves the transaction.
- `reset()` leaves it, as above, without ending it when the creator has not. So does giving back a lease that joined one, whose pool resets its connection.
- A joiner that disconnects leaves the transaction to its creator, and a creator that disconnects rolls it back.

## See also

- [Transactions](../../MqlReference/transactions.md)
- [What a server transaction gets](../../MqlReference/transactions.md#what-a-server-transaction-gets)
- [Retrying transactions](../conventions.md#retrying-transactions)
- [Batches](../conventions.md#batches)
- [Errors](errors.md)
