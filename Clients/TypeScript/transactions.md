# Transactions

Run several statements as one transaction with `transaction`, which commits when your function returns and runs it again when transactions collide.

These examples run on the sample database your [README](README.md#the-examples-collections) created.

## Run a transaction

`transaction` runs your function between `BEGIN TRANSACTION` and `COMMIT`. This program places an order and its line together, under a new id on every run:

```ts
import { createClient, guid, mql } from '@mnemic/client';

await using shop = createClient(process.env['MNEMIC_URL'] ?? '');

const order = guid(crypto.randomUUID());
await shop.transaction(async (tx) => {
  await tx.execute(mql`INSERT INTO [Shop].[Orders]
  ([Id]: ${order}, [CustomerId]: ${2})`);
  await tx.execute(mql`INSERT INTO [Shop].[Lines]
  ([OrderId]: ${order}, [Sku]: ${'CMP-1101'}, [Quantity]: ${1}, [UnitPrice]: 1490)`);
});

const [lines] = await shop.query(mql`FROM [Shop].[Lines]
WHERE [OrderId] = ${order}
SELECT COUNT(*) AS [Count]`).all();
console.log(`The order and its ${String(lines?.['Count'])} line committed together.`);

// Delete the order and its line, so the sample stays as the README made it.
await shop.execute(mql`DELETE FROM [Shop].[Lines]
WHERE [OrderId] = ${order}`);
await shop.execute(mql`DELETE FROM [Shop].[Orders]
WHERE [Id] = ${order}`);
```

It prints:

```text
The order and its 1 line committed together.
```

The client sends `COMMIT` once the function returned and every statement it started succeeded. When the function throws, or any of its statements failed on the server, even one the function caught, the client sends `ROLLBACK`. Nothing the function wrote commits, and the client throws what the function threw, or, when it threw nothing, the first statement's failure.

A transaction reads at `SNAPSHOT`, the default: every read sees one snapshot pinned at `BEGIN`, plus the transaction's own writes ([what a server transaction gets](../../MqlReference/transactions.md#what-a-server-transaction-gets)). A reader that falls too far behind fails with [`SNAPSHOT_TOO_OLD`](../../MqlReference/errors.md#snapshot_too_old), a `Conflict` that `transaction` runs again.

### Details

- A statement the client refused before sending it, such as one with a `bigint` outside the INT64 range, reached no session. It is the function's own failure when the function throws it, and it stops no commit when the function catches it.
- The client sends `ROLLBACK` only while the session still holds the transaction, as the server's last answer reports it. A refused `COMMIT` has already ended the transaction, and a connection that ended has rolled it back.
- A `ROLLBACK` lost with its connection is no failure of its own, since the end of a session rolls its transaction back.
- When the server answers a `ROLLBACK` with an error, the client closes the connection, whose end rolls the transaction back. It throws a `MnemicRollbackFailedError`, an `AggregateError` whose `errors` hold the failure first and the rollback's after it, also as its `failure` and its `rollback`. Its `cause` is the failure.
- A `MnemicRollbackFailedError` answers as the failure would: its `errorClass` and `code` are the failure's, `null` when the server reported none, and `isRetryableError` judges it by the failure.

## When transactions collide

Two transactions that write the same data at once cannot both commit: the second is refused with an error of class `Conflict`, such as [`TX_CONFLICT_FWW`](../../MqlReference/errors.md#tx_conflict_fww). The client then runs your whole function again. One failure decides each attempt, as in every Mnemic client ([retrying transactions](../conventions.md#retrying-transactions)), and that failure decides what `transaction` does next:

| The failure that decides the attempt | What `transaction` does |
|---|---|
| A `MnemicError` of class `Conflict`, `Transient` or `ResourcePressure` | Waits a short random time and runs the function again, up to `maxAttempts` attempts in all. |
| A `MnemicError` of any other class, such as [`TX_ABORTED`](../../MqlReference/errors.md#tx_aborted), whose class is `User` | Throws it at once. |
| The end of the connection before the `COMMIT` was written: a `MnemicConnectionError`, or the [`SESSION_TERMINATED`](../../MqlReference/errors.md#session_terminated) error | Runs the function again on a new connection, since a session that ends rolls its transaction back. |
| A `MnemicConnectionError` whose `outcome` is `unknown`, after the `COMMIT` was written | Throws it, since the transaction may have committed. A client of [several servers](several-servers.md#when-the-outcome-is-unknown) asks first what became of it. |
| The function's own error of no retryable class, such as a `TypeError` or its signal's `AbortError` | Throws it at once. |
| A `MnemicRollbackFailedError` | Throws it at once. |
| [`ROLLBACK_CLEANUP_FAILED`](../../MqlReference/errors.md#engine-faults), an engine fault, from any statement of the attempt | Throws it at once, since the database then refuses ordinary statements until it is reopened ([health](../../MqlReference/health.md)). |

The function may therefore run more than once. So read what it decides on inside the transaction. What it writes over another connection, such as a batch run on the pool, is no part of the transaction: it stays saved, and is written again. Leave such writes, and effects outside the database such as sending an email, until it returned:

```ts
import { createClient, mql } from '@mnemic/client';

await using shop = createClient(process.env['MNEMIC_URL'] ?? '');

const reserved = await shop.transaction(
  async (tx) => {
    const [product] = await tx.query(mql`FROM [Shop].[Products]
WHERE [Sku] = ${'CMP-1102'}
SELECT [Stock]`).all();
    const stock = Number(product?.['Stock'] ?? 0);
    if (stock < 1) {
      return false;
    }
    await tx.execute(mql`UPDATE [Shop].[Products]
SET ([Stock]: ${stock - 1})
WHERE [Sku] = ${'CMP-1102'}`);
    return true;
  },
  { isolation: 'serializable', retry: { maxAttempts: 10, initialDelay: 20, maxDelay: 500 } },
);
console.log(reserved ? 'Reserved one mouse.' : 'The mice are sold out.');

// Put the reserved mouse back.
if (reserved) {
  await shop.execute(`UPDATE [Shop].[Products]
SET ([Stock]: [Stock] + 1)
WHERE [Sku] = 'CMP-1102'`);
}
```

It prints:

```text
Reserved one mouse.
```

### Details

- The first wait is a random time from zero up to `initialDelay` milliseconds, 20 by default. The ceiling doubles with each attempt, to at most `maxDelay`, 1,000 by default. After `maxAttempts` attempts, 5 by default, the client throws the last failure. `retry: false` runs the function once.
- `isolation` is `snapshot`, `SNAPSHOT`, the default, which `BEGIN TRANSACTION` gives when no isolation is named ([what a server transaction gets](../../MqlReference/transactions.md#what-a-server-transaction-gets)), or `serializable`. A serializable transaction's `COMMIT` can also fail with a `Conflict` that a retry cures ([isolation levels](../../MqlReference/transactions.md#isolation-levels)).
- A client of several servers counts only the attempts that ended in a `Conflict` or a `ResourcePressure`. While the servers change it runs the function again for up to `selectTimeoutMs`, however often that is ([what runs again](several-servers.md#when-the-outcome-is-unknown)).
- `isRetryableError` tells whether a failure is of a class the client retries: `Transient`, `Conflict` or `ResourcePressure`.
- The function may end the transaction itself, with a `COMMIT` or `ROLLBACK` statement. The client then sends no `COMMIT` of its own and never runs the function again, whatever fails after it, and the promise settles as the function's did.
- When the function threw an error, that error is what the client throws once it stops.
- On a client, the transaction runs on one leased connection, which it keeps between attempts until the connection ends.
- On a connection or a lease, the transaction runs on that connection, and every statement sent on it meanwhile belongs to the transaction. Neither has another connection, so each throws a failure that would need one. A lease's transaction ends when the lease is released ([the pool](pooling.md#leasing-a-connection)).

## Batches

`batch` runs a list of statements as one transaction in about three round trips: `BEGIN TRANSACTION` and its answer, then every statement sent at once, then `COMMIT` once every one of them succeeded. A statement is text, an `mql` template, or text and its parameters:

```ts
import { createClient, MnemicBatchError, mql } from '@mnemic/client';

await using shop = createClient(process.env['MNEMIC_URL'] ?? '');

const results = await shop.batch([
  `UPDATE [Shop].[Products]
SET ([Stock]: [Stock] + 10)
WHERE [Sku] = 'CMP-1101'`,
  mql`UPDATE [Shop].[Products]
SET ([Stock]: [Stock] + ${10})
WHERE [Sku] = ${'CMP-1102'}`,
  [
    `UPDATE [Shop].[Products]
SET ([Stock]: [Stock] + @more)
WHERE [Sku] = @sku`,
    { more: 10, sku: 'ELE-2001' },
  ],
]);
console.log(results.map((result) => result.affectedCount));

try {
  await shop.batch([
    `UPDATE [Shop].[Products]
SET ([Stock]: [Stock] + 1)
WHERE [Sku] = 'HOM-3002'`,
    `INSERT INTO [Shop].[Products]
  ([Sku]: 'ELE-2001', [Name]: 'Again', [Price]: 1, [Stock]: 1)`,
  ]);
} catch (error) {
  if (error instanceof MnemicBatchError) {
    console.log(`Statement ${error.index} failed, so nothing committed.`);
  }
}

// Take back what the first batch added.
await shop.execute(`UPDATE [Shop].[Products]
SET ([Stock]: [Stock] - 10)
WHERE [Sku] IN ('CMP-1101', 'CMP-1102', 'ELE-2001')`);
```

It prints:

```text
[ 1n, 1n, 1n ]
Statement 1 failed, so nothing committed.
```

The first statement that fails stops the batch: the client cancels the statements still unanswered, rolls the transaction back and throws `MnemicBatchError`. Its `index` names the failing statement, `-1` for `BEGIN TRANSACTION` and the number of statements for `COMMIT`. Its `results` hold the answers before it, and its `cause` is the failure.

A `COMMIT`, a `ROLLBACK` or a `BEGIN TRANSACTION` among your statements is sent only once every statement before it succeeded, and nothing behind it before it succeeded too. When your statements ended the transaction themselves, `batch` sends no `COMMIT` of its own. Once a `COMMIT` of yours succeeded, its work stays saved. Whatever stops the batch later throws a `MnemicBatchError` with the answers up to there, also an aborted `signal`, whose reason is then the `cause`. So do not run the whole batch again ([the rule](../conventions.md#batches-that-end-their-transaction-themselves)).

A batch does not run again on its own, except on a client of [several servers](several-servers.md#when-the-outcome-is-unknown), which sends one again that certainly had no effect. A batch whose statements may commit by themselves is sent again only when nothing of it was written. That is each batch with a statement that begins with another word than `FROM`, `WITH`, `INSERT`, `UPDATE`, `REPLACE`, `DELETE`, `SEAL` or `UNSEAL`, such as a `COMMIT` or a `GRANT` ([why](../server-groups.md#what-is-sent-again)). What such a statement committed stays committed, also when the batch throws `MnemicBatchError`.

## Unknown commit outcomes

A `MnemicTransactionOutcomeUnknownError` says that a commit may have committed: running the work again may apply it twice. It is a `MnemicError` with the class and the code the server answered, so code that decides by the code goes on doing so. Its `txId` names the transaction. The client throws it for a `COMMIT` answered with [`COMMIT_OUTCOME_UNKNOWN`](../../MqlReference/errors.md#commit_outcome_unknown), and for an error the server marked with the transaction it left in doubt. A statement asks for that mark with the `reportCommitOutcome` option. A batch throws it in place of its `MnemicBatchError`, which says that nothing committed. `transaction` never runs its work again after one, and `isRetryableError` says no.

A `COMMIT` written whose answer never came, as when the connection ended, throws a `MnemicConnectionError` whose `outcome` is `unknown`. Give `connect` or `createClient` the option `reportUnknownCommitOutcomes: true`, and it throws a `MnemicTransactionOutcomeUnknownError` instead. Its class is `Cancellation`, its code `COMMIT_OUTCOME_UNKNOWN`, and its `cause` the connection's failure. Servers of the 1.0 releases refuse the requests the option sends with [`MALFORMED_REQUEST`](../../MqlReference/errors.md#malformed_request), so set it only against a server of a later release.

A batch throws that failure too, never a `MnemicBatchError`. Its message says that the outcome of the commit is unknown and that running the batch again may apply it twice. When the statements end the batch's transaction themselves and begin another, `txId` names the one the last `COMMIT` was sent into. What the server says of it speaks of that transaction alone: when it did not commit, what an earlier `COMMIT` of yours saved is saved all the same. A `COMMIT` among the statements whose answer never came names none, so it throws the `MnemicConnectionError` with the option too ([batches](../conventions.md#batches)).

With the option, every request asks the server whether its failure left a commit in doubt. Every statement you send outside a transaction also names a fresh transaction, unless another request of the same connection still awaits its answer, since that one could begin or end a transaction before the statement runs. So a write outside a transaction whose connection ended before the last of its answer is reported by the transaction it named, also when you had read some of its rows. One sent beside another request is reported by the connection's failure. A read whose connection ended is reported as unknown as well, since the client does not tell reads from writes. No commit carries its id.

On a server without a commit participant, the id is for correlation and logs: no row carries it. To learn whether the write took effect, check your data by an idempotency key of your own ([unknown commit outcomes](../conventions.md#unknown-commit-outcomes)).

## Distributed transactions

A transaction can span several connections of one user. `BEGIN TRANSACTION` answers with the transaction's id, a GUID. Another connection names that id in `JOIN TRANSACTION` to run its statements in the same transaction, and only the connection that began the transaction commits it, once for all of them ([distributed transactions](../../MqlReference/transactions.md#distributed-cross-connection-transactions)). The id is also how the server names the transaction in `[Mnemic].[Transactions]` and `[Mnemic].[Locks]` and in the messages of its conflicts.

`execute` returns the id as `txId`, the GUID's text, for `BEGIN TRANSACTION` and for `JOIN TRANSACTION`. The `Transaction` a `transaction` function receives holds its attempt's as `txId`, and an attempt run again is a new transaction, with an id of its own. `JOIN TRANSACTION @id` takes the id as a `GUID` parameter, which `guid` makes of the text. The text bound as it is would be a `STRING`, which `JOIN TRANSACTION` refuses with [`TYPE_MISMATCH`](../../MqlReference/errors.md#type_mismatch).

Each side is a session of its own, so each runs on a connection or a lease of its own. Here one places an order and the other adds its line, in one transaction:

```ts
import { createClient, guid, mql, SessionState } from '@mnemic/client';

await using shop = createClient(process.env['MNEMIC_URL'] ?? '');

await using creator = await shop.acquire();
await using joiner = await shop.acquire();

const { txId } = await creator.execute('BEGIN TRANSACTION');
if (txId === null) {
  throw new Error('BEGIN TRANSACTION answered without its transaction id');
}
const order = guid(crypto.randomUUID());
await creator.execute(
  `INSERT INTO [Shop].[Orders]
  ([Id]: @id, [CustomerId]: 3)`,
  { id: order },
);

const joined = await joiner.execute('JOIN TRANSACTION @id', { id: guid(txId) });
const inTransaction = (): boolean => (joiner.sessionState & SessionState.JoinedTransaction) !== 0;
const same = joined.txId === txId;
console.log(`same transaction: ${String(same)}, joined: ${String(inTransaction())}`);
await joiner.execute(
  `INSERT INTO [Shop].[Lines]
  ([OrderId]: @order, [Sku]: 'CMP-1102', [Quantity]: 1, [UnitPrice]: 690)`,
  { order },
);

await creator.execute('COMMIT');
await joiner.reset();
console.log(`joined after the reset: ${String(inTransaction())}`);

// Delete the order and its line, so the sample stays as the README made it.
await shop.execute(mql`DELETE FROM [Shop].[Lines]
WHERE [OrderId] = ${order}`);
await shop.execute(mql`DELETE FROM [Shop].[Orders]
WHERE [Id] = ${order}`);
```

It prints:

```text
same transaction: true, joined: true
joined after the reset: false
```

The joiner's `execute` returns the id as its `txId` too, and its session then holds `SessionState.JoinedTransaction`. Only the creator ends the transaction: a joiner's own `COMMIT` or `ROLLBACK` is refused with [`INVALID_TRANSACTION_STATE`](../../MqlReference/errors.md#invalid_transaction_state). A write that fails on a joining connection makes the transaction abort-only for every connection, so the creator's `COMMIT` is refused.

A statement the joiner sends after the creator's `COMMIT` or `ROLLBACK` is refused with a message that names the outcome, and so is every later one until the joiner leaves the transaction. Its `ROLLBACK` ends its part. `reset()` leaves the transaction, as above, without ending it when the creator has not, as a lease's reset does when it is released. A joiner that disconnects leaves the transaction to its creator, and a creator that disconnects rolls it back.

## See also

- [Transactions](../../MqlReference/transactions.md) — `BEGIN`, `COMMIT`, isolation and distributed transactions in MQL.
- [Retrying transactions](../conventions.md#retrying-transactions) — the retry rule every client shares.
- [Batches](../conventions.md#batches) — what every client does with a batch, including an empty one.
- [Errors](errors.md) — the errors a transaction rejects with, and what to retry.
- [The pool](pooling.md) — the lease a transaction runs on.
