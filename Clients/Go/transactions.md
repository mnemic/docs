# Transactions

Run several statements as one unit that commits or rolls back whole, and runs again when it collides with another transaction.

These examples run on the sample database your [README](README.md#the-examples-collections) created.

## Run a transaction

`RunTx` runs a function's statements as one transaction. It commits when the function returns `nil`, rolls back when it returns an error, and runs the function again when the transaction collides with another. This one places an order, adds its line and takes the quantity from the product's stock:

```go title="main.go"
package main

import (
	"context"
	"fmt"
	"log"
	"os"

	mnemic "mnemic.io/go"
)

func main() {
	ctx := context.Background()
	shop, err := mnemic.Connect(ctx, os.Getenv("MNEMIC_URL"))
	if err != nil {
		log.Fatal(err)
	}
	defer shop.Close()

	line := mnemic.NamedArgs{"sku": "CMP-1102", "quantity": int32(2)}
	var order mnemic.UUID
	err = shop.RunTx(ctx, mnemic.TxOptions{}, func(tx *mnemic.Tx) error {
		ids, err := mnemic.QueryAs[mnemic.UUID](ctx, tx, `
			INSERT INTO [Shop].[Orders] ([CustomerId]: 2)
			RETURNING [Id]`)
		if err != nil {
			return err
		}
		order = ids[0]
		if _, err := tx.Exec(ctx, `
			INSERT INTO [Shop].[Lines] ([OrderId]: @order, [Sku]: @sku,
				[Quantity]: @quantity, [UnitPrice]: 690)`,
			line, mnemic.Named("order", order)); err != nil {
			return err
		}
		_, err = tx.Exec(ctx, `
			UPDATE [Shop].[Products]
			SET ([Stock]: [Stock] - @quantity)
			WHERE [Sku] = @sku`,
			line)
		return err
	})
	if err != nil {
		log.Fatal(err)
	}
	fmt.Println("placed an order of", line["quantity"], line["sku"])

	// Cancel the order, which puts the mouse back in stock.
	placed := mnemic.Named("order", order)
	_, err = shop.Batch(ctx, []mnemic.BatchStatement{
		{MQL: `
			DELETE FROM [Shop].[Lines]
			WHERE [OrderId] = @order`, Args: []any{placed}},
		{MQL: `
			DELETE FROM [Shop].[Orders]
			WHERE [Id] = @order`, Args: []any{placed}},
		{MQL: `
			UPDATE [Shop].[Products]
			SET ([Stock]: [Stock] + @quantity)
			WHERE [Sku] = @sku`, Args: []any{line}},
	}, mnemic.BatchOptions{})
	if err != nil {
		log.Fatal(err)
	}
}
```

It prints:

```text
placed an order of 2 CMP-1102
```

The server gives each order a new `[Id]`, which `RETURNING` hands back, and the program cancels the order at its end, so the sample stays as the README made it. The client sends `BEGIN TRANSACTION` and calls the function once the server answered it. It sends `COMMIT` once the function returned `nil`. When the function returns an error, the client sends `ROLLBACK` and `RunTx` returns that error: nothing the function wrote commits.

A statement that failed inside the transaction rolls it back too, even when the function handled its error, since the server's transaction cannot commit after it ([pipelining and transactions](../../Protocol/requests.md#pipelining-and-transactions)).

A transaction reads at `SNAPSHOT`, the default: every read sees one snapshot pinned at `BEGIN`, plus the transaction's own writes ([what a server transaction gets](../../MqlReference/transactions.md#what-a-server-transaction-gets)). A reader that falls too far behind fails with [`SNAPSHOT_TOO_OLD`](../../MqlReference/errors.md#snapshot_too_old), a `Conflict` that `RunTx` runs again.

## When transactions collide

Two transactions that write the same data at once cannot both commit. The second fails with an error of class `Conflict`, such as [`TX_CONFLICT_FWW`](../../MqlReference/errors.md#tx_conflict_fww). `RunTx` then runs the whole function again after a short random wait, up to five attempts by default, and returns the last failure. One failure decides what follows:

| The failure that decides | What `RunTx` does |
|---|---|
| An error of class `Conflict`, `Transient` or `ResourcePressure` | Runs the function again on the same connection, after a random wait. |
| The connection's end before its `COMMIT` was written, or a [`SESSION_TERMINATED`](../../MqlReference/errors.md#session_terminated) or [`SESSION_ENDED`](../../MqlReference/errors.md#session_ended) notice that failed a statement or the `COMMIT` | On a pool, runs the function again on a new lease, within the same attempts. On a connection, returns the failure. |
| An error of any other class, such as `User` | Returns it, and runs nothing again. |
| A `COMMIT` that was written and never answered, or answered with an [unknown outcome](#unknown-commit-outcomes) | Returns the failure and runs nothing again, since the transaction may have committed. |
| A `ROLLBACK` the server answered with an error, or [`ROLLBACK_CLEANUP_FAILED`](../../MqlReference/errors.md#engine-faults) from any statement | Closes the connection, whose end rolls the transaction back, and returns the attempt's failure joined with the rollback's. |

Test a returned failure with `errors.Is` and `errors.As`, which find each failure a joined one holds, such as `errors.Is(err, mnemic.ClassConflict)`. The classes are the retryable ones of [common errors](../../MqlReference/errors.md), and every client decides by the same rules ([retrying transactions](../conventions.md#retrying-transactions)).

On a pool of [several servers](several-servers.md#when-another-server-takes-over), only an attempt that ended in a `Conflict` or a `ResourcePressure` counts among the attempts. One that ended because its server changed or went away has a time instead, 15 seconds by default.

### Details

- The failure that decides is the first failure of a statement the client sent inside the function: an error the server answered, or the connection's end before its answer or while its rows arrived. It decides even when the function handled it, since a statement that fails makes the transaction abort-only.
- Failures count in the order the statements were sent, so a query whose rows end in an error decides over a statement sent after it.
- Without such a failure, the failure that ended the attempt decides: its `BEGIN TRANSACTION`'s, the error the function returned, or its `COMMIT`'s. So a `Conflict` the function returns itself runs it again too.
- A statement the client never sent aborted nothing. One refused for what it holds, such as an argument that is no parameter (`*mnemic.BindingError`) or a statement too long for one frame (`*mnemic.RefusedError`), is the function's own failure when the function returns it. It is never retried, and it is nothing when the function handles it.
- A statement refused because the connection had already ended, such as a `SESSION_TERMINATED` error after the server ended the session, decides as that end when the function returns it. It is nothing when the function handles it.
- The rows of a query cancelled and ended by the server as a prefix failed nothing in the transaction.
- The client sends the `ROLLBACK` that ends a failed attempt only while the session holds the transaction, as the answer it read last reports. A refused `COMMIT` already ended it, and a session that ended rolled it back.
- A `ROLLBACK` lost with its connection did not fail: the end of the session rolled the transaction back. The attempt ends as the failure that decides says, and `RunTx` returns that failure alone.
- On a pool, an error of a retryable class whose connection then ended runs the function again on a new lease, within the same attempts.
- On a connection, every statement other goroutines send on it while `RunTx` runs belongs to the transaction.
- The function may end the transaction itself, with the `Tx`'s `Commit` or `Rollback` or with a `COMMIT` or `ROLLBACK` statement. `RunTx` then sends no `COMMIT` of its own and never runs the function again, whatever fails after it, and returns what the function returned.

## Write a function that may run again

The function may run more than once. So it reads what it decides on inside the transaction, and sets what it hands back afresh on every run. What it writes over another connection, such as a batch run on the pool, is no part of the transaction: it stays saved, and is written again. Such writes, and effects outside the database such as sending an email, wait until `RunTx` returned:

```go title="main.go"
package main

import (
	"context"
	"fmt"
	"log"
	"os"
	"time"

	mnemic "mnemic.io/go"
)

func main() {
	ctx := context.Background()
	shop, err := mnemic.Connect(ctx, os.Getenv("MNEMIC_URL"))
	if err != nil {
		log.Fatal(err)
	}
	defer shop.Close()

	opts := mnemic.TxOptions{
		Isolation: mnemic.IsolationSerializable,
		Retry: mnemic.RetryPolicy{
			MaxAttempts:  10,
			InitialDelay: 20 * time.Millisecond,
			MaxDelay:     500 * time.Millisecond,
		},
	}
	var reserved bool
	err = shop.RunTx(ctx, opts, func(tx *mnemic.Tx) error {
		reserved = false
		stock, err := mnemic.QueryAs[int32](ctx, tx, `
			FROM [Shop].[Products]
			WHERE [Sku] = @sku
			SELECT [Stock]`,
			mnemic.Named("sku", "CMP-1101"))
		if err != nil || stock[0] < 1 {
			return err
		}
		_, err = tx.Exec(ctx, `
			UPDATE [Shop].[Products]
			SET ([Stock]: @stock)
			WHERE [Sku] = @sku`,
			mnemic.NamedArgs{"stock": stock[0] - 1, "sku": "CMP-1101"})
		reserved = err == nil
		return err
	})
	if err != nil {
		log.Fatal(err)
	}
	fmt.Println("reserved:", reserved)

	// Put the reserved keyboard back.
	_, err = shop.Exec(ctx, `
		UPDATE [Shop].[Products]
		SET ([Stock]: [Stock] + 1)
		WHERE [Sku] = 'CMP-1101'`)
	if err != nil {
		log.Fatal(err)
	}
}
```

It prints:

```text
reserved: true
```

`TxOptions` takes the transaction's `Isolation` and its `Retry` policy:

- `Isolation` is `mnemic.IsolationSnapshot`, `SNAPSHOT`, the default ([what a server transaction gets](../../MqlReference/transactions.md#what-a-server-transaction-gets)), or `mnemic.IsolationSerializable`, whose `COMMIT` can also fail with a `Conflict` that a retry cures ([isolation levels](../../MqlReference/transactions.md#isolation-levels)). `mnemic.IsolationDefault`, the zero value, names none, and the transaction runs at SNAPSHOT.
- A `RetryPolicy` waits a random time up to `InitialDelay`, 20 ms by default, after the first failed attempt. The ceiling doubles after each attempt, up to `MaxDelay`, 1 s by default. The wait ends early when the context does.
- `MaxAttempts`, 5 by default, counts the first run, so `MaxAttempts: 1` runs the function once.
- On a pool of several servers, the attempts and the waits you set are for a `Conflict` and a `ResourcePressure`. With `MaxAttempts: 1`, a function that ran never runs again, whatever ended it.

## A transaction step by step

`Begin` begins a transaction and returns it once the server answered, and `Commit` and `Rollback` end it, without running anything again:

```go title="main.go"
package main

import (
	"context"
	"errors"
	"fmt"
	"log"
	"os"

	mnemic "mnemic.io/go"
)

func main() {
	ctx := context.Background()
	shop, err := mnemic.Connect(ctx, os.Getenv("MNEMIC_URL"))
	if err != nil {
		log.Fatal(err)
	}
	defer shop.Close()

	tx, err := shop.Begin(ctx, mnemic.IsolationDefault)
	if err != nil {
		log.Fatal(err)
	}
	defer tx.Rollback(ctx)
	_, err = tx.Exec(ctx, `
		UPDATE [Shop].[Products]
		SET ([Stock]: [Stock] + 5)
		WHERE [Sku] = 'ELE-2001'`)
	if err != nil {
		log.Fatal(err)
	}
	if err := tx.Commit(ctx); err != nil {
		log.Fatal(err)
	}
	_, err = tx.Exec(ctx, "FROM [Shop].[Products]")
	fmt.Println(errors.Is(err, mnemic.ErrTxDone))

	// Take the five back.
	_, err = shop.Exec(ctx, `
		UPDATE [Shop].[Products]
		SET ([Stock]: [Stock] - 5)
		WHERE [Sku] = 'ELE-2001'`)
	if err != nil {
		log.Fatal(err)
	}
}
```

It prints:

```text
true
```

- The transaction's statements are sent only behind its successful `BEGIN`.
- `Commit` sends `COMMIT` only once every statement succeeded. After a failed statement, it rolls back instead and returns that failure.
- When that `ROLLBACK`, or one after a `COMMIT` that failed, fails too, the client closes the connection, whose end rolls the transaction back. It returns the failure joined with the rollback's. Nothing of such a transaction runs again, so a `ROLLBACK` lost with its connection is reported too.
- A transaction that ended refuses statements with `mnemic.ErrTxDone`. So does `Rollback` after `Commit`, sending nothing, so `defer tx.Rollback(ctx)` ends the transaction on every path.
- End it with `Commit` or `Rollback`, never with a `COMMIT` or `ROLLBACK` sent as text. On a connection that other callers share, another transaction may have begun since, and the handle could then end that one. Give each caller a lease of its own ([the pool](pooling.md#leasing-a-connection)).
- A transaction begun on a lease ends when the lease is released ([the pool](pooling.md#leasing-a-connection)).
- `ID()` is the transaction's identifier, which another connection joins it by ([distributed transactions](#distributed-transactions)).

## Batches

`Batch` runs a list of statements as one transaction in about three round trips: `BEGIN TRANSACTION` and its answer, then every statement sent at once, then `COMMIT` once every one of them succeeded. A `mnemic.BatchStatement` is text with its arguments, as `Exec` takes them:

```go title="main.go"
package main

import (
	"context"
	"errors"
	"fmt"
	"log"
	"os"

	mnemic "mnemic.io/go"
)

func main() {
	ctx := context.Background()
	shop, err := mnemic.Connect(ctx, os.Getenv("MNEMIC_URL"))
	if err != nil {
		log.Fatal(err)
	}
	defer shop.Close()

	results, err := shop.Batch(ctx, []mnemic.BatchStatement{
		{MQL: `
			UPDATE [Shop].[Products]
			SET ([Stock]: [Stock] + 10)
			WHERE [Sku] = 'CMP-1101'`},
		{
			MQL: `
			UPDATE [Shop].[Products]
			SET ([Stock]: [Stock] - @sold)
			WHERE [Sku] = @sku`,
			Args: []any{mnemic.NamedArgs{"sold": 10, "sku": "CMP-1101"}},
		},
	}, mnemic.BatchOptions{})
	if err != nil {
		log.Fatal(err)
	}
	fmt.Println(results[0].RowsAffected, results[1].RowsAffected)

	_, err = shop.Batch(ctx, []mnemic.BatchStatement{
		{MQL: `
			INSERT INTO [Shop].[Products]
				([Sku]: 'CAB-0003', [Name]: 'Adapter', [Price]: 59, [Stock]: 5)`},
		{MQL: `
			INSERT INTO [Shop].[Products]
				([Sku]: 'ELE-2001', [Name]: 'Again', [Price]: 1, [Stock]: 1)`},
	}, mnemic.BatchOptions{})
	var stopped *mnemic.BatchError
	var refused *mnemic.Error
	if errors.As(err, &stopped) && errors.As(stopped.Err, &refused) {
		fmt.Printf("statement %d failed with %s, so nothing committed\n",
			stopped.Index, refused.Code)
	}
}
```

It prints:

```text
1 1
statement 1 failed with UNIQUE_VIOLATION, so nothing committed
```

Every statement is checked before anything is sent, its arguments and its length, which one frame bounds. The first statement that fails stops the batch. The client cancels the statements still unanswered, rolls the transaction back and returns a `*mnemic.BatchError`:

- `Index` names the failing statement. It is -1 when `BEGIN TRANSACTION` failed, and the number of statements when `COMMIT` did.
- `Results` hold the answers before it.
- `Err`, which the error wraps, is the failure. When the server answered the `ROLLBACK` with an error, `Err` joins that error to it.

A `COMMIT`, a `ROLLBACK` or a `BEGIN TRANSACTION` among your statements is sent only once every statement before it succeeded, and nothing behind it before it succeeded too. When your statements ended the transaction themselves, `Batch` sends no `COMMIT` of its own. Once a `COMMIT` of yours succeeded, its work stays saved. The `*mnemic.BatchError` of whatever stops the batch later holds the answers up to there, and no transaction function runs again for it. So do not run the whole batch again ([the rule](../conventions.md#batches-that-end-their-transaction-themselves)).

A batch does not run again on its own, except on a pool of [several servers](several-servers.md#when-another-server-takes-over), which sends one again that certainly had no effect. That holds for a batch whose statements all begin with `FROM`, `WITH`, `INSERT`, `UPDATE`, `REPLACE`, `DELETE`, `SEAL` or `UNSEAL`. Any other statement may save something by itself, as a `COMMIT` or a `GRANT` among them does, so such a batch is sent again only when nothing of it was written. What it saved itself stays, also when it returns a `*mnemic.BatchError` ([what is sent again](../server-groups.md#what-is-sent-again)).

`BatchOptions` takes its `Isolation`. An empty batch returns an empty slice and sends nothing, not even its `BEGIN TRANSACTION`. A pool's empty batch leases no connection, so it succeeds at once, even on a pool that was closed or whose every connection is leased ([batches](../conventions.md#batches)).

## Unknown commit outcomes

A `*mnemic.TxOutcomeUnknownError` says that a commit may have committed: running the work again may apply it twice. It wraps a `*mnemic.Error` with the class and code the server answered, so a program that decides by the code goes on doing so. Its `TxID` names the transaction: the one `Begin`, `RunTx` or a batch began, or the one a write outside a transaction committed in. The client returns it for every error the server marked with the transaction it left in doubt, and for a `COMMIT` answered with [`COMMIT_OUTCOME_UNKNOWN`](../../MqlReference/errors.md#commit_outcome_unknown), a cancelled call's too. A batch then returns it in place of its `*mnemic.BatchError`, which says that nothing committed.

A `COMMIT` written whose answer never came, as when the connection ended, returns a `*mnemic.ConnectionError` whose `Outcome` is `mnemic.OutcomeUnknown`. Set the `Config`'s `ReportUnknownCommitOutcomes`, and it returns a `*mnemic.TxOutcomeUnknownError` instead. Its class is `Cancellation`, its code `COMMIT_OUTCOME_UNKNOWN`, and its `Cause` the connection's failure, which it wraps too. Servers of the 1.0 releases refuse the requests the option sends with [`MALFORMED_REQUEST`](../../MqlReference/errors.md#malformed_request), so set it only against a server of a later release.

`Batch` returns the same `*mnemic.ConnectionError` there, never a `*mnemic.BatchError`. Its message says that the outcome of the commit is unknown and that running the batch again may apply it twice. When the statements end the batch's transaction themselves and begin another, `TxID` names the one the last `COMMIT` was sent into. What the server says of it speaks of that transaction alone: when it did not commit, what an earlier `COMMIT` of yours saved is saved all the same. A `COMMIT` among the statements whose answer never came names none, so it returns the `*mnemic.ConnectionError` with the option too ([batches](../conventions.md#batches)).

With the option, every request asks the server whether its failure left a commit in doubt. Every statement you send outside a transaction also names a fresh transaction, unless another request of the same connection still awaits its answer, since that one could begin or end a transaction before the statement runs.

So a write outside a transaction whose connection ended before its answer, or among its rows, is reported by the transaction it named, however your program reads the rows. The rows it was handed stay handed over. One sent beside another request is reported by the connection's failure. A read whose connection ended is reported as unknown as well, since the client does not tell reads from writes. No commit carries its id.

On a server without a commit participant, the id is for correlation and logs: no row carries it. To learn whether the write took effect, check your data by an idempotency key of your own ([unknown commit outcomes](../conventions.md#unknown-commit-outcomes)).

## Distributed transactions

A transaction can span several connections of one user. The connection that begins it is its creator, and another joins it with `JOIN TRANSACTION` and the transaction's identifier. The statements of both then belong to the one transaction, which commits once, when the creator commits it ([distributed transactions](../../MqlReference/transactions.md#distributed-cross-connection-transactions)):

```go title="main.go"
package main

import (
	"context"
	"fmt"
	"log"
	"os"

	mnemic "mnemic.io/go"
)

func main() {
	ctx := context.Background()
	creator, err := mnemic.Connect(ctx, os.Getenv("MNEMIC_URL"))
	if err != nil {
		log.Fatal(err)
	}
	defer creator.Close()
	joiner, err := mnemic.Connect(ctx, os.Getenv("MNEMIC_URL"))
	if err != nil {
		log.Fatal(err)
	}
	defer joiner.Close()

	tx, err := creator.Begin(ctx, mnemic.IsolationDefault)
	if err != nil {
		log.Fatal(err)
	}
	defer tx.Rollback(ctx)
	ids, err := mnemic.QueryAs[mnemic.UUID](ctx, tx, `
		INSERT INTO [Shop].[Orders] ([CustomerId]: 3)
		RETURNING [Id]`)
	if err != nil {
		log.Fatal(err)
	}

	id, _ := tx.ID()
	joined, err := joiner.Exec(ctx, "JOIN TRANSACTION @id", mnemic.Named("id", id))
	if err != nil {
		log.Fatal(err)
	}
	fmt.Println(joined.TxID == id, joiner.SessionState())
	_, err = joiner.Exec(ctx, `
		UPDATE [Shop].[Products]
		SET ([Stock]: [Stock] - 1)
		WHERE [Sku] = 'ELE-2001'`)
	if err != nil {
		log.Fatal(err)
	}

	if err := tx.Commit(ctx); err != nil {
		log.Fatal(err)
	}
	if err := joiner.Reset(ctx); err != nil {
		log.Fatal(err)
	}
	fmt.Println(joiner.SessionState())

	// Undo both writes, so the sample stays as the README made it.
	_, err = creator.Batch(ctx, []mnemic.BatchStatement{
		{MQL: `
			DELETE FROM [Shop].[Orders]
			WHERE [Id] = @order`, Args: []any{mnemic.Named("order", ids[0])}},
		{MQL: `
			UPDATE [Shop].[Products]
			SET ([Stock]: [Stock] + 1)
			WHERE [Sku] = 'ELE-2001'`},
	}, mnemic.BatchOptions{})
	if err != nil {
		log.Fatal(err)
	}
}
```

It prints:

```text
true JoinedTransaction
None
```

`tx.ID()` returns the identifier, a `mnemic.UUID`, and whether the server sent one. The same identifier names the transaction in `[Mnemic].[Transactions]`, `[Mnemic].[Locks]` and the messages of `TX_CONFLICT_SERIALIZABLE` and `DEADLOCK` errors. `JOIN TRANSACTION @id` takes it as a parameter, which a `mnemic.UUID` binds as a `GUID`. The joiner's `Exec` returns the identifier in its `Result`'s `TxID`, and its session then holds `mnemic.SessionJoinedTransaction`.

### Details

- Only the creator ends the transaction. A joiner's `COMMIT` or `ROLLBACK` is refused with [`INVALID_TRANSACTION_STATE`](../../MqlReference/errors.md#invalid_transaction_state).
- A write that fails on a joining connection makes the transaction abort-only for every connection, so the creator's `Commit` is refused.
- Once the creator committed or rolled back, the joiner's next statement fails with `INVALID_TRANSACTION_STATE`, saying which. The ones after it fail with [`TX_ABORTED`](../../MqlReference/errors.md#tx_aborted), until the joiner leaves the transaction.
- `Reset` leaves the transaction, as above, without ending it when the creator has not. So does releasing a lease that joined one, whose pool resets its connection.

## See also

- [Transactions](../../MqlReference/transactions.md) — `BEGIN`, `COMMIT`, isolation levels and what a transaction sees
- [Retrying transactions](../conventions.md#retrying-transactions) — the retry rules every client shares
- [Errors](errors.md) — the client's error types and their classes
- [The pool](pooling.md) — transactions on leased connections
