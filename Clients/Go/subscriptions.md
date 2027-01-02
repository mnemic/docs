# Subscriptions

Hear about each change that commits to the documents you name, as it happens.

These examples run on the sample database your [README](README.md#the-examples-collections) created.

## Watch for changes

`Subscribe` runs a `SUBSCRIBE` statement and delivers its notifications: the server tells the connection about each change that commits to the documents the statement names. This watcher waits at most ten seconds for a change, and exits with a failure if none comes. A second connection makes the change:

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
	writer, err := mnemic.Connect(ctx, os.Getenv("MNEMIC_URL"))
	if err != nil {
		log.Fatal(err)
	}
	defer writer.Close()

	changes, err := shop.Subscribe(ctx, "SUBSCRIBE TO [Shop].[Products]")
	if err != nil {
		log.Fatal(err)
	}
	defer changes.Close(ctx)
	_, err = writer.Exec(ctx, `
		UPDATE [Shop].[Products]
		SET ([Stock]: [Stock] - 1)
		WHERE [Sku] = 'ELE-2001'`)
	if err != nil {
		log.Fatal(err)
	}

	wait, cancel := context.WithTimeout(ctx, 10*time.Second)
	defer cancel()
	change, err := changes.Next(wait)
	if err != nil {
		log.Fatal("no change within ten seconds: ", err)
	}
	fmt.Println(change.ChangeType, change.Collection, change.Key.Value)

	// Put the stock back.
	_, err = writer.Exec(ctx, `
		UPDATE [Shop].[Products]
		SET ([Stock]: [Stock] + 1)
		WHERE [Sku] = 'ELE-2001'`)
	if err != nil {
		log.Fatal(err)
	}
}
```

It prints:

```text
Update [Shop].[Products] ELE-2001
```

`log.Fatal` exits with status 1, so a script that runs the watcher sees a missed change. A `mnemic.Notification` carries the changed document's `Collection` and its `Key`, whose `Type` is the type of the collection's primary key. It also carries the `ChangeType` and the `Time` of the change, in UTC. It does not carry the document: read it when you need it.

- `Time` is the instant the change committed. For `ChangeVersionActivated` and `ChangeVersionExpired`, it is the temporal boundary at which the version took effect or ended.
- `ChangeType` is `mnemic.ChangeInsert`, `ChangeUpdate`, `ChangeDelete`, `ChangeSeal` or `ChangeUnseal`.
- In a temporal collection it may also be `ChangeInsertVersion`, `ChangeTemporalEnd`, `ChangeVersionActivated` or `ChangeVersionExpired` ([temporal collections](temporal.md)).

Notifications are a signal, not a log: one sent while a connection is down is not sent again ([subscriptions](../../MqlReference/subscriptions.md)).

## What a subscription names

The statement is MQL as any other, its values parameters:

- `SUBSCRIBE TO [Shop].[Products]` names every document of the collection.
- A `WHERE` names the documents its condition matches, before or after the change. A primary key's equality names one document.
- `SUBSCRIBE TO DEPENDENCY [Shop].[Reviews] WHERE …` names one document by its primary key, and is told when a document it references changes ([dependencies](#dependencies)).
- `SUBSCRIBE TO PLUGIN @plugin CHANNEL @channel` receives the events a plugin running on the server publishes on a channel ([plugin channels](#plugin-channels)).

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

	headphones, err := shop.Subscribe(ctx, `
		SUBSCRIBE TO [Shop].[Products]
		WHERE [Sku] = @sku`,
		mnemic.Named("sku", "ELE-2001"))
	if err != nil {
		log.Fatal(err)
	}
	cheap, err := shop.Subscribe(ctx, `
		SUBSCRIBE TO [Shop].[Products]
		WHERE [Price] < @limit`,
		mnemic.Named("limit", mnemic.DecimalFromInt64(1000)))
	if err != nil {
		log.Fatal(err)
	}
	_, err = shop.Exec(ctx, `
		UPDATE [Shop].[Products]
		SET ([Stock]: [Stock] + 1)
		WHERE [Sku] = 'HOM-3001'`)
	if err != nil {
		log.Fatal(err)
	}

	wait, cancel := context.WithTimeout(ctx, 10*time.Second)
	defer cancel()
	change, err := cheap.Next(wait)
	if err != nil {
		log.Fatal("no change within ten seconds: ", err)
	}
	fmt.Println(change.Key.Value, cheap.Kind())
	if err := headphones.Close(ctx); err != nil {
		log.Fatal(err)
	}
	if err := cheap.Close(ctx); err != nil {
		log.Fatal(err)
	}

	// Put the stock back.
	_, err = shop.Exec(ctx, `
		UPDATE [Shop].[Products]
		SET ([Stock]: [Stock] - 1)
		WHERE [Sku] = 'HOM-3001'`)
	if err != nil {
		log.Fatal(err)
	}
}
```

It prints:

```text
HOM-3001 change
```

`Kind()` says which of the three the server made, `mnemic.SubscriptionChange`, `SubscriptionDependency` or `SubscriptionPlugin`, which each notification's `Kind` repeats. `ID()` is the identifier the server named the subscription by.

### Details

- A statement whose first word is no `SUBSCRIBE` is refused before it is sent. The first word is read in any case, past comments and the white space MQL skips, U+0020 and U+0009 to U+000D ([a statement's first word](../conventions.md#a-statements-first-word)).
- So `SUBSCRIBED` and `SUBSCRIBE1` are refused, and so is a `SUBSCRIBE` after any other white space, such as a no-break space, which the server would refuse too.

## Dependencies

A dependency subscription names one document, by its primary key in a `WHERE`. It is told when a document that one references changes, through a reference, a pinned reference or an array of them, rather than when the document itself does. Each review in `[Shop].[Reviews]` references the product it reviews, so a subscription to a review's dependencies is told when that product changes:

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

	review := mnemic.MustParseUUID("40000000-0000-4000-8000-000000000001")
	reviewed, err := shop.Subscribe(ctx, `
		SUBSCRIBE TO DEPENDENCY [Shop].[Reviews]
		WHERE [Id] = @id`,
		mnemic.Named("id", review))
	if err != nil {
		log.Fatal(err)
	}
	defer reviewed.Close(ctx)
	_, err = shop.Exec(ctx, `
		UPDATE [Shop].[Products]
		SET ([Stock]: [Stock] + 1)
		WHERE [Sku] = 'ELE-2001'`)
	if err != nil {
		log.Fatal(err)
	}

	wait, cancel := context.WithTimeout(ctx, 10*time.Second)
	defer cancel()
	change, err := reviewed.Next(wait)
	if err != nil {
		log.Fatal("no change within ten seconds: ", err)
	}
	fmt.Println(change.Kind, change.Collection, change.Key.Value, change.ChangeType)
	fmt.Println(change.SourceCollection, change.SourceKey.Value)

	// Put the stock back.
	_, err = shop.Exec(ctx, `
		UPDATE [Shop].[Products]
		SET ([Stock]: [Stock] - 1)
		WHERE [Sku] = 'ELE-2001'`)
	if err != nil {
		log.Fatal(err)
	}
}
```

It prints:

```text
dependency [Shop].[Reviews] 40000000-0000-4000-8000-000000000001 Update
[Shop].[Products] ELE-2001
```

The notification's `Collection` and `Key` name the review. Its `SourceCollection` and `SourceKey` name the product whose change reached it, and its `ChangeType` and `Time` are the product's change. A dependency subscription takes a `WHERE` always. The review's own changes reach a change subscription to it, `SUBSCRIBE TO [Shop].[Reviews] WHERE [Id] = @id`.

## Plugin channels

A plugin running on the server can publish events on channels of its own, and a plugin-channel subscription receives those of one channel: `SUBSCRIBE TO PLUGIN @plugin CHANNEL @channel`. The plugin is named by the `mnemic.UUID` that `LIST PLUGINS` lists as its `Id`, and the channel by its name, compared exactly. A plugin's documentation names its channels and what their payloads hold:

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

	workflow := mnemic.MustParseUUID("0f8c6e2a-5b1d-4a3e-9c7f-2d4b6a8e1c30")
	tasks, err := shop.Subscribe(ctx, "SUBSCRIBE TO PLUGIN @plugin CHANNEL @channel",
		mnemic.NamedArgs{"plugin": workflow, "channel": "task_ready"})
	if err != nil {
		log.Fatal(err)
	}
	defer tasks.Close(ctx)

	wait, cancel := context.WithTimeout(ctx, time.Second)
	defer cancel()
	task, err := tasks.Next(wait)
	switch {
	case errors.Is(err, context.DeadlineExceeded):
		fmt.Println(tasks.Kind(), "subscription: no task became ready")
	case err != nil:
		log.Fatal(err)
	default:
		fmt.Println(task.PluginID, task.Channel, string(task.Payload))
	}
}
```

It prints:

```text
plugin subscription: no task became ready
```

Each notification's `Kind` is `mnemic.SubscriptionPlugin`. It carries the `PluginID`, the `Channel` and the `Payload`, the bytes the plugin published, which the client hands on as they are. Its `Collection`, `Key` and `ChangeType` are empty. The server makes the subscription whether or not the plugin runs on it, or ever publishes on the channel, so a subscription that receives nothing is no error. On a server without the plugin, as a server is unless its operator installed one, the program prints the line of the first case.

## Reading notifications

`Next(ctx)` returns the next notification, in the order they arrived. It waits until one does or the context ends, which leaves the subscription open. `All(ctx)` is an iterator of them that ends when the subscription does, and leaving its loop early closes the subscription:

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

	changes, err := shop.Subscribe(ctx, "SUBSCRIBE TO [Shop].[Customers]")
	if err != nil {
		log.Fatal(err)
	}
	_, err = shop.Exec(ctx, `
		UPDATE [Shop].[Customers]
		SET ([Email]: NULL)
		WHERE [Id] = 3`)
	if err != nil {
		log.Fatal(err)
	}

	wait, cancel := context.WithTimeout(ctx, 10*time.Second)
	defer cancel()
	for change, err := range changes.All(wait) {
		if err != nil {
			log.Fatal("no change within ten seconds: ", err)
		}
		fmt.Println(change.ChangeType, change.Key.Value)
		break
	}
}
```

It prints:

```text
Update 3
```

Notifications wait in the subscription until your program reads them. Once `Config.SubscriptionBuffer`, 1,024 by default, wait unread, the connection stops reading the socket, so the server holds the rest until your program takes them. While a statement on the connection awaits its answer, the connection reads on past the bound, so the notifications never hold an answer up.

A subscription whose notifications nobody reads still keeps its connection from reading anything else between statements, including a Pong. So read each subscription on a goroutine of its own, or give it a connection of its own. The server in turn holds only so many notifications a connection has not read, and ends the session of one that leaves more ([unread pushes](../../Protocol/push.md#unread-pushes)).

## How a subscription ends

A subscription you end ends without an error: `Next` returns `io.EOF`, the loop of `All` stops, and the notifications it has not read are dropped. You end it with any of these:

- `Close(ctx)`, which sends `UNSUBSCRIBE` with the subscription's identifier and returns once the server answered;
- `Reset`, which ends every subscription of the session;
- closing the connection;
- releasing the lease it was made on.

The subscription also ends on its own, and `Next` and `All` then return the end once the notifications that arrived before it are read:

- The server ends it when a drop commits that removes its collection, or a relation its condition reads: a `*mnemic.Error` of class `User`, code [`COLLECTION_NOT_FOUND`](../../MqlReference/errors.md#collection_not_found).
- A connection that fails ends its subscriptions with its failure, such as a `*mnemic.ConnectionError`. So does a session the server ends, with its [`SESSION_TERMINATED`](../../MqlReference/errors.md#session_terminated) or [`SESSION_ENDED`](../../MqlReference/errors.md#session_ended) error.
- The client does not subscribe again on its own. A program that connects again subscribes again, and reads what it may have missed.

`Done()` is closed once the subscription ended, and `Err()` is then what ended it, `nil` when your program did. Closing a subscription that already ended sends nothing.

## Subscriptions on a pool

`pool.Subscribe` leases a connection to the subscription alone, which no other caller gets while the subscription lives. The pool takes the connection back, through a reset, once the subscription is closed or ended:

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
	pool, err := mnemic.NewPool(os.Getenv("MNEMIC_URL"))
	if err != nil {
		log.Fatal(err)
	}
	defer pool.Close()

	ctx := context.Background()
	changes, err := pool.Subscribe(ctx, "SUBSCRIBE TO [Shop].[Products]")
	if err != nil {
		log.Fatal(err)
	}
	_, err = pool.Exec(ctx, `
		UPDATE [Shop].[Products]
		SET ([Stock]: [Stock] + 1)
		WHERE [Sku] = 'HOM-3001'`)
	if err != nil {
		log.Fatal(err)
	}

	wait, cancel := context.WithTimeout(ctx, 10*time.Second)
	defer cancel()
	change, err := changes.Next(wait)
	if err != nil {
		log.Fatal("no change within ten seconds: ", err)
	}
	fmt.Println(change.ChangeType, change.Key.Value)
	if err := changes.Close(ctx); err != nil {
		log.Fatal(err)
	}

	// Put the stock back.
	_, err = pool.Exec(ctx, `
		UPDATE [Shop].[Products]
		SET ([Stock]: [Stock] - 1)
		WHERE [Sku] = 'HOM-3001'`)
	if err != nil {
		log.Fatal(err)
	}
}
```

It prints:

```text
Update HOM-3001
```

A subscription made with `Subscribe` on a lease ends, without an error, when the lease is released, since the pool resets the session. Closing the pool ends its subscriptions the same way.

## See also

- [Subscriptions](../../MqlReference/subscriptions.md) — `SUBSCRIBE` and what each kind of subscription names
- [Subscriptions](../conventions.md#subscriptions) — how every client delivers notifications
- [Push frames](../../Protocol/push.md) — the notifications on the wire
