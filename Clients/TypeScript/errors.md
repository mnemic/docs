# Errors

Catch what a call rejects with, and decide by the error's class and code, never by its message.

These examples run on the sample database your [README](README.md#the-examples-collections) created.

## Catch a refused statement

A statement the server refuses rejects with `MnemicError`. Its `code` names the error and its `errorClass` the kind of failure, such as [`UNIQUE_VIOLATION`](../../MqlReference/errors.md#unique_violation), of class `User`:

```ts
import { createClient, MnemicError } from '@mnemic/client';

await using shop = createClient(process.env['MNEMIC_URL'] ?? '');

try {
  await shop.execute(`INSERT INTO [Shop].[Products]
  ([Sku]: 'ELE-2001', [Name]: 'Aurora headphones', [Price]: 2490, [Stock]: 12)`);
} catch (error) {
  if (!(error instanceof MnemicError) || error.code !== 'UNIQUE_VIOLATION') {
    throw error;
  }
  console.log(`${error.errorClass} ${error.code}: that SKU exists.`);
}
```

It prints:

```text
User UNIQUE_VIOLATION: that SKU exists.
```

Its `message` is the server's text for people, and its `sessionState` is the session-state byte the answer reported, `null` for a failure of the whole session. [Errors](../../MqlReference/errors.md) lists every code with its class.

## Catch a refused sign-in

A sign-in the server refuses rejects `connect`, and a client's call that opens a connection, with a `MnemicError` of class `User` and code [`AUTHENTICATION_FAILED`](../../MqlReference/errors.md#authentication_failed). A wrong password, an unknown or disabled user and too many failed attempts all give the same error, which does not say which ([authentication](../../Protocol/connection.md#authentication)):

```ts
import { connect, MnemicError } from '@mnemic/client';

const url = new URL(process.env['MNEMIC_URL'] ?? '');
url.password = 'not-the-password';

try {
  await connect(url);
} catch (error) {
  if (!(error instanceof MnemicError)) {
    throw error;
  }
  console.log(error.errorClass, error.code);
}
```

It prints:

```text
User AUTHENTICATION_FAILED
```

## The client's errors

The client's own failures are errors of their own classes, each with a `message` for people and the members that say what happened:

| Error | When | Members |
|---|---|---|
| `MnemicConnectionError` | A connection could not be opened or stopped working: the server could not be reached, the TLS handshake or the certificate's fingerprint refused it, a bound passed, the socket failed or the application closed it. | `reason`, such as `connect-failed`, `tls-failed`, `certificate-fingerprint-mismatch`, `timeout` or `closed`. `outcome`, `not-sent` or `unknown`, for a statement it failed. |
| `MnemicTransactionOutcomeUnknownError`, a `MnemicError` | Whether a commit took effect cannot be known ([unknown commit outcomes](transactions.md#unknown-commit-outcomes)). | `txId`, the transaction that may have committed. `cause`, the connection's failure when no answer came. |
| `MnemicSessionEndedError`, a `MnemicError` | A server plugin ended the session for a reason of its own, between statements. None of the statements it failed ran. | `reason`, the plugin's code, such as `MAINTENANCE`. |
| `MnemicProtocolError` | A server frame broke the protocol, which faults the connection. | `category`, the rule the frame broke, and `outcome` for a statement it failed. |
| `MnemicPoolExhaustedError` | A client's lease waited longer than `acquireTimeout` ([the pool](pooling.md#sizing-and-waiting)). | `host`, `port`, `database`, `maxConnections` and `waited`. |
| `MnemicNoServerError` | None of several servers fitted a call within `selectTimeoutMs`, or the addresses given are not of one group ([several servers](several-servers.md#when-no-server-fits)). | `code`, `errorClass`, `waited`, and `servers`, each with its address, state and last failure. |
| `MnemicBatchError` | A batch stopped at its first failure ([batches](transactions.md#batches)). | `index`, `results` and `cause`. |
| `MnemicRollbackFailedError`, an `AggregateError` | A transaction's `ROLLBACK` failed after its failure, so the connection was closed ([transactions](transactions.md#run-a-transaction)). | `errorClass` and `code`, the failure's, `null` when the server reported none. `failure` and `rollback`, also its `errors` in that order. `cause`, the failure. |
| `MnemicUrlError`, a `TypeError` | A connection string breaks the grammar ([the connection string](connecting.md#the-connection-string)). | `rule`, such as `query` or `port`. |
| `MnemicRowShapeError`, a `TypeError` | A row does not have the shape its decoder holds it to ([when a row has another shape](types.md#when-a-row-has-another-shape)). | `path`, where the row first differs, such as `row.Tags[0]`. |

A call or a value the client refuses before anything is sent, such as `undefined` as a parameter or a call on a lease that was released, rejects with a `TypeError` or a `RangeError`. A statement whose signal aborted rejects with the signal's reason, such as an `AbortError` or a `TimeoutError` ([cancellation](cancellation.md)).

## What to retry

An error of class `Transient`, `Conflict` or `ResourcePressure` may succeed when the whole transaction runs again, which `transaction` does on its own ([when transactions collide](transactions.md#when-transactions-collide)). `isRetryableError` tells whether a failure is of such a class. An error of any other class fails the same way again until its cause is fixed.

## See also

- [Errors](../../MqlReference/errors.md) — every code, its class and what to do about it.
- [Retrying transactions](../conventions.md#retrying-transactions) — which failure decides whether a transaction runs again.
- [Transactions](transactions.md) — transactions that run again, batches and distributed transactions.
