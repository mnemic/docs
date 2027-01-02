# Several servers

Available in: **Mnemic Enterprise**, license capability `cluster`.

Connect a pool to several servers that hold the same data, and let it find the one that takes writes.

Only the servers need Mnemic Enterprise, which makes them a server group: one of them takes the writes, and the others hold the same data. When that server fails, another takes over by itself. The Go client works with a server group as it is, and needs no other package. The license is the servers' alone. [Several servers](../server-groups.md) states the rules every client follows.

These examples run on the sample database your [README](README.md#the-examples-collections) created. They run on a single server too, where every statement goes to that server.

## Write to one server and read from the others

A pool sends each statement to a server that fits it. A write goes to the server that takes writes. A query goes there too, unless its `RequestOptions` say where it may read:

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

// stock is how many of a product there are.
type stock struct {
	Sku   string
	Stock int32
}

func main() {
	pool, err := mnemic.NewPool(os.Getenv("MNEMIC_URL"))
	if err != nil {
		log.Fatal(err)
	}
	defer pool.Close()

	ctx := context.Background()
	_, err = pool.Exec(ctx, `
		UPDATE [Shop].[Products]
		SET ([Stock]: @stock)
		WHERE [Sku] = @sku`,
		mnemic.NamedArgs{"sku": "CMP-1102", "stock": int32(45)})
	if err != nil {
		log.Fatal(err)
	}

	mice, err := mnemic.QueryAs[stock](ctx, pool, `
		FROM [Shop].[Products]
		WHERE [Sku] = @sku
		SELECT [Sku], [Stock]`,
		mnemic.Named("sku", "CMP-1102"),
		mnemic.RequestOptions{
			Reads:     mnemic.ReadsPreferReadOnly,
			Staleness: 5 * time.Second,
		})
	if err != nil {
		log.Fatal(err)
	}
	for _, mouse := range mice {
		fmt.Println(mouse.Sku, mouse.Stock)
	}
}
```

It prints:

```text
CMP-1102 45
```

The query may run on a server whose data is up to five seconds old. It still sees the `UPDATE` before it, since a pool reads its own writes ([read your own writes](#read-your-own-writes)).

## Give the addresses

Write the servers in one URL, separated by commas:

```text
tcps://app:secret@db1.example.com,db2.example.com:5151,[fd00::3]/shop?reads=prefer-read-only
```

One address that answers is enough, since a server tells the client of the others. A single address also follows the group it is told of. In a program, the same settings are fields of the `Config`, which a `PoolConfig` embeds:

| Field | URL | Default | What it does |
|---|---|---|---|
| `Addresses` | the hosts | `Host` and `Port` | The servers to begin at, as `mnemic.ServerAddress` values, 1 to 64. |
| `Reads` | `reads` | `ReadsWritable` | Where the pool's queries go ([choose where reads go](#choose-where-reads-go)). |
| `Staleness` | `staleness` | 0, current data | How old the data of a declared read may be, 1 ms to 1 h. |
| `Direct` | `direct` | false | Stays on the one address given, whatever its group. |
| `Group` | `group` | none | Refuses the servers of any other group. |
| `CertificateFingerprints` | `fingerprint` | none | More [fingerprints](connecting.md#a-servers-own-certificate) beside `CertificateFingerprint`. A server's certificate must match one of them. |
| `SelectTimeout` | none | 15 s | How long a call waits for a server that fits, and how long it goes on once its server changed or went away. |

These are fields of the `PoolConfig` alone:

| Field | Default | What it does |
|---|---|---|
| `IgnoreOwnWrites` | false | Lets a declared read run before its server has what this pool wrote. |
| `SettleTimeout` | 30 s | How long `RunTx` asks what became of a transaction whose `COMMIT` got no answer, and `TransactionOutcome` what became of any. |
| `OnServersChanged` | none | Is told what the pool knows of its servers each time that changes. |

### Details

- `MaxConnections` bounds the connections to one server, so a pool of three servers may hold three times as many. The pool also keeps one connection to each server to watch it.
- With `tcps`, a client checks the certificate of each server by the host of the address it connects to. A `ServerName` in the `TLSConfig` holds for every server instead.
- When you trust by fingerprint, one is enough for a group: the client also trusts the fingerprint the group's list names for a server, for that server only.
- With `tcp`, the password goes in clear to every server the group names, so use `tcps` in any network you do not trust.

## Choose where reads go

Available in: **Mnemic Enterprise**, license capabilities `cluster` and `follower-reads`.

A query that may go elsewhere than to the server that takes writes is a declared read. Say so for one call in its `RequestOptions`, or for all of a pool's queries in `Reads`:

| `Reads` | A query goes to |
|---|---|
| `ReadsWritable` | The server that takes writes. It is no declared read. |
| `ReadsPreferWritable` | The server that takes writes, or one that only reads while there is none. |
| `ReadsReadOnly` | A server that only reads. |
| `ReadsPreferReadOnly` | A server that only reads, or the one that takes writes while there is none. |
| `ReadsNearest` | Any of them, the fastest to answer. |

Without a `Staleness`, a declared read is current wherever it runs: its server waits until its data is. With one, the server may answer sooner, from data up to that age. `mnemic.NoStaleness` in a `RequestOptions` asks for current data where the pool's `Staleness` allows older.

`Exec`, `RunTx` and `Batch` go to the server that takes writes, whatever the pool's `Reads` say. A server refuses a declared read that writes with [`INVALID_STATEMENT`](../../MqlReference/errors.md#invalid_statement) before it runs. A `Reads`, `Staleness` or `After` on a statement of a transaction is refused before anything is sent.

### Read your own writes

A pool remembers how far its own writes reached, and a declared read waits until its server has them. To read what another process wrote, send that process's position along, as text, and give it as `After`:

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
	writer, err := mnemic.NewPool(os.Getenv("MNEMIC_URL"))
	if err != nil {
		log.Fatal(err)
	}
	defer writer.Close()
	reader, err := mnemic.NewPool(os.Getenv("MNEMIC_URL"))
	if err != nil {
		log.Fatal(err)
	}
	defer reader.Close()

	ctx := context.Background()
	_, err = writer.Exec(ctx, `
		UPDATE [Shop].[Products]
		SET ([Stock]: 30)
		WHERE [Sku] = 'CMP-1101'`)
	if err != nil {
		log.Fatal(err)
	}
	// The position is empty on a server without a server group, and says nothing there.
	position := writer.Position()

	stock, err := mnemic.QueryAs[int32](ctx, reader, `
		FROM [Shop].[Products]
		WHERE [Sku] = 'CMP-1101'
		SELECT [Stock]`,
		mnemic.RequestOptions{Reads: mnemic.ReadsNearest, After: position})
	if err != nil {
		log.Fatal(err)
	}
	fmt.Println(stock)
}
```

It prints:

```text
[30]
```

`Pool.Position` is the highest position any answer told the pool, and a `Result`'s `Position` that of one statement. A position of another group or another database is refused before anything is sent.

## Stay on one server

A lease chooses its server when it is acquired and then stays on it. `Acquire` takes the server that takes writes. `AcquireRead` takes one that fits its `RequestOptions`, and declares the lease's queries as reads:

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
	pool, err := mnemic.NewPool(os.Getenv("MNEMIC_URL"))
	if err != nil {
		log.Fatal(err)
	}
	defer pool.Close()

	ctx := context.Background()
	options := mnemic.RequestOptions{Reads: mnemic.ReadsPreferReadOnly}
	lease, err := pool.AcquireRead(ctx, options)
	if err != nil {
		log.Fatal(err)
	}
	defer lease.Release()

	for _, collection := range []string{"[Shop].[Orders]", "[Shop].[Lines]"} {
		query := "FROM " + collection + `
			SELECT COUNT(*) AS [Count]`
		count, err := mnemic.QueryAs[int64](ctx, lease, query)
		if err != nil {
			log.Fatal(err)
		}
		fmt.Println(collection, count)
	}
}
```

It prints:

```text
[Shop].[Orders] [4]
[Shop].[Lines] [6]
```

`Connect` with several addresses chooses one server by the `Config`'s `Reads` in the same way, and the connection stays on it. `Server()` on a connection or a lease says which one it is. Nothing that runs on a lease, on a connection or in a transaction begun with `Begin` is sent again.

## When another server takes over

A change of the server that takes writes stays hidden from your program's calls: they take longer, and succeed. A pool sends a statement again when the first sending certainly had no effect ([what is sent again](../server-groups.md#what-is-sent-again)). It goes to another server as soon as one fits, and to the one it failed on after a short random wait. `RunTx` runs its function again in the same way, and `Batch` its statements. When the answer to a `COMMIT` of `RunTx` is lost, it asks the servers what became of the transaction, and returns as if the answer had arrived.

- A call goes on for 15 seconds, the `SelectTimeout`, from the end of its first attempt that a change of its server ended. An attempt that has its connection runs on past that time.
- A `Conflict` or a `ResourcePressure` is no change of a server. Only `RunTx` runs again after one, for the attempts of its [retry policy](transactions.md#write-a-function-that-may-run-again).
- When the time is over and a server fits, the call returns the failure of its last attempt. When none fits, it returns a `*mnemic.NoServerError` whose `Cause` is that failure. When the time ends as the next connection is being opened, it returns the failure of that opening, which wraps the last attempt's.
- When another server takes over the writes, the one before has two seconds to show that it is alive, instead of five. So a call does not wait long for the answer of a server that is gone.

What stays unknown is a `*mnemic.TxOutcomeUnknownError`: a statement whose answer was lost, or a `COMMIT` no server could tell about within the `SettleTimeout`. Ask about it later by the transaction's id and how long ago it began:

```go title="main.go" no-run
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
	pool, err := mnemic.NewPool(os.Getenv("MNEMIC_URL"))
	if err != nil {
		log.Fatal(err)
	}
	defer pool.Close()

	ctx := context.Background()
	began := time.Now()
	_, err = pool.Exec(ctx, `
		UPDATE [Shop].[Products]
		SET ([Stock]: [Stock] - 1)
		WHERE [Sku] = 'ELE-2001'`)
	var unknown *mnemic.TxOutcomeUnknownError
	if !errors.As(err, &unknown) {
		fmt.Println("answered:", err)
		return
	}
	// Never too short: a second more than the clock says.
	age := time.Since(began) + time.Second
	answer, err := pool.TransactionOutcome(ctx, unknown.TxID, age)
	if err != nil {
		log.Fatal(err)
	}
	fmt.Println(answer.Outcome)
}
```

The answer's `Outcome` is `TxCommitted`, `TxNotCommitted`, `TxRunning` or `TxOutcomeUnknown`, whose `Reason` then says why. An age that is too short can make the answer wrong, since the server may take a transaction it forgot for one it never saw. With an age of 0, the answer is `TxOutcomeUnknown` for a transaction the server has no trace of. The pool repeats a question whose answer is lost, or that the server refuses for a moment, for as long as the `SettleTimeout`, and then fails with a `*mnemic.TxOutcomeUnknownError` that names the same transaction. When the pool closes while `RunTx` or `TransactionOutcome` asks, the call ends at once with that error, for which `errors.Is(err, mnemic.ErrPoolClosed)` holds too.

> [!IMPORTANT]
> Never repeat a write whose outcome is unknown without asking first. It may have committed, and would then take effect twice.

A subscription stays on its server and ends with it. Subscribe again, and read what may have changed in between ([subscriptions](subscriptions.md)).

## When no server fits

A call that finds no server within the `SelectTimeout` fails with a `*mnemic.NoServerError`. Its `Code` says why, and `Retryable()` whether waiting may help:

| `Code` | When |
|---|---|
| `NO_WRITABLE_SERVER` | Servers answer, and none takes writes. |
| `NO_READABLE_SERVER` | Servers answer, and none fits `Reads` and `Staleness`. |
| `NO_SERVER_ANSWERED` | None of the servers answers. |
| `SERVERS_NOT_ONE_GROUP` | The addresses lead to two groups, or to servers without one. The call fails at once. |

`Waited` says how long the call waited, and `NothingSent` that nothing of it reached a server. `Cause` is the failure that ended the call's last attempt, or `nil` when it had none, and `errors.As` and `errors.Is` find it. `Servers` holds what the client knew of each server, as `Pool.Servers()` does at any time: its `ID`, `Address`, `State`, whether it `TakesWrites`, how old its data may be, its `RoundTrip` and its `LastFailure`. The error's text, one line, names them all:

```text
mnemic: no server takes writes: db1.example.com:5150 reads only (MAINTENANCE),
db2.example.com:5151 did not answer (connection refused, 12 s ago).
Waited 15 s. Nothing was sent.
```

To hear of each change, set `OnServersChanged` in the `PoolConfig`. The pool runs one call of it at a time, on a goroutine of its own, and passes over a view a newer one replaced.

## See also

- [Several servers](../server-groups.md) — the rules every client follows
- [The pool](pooling.md) — leasing, sizing and closing
- [Transactions](transactions.md) — what `RunTx` runs again
- [Errors](errors.md) — every error the client returns
