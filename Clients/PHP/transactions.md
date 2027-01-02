# Transactions

Run several statements as one transaction with `runTransaction`, which commits when your function returns and runs it again when the transaction collides with another.

These examples run on the sample database your [README](README.md#the-examples-collections) created.

## Run a transaction

Here an order, its line and the stock it reserves commit together, or not at all. The server gives the order its identifier, which `RETURNING` hands back:

```php title="order.php"
<?php

declare(strict_types=1);

use Mnemic\Connection;
use Mnemic\Transaction;
use Mnemic\Uuid;

require __DIR__ . '/vendor/autoload.php';

$shop = Connection::connect((string) getenv('MNEMIC_URL'));
$order = $shop->runTransaction(static function (Transaction $tx): Uuid {
    $placed = $tx->query(
        'INSERT INTO [Shop].[Orders] ([CustomerId]: @customer)
        RETURNING [Id]',
        ['customer' => 2],
    )->toList();
    $tx->execute(
        'INSERT INTO [Shop].[Lines]
        ([OrderId]: @order, [Sku]: @sku, [Quantity]: 1, [UnitPrice]: 540)',
        ['order' => $placed[0]['Id'], 'sku' => 'HOM-3001'],
    );
    $tx->execute(
        'UPDATE [Shop].[Products]
        SET ([Stock]: [Stock] - 1)
        WHERE [Sku] = @sku',
        ['sku' => 'HOM-3001'],
    );
    return $placed[0]['Id'];
});
$lines = $shop->query(
    'FROM [Shop].[Lines]
    WHERE [OrderId] = @order
    SELECT COUNT(*) AS [Count]',
    ['order' => $order],
)->toList()[0]['Count'];
echo 'Placed an order of ', $lines, " line\n";
// Delete the order and its line, so the sample stays as the README made it.
$shop->execute(
    'DELETE FROM [Shop].[Lines]
    WHERE [OrderId] = @order',
    ['order' => $order],
);
$shop->execute(
    'DELETE FROM [Shop].[Orders]
    WHERE [Id] = @order',
    ['order' => $order],
);
// Put the reserved coffee set back.
$shop->execute(
    "UPDATE [Shop].[Products]
    SET ([Stock]: [Stock] + 1)
    WHERE [Sku] = 'HOM-3001'",
);
$shop->close();
```

```shell
php order.php
```

It prints:

```text
Placed an order of 1 line
```

The client sends `BEGIN TRANSACTION`, calls your function with the `Transaction` once the server answered, and sends `COMMIT` once the function returned and every statement it sent succeeded. When the function throws, or one of its statements failed, the client sends `ROLLBACK` instead and throws the failure. `runTransaction` returns what the function returned, and the rows of a query the function left unread stay readable after it returned.

A transaction reads at `SNAPSHOT`, the default: every read sees one snapshot pinned at `BEGIN`, plus the transaction's own writes ([what a server transaction gets](../../MqlReference/transactions.md#what-a-server-transaction-gets)). A reader that falls too far behind fails with [`SNAPSHOT_TOO_OLD`](../../MqlReference/errors.md#snapshot_too_old), a `ConflictException` that `runTransaction` runs again.

## When transactions collide

Two transactions that write the same data at once cannot both commit: the second is refused with an error of class `Conflict`, such as [`TX_CONFLICT_FWW`](../../MqlReference/errors.md#tx_conflict_fww). `runTransaction` then runs your whole function again, as the failure that decides the attempt says:

| The failure that decides the attempt | What `runTransaction` does |
|---|---|
| A `ConflictException`, `TransientException` or `ResourcePressureException` | Waits a short random time and runs the function again, up to 5 attempts, then throws the last failure. |
| The connection's end before the `COMMIT` was written | On a pool, runs the function again on a new lease, within the same attempts, or [as long as several servers change](several-servers.md#when-the-outcome-is-unknown). On a connection, throws the failure. |
| A `COMMIT` written and never answered | Throws a `ConnectionLostException`. The `COMMIT` may have committed, so nothing runs again. A pool of several servers [asks what became of it](several-servers.md#when-the-outcome-is-unknown) first. |
| Any of these, when the server answered the attempt's `ROLLBACK` with an error | Closes the connection and throws a `RollbackFailedException`. |
| Any other failure, such as your function's own exception | Throws it at once. |

Every Mnemic client retries by the same rule ([retrying transactions](../conventions.md#retrying-transactions)). The function may therefore run more than once, so it reads what it decides on inside the transaction, and returns what it hands back rather than setting it outside.

What it writes over another connection, such as a batch run on the pool, is no part of the transaction: it stays saved, and is written again. Leave such writes, and effects outside the database such as sending an email, until `runTransaction` returned:

```php title="reserve.php"
<?php

declare(strict_types=1);

use Mnemic\Connection;
use Mnemic\Isolation;
use Mnemic\RetryPolicy;
use Mnemic\Transaction;
use Mnemic\TransactionOptions;

require __DIR__ . '/vendor/autoload.php';

$shop = Connection::connect((string) getenv('MNEMIC_URL'));
$retries = new RetryPolicy(maxAttempts: 10, initialDelay: 0.02, maxDelay: 0.5);
$options = new TransactionOptions(Isolation::Serializable, $retries);
$reserved = $shop->runTransaction(static function (Transaction $tx): bool {
    $stock = $tx->query(
        'FROM [Shop].[Products]
        WHERE [Sku] = @sku
        SELECT [Stock]',
        ['sku' => 'HOM-3001'],
    )->toList()[0]['Stock'];
    if ($stock < 1) {
        return false;
    }
    $tx->execute(
        'UPDATE [Shop].[Products]
        SET ([Stock]: @stock)
        WHERE [Sku] = @sku',
        ['stock' => $stock - 1, 'sku' => 'HOM-3001'],
    );
    return true;
}, $options);
echo $reserved ? "Reserved\n" : "Sold out\n";
// Put the reserved coffee set back.
if ($reserved) {
    $shop->execute(
        "UPDATE [Shop].[Products]
        SET ([Stock]: [Stock] + 1)
        WHERE [Sku] = 'HOM-3001'",
    );
}
$shop->close();
```

```shell
php reserve.php
```

It prints:

```text
Reserved
```

`Isolation::Serializable` also checks at `COMMIT` that nothing the transaction read has changed. Its `COMMIT` can then fail with [`TX_CONFLICT_SERIALIZABLE`](../../MqlReference/errors.md#tx_conflict_serializable), a `Conflict` that a retry cures ([isolation levels](../../MqlReference/transactions.md#isolation-levels)).

### Details

- A `RetryPolicy` waits a random time up to `initialDelay` seconds, 0.02 by default, after the first failed attempt. The ceiling doubles after each attempt up to `maxDelay`, 1 second by default. `maxAttempts`, 5 by default, counts the first run, so `maxAttempts: 1` runs the function once. A pool of several servers counts only the attempts that ended in a `Conflict` or a `ResourcePressure`.
- The wait goes through the connection's waiter, so on an event loop it suspends only its fiber. The `CancelHandle` given to `runTransaction` after its options ends the wait and runs nothing again ([cancellation](cancellation.md#transactions-and-batches)).
- One failure decides, and it is the first failure of a statement your function sent, an error the server answered or the connection ending under it. A statement that failed makes the transaction abort-only, so it decides even when your function caught its exception.
- Where no statement failed, the failure that ended the attempt decides: its `BEGIN TRANSACTION`'s, your function's own or its `COMMIT`'s. A `ConflictException` your function throws of its own, or an exception whose previous exception is one, runs it again too.
- A statement the client refuses before sending it aborts nothing. One refused for what it holds, such as a value it cannot bind, is your function's own failure when the function lets it out. One refused because the connection had ended decides as the connection's end.
- The client sends the `ROLLBACK` that ends a failed attempt only while the session holds the transaction, as the answer it read last reports: a refused `COMMIT` already ended it, and a session that ended rolled it back. A `ROLLBACK` lost with its connection is no failure of its own for the same reason.
- A `RollbackFailedException`'s `failure`, also its previous exception, is the attempt's failure, and its `rollback` is the rollback's. Its `errorClass` and `errorCode` are those of the attempt's failure, so `$error->errorClass?->isRetryable()` tells whether a retry could cure it.
- A [`ROLLBACK_CLEANUP_FAILED`](../../MqlReference/errors.md#engine-faults) from any statement of the attempt stops it too, since the database then refuses ordinary statements until it is reopened ([health](../../MqlReference/health.md)).
- On a connection, every statement other fibers send meanwhile belongs to the transaction. On a pool, the function runs on a leased connection of its own ([the pool](pooling.md)).
- Your function may end the transaction itself, with the transaction's `commit()` or `rollback()` or with a `COMMIT` or `ROLLBACK` statement. `runTransaction` then sends no `COMMIT` of its own and never runs your function again, whatever fails after it, and returns or throws what your function did.

## A transaction step by step

`begin` begins a transaction and returns it once the server answered, and `commit` and `rollback` end it, without running anything again:

```php title="restock.php"
<?php

declare(strict_types=1);

use Mnemic\Connection;
use Mnemic\Exception\InvalidOperationException;

require __DIR__ . '/vendor/autoload.php';

$shop = Connection::connect((string) getenv('MNEMIC_URL'));
$tx = $shop->begin();
try {
    $tx->execute(
        "UPDATE [Shop].[Products]
        SET ([Stock]: [Stock] + 5)
        WHERE [Sku] = 'HOM-3001'",
    );
    $tx->commit();
} finally {
    $tx->rollback();
}
try {
    $tx->execute('FROM [Shop].[Products]');
} catch (InvalidOperationException $error) {
    echo $error->getMessage(), "\n";
}
// Take the five back.
$shop->execute(
    "UPDATE [Shop].[Products]
    SET ([Stock]: [Stock] - 5)
    WHERE [Sku] = 'HOM-3001'",
);
$shop->close();
```

```shell
php restock.php
```

It prints:

```text
The transaction ended; its handle runs no statement.
```

### Details

- The transaction's statements are sent only behind its successful `BEGIN`, and `commit` sends `COMMIT` only once every one of them succeeded.
- After a failed statement, `commit` rolls back instead and throws that failure, which it keeps even when the program caught it. When that `ROLLBACK` was written and failed too, it closes the connection and throws a `RollbackFailedException`, as `runTransaction` does.
- A transaction that ended refuses statements with an `InvalidOperationException`. `rollback` after its end does nothing and sends nothing, so a `finally` always calls it.
- End it with `commit` or `rollback`, never with a `COMMIT` or `ROLLBACK` sent as text. On a connection that other callers share, another transaction may have begun since, and the handle could then end that one. Give each caller a lease of its own ([the pool](pooling.md#leasing-a-connection)).
- A transaction dropped while open is rolled back, by a `ROLLBACK` written as it is dropped, whose answer the statement that runs on the connection next reads first. One that fails closes the connection before that statement's answer is delivered.
- `isActive()` says whether the transaction is still open, and `id()` is its identifier, which another connection joins it by ([distributed transactions](#distributed-transactions)).
- A transaction begun on a lease ends when the lease is released ([the pool](pooling.md#leasing-a-connection)).

## Batches

`batch` runs a list of statements as one transaction in about three round trips: `BEGIN TRANSACTION` and its answer, then every statement sent at once, then `COMMIT` once every one of them succeeded. A statement is text, or a `Statement` with its parameters:

```php title="batch.php"
<?php

declare(strict_types=1);

use Mnemic\Connection;
use Mnemic\Exception\BatchException;
use Mnemic\Exception\ServerException;
use Mnemic\Statement;

require __DIR__ . '/vendor/autoload.php';

$shop = Connection::connect((string) getenv('MNEMIC_URL'));
$outcomes = $shop->batch([
    "INSERT INTO [Shop].[Reviews] ([Sku]: 'HOM-3001', [Stars]: 4)",
    Statement::of(
        'UPDATE [Shop].[Products]
        SET ([Stock]: [Stock] + @more)
        WHERE [Sku] = @sku',
        ['more' => 10, 'sku' => 'HOM-3001'],
    ),
]);
echo $outcomes[0]->affectedCount, ' review and ', $outcomes[1]->affectedCount, " product\n";

try {
    $shop->batch([
        "INSERT INTO [Shop].[Reviews] ([Sku]: 'HOM-3001', [Stars]: 2)",
        "INSERT INTO [Shop].[Products]
        ([Sku]: 'ELE-2001', [Name]: 'Again', [Price]: 1, [Stock]: 0)",
    ]);
} catch (BatchException $stopped) {
    $failure = $stopped->getPrevious();
    $code = $failure instanceof ServerException ? $failure->errorCode : 'no server error';
    echo 'Statement ', $stopped->index, ' failed with ', $code, ", so nothing committed\n";
}
// Delete the review and take the ten back, so the sample stays as the README made it.
$shop->execute(
    "DELETE FROM [Shop].[Reviews]
    WHERE [Sku] = 'HOM-3001'",
);
$shop->execute(
    "UPDATE [Shop].[Products]
    SET ([Stock]: [Stock] - 10)
    WHERE [Sku] = 'HOM-3001'",
);
$shop->close();
```

```shell
php batch.php
```

It prints:

```text
1 review and 1 product
Statement 1 failed with UNIQUE_VIOLATION, so nothing committed
```

### Details

- Every statement is checked before anything is sent, its parameters and its length, which one frame bounds, and one refused stops the batch with a `BatchException` at its index.
- The first statement that fails stops the batch: the client cancels the statements still unanswered, the last first, rolls the transaction back and throws a `BatchException`. Its `index` names the failing statement, its `outcomes` hold the answers before it, and its previous exception is the failure.
- `index` is -1 when `BEGIN TRANSACTION` failed and the number of statements when `COMMIT` did.
- A `COMMIT`, a `ROLLBACK` or a `BEGIN TRANSACTION` among your statements is sent only once every statement before it succeeded, and nothing behind it before it succeeded too. When your statements ended the transaction themselves, `batch` sends no `COMMIT` of its own. Once a `COMMIT` of yours succeeded, its work stays saved. Whatever stops the batch later throws a `BatchException` with the outcomes up to there, also a timeout or a cancellation, which is then its previous exception. So do not run the whole batch again ([the rule](../conventions.md#batches-that-end-their-transaction-themselves)).
- A batch does not run again on its own, except on a pool of [several servers](several-servers.md#when-the-outcome-is-unknown), which sends one again that certainly had no effect. A batch whose statements may commit by themselves is sent again only when nothing of it was written. That is each batch with a statement that begins with another word than `FROM`, `WITH`, `INSERT`, `UPDATE`, `REPLACE`, `DELETE`, `SEAL` or `UNSEAL`, such as a `COMMIT` or a `GRANT` ([why](../server-groups.md#what-is-sent-again)). What such a statement committed stays committed, also when the batch throws a `BatchException`.
- It takes an `Isolation`, a `timeout` and a `CancelHandle` after its statements.
- An empty batch returns an empty list and sends nothing, not even its `BEGIN TRANSACTION`. A pool leases no connection for it, so it returns the empty list also when every connection is leased or the pool is closed, while a lease given back refuses it.

## Unknown commit outcomes

A `TransactionOutcomeUnknownException` says that a commit may have committed: running the work again may apply it twice. It is a `ServerException` with the class and the code the server answered, so code that decides by the code goes on doing so. Its `transactionId` names the transaction. The client throws it for a `COMMIT` answered with [`COMMIT_OUTCOME_UNKNOWN`](../../MqlReference/errors.md#commit_outcome_unknown), and for an error the server marked with the transaction it left in doubt. A statement asks for that mark with `reportCommitOutcome` of its `RequestOptions`. A batch throws it in place of its `BatchException`, which says that nothing committed. `runTransaction` never runs its work again after one, and `isRetryable()` says no.

A `COMMIT` written whose answer never came, as when the connection ended, throws a `ConnectionLostException`. Give `ConnectionOptions` `reportUnknownCommitOutcomes: true`, and it throws a `TransactionOutcomeUnknownException` instead. Its class is `Cancellation`, its code `COMMIT_OUTCOME_UNKNOWN`, and its `getPrevious()` the connection's failure. Servers of the 1.0 releases refuse the requests the option sends with [`MALFORMED_REQUEST`](../../MqlReference/errors.md#malformed_request), so set it only against a server of a later release.

A batch throws that exception too, never a `BatchException`. Its message says that the outcome of the commit is unknown and that running the batch again may apply it twice. When the statements end the batch's transaction themselves and begin another, `transactionId` names the one the last `COMMIT` was sent into. What the server says of it speaks of that transaction alone: when it did not commit, what an earlier `COMMIT` of yours saved is saved all the same. A `COMMIT` among the statements whose answer never came names none, so it throws the `ConnectionLostException` with the option too ([batches](../conventions.md#batches)). The timeout of a batch covers its `COMMIT`.

With the option, every request asks the server whether its failure left a commit in doubt. Every statement you send outside a transaction also names a fresh transaction, unless another request of the same connection still awaits its answer, since that one could begin or end a transaction before the statement runs. So a write outside a transaction whose connection ended before the last of its answer is reported by the transaction it named, also when you had read some of its rows. One sent beside another request is reported by the connection's failure. A read whose connection ended is reported as unknown as well, since the client does not tell reads from writes. No commit carries its id.

On a server without a commit participant, the id is for correlation and logs: no row carries it. To learn whether the write took effect, check your data by an idempotency key of your own ([unknown commit outcomes](../conventions.md#unknown-commit-outcomes)).

## Distributed transactions

A transaction can span several connections of one user. The connection that begins it is its creator, and another joins it with `JOIN TRANSACTION` and the transaction's identifier. The statements of both then belong to the one transaction, which commits once, when the creator commits it ([distributed transactions](../../MqlReference/transactions.md#distributed-cross-connection-transactions)):

```php title="join.php"
<?php

declare(strict_types=1);

use Mnemic\Connection;
use Mnemic\SessionState;

require __DIR__ . '/vendor/autoload.php';

$creator = Connection::connect((string) getenv('MNEMIC_URL'));
$joiner = Connection::connect((string) getenv('MNEMIC_URL'));

$tx = $creator->begin();
try {
    $tx->execute("INSERT INTO [Shop].[Reviews] ([Sku]: 'HOM-3001', [Stars]: 5)");
    $joined = $joiner->execute('JOIN TRANSACTION @id', ['id' => $tx->id()]);
    $same = (string) $joined->transactionId === (string) $tx->id() ? 'yes' : 'no';
    $inside = $joiner->sessionState()->has(SessionState::JOINED_TRANSACTION) ? 'yes' : 'no';
    echo 'Joined the same transaction: ', $same, "\n";
    echo 'The joiner holds it: ', $inside, "\n";
    $joiner->execute(
        'UPDATE [Shop].[Products]
        SET ([Stock]: [Stock] + 1)
        WHERE [Sku] = @sku',
        ['sku' => 'HOM-3001'],
    );
    $tx->commit();
} finally {
    $tx->rollback();
}
$joiner->reset();
$after = $joiner->sessionState()->has(SessionState::JOINED_TRANSACTION) ? 'yes' : 'no';
echo 'The joiner holds it after the reset: ', $after, "\n";
// Delete the review and take the stock back, so the sample stays as the README made it.
$creator->execute(
    "DELETE FROM [Shop].[Reviews]
    WHERE [Sku] = 'HOM-3001'",
);
$creator->execute(
    "UPDATE [Shop].[Products]
    SET ([Stock]: [Stock] - 1)
    WHERE [Sku] = 'HOM-3001'",
);
$joiner->close();
$creator->close();
```

```shell
php join.php
```

It prints:

```text
Joined the same transaction: yes
The joiner holds it: yes
The joiner holds it after the reset: no
```

`$tx->id()` returns the identifier, a `Uuid`, and an `Outcome`'s `transactionId` holds it for a `BEGIN TRANSACTION` or a `JOIN TRANSACTION` run with `execute`. The same identifier names the transaction in `[Mnemic].[Transactions]`, `[Mnemic].[Locks]` and the messages of [`TX_CONFLICT_SERIALIZABLE`](../../MqlReference/errors.md#tx_conflict_serializable) and [`DEADLOCK`](../../MqlReference/errors.md#deadlock) errors.

### Details

- Only the creator ends the transaction: a joiner's `COMMIT` or `ROLLBACK` is refused with [`INVALID_TRANSACTION_STATE`](../../MqlReference/errors.md#invalid_transaction_state).
- A write that fails on a joining connection makes the transaction abort-only for every connection, so the creator's `commit` is refused.
- Once the creator committed or rolled back, the joiner's next statement fails with a `UserException` of code [`INVALID_TRANSACTION_STATE`](../../MqlReference/errors.md#invalid_transaction_state), saying which. The ones after it fail with [`TX_ABORTED`](../../MqlReference/errors.md#tx_aborted), until the joiner leaves the transaction.
- `reset()` leaves the transaction, as above, without ending it when the creator has not, and so does giving back a lease that joined one, whose pool resets its connection.
- A joiner that disconnects leaves the transaction to its creator, and a creator that disconnects rolls it back.

## See also

- [Transactions](../../MqlReference/transactions.md) — `BEGIN`, `COMMIT`, isolation and distributed transactions in MQL
- [Retrying transactions](../conventions.md#retrying-transactions) — the rule every client follows
- [Errors](errors.md) — the exceptions a transaction throws
- [Cancellation](cancellation.md#transactions-and-batches) — timeouts and cancel handles in a transaction
