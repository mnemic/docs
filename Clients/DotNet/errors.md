# Errors

Catch what the server refuses as an `MqlException`, and decide by its class and its code.

These examples run on the sample database your [README](README.md#the-examples-collections) created.

## Catch a refused statement

A statement the server refuses throws `MqlException` (`Mnemic.Abstractions.Errors`). Its `Class`, an `EngineErrorClass`, says what kind of failure it is, and its `Code` names the error ([errors](../../MqlReference/errors.md)). Decide by these two, never by `Message`, the server's text for people:

```csharp
using Mnemic.Abstractions.Errors;
using Mnemic.Client.Remote;

await using var shop = await MnemicDatabaseExtensions.OpenRemoteAsync(
    Environment.GetEnvironmentVariable("MNEMIC_URL")!,
    options => { });

try {
    await shop.ExecuteAsync("""
        INSERT INTO [Shop].[Products]
          ([Sku]: 'ELE-2001', [Name]: 'Aurora headphones', [Price]: 2490, [Stock]: 12)
        """);
} catch (MqlException failure) when (failure.Code == "UNIQUE_VIOLATION") {
    Console.WriteLine($"{failure.Class} / {failure.Code}");
}
```

It prints:

```text
User / UNIQUE_VIOLATION
```

## Catch a refused sign-in

A user name or password the server refuses throws `MqlException` too, of class `User` and code [`AUTHENTICATION_FAILED`](../../MqlReference/errors.md#authentication_failed), when the database opens. Here the program gives `MNEMIC_URL`'s user a wrong password:

```csharp
using Mnemic.Abstractions.Errors;
using Mnemic.Client.Remote;

var url = new UriBuilder(Environment.GetEnvironmentVariable("MNEMIC_URL")!) {
    Password = "not-the-password",
};

try {
    await using var refused = await MnemicDatabaseExtensions.OpenRemoteAsync(
        url.Uri.AbsoluteUri,
        options => { });
} catch (MqlException failure) when (failure.Code == "AUTHENTICATION_FAILED") {
    Console.WriteLine($"{failure.Class} / {failure.Code}");
}
```

It prints:

```text
User / AUTHENTICATION_FAILED
```

## The client's exceptions

The client throws these exceptions, each for its own kind of failure:

| Exception | What failed | Its members |
|---|---|---|
| `MqlException` | The server refused a statement or the sign-in, ended a subscription, or ended the session, which fails every later statement with `Cancellation` and `SESSION_TERMINATED`, or with `Transient` and [`SESSION_ENDED`](../../MqlReference/errors.md#session_ended) where a server plugin ended it. | `Class` and `Code` to decide by, `Message` for people, and `SessionEndReason`, the reason the plugin gave, on a `SESSION_ENDED`. |
| `TransactionOutcomeUnknownException` | A commit's outcome is unknown, so it may have committed: an error the server marked with its transaction, a `COMMIT` answered `COMMIT_OUTCOME_UNKNOWN`, or, with `ReportUnknownCommitOutcomes`, a connection that ended after a write was sent ([unknown commit outcomes](transactions.md#unknown-commit-outcomes)). | `TransactionId` for the transaction, `Class` and `Code` as for the `MqlException` it is, and `InnerException` for the connection's failure when no answer came. |
| `MqlBatchException` | A statement of a batch, or its `COMMIT`, failed, and nothing of the batch committed but what its statements commit by themselves ([batches](transactions.md#batches)). A `COMMIT` whose outcome is unknown throws `TransactionOutcomeUnknownException` or `IOException` instead. | `StatementIndex` for the statement's position, `CompletedResults` for the answers before it, and `InnerException` for the failure. |
| `InsertManyPartialException<TKey, TDocument>` | A document of `InsertManyAsync` failed after the ones before it were inserted ([inserting](documents.md#inserting)). | `InsertedCount` and `Inserted` for the documents inserted, `FailedIndex` for the one that failed, `InDoubtCount` for those whose outcome is unknown, and `InnerException` for the failure. |
| `SchemaMismatchException` | A registered class does not describe its collection, or the database is not at the schema level the options require, when it opens ([new and existing collections](types.md#new-and-existing-collections)). Or a row does not have the shape of the class `QueryAsync<T>` reads it into ([a row of another shape](types.md#a-row-of-another-shape)). | `Message`, which names the field where the registration or the row differs. |
| `TransactionCleanupException` | A transaction failed, and what followed it failed too: a `ROLLBACK`, settling the rows the attempt left unread, opening a new connection or closing a session it opened ([when a rollback fails](transactions.md#when-a-rollback-fails)). It is an `AggregateException` that answers as the transaction's failure. | `Class` and `Code` for the transaction's failure, null when the server did not answer it, and `InnerExceptions`, the transaction's failure first. |
| `SessionClosedException` | The database closed its session after a failed `ROLLBACK`, or a server plugin ended it, and could not open another without losing what the session held ([when a rollback fails](transactions.md#when-a-rollback-fails)). | `LostState`, what the session held. |
| `ConnectionPoolExhaustedException` | An open found every pooled connection in use for its whole wait, and nothing reached the server ([the pool](pooling.md#sizing-and-waiting)). | `Host`, `Port`, `Database`, `Capacity` and `Waited`. |
| `TimeoutException` | A bound of the client's passed while the connection opened: its TCP connection, its TLS handshake or the server's answer to its `Connect` ([timeouts](connecting.md#timeouts-and-the-heartbeat)). | `Message`. |
| `OperationCanceledException` | The call's cancellation token stopped it, and nothing of it took effect ([cancellation](cancellation.md)). | `CancellationToken`. |
| `IOException` | The connection ended before the answer, so a write's outcome is unknown, unless the database reports it as a `TransactionOutcomeUnknownException` ([unknown commit outcomes](transactions.md#unknown-commit-outcomes)), or a cancelled statement's answer did not arrive within its grace. One whose `InnerException` is an `InvalidDataException` is a frame the protocol forbids, on which the client closed the connection. A call on a connection that had already ended throws one too, whose message says so. An open the server ended after the TLS handshake, before it answered the `Connect`, says that a server requiring a client certificate ends a connection that way ([troubleshooting](../../troubleshooting.md#the-connection-ends-after-the-tls-handshake)). | `InnerException`, the cause. |
| `AuthenticationException` | The TLS handshake failed: the certificate has another fingerprint than the URL names, or no authority the system trusts issued it for the host ([connecting](connecting.md#a-certificate-an-authority-issued)). Over TLS 1.2 it also means that the server refused the client's certificate or its lack of one. | `InnerException`, the cause. |
| `SocketException` | No address of the host accepted a TCP connection, as when no server listens on the port. | `SocketErrorCode`. |
| `ArgumentException` | The client refused something before sending it: a connection string outside the grammar, or text that is not strict UTF-8. | `ParamName`. |
| `InvalidOperationException` | The client cannot do what it was asked. It cannot map a property of a type it does not know ([how properties become fields](types.md#how-properties-become-fields)), or use TLS options that contradict the URL ([a server's own certificate](connecting.md#a-servers-own-certificate)). Nor can it read a NULL column into a value type that holds no null, or read rows a failed transaction attempt left unread ([when transactions collide](transactions.md#when-transactions-collide)). | `Message`. |
| `NotSupportedException` | A LINQ query the client cannot translate into MQL, or a synchronous method such as `ToList` ([LINQ](queries.md#linq)). | `Message`. |
| `ObjectDisposedException` | A call on a database or a client that was disposed. | `ObjectName`. |

## What to retry

`TransactionOptions.IsRetryable` tells whether a failure is one a [transaction function](transactions.md#when-transactions-collide) runs again on, a `TransactionCleanupException` by its transaction's failure. A failure of class `Transient`, `Conflict` or `ResourcePressure` is one to run the whole transaction again on, and any other is not ([retrying transactions](../conventions.md#retrying-transactions)), nor is a `TransactionOutcomeUnknownException` of any class.

A server plugin can end a session, as one does before maintenance of its server. The session then fails every statement it had not run with `Transient` and `SESSION_ENDED`, and `SessionEndReason` names the plugin's reason, such as `MAINTENANCE`. None of those statements ran, and none was sent inside a transaction. A transaction the session held committed or rolled back first. One the server had already rolled back failed its statements with `TX_ABORTED` until your `ROLLBACK`. So you send them again on a new connection, and a transaction whose `BEGIN TRANSACTION` failed this way runs again whole ([sessions a server plugin ends](../../Protocol/connection.md#sessions-a-server-plugin-ends)).

The pool never hands the ended connection out again, and a transaction function runs on a new one by itself. A database opened with `OpenRemoteAsync` opens a new session from its pool for its next call, so a retry on the same `MnemicDatabase` runs there. If the ended session changed settings with `SET`, held a subscription or joined a transaction, every later call throws `SessionClosedException` instead, as [when a rollback fails](transactions.md#when-a-rollback-fails).

A session that did not end within the grace period the plugin gave is terminated. Its running statement fails with `Cancellation` and `CANCELLED`, and its transaction rolls back. Every later statement fails with `Cancellation` and `SESSION_TERMINATED`, whose message names the reason. That is no failure to retry, as for a session ended by a drop of its database. The `error.type` of an operation's [span](telemetry.md#spans) names each failure as every client does.

## See also

- [Errors](../../MqlReference/errors.md) in the MQL reference: every error code, what it means and whether to retry.
- [Transactions](transactions.md): what a transaction's failures mean for its writes.
- [Troubleshooting](../../troubleshooting.md): the messages a first program meets and their fixes.
