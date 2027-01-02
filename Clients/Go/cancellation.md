# Cancellation

Stop a statement when its context is cancelled or passes its deadline, and learn what the server did with it.

These examples run on the sample database your [README](README.md#the-examples-collections) created.

## Give a statement a timeout

Every statement takes a `context.Context`, and a context that is cancelled or passes its deadline cancels the statement:

```go title="main.go"
package main

import (
	"context"
	"errors"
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

	short, cancel := context.WithTimeout(ctx, 200*time.Millisecond)
	defer cancel()
	_, err = shop.Exec(short, `
		FROM SERIES 0 TO 2000000000 [s]
		WHERE [Value] < 0
		SELECT COUNT(*) AS [Count]`)
	var cancelled *mnemic.CanceledError
	fmt.Println(errors.As(err, &cancelled), errors.Is(err, context.DeadlineExceeded))
	fmt.Println(shop.Ping(ctx) == nil)
}
```

It prints:

```text
true true
true
```

The context bounds the whole answer, including a query's rows. When it ends, the client cancels the statement on the server, and the connection carries on with the next statement. A cancelled statement returns a `*mnemic.CanceledError`, for which `errors.Is` finds the context's cause, `context.Canceled` or `context.DeadlineExceeded`:

- Its `Outcome` is `mnemic.OutcomeNotSent` when the statement was withdrawn before it was written, and so had no effect.
- Its `Server` holds the server's `Cancellation` error when the server answered with one.

`context.WithCancel` cancels on demand, from any goroutine:

```go title="main.go"
package main

import (
	"context"
	"errors"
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

	stoppable, stop := context.WithCancel(ctx)
	time.AfterFunc(200*time.Millisecond, stop)
	_, err = shop.Exec(stoppable, `
		FROM SERIES 0 TO 2000000000 [s]
		WHERE [Value] < 0
		SELECT COUNT(*) AS [Count]`)
	fmt.Println(errors.Is(err, context.Canceled))
}
```

It prints:

```text
true
```

A statement given a context that already ended is never sent.

Rows you drop without closing them or reading them to their end are read to their terminal frame in the background once the garbage collector finds them, within the cancellation grace. So the connection serves the statements behind them, and their outcome is lost. Run a write whose outcome matters with a context that has a deadline, or one you cancel, and read its result: the client then reports what the server did.

## A write that completed is not cancelled

A cancel can reach the server after a statement ran to completion. The server then answers with the statement's outcome, and the client reports that outcome rather than the cancellation. A write that committed returns its `Result` with a `nil` error, and a `RETURNING`'s rows arrive as rows, so a committed write is never reported cancelled. A query's rows stop with the cancellation, and the rows read before it are not a result.

Until that answer ends, the client holds the rows a cancelled statement's answer sends, since they may be a completed write's `RETURNING`. It holds up to the connection's `CancelledRowBytes`, 1 MiB by default:

- Past that bound the client closes the connection, so its memory stays bounded. The statement fails with a `*mnemic.ConnectionError` whose `Outcome` is `mnemic.OutcomeUnknown`.
- A cancelled statement whose answer does not arrive within the connection's `CancelGrace`, 5 seconds by default, closes the connection too, since nothing then tells what the statement did. It fails with a `*mnemic.ConnectionError` for which `errors.Is(err, mnemic.ErrTimeout)` holds.

## Rows, transactions and batches

- `Rows.Close` cancels a query whose rows are being read, and leaving a loop over `All()` early does the same.
- A transaction's statements each take their context, and `RunTx` stops retrying when its context ends. A context that ends between two attempts makes it return a `*mnemic.CanceledError`, not the failure of the attempt before.
- A batch whose context ends cancels the statements running, rolls the transaction back and returns a `*mnemic.BatchError` wrapping the cancellation. When a `COMMIT` among your own statements succeeded before that, its answer is in the error's `Results` and its work is saved. A batch whose last `COMMIT`, the client's, still succeeded returns no error, and one with a `COMMIT` that got no answer returns [that failure](transactions.md#unknown-commit-outcomes).

## Statement timeouts

A context's deadline is your program's own. The server enforces one as well: `SET STATEMENT TIMEOUT` on a session, or `OPTION (TIMEOUT …)` on a statement, ends a statement that runs too long. It fails with an error of class `Cancellation`, a `*mnemic.Error` for which `errors.Is(err, mnemic.ClassCancellation)` holds ([statement timeouts](../../MqlReference/cancellation.md)).

## See also

- [Timeouts and cancellation](../../MqlReference/cancellation.md) — how the server cancels a statement
- [Cancellation](../conventions.md#cancellation) — the cancellation rules every client shares
- [Errors](errors.md) — `*mnemic.CanceledError` among the client's errors
