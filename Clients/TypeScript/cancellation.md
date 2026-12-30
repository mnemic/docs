# Cancellation

Stop a statement that runs too long: an `AbortSignal` in a statement's options stops the statement when the signal aborts.

These examples run on the sample database your [README](README.md#the-examples-collections) created.

## Give a statement a timeout

```ts
import { createClient } from '@mnemic/client';

await using shop = createClient(process.env['MNEMIC_URL'] ?? '');

const count = `FROM SERIES 0 TO 2000000000 [s]
WHERE [Value] < 0
SELECT COUNT(*) AS [Count]`;
try {
  await shop.query(count, undefined, { signal: AbortSignal.timeout(200) }).all();
} catch (error) {
  console.log((error as Error).name);
}
```

It prints:

```text
TimeoutError
```

The statement rejects with the signal's reason, here a `TimeoutError`. A statement still waiting to be sent is withdrawn and never sent. One the server already runs is cancelled there, and the connection carries on with the next statement.

## A write that completed is not cancelled

A cancel can reach the server after a statement ran to completion. The server then answers with the statement's outcome, and the client reports that outcome rather than the cancellation. A write that committed returns its result, and a `RETURNING`'s rows arrive as a result, so a committed write is never reported cancelled. A query's rows stop with the cancellation, and the rows read before it are not a result.

Until its answer ends, a cancelled statement's rows are held, since they may still be the statement's outcome. Two bounds keep a cancelled statement from holding its connection without end:

- `cancelledRowsLimit` bounds the rows held, 1 MiB by default. It counts the rows received and still undelivered to the application, including those that waited unread before the cancel. Rows past it close the connection, and the statement rejects with `MnemicConnectionError`, reason `cancelled-rows-limit`, whose `outcome` is `unknown`.
- The connection's `cancellationGrace` bounds the wait for the answer, 5,000 milliseconds by default. An answer that does not arrive in time closes the connection, since nothing then tells what the statement did. The statement rejects with `MnemicConnectionError`, whose `outcome` is `unknown`.

## A promise nobody awaits

A statement whose promise the application stops awaiting is not cancelled, since nothing tells the client that no one waits:

- `execute` and `all()` still read the answer to its end in the background, so the connection stays usable, and the outcome reaches no one.
- A query's result that is neither read nor closed keeps its rows waiting. Once its buffer is full, the connection stops reading until the result is read or closed, as it does for a slow reader. Leaving its loop or `await using` closes it.

So send a write whose outcome matters with a signal, such as `AbortSignal.timeout()`. The application then learns whether it committed, that it was cancelled, or that its outcome is unknown:

```ts
import { createClient } from '@mnemic/client';

await using shop = createClient(process.env['MNEMIC_URL'] ?? '');

const sell = `UPDATE [Shop].[Products]
SET ([Stock]: [Stock] - 1)
WHERE [Sku] = 'ELE-2001'`;
const result = await shop.execute(sell, undefined, { signal: AbortSignal.timeout(5_000) });
console.log(`${String(result.affectedCount)} product sold`);

// Put the sold pair back.
await shop.execute(`UPDATE [Shop].[Products]
SET ([Stock]: [Stock] + 1)
WHERE [Sku] = 'ELE-2001'`);
```

It prints:

```text
1 product sold
```

## Transactions and batches

`transaction` and `batch` take a `signal` too. Aborting it cancels the statement running, rolls the transaction back and rejects with the signal's reason:

```ts
import { createClient } from '@mnemic/client';

await using shop = createClient(process.env['MNEMIC_URL'] ?? '');

const controller = new AbortController();
const restock = `UPDATE [Shop].[Products]
SET ([Stock]: [Stock] + 1)
WHERE [Sku] = 'ELE-2001'`;
const batch = shop.batch([restock], { signal: controller.signal });
controller.abort();
await batch.catch((error: unknown) => {
  console.log((error as Error).name);
});
```

It prints:

```text
AbortError
```

- When the last `COMMIT`, the one the client sends, still succeeded, the call succeeds.
- When a `COMMIT` got no answer, the call rejects with [that failure](transactions.md#unknown-commit-outcomes).
- When a `COMMIT` among your own statements of a batch had succeeded, its work is saved. The batch then rejects with a `MnemicBatchError` whose `cause` is the signal's reason ([batches](transactions.md#batches)).
- When the batch stopped at a statement outside a transaction, as behind a `ROLLBACK` of your own, and that statement got no answer, it may be saved. The batch then rejects with a `MnemicBatchError` whose `cause` is the connection's failure.

## Statement timeouts

A signal is the application's own deadline. The server enforces one as well: `SET STATEMENT TIMEOUT` on a session, or `OPTION (TIMEOUT …)` on a statement, ends a statement that runs too long with [`CANCELLED`](../../MqlReference/errors.md#cancelled), an error of class `Cancellation` ([statement timeouts](../../MqlReference/cancellation.md)). A setting belongs to its session, so this program sets it on a leased connection:

```ts
import { createClient, MnemicError } from '@mnemic/client';

await using shop = createClient(process.env['MNEMIC_URL'] ?? '');

await using session = await shop.acquire();
await session.execute("SET STATEMENT TIMEOUT '100ms'");
const count = `FROM SERIES 0 TO 2000000000 [s]
WHERE [Value] < 0
SELECT COUNT(*) AS [Count]`;
try {
  await session.query(count).all();
} catch (error) {
  if (!(error instanceof MnemicError)) {
    throw error;
  }
  console.log(error.errorClass, error.code);
}
```

It prints:

```text
Cancellation CANCELLED
```

The server's message says which deadline passed, such as `Statement cancelled: timeout exceeded after 100ms (elapsed 110ms).` The connection carries on with the next statement, and releasing the lease clears the setting ([leasing a connection](pooling.md#leasing-a-connection)).

## See also

- [Timeouts and cancellation](../../MqlReference/cancellation.md) — what a cancel and a statement timeout do on the server.
- [Cancellation in every client](../conventions.md#cancellation) — what every client does with a cancelled statement.
- [Errors](errors.md) — what a cancelled statement rejects with.
