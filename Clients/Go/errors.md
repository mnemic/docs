# Errors

Tell a statement the server refused from a failed connection, and decide what to do by the error's class and code.

These examples run on the sample database your [README](README.md#the-examples-collections) created.

## Catch a refused statement

A statement the server refuses returns a `*mnemic.Error`. Its `Code` names the error, such as [`UNIQUE_VIOLATION`](../../MqlReference/errors.md#unique_violation), and its `Class` says what kind of failure it is, such as `mnemic.ClassUser` ([errors](../../MqlReference/errors.md)). The connection runs the next statement as before:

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

	_, err = shop.Exec(ctx, `
		INSERT INTO [Shop].[Products]
			([Sku]: 'ELE-2001', [Name]: 'Again', [Price]: 1, [Stock]: 1)`)
	var refused *mnemic.Error
	switch {
	case errors.As(err, &refused) && refused.Code == "UNIQUE_VIOLATION":
		fmt.Println(refused.Class.String(), refused.Code)
	case err != nil:
		log.Fatal(err)
	}
	if err := shop.Ping(ctx); err != nil {
		log.Fatal(err)
	}
	fmt.Println("the connection runs on")
}
```

It prints:

```text
User UNIQUE_VIOLATION
the connection runs on
```

`errors.As` finds the `*mnemic.Error` inside the errors that wrap it, including a `*mnemic.BatchError` and a `*mnemic.CanceledError`. `errors.Is(err, mnemic.ClassUser)` tests the class, and `Class.String()` names it. [Transactions](transactions.md#when-transactions-collide) says which classes `RunTx` runs again on.

## Catch a refused sign-in

A `Connect` the server refuses returns a `*mnemic.Error` of class `mnemic.ClassUser`, code [`AUTHENTICATION_FAILED`](../../MqlReference/errors.md#authentication_failed) and message `Authentication failed.`. It does so for a wrong password, a user that does not exist or is disabled, and once failed attempts spent the server's limit, and it does not say which ([authentication](../../Protocol/connection.md#authentication)):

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
	cfg, err := mnemic.ParseConfig(os.Getenv("MNEMIC_URL"))
	if err != nil {
		log.Fatal(err)
	}
	cfg.Password = "not-the-password"

	shop, err := mnemic.ConnectConfig(context.Background(), cfg)
	var refused *mnemic.Error
	switch {
	case errors.As(err, &refused) && refused.Code == "AUTHENTICATION_FAILED":
		fmt.Println(refused.Class.String(), refused.Message)
	case err != nil:
		log.Fatal(err)
	default:
		shop.Close()
	}
}
```

It prints:

```text
User Authentication failed.
```

A `Connect` of any user but `sa` to a database the server does not have is refused with [`INSUFFICIENT_PRIVILEGE`](../../MqlReference/errors.md#insufficient_privilege) instead, and creates nothing ([connecting](connecting.md#the-connection-url)).

## The client's errors

Every error the client returns is one of these:

| Error | What failed | Its members |
|---|---|---|
| `*mnemic.Error` | The server refused a statement or a `Connect`, ended a subscription, or ended the session with a SessionTerminated or SessionEnded notice. | `Class`, whose `String` names it, such as `Conflict`. `Code`, the stable code a program decides by. `Message`, for people. `SessionState`, what the session held once the statement settled, when `HasSessionState` is set. `Reason`, why a server plugin ended the session, such as `MAINTENANCE`, on [`SESSION_ENDED`](../../MqlReference/errors.md#session_ended). `Retryable()`, whether `RunTx` runs again on it. |
| `*mnemic.ConnectionError` | The transport failed, the server's stream ended, or the connection was closed. | `Message`. `Outcome`: `mnemic.OutcomeNotSent` for a statement never written, which had no effect, `mnemic.OutcomeUnknown` for one written whose answer never arrived, which may have committed, and `mnemic.OutcomeNone` for a failure of no statement. `Err`, the cause, which it wraps. |
| `*mnemic.ProtocolError` | A frame from the server broke the protocol, which ended the connection. | `Category`, the rule the frame broke, such as `grammar`. `Message`. `Outcome` and `Err`, the connection's fault, on the copy each failed statement receives. |
| `*mnemic.CanceledError` | The statement's context ended ([cancellation](cancellation.md)). | `Cause`, the context's cause, `context.Canceled` or `context.DeadlineExceeded`. `Outcome`. `Server`, the error the server answered the cancelled statement with, when it did. `SessionState`. It wraps `Cause` and `Server`. |
| `*mnemic.BatchError` | A statement of a batch failed, or its `COMMIT` was refused, and nothing of the batch committed but what its statements commit by themselves ([batches](transactions.md#batches)). | `Index`, the statement's. `Results`, the answers before it. `Err`, the failure, which it wraps. |
| `*mnemic.PoolExhaustedError` | A lease found every connection of the pool leased for its whole wait ([the pool](pooling.md#sizing-and-waiting)). | `Address`, `Database`, `MaxConnections` and `Waited`. |
| `*mnemic.NoServerError` | A call found no server that fits it among [several servers](several-servers.md#when-no-server-fits). | `Code`, such as `NO_WRITABLE_SERVER`. `Waited`. `NothingSent`, whether nothing of the call reached a server. `Cause`, the failure that ended the call's last attempt, which it wraps, or `nil`. `Servers`, what the client knew of each. `Retryable()`, whether waiting may help. |
| `*mnemic.TxOutcomeUnknownError` | A commit may have taken effect, and nothing says whether it did ([unknown commit outcomes](transactions.md#unknown-commit-outcomes)). The server said so, or its answer never came. The client reports the second on a pool of [several servers](several-servers.md#when-another-server-takes-over), and wherever the `Config` sets `ReportUnknownCommitOutcomes`. | `TxID`, the transaction. `Server`, the server's error, or one with the code `COMMIT_OUTCOME_UNKNOWN` when no answer came. `Cause`, the connection's failure then. It wraps `Server` and `Cause`. |
| `*mnemic.URLError` | The client cannot read a connection URL, before it connects ([connecting](connecting.md#the-connection-url)). | `Rule`, the rule of the URL grammar it breaks, as the conformance kit's `urls.json` names it. `Reason`. |
| `*mnemic.FingerprintError` | The server's certificate does not have the fingerprint the client was given, or lies outside its validity period, before the password is sent ([connecting](connecting.md#a-servers-own-certificate)). | `Reason`. |
| `*mnemic.BindingError` | A value cannot be a parameter, before anything is sent ([binding values](values.md#binding-values)). | `Name`, the parameter's. `Message`. |
| `*mnemic.RefusedError` | The client refused a statement before writing it on a connection that had not ended, such as one too long for one frame. The connection runs the next statement as before. | `Message`. `Err`, the detail, which it wraps. |

A few failures are values to compare with `errors.Is`:

- `mnemic.ErrTimeout`, a bound of the client's that passed, such as its connect timeout or a cancelled statement's grace ([timeouts](connecting.md#timeouts-and-the-heartbeat));
- `mnemic.ErrTxDone`, a statement on a transaction that ended;
- `mnemic.ErrLeaseReleased`, a statement on a lease given back;
- `mnemic.ErrPoolClosed`, a lease asked of a closed pool.

Three failures are errors whose text says what failed:

- a row that does not fit what `Scan`, `ScanStruct` or `QueryAs` reads it into ([when a row has another shape](types.md#when-a-row-has-another-shape));
- an argument that is no parameter;
- a name the `Builder` cannot write.

The code generator's own failures are a `*codegen.Error` ([the codegen package](codegen.md#the-codegen-package)). `mnemic.ErrorType(err)` names any failure as telemetry does ([telemetry](telemetry.md#spans)).

## What to retry

Run a transaction again only when the failure that decides it says so, as `RunTx` does on its own ([when transactions collide](transactions.md#when-transactions-collide)). That failure is an error of class `Conflict`, `Transient` or `ResourcePressure`, or, on a pool, a connection that ended before the `COMMIT` was written. Never run one again after a `*mnemic.TxOutcomeUnknownError`, since it may have committed. A failure of class `User` is your statement's, and running it again fails again.

When the `*mnemic.Error` inside a `*mnemic.BatchError` has `BatchSaved` set, part of the batch is saved already: `Retryable()` is then false whatever the class, so read `Results` and send only what is missing, never the whole batch ([batches](transactions.md#batches)).

## See also

- [Errors](../../MqlReference/errors.md) — every code, by class, with what it means and how to fix it
- [Transactions](transactions.md) — which failures `RunTx` runs again on
- [Cancellation](cancellation.md) — `*mnemic.CanceledError` and a statement's outcome
