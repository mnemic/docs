# Cancellation

Stop a statement with a `CancellationToken`, which every call that sends one takes, and give a write whose outcome matters a deadline.

These examples run on the sample database your [README](README.md#the-examples-collections) created.

## Give a statement a timeout

Here a token stops a count that would run for a long time, and the connection goes on with the next statement:

```csharp
using Mnemic.Client.Remote;

await using var shop = await MnemicDatabaseExtensions.OpenRemoteAsync(
    Environment.GetEnvironmentVariable("MNEMIC_URL")!,
    options => { });

using var timeout = new CancellationTokenSource(TimeSpan.FromMilliseconds(200));

try {
    await shop.QueryAsync<Total>("""
        FROM SERIES 0 TO 2000000000 [s]
        WHERE [Value] < 0
        SELECT COUNT(*) AS [Count]
        """,
        cancellationToken: timeout.Token);
} catch (OperationCanceledException) {
    Console.WriteLine("The count was cancelled.");
}

var counted = await shop.QueryAsync<Total>("""
    FROM [Shop].[Products]
    SELECT COUNT(*) AS [Count]
    """);

Console.WriteLine($"The connection carries on: {counted[0].Count} products");

public sealed class Total {
    public long Count { get; set; }
}
```

It prints:

```text
The count was cancelled.
The connection carries on: 5 products
```

A statement still waiting to be sent is withdrawn and never sent. The server is sent a cancel for one it already runs, and the client reads on to the statement's answer, so the connection carries on with the next statement. The call throws `OperationCanceledException`.

## A write that completed is not cancelled

A cancel can reach the server after a statement ran to completion. The server then answers with the statement's outcome, and the client reports that outcome rather than the cancellation:

- A write that committed returns what it changed, and the rows of its `RETURNING` arrive whole, so a committed write is never reported cancelled.
- A query's rows stop with the cancellation, and the rows read before it are not a result.
- `QueryAsync`, `QueryBinaryAsync` and `QueryPageAsync` read a statement's rows with no token of their own. So a caller who cancels after a write returned still receives its `RETURNING` rows whole.

Until its answer ends, a cancelled statement's rows are held, since they may still be the statement's outcome, up to 1 MiB of rows received and still unread. A cancelled statement whose answer does not arrive within 5 seconds, or whose rows pass that bound, closes the connection, since nothing then tells what the statement did. The call throws `IOException`, a write's outcome is unknown, and the pool never hands that connection out again. A cancelled write whose answer says its commit's outcome is unknown throws that answer, as a `TransactionOutcomeUnknownException` when the client knows the transaction, not `OperationCanceledException` ([unknown commit outcomes](transactions.md#unknown-commit-outcomes)).

## A task nobody awaits

A call whose task you stop awaiting is not cancelled: nothing tells the client that no one waits. The statement still runs to its answer, which the connection reads, so the next statement on the database waits for it, and its outcome reaches no one. So give a write whose outcome matters a token, with `CancelAfter` for a timeout of your own. You then learn whether it committed, that it was cancelled, or that its outcome is unknown:

```csharp
using Mnemic.Client.Remote;

await using var shop = await MnemicDatabaseExtensions.OpenRemoteAsync(
    Environment.GetEnvironmentVariable("MNEMIC_URL")!,
    options => { });

using var deadline = new CancellationTokenSource(TimeSpan.FromSeconds(5));

var written = await shop.ExecuteAsync("""
    UPDATE [Shop].[Products]
    SET ([Stock]: [Stock])
    WHERE [Sku] = 'HOM-3001'
    """,
    cancellationToken: deadline.Token);

Console.WriteLine($"{written} document written");
```

It prints:

```text
1 document written
```

A LINQ query read with `await foreach` takes its token through `WithCancellation`, and leaving the loop early cancels the rest of the query ([reading a large result](queries.md#reading-a-large-result)).

## Transactions and batches

`RunTransactionAsync` and `ExecuteBatchAsync` take a token too. Cancelling it cancels the statement running, rolls the transaction back and throws `OperationCanceledException`. A transaction function never runs again after its token was cancelled ([transactions](transactions.md)):

```csharp
using Mnemic.Abstractions;
using Mnemic.Client.Remote;

await using var shop = await MnemicDatabaseExtensions.OpenRemoteAsync(
    Environment.GetEnvironmentVariable("MNEMIC_URL")!,
    options => { });

using var cancelled = new CancellationTokenSource();
await cancelled.CancelAsync();

var client = await shop.GetClientAsync();

try {
    await client.ExecuteBatchAsync([
        new MqlBatchStatement("""
            INSERT INTO [Shop].[Products]
              ([Sku]: 'NEW-0001', [Name]: 'Never written', [Price]: 1, [Stock]: 1)
            """),
    ], cancelled.Token);
} catch (OperationCanceledException) {
    var found = await shop.QueryAsync<Total>("""
        FROM [Shop].[Products]
        WHERE [Sku] = 'NEW-0001'
        SELECT COUNT(*) AS [Count]
        """);
    Console.WriteLine($"Nothing committed: {found[0].Count} products NEW-0001");
}

public sealed class Total {
    public long Count { get; set; }
}
```

It prints:

```text
Nothing committed: 0 products NEW-0001
```

- When the last `COMMIT`, the one the client sends, still succeeded, the call succeeds.
- When a `COMMIT` got no answer, the call throws [that failure](transactions.md#unknown-commit-outcomes).
- When a `COMMIT` among your own statements of a batch had succeeded, its work is saved. The batch then throws `MqlBatchException` whose `InnerException` is the `OperationCanceledException` ([batches](transactions.md#batches)).

## Statement timeouts

A token is your own deadline. The server enforces one as well: `SET STATEMENT TIMEOUT` on a session, `OPTION (TIMEOUT …)` on a statement, or the default its operator sets. It ends a statement that runs too long with `MqlException` of class `Cancellation` and code `CANCELLED`, whose message says the timeout passed ([statement timeouts](../../MqlReference/cancellation.md)):

```csharp
using Mnemic.Abstractions.Errors;
using Mnemic.Client.Remote;

await using var shop = await MnemicDatabaseExtensions.OpenRemoteAsync(
    Environment.GetEnvironmentVariable("MNEMIC_URL")!,
    options => { });

try {
    await shop.QueryAsync<Total>("""
        FROM SERIES 0 TO 2000000000 [s]
        WHERE [Value] < 0
        SELECT COUNT(*) AS [Count]
        OPTION (TIMEOUT '200ms')
        """);
} catch (MqlException failure) when (failure.Class == EngineErrorClass.Cancellation) {
    Console.WriteLine($"{failure.Class} / {failure.Code}");
}

public sealed class Total {
    public long Count { get; set; }
}
```

It prints:

```text
Cancellation / CANCELLED
```

The setting made with `SET` is the session's, so a database given back to the pool loses it at the reset ([the pool](pooling.md#leasing-a-connection)).

## See also

- [Timeouts and cancellation](../../MqlReference/cancellation.md) in the MQL reference: `CANCEL` and statement timeouts.
- [Cancellation](../conventions.md#cancellation) in the client conventions.
- [Transactions](transactions.md#when-transactions-collide): what a cancelled transaction function does.
