# Transactions

Commit several writes as one, and let a transaction function run them again when they collide with another transaction.

These examples run on the sample database your [README](README.md#the-examples-collections) created.

## Run a transaction

`BeginTransactionAsync` opens a transaction on the database's session. Every write on that `MnemicDatabase` from then on, typed or in MQL, belongs to it, until `CommitAsync` commits them together. Here an order and its line commit together:

```csharp
using Mnemic.Client.Remote;

await using var shop = await MnemicDatabaseExtensions.OpenRemoteAsync(
    Environment.GetEnvironmentVariable("MNEMIC_URL")!,
    options => { });

var order = Guid.CreateVersion7();

await using (var transaction = await shop.BeginTransactionAsync()) {
    await shop.ExecuteAsync("""
        INSERT INTO [Shop].[Orders]
          ([Id]: @order, [CustomerId]: 3)
        """,
        new { order });
    await shop.ExecuteAsync("""
        INSERT INTO [Shop].[Lines]
          ([OrderId]: @order, [Sku]: 'HOM-3001', [Quantity]: 1, [UnitPrice]: 540)
        """,
        new { order });

    await transaction.CommitAsync();
}

var lines = await shop.QueryAsync<LineCount>("""
    FROM [Shop].[Lines]
    WHERE [OrderId] = @order
    SELECT COUNT(*) AS [Lines]
    """,
    new { order });

Console.WriteLine($"Placed an order with {lines[0].Lines} line");

await shop.ExecuteAsync("""
    DELETE FROM [Shop].[Lines]
    WHERE [OrderId] = @order
    """,
    new { order });
await shop.ExecuteAsync("""
    DELETE FROM [Shop].[Orders]
    WHERE [Id] = @order
    """,
    new { order });

public sealed class LineCount {
    public long Lines { get; set; }
}
```

It prints:

```text
Placed an order with 1 line
```

The program then deletes the order and its line, so the sample stays as the README made it. When anything fails before `CommitAsync`, neither the order nor its line commits. Disposing a transaction that is still open rolls it back and throws nothing, so the failure that ended the block is the one it throws. The order takes its status and its time from the collection's defaults, and the line its key, since the sample's `[Id]` keys are `SEQUENTIAL`.

What a transaction can end with, in the exceptions the client throws:

| What happened | What the client throws | What to do |
|---|---|---|
| `COMMIT` succeeded. | Nothing. | Nothing: every write committed. |
| A write collided with another transaction's. | `MqlException` of class `Conflict`, such as [`TX_CONFLICT_FWW`](../../MqlReference/errors.md#tx_conflict_fww). | Run the whole transaction again, reading what it decides on again. |
| The server could not run it now. | `MqlException` of class `Transient` or `ResourcePressure`. | Run the whole transaction again. |
| A statement was refused. | `MqlException` of another class, and [`TX_ABORTED`](../../MqlReference/errors.md#tx_aborted) for every later statement. | Fix the statement: running it again fails again. |
| The connection ended before the answer to `COMMIT`. | `IOException`, or `TransactionOutcomeUnknownException` with [`ReportUnknownCommitOutcomes`](#unknown-commit-outcomes). | Read the data again: the transaction may have committed. |
| The server could not tell whether `COMMIT` committed. | `TransactionOutcomeUnknownException`, an `MqlException` of the class and code answered, such as `Cancellation` and [`COMMIT_OUTCOME_UNKNOWN`](../../MqlReference/errors.md#commit_outcome_unknown). | Find out whether the transaction its `TransactionId` names committed before you run it again ([unknown commit outcomes](#unknown-commit-outcomes)). |
| Your cancellation token stopped it before `COMMIT` succeeded. | `OperationCanceledException`. | Nothing: nothing committed. A token cancelled after `COMMIT` succeeded changes nothing, and the call returns ([cancellation](cancellation.md#transactions-and-batches)). |
| The `ROLLBACK` after a failure failed too. | `TransactionCleanupException`, which answers as the first failure. | Decide by its `Class` and `Code`, as for that failure. |

A failure is one to run again by its class, as in every Mnemic client ([retrying transactions](../conventions.md#retrying-transactions)). `RunTransactionAsync` runs it again for you ([when transactions collide](#when-transactions-collide)).

A transaction reads at `SNAPSHOT`, the default: every read sees one snapshot pinned at `BEGIN`, plus the transaction's own writes ([what a server transaction gets](../../MqlReference/transactions.md#what-a-server-transaction-gets)). A reader that falls too far behind fails with [`SNAPSHOT_TOO_OLD`](../../MqlReference/errors.md#snapshot_too_old), a `Conflict` that `RunTransactionAsync` runs again.

## One transaction at a time

A transaction belongs to the session, so a `MnemicDatabase` has at most one open. The writes of every caller that uses the database while it is open belong to it. Work that should commit on its own opens a database of its own ([how long to keep a database open](connecting.md#how-long-to-keep-a-database-open)).

End a transaction through its own object, never with a `COMMIT` or `ROLLBACK` sent as text. `CommitAsync` commits whatever transaction the session has open, also one that another caller began since.

When your own `COMMIT` or `ROLLBACK` statement ends a transaction from `BeginTransactionAsync`, disposing or rolling back that transaction sends nothing. If you then begin another one with a `BEGIN TRANSACTION` statement, it stays open, and later statements run in it, until you send its `COMMIT` or `ROLLBACK`. The same holds inside `RunTransactionAsync`.

When several callers share one database object and one of them rolls back, the client closes the connection if it cannot tell whose transaction the `ROLLBACK` would end. Another caller's `BEGIN TRANSACTION` sent behind a read that is still unanswered is enough. Every call in flight then fails with an `IOException`, and the next call opens a new connection.

A statement that fails inside a transaction leaves it able only to roll back: every later statement is refused with `TX_ABORTED`, so dispose the transaction and begin again ([a failed statement aborts the transaction](../../MqlReference/transactions.md#a-failed-statement-aborts-the-transaction)).

## When transactions collide

Two transactions that write the same data at once cannot both commit: the second is refused with an error of class `Conflict`, such as [`TX_CONFLICT_FWW`](../../MqlReference/errors.md#tx_conflict_fww), and `RunTransactionAsync` then runs the whole function again. It begins a transaction and runs your function. It commits when the function returns, and rolls back and throws when it throws. Once `COMMIT` succeeds, it returns what the function returned:

```csharp
using Mnemic.Client.Remote;

await using var shop = await MnemicDatabaseExtensions.OpenRemoteAsync(
    Environment.GetEnvironmentVariable("MNEMIC_URL")!,
    options => { });

var placed = await shop.RunTransactionAsync(async (transaction, cancellationToken) => {
    var order = Guid.CreateVersion7();
    await transaction.ExecuteAsync("""
        INSERT INTO [Shop].[Orders]
          ([Id]: @order, [CustomerId]: 3)
        """,
        new { order },
        cancellationToken);
    await transaction.ExecuteAsync("""
        INSERT INTO [Shop].[Lines]
          ([OrderId]: @order, [Sku]: 'HOM-3001', [Quantity]: 1, [UnitPrice]: 540)
        """,
        new { order },
        cancellationToken);

    return order;
});

Console.WriteLine($"Placed order {placed}");

await shop.ExecuteAsync("""
    DELETE FROM [Shop].[Lines]
    WHERE [OrderId] = @order
    """,
    new { order = placed });
await shop.ExecuteAsync("""
    DELETE FROM [Shop].[Orders]
    WHERE [Id] = @order
    """,
    new { order = placed });
```

It prints:

```text
Placed order <uuid>
```

The function may run more than once. So it works through the database it is given, reads what it decides on inside the transaction, and leaves effects outside the database, such as sending an email, until `RunTransactionAsync` returns. What it writes through another `MnemicDatabase` is no part of the transaction: it stays saved, and is written again.

The first failure decides what happens next:

| The failure that decides | What `RunTransactionAsync` does |
|---|---|
| Of class `Transient`, `Conflict` or `ResourcePressure`, from `BEGIN TRANSACTION`, a statement or `COMMIT` | Rolls back, waits a short random time and runs the function again, up to `MaxAttempts`, 5 by default. Then it throws the last failure. On a `MnemicPool` with [several servers](several-servers.md), a `Transient` one is bounded by time instead. |
| Of any other class, or your function's own exception | Rolls back and throws it. |
| The connection ended before `COMMIT` was written, or the server's termination notice failed a request | Runs the function again on a new connection, since a session that ends rolls its transaction back. It counts as an attempt, except on a pool with several servers. |
| A `COMMIT` written and never answered | Throws: the outcome is unknown, since it may have committed. It throws the connection's failure, or `TransactionOutcomeUnknownException` with [`ReportUnknownCommitOutcomes`](#unknown-commit-outcomes). |
| A `COMMIT` answered with an unknown outcome | Throws `TransactionOutcomeUnknownException` and never runs again, whatever its class. |
| A statement failed with `ROLLBACK_CLEANUP_FAILED`, an [engine fault](../../MqlReference/errors.md#engine-faults) | Throws, since the database refuses ordinary statements until it is reopened ([health](../../MqlReference/health.md)). |
| Your cancellation token stopped it | Throws `OperationCanceledException` and never runs again. When it stopped the call between two runs, the `InnerException` is what the last one failed with. |
| A statement's own token cancelled the statement, or the function left its rows before their end | Rolls back and throws what the statement ended with, `OperationCanceledException` as a rule. It never runs again, whatever answered the statement. |

### Details

- A statement that fails makes the transaction abort-only, so the client watches every statement the function sends. The first one that failed with an error the server answered decides, even when the function caught it. The `TX_ABORTED` of the statements after it decides nothing.
- A transaction the server rolled back between two statements, because its database became fenced, fails the next statement with the fence's class and code. That statement decides, so a `Transient` fence runs the function again ([a transaction the session lost](../../MqlReference/connecting.md#a-transaction-the-session-lost)).
- Where no statement failed, the failure that ended the attempt decides: its `BEGIN TRANSACTION`'s, the function's own or its `COMMIT`'s.
- A statement the client refuses before sending it, such as one with a parameter that is not strict UTF-8, throws `ArgumentException` and aborts nothing. It decides only when the function lets it through.
- An attempt that fails settles the rows of every statement it left unread, and only then sends `ROLLBACK`. A later read of those rows throws `InvalidOperationException`. Rows that cannot be settled stop the function with a `TransactionCleanupException`.
- Leaving a statement's rows early, such as with `break` in an `await foreach`, cancels the statement ([reading a large result](queries.md#reading-a-large-result)). The transaction then rolls back, unless the server had already sent every row. In a transaction, read the rows to their end, or ask for fewer with `TOP`.
- A function may end its transaction itself, by a `COMMIT` or a `ROLLBACK` it sends as a statement. What it did then stands: `RunTransactionAsync` commits and rolls back nothing more, returns what the function returned or throws what it threw, and never runs it again.
- A database opened over a client of your own, not with `OpenRemoteAsync`, never runs the function on a new connection: it throws the failure.
- A session the function opened is disposed before `RunTransactionAsync` returns.

## When a rollback fails

When the server answers a `ROLLBACK` with an error, the session may still hold the transaction. The client then closes the connection, whose end rolls the transaction back, and throws a `TransactionCleanupException`. Catch it beside the transaction's other failures, and decide what to do by the [outcomes table](#run-a-transaction), as for the failure it answers as.

A `TransactionCleanupException` is an `AggregateException`. Its first inner exception is the attempt's failure, followed by any settlement's failure and then the rollback's. It answers as the attempt's failure: its `Class` and `Code` are that failure's, a batch's first failure's for a batch, and null when the server did not answer that failure.

A `ROLLBACK` whose connection ended before its answer is no failed one, since that end rolls the transaction back. `RunTransactionAsync` then goes on as the attempt's own failure says, on a new connection, and a batch throws its `MqlBatchException`. A transaction you began by hand still reports it.

After the connection closed, a database opened with `OpenRemoteAsync` opens a new session from its pool for its next call. The database and what it handed out go on working, unless the closed session held state a `ROLLBACK` leaves: settings changed with `SET`, a subscription, or a transaction it joined. Then every later call throws `SessionClosedException`, whose `LostState` names what the session held, and you open the database again. A session a server plugin ended, which fails with `SESSION_ENDED` ([what to retry](errors.md#what-to-retry)), is replaced the same way.

`database.Client` is the closed session's client until a call opens the new session. So raw work fetches its client from `GetClientAsync` each time.

## Unknown commit outcomes

`TransactionOutcomeUnknownException` says that a commit may have committed: running the work again may apply it twice. It is an `MqlException` with the class and code the server answered, so a `catch (MqlException e) when (e.Code == "COMMIT_OUTCOME_UNKNOWN")` still catches it. Its `TransactionId` names the transaction: the one `BeginTransactionAsync`, `RunTransactionAsync` or a batch began, or the one an autocommit write committed in. The client throws it for every error the server, or an embedded engine, marked as unknown, and for a `COMMIT` answered with [`COMMIT_OUTCOME_UNKNOWN`](../../MqlReference/errors.md#commit_outcome_unknown). A call you cancelled whose answer says so throws it too, not `OperationCanceledException`. `RunTransactionAsync` never runs the function again after it, and `TransactionOptions.IsRetryable` says it is not retryable.

A `COMMIT` written whose answer never came, as when the connection ended, throws `IOException` as it did in the 1.0 releases. Open the database with `options.ReportUnknownCommitOutcomes = true` in the options of `OpenRemoteAsync` or `Open`, and it throws `TransactionOutcomeUnknownException` instead. Its class is `Cancellation`, its code `COMMIT_OUTCOME_UNKNOWN`, and its `InnerException` the connection's failure. Servers of the 1.0 releases refuse the requests the option sends with `MALFORMED_REQUEST`, so set it only against a server of a later release.

With the option, every request asks the server whether its failure left a commit in doubt. Every statement you send outside a transaction also names a fresh transaction, unless another call on the same session is still waiting for its answer, since that call could begin or end a transaction before the statement runs. So an autocommit write whose connection ended is reported by the transaction it named, and one sent beside another call by the connection's failure. A read whose connection ended is reported so as well, since the client does not tell reads from writes. No commit carries its id.

An autocommit write is reported as unknown also when the connection ends among the rows of its answer, whether you get those rows all at once, as they arrive or not at all. The rows you already have say nothing about the commit.

On a server without a commit participant, the id is for correlation and logs: no row carries it. To learn whether the write took effect, check your data by an idempotency key of your own ([unknown commit outcomes](../conventions.md#unknown-commit-outcomes)).

## Options

`TransactionOptions` says how the transaction begins and how patiently it runs again:

```csharp
using Mnemic.Client.Remote;
using Mnemic.Client.Shared;

await using var shop = await MnemicDatabaseExtensions.OpenRemoteAsync(
    Environment.GetEnvironmentVariable("MNEMIC_URL")!,
    options => { });

var options = new TransactionOptions {
    Isolation = TransactionIsolation.Serializable,
    MaxAttempts = 10,
    InitialDelay = TimeSpan.FromMilliseconds(20),
    MaxDelay = TimeSpan.FromMilliseconds(500),
};

var stock = await shop.RunTransactionAsync(async (transaction, cancellationToken) => {
    var rows = await transaction.QueryAsync<Stock>("""
        FROM [Shop].[Products]
        WHERE [Sku] = 'HOM-3001'
        SELECT [Stock] AS [Units]
        """,
        cancellationToken: cancellationToken);

    return rows[0].Units;
}, options);

Console.WriteLine($"HOM-3001: {stock} in stock");

public sealed class Stock {
    public int Units { get; set; }
}
```

It prints:

```text
HOM-3001: 8 in stock
```

| Option | Default | What it does |
|---|---|---|
| `Isolation` | `SNAPSHOT`, the default ([what a server transaction gets](../../MqlReference/transactions.md#what-a-server-transaction-gets)) | `TransactionIsolation.Snapshot` or `TransactionIsolation.Serializable`, whose `COMMIT` can also fail with a `Conflict` that running the function again cures ([isolation levels](../../MqlReference/transactions.md#isolation-levels)). |
| `MaxAttempts` | 5 | How many times the function runs at most. `1` runs it once. On a pool with several servers, only the attempts that end with a `Conflict` or a `ResourcePressure` count, and the others have [a time](../server-groups.md#how-often-it-is-sent-again), unless it is `1`. |
| `InitialDelay` | 20 milliseconds | The first ceiling of the random wait before an attempt after the first. |
| `MaxDelay` | 1 second | The ceiling the wait's ceiling doubles up to. |

`TransactionOptions.IsRetryable` tells whether a failure is one the client runs the function again on. It answers for a `TransactionCleanupException` as for the attempt's failure it holds. A transaction `BeginTransactionAsync` begins reads at `SNAPSHOT`, as `RunTransactionAsync` does when `Isolation` is left out.

## Batches

`ExecuteBatchAsync` on the client runs a list of statements as one transaction. It sends `BEGIN TRANSACTION` and waits for its answer, writes the statements without waiting for each answer, and sends `COMMIT` once every statement succeeded. So a batch costs three round trips however many statements it holds, and it returns each statement's answer, in order:

```csharp
using Mnemic.Abstractions;
using Mnemic.Abstractions.Errors;
using Mnemic.Client.Remote;

await using var shop = await MnemicDatabaseExtensions.OpenRemoteAsync(
    Environment.GetEnvironmentVariable("MNEMIC_URL")!,
    options => { });

var client = await shop.GetClientAsync();
var order = Guid.CreateVersion7();

var answers = await client.ExecuteBatchAsync([
    new MqlBatchStatement("""
        INSERT INTO [Shop].[Orders]
          ([Id]: @order, [CustomerId]: 3)
        """,
        new() { ["order"] = order }),
    new MqlBatchStatement("""
        INSERT INTO [Shop].[Lines]
          ([OrderId]: @order, [Sku]: 'HOM-3001', [Quantity]: 1, [UnitPrice]: 540)
        """,
        new() { ["order"] = order }),
]);

Console.WriteLine($"{answers.Count} statements committed together");

await shop.ExecuteAsync("""
    DELETE FROM [Shop].[Lines]
    WHERE [OrderId] = @order
    """,
    new { order });
await shop.ExecuteAsync("""
    DELETE FROM [Shop].[Orders]
    WHERE [Id] = @order
    """,
    new { order });

try {
    await client.ExecuteBatchAsync([
        new MqlBatchStatement("""
            UPDATE [Shop].[Products]
            SET ([Stock]: [Stock] - 1)
            WHERE [Sku] = 'HOM-3001'
            """),
        new MqlBatchStatement("""
            INSERT INTO [Shop].[Products]
              ([Sku]: 'HOM-3001', [Name]: 'Pour-over coffee set', [Price]: 540, [Stock]: 8)
            """),
    ]);
} catch (MqlBatchException failure) {
    var code = (failure.InnerException as MqlException)?.Code;
    Console.WriteLine($"Statement {failure.StatementIndex} failed with {code}, after "
        + $"{failure.CompletedResults.Count} that succeeded, so nothing committed");
}
```

It prints:

```text
2 statements committed together
Statement 1 failed with UNIQUE_VIOLATION, after 1 that succeeded, so nothing committed
```

### Details

- The first statement that fails stops the batch with `MqlBatchException`. Its `StatementIndex` is the failed statement's position, `CompletedResults` the answers before it, and `InnerException` the failure.
- The statements written after it are cancelled, those still unwritten are never sent, and the transaction rolls back, also when the failure was a read. So nothing of the batch commits but what your own statements committed before it.
- A `COMMIT`, a `ROLLBACK` or a `BEGIN TRANSACTION` among your own statements is sent only once every statement before it succeeded, and nothing behind it before it succeeded too. When your statements ended the transaction themselves, the client sends no `COMMIT` of its own. Once a `COMMIT` of yours succeeded, its work stays saved. Whatever stops the batch later throws `MqlBatchException`, whose `CompletedResults` hold the answers up to there, also a cancelled token, whose `OperationCanceledException` is then the `InnerException`. So do not run the whole batch again ([the rule](../conventions.md#batches-that-end-their-transaction-themselves)).
- A `COMMIT` whose outcome is unknown throws `TransactionOutcomeUnknownException` naming the transaction that `COMMIT` was sent into, not `MqlBatchException`, since the batch may have committed ([unknown commit outcomes](#unknown-commit-outcomes)). What the server says of it speaks of that transaction alone: when it did not commit, what an earlier `COMMIT` of yours saved is saved all the same. One written whose answer never came throws `IOException` without `ReportUnknownCommitOutcomes`, and its message says that running the batch again may apply it twice.
- A `COMMIT` among your own statements whose answer never came names no transaction, so it throws that `IOException` with the option too ([batches](../conventions.md#batches)). When the server answers such a `COMMIT` with an unknown outcome, the batch throws `MqlBatchException` at its position, whose `InnerException` names the transaction.
- A `ROLLBACK` answered with an error closes the connection, as a transaction function's does. The client throws a `TransactionCleanupException` whose first inner exception is the `MqlBatchException` and which answers as the batch's failure.
- An empty batch sends nothing and returns no answers.
- A batch runs on the database's session, so it cannot run while a transaction is open on it. It is one operation in the client's [telemetry](telemetry.md#spans).
- Its cancellation token stops it the same way and throws `OperationCanceledException`, unless a `COMMIT` already succeeded or got no answer ([cancellation](cancellation.md#transactions-and-batches)).

## Distributed transactions

A transaction can span several connections of one user. `BeginDistributedTransactionAsync` begins one on the database's session and returns its `TransactionHandle`. The handle's `Id` is the transaction's identity, the `TransactionId` that `BEGIN TRANSACTION` answers with.

Another database, on another connection, joins the transaction with `JoinTransactionAsync`, which sends `JOIN TRANSACTION @id` with the handle's `Id` bound as a `GUID`. Its writes then belong to the same transaction ([distributed transactions](../../MqlReference/transactions.md#distributed-cross-connection-transactions)):

```csharp
using Mnemic.Abstractions.Transactions;
using Mnemic.Client.Remote;

var url = Environment.GetEnvironmentVariable("MNEMIC_URL")!;
await using var orders = await MnemicDatabaseExtensions.OpenRemoteAsync(url, options => { });
var order = Guid.CreateVersion7();

TransactionHandle handle = await orders.BeginDistributedTransactionAsync();
await orders.ExecuteAsync("""
    INSERT INTO [Shop].[Orders]
      ([Id]: @order, [CustomerId]: 3)
    """,
    new { order });

await using (var warehouse = await MnemicDatabaseExtensions.OpenRemoteAsync(url, options => { })) {
    await warehouse.JoinTransactionAsync(handle);
    await warehouse.ExecuteAsync("""
        INSERT INTO [Shop].[Lines]
          ([OrderId]: @order, [Sku]: 'HOM-3001', [Quantity]: 1, [UnitPrice]: 540)
        """,
        new { order });

    await orders.ExecuteAsync("COMMIT");
}

Console.WriteLine($"Committed transaction {handle.Id} from two connections");

await orders.ExecuteAsync("""
    DELETE FROM [Shop].[Lines]
    WHERE [OrderId] = @order
    """,
    new { order });
await orders.ExecuteAsync("""
    DELETE FROM [Shop].[Orders]
    WHERE [Id] = @order
    """,
    new { order });
```

It prints:

```text
Committed transaction <uuid> from two connections
```

Only the database that began the transaction commits it, with `COMMIT`, or rolls it back. A database that joined it is refused both with [`INVALID_TRANSACTION_STATE`](../../MqlReference/errors.md#invalid_transaction_state), and its statements after the end are refused with `TX_ABORTED` until it is disposed. The handle is the transaction's identity, not a secret: a join by another user is refused with [`INSUFFICIENT_PRIVILEGE`](../../MqlReference/errors.md#insufficient_privilege). A joined session holds state the pool resets, so the joining database's connection returns to the pool only through a reset ([the pool](pooling.md#leasing-a-connection)).

## See also

- [Transactions](../../MqlReference/transactions.md) in the MQL reference: isolation levels, abort-only transactions and distributed transactions.
- [Retrying transactions](../conventions.md#retrying-transactions) in the client conventions.
- [Errors](errors.md): the exceptions a transaction throws.
- [Cancellation](cancellation.md#transactions-and-batches): a token on a transaction or a batch.
