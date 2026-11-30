# Subscriptions

Hear about each change to the documents you name as it commits, with `subscribe` and a `SUBSCRIBE` statement.

These examples run on the sample database your [README](README.md#the-examples-collections) created.

## Watch for changes

`subscribe` runs a `SUBSCRIBE` statement and delivers its notifications. This watcher waits at most 10 seconds for one change to the headphones, which a writer on a virtual thread makes, and exits with 1 when none comes:

```java title="src/main/java/Main.java"
import io.mnemic.client.ChangeNotification;
import io.mnemic.client.Connection;
import io.mnemic.client.Mnemic;
import io.mnemic.client.Notification;
import io.mnemic.client.Subscription;
import java.time.Duration;
import java.util.Map;
import java.util.Optional;

public class Main {
    public static void main(String[] args) throws Exception {
        String url = System.getenv("MNEMIC_URL");
        String watch = "SUBSCRIBE TO [Shop].[Products] WHERE [Sku] = @sku";
        try (Connection shop = Mnemic.connect(url);
                Subscription changes = shop.subscribe(watch, Map.of("sku", "ELE-2001"))) {
            String restock = """
                    UPDATE [Shop].[Products]
                    SET ([Stock]: 12)
                    WHERE [Sku] = 'ELE-2001'""";
            Thread writer = Thread.ofVirtual().start(() -> {
                try (Connection other = Mnemic.connect(url)) {
                    other.execute(restock);
                }
            });
            Optional<Notification> next = changes.poll(Duration.ofSeconds(10));
            writer.join();
            if (next.isEmpty()) {
                System.err.println("No change came within 10 seconds.");
                System.exit(1);
            }
            ChangeNotification change = (ChangeNotification) next.get();
            System.out.println(
                    change.changeType() + " " + change.collection() + " " + change.key());
        }
    }
}
```

It prints:

```text
UPDATE [Shop].[Products] ELE-2001
```

A `ChangeNotification` carries the changed document's `collection()` and its `key()`, whose `keyType()` is the collection's primary key's type. It carries the `changeType()` and the time of the change, `committedAt()`, in UTC: the instant it committed, or for `VERSION_ACTIVATED` and `VERSION_EXPIRED` the temporal boundary at which the version took effect or ended. It does not carry the document, which you read when you need it.

`ChangeType` is `INSERT`, `UPDATE` or `DELETE`, `SEAL` or `UNSEAL`, and in a temporal collection also `INSERT_VERSION`, `TEMPORAL_END`, `VERSION_ACTIVATED` and `VERSION_EXPIRED`. Notifications are a signal, not a log: one sent while a connection is down is not sent again ([subscriptions](../../MqlReference/subscriptions.md)).

## What a subscription names

The statement is MQL as any other, its values parameters:

```java title="src/main/java/Main.java"
import io.mnemic.client.ChangeNotification;
import io.mnemic.client.Connection;
import io.mnemic.client.Mnemic;
import io.mnemic.client.Subscription;
import java.math.BigDecimal;
import java.time.Duration;
import java.util.Map;

public class Main {
    public static void main(String[] args) {
        try (Connection shop = Mnemic.connect(System.getenv("MNEMIC_URL"));
                Subscription headphones = shop.subscribe(
                        "SUBSCRIBE TO [Shop].[Products] WHERE [Sku] = @sku",
                        Map.of("sku", "ELE-2001"));
                Subscription cheap = shop.subscribe(
                        "SUBSCRIBE TO [Shop].[Products] WHERE [Price] < @limit",
                        Map.of("limit", new BigDecimal("1000")))) {
            shop.execute("""
                    UPDATE [Shop].[Products]
                    SET ([Stock]: 45)
                    WHERE [Sku] = 'CMP-1102'""");
            ChangeNotification change =
                    (ChangeNotification) cheap.poll(Duration.ofSeconds(10)).orElseThrow();
            System.out.println(change.key() + " " + cheap.kind() + ", nothing for the headphones: "
                    + headphones.poll(Duration.ZERO).isEmpty());
        }
    }
}
```

It prints:

```text
CMP-1102 CHANGE, nothing for the headphones: true
```

- `SUBSCRIBE TO [Shop].[Products]` names every document of the collection. A `WHERE` names the documents its condition matches, before or after the change, and a primary key's equality one document.
- `SUBSCRIBE TO DEPENDENCY [Shop].[Reviews] WHERE …` names one document by its primary key and is told when a document it references changes ([dependencies](#dependencies)).
- `SUBSCRIBE TO PLUGIN @plugin CHANNEL @channel` receives the events a plugin running on the server publishes on a channel ([plugin channels](#plugin-channels)).

`kind()` says which of the three the server made, `SubscriptionKind.CHANGE`, `DEPENDENCY` or `PLUGIN`, and `id()` is the identifier the server named the subscription by.

### Details

- `SUBSCRIBE` is read in any case, past comments and the white space MQL skips between tokens, U+0020 and U+0009 to U+000D ([a statement's first word](../conventions.md#a-statements-first-word)).
- A statement whose first word is another, such as `UNSUBSCRIBE`, `SUBSCRIBED` or `SUBSCRIBE1`, is refused with an `IllegalArgumentException` before it is sent. So is one that begins with no word, as one does that begins with other white space, such as U+00A0.
- On a pool, the client refuses such a statement before a connection is leased for it.

## Dependencies

A dependency subscription names one document, by its primary key in a `WHERE`. It is told when a document the named one references changes, through a reference, a pinned reference or an array of them, rather than when the named document itself does. The sample database's reviews each reference the product they review, so a subscription to a review's dependencies is told when that product changes:

```java title="src/main/java/Main.java"
import io.mnemic.client.ChangeNotification;
import io.mnemic.client.Connection;
import io.mnemic.client.Mnemic;
import io.mnemic.client.Subscription;
import java.time.Duration;
import java.util.Map;
import java.util.UUID;

public class Main {
    public static void main(String[] args) {
        UUID review = UUID.fromString("40000000-0000-4000-8000-000000000001");
        String reviewed = "SUBSCRIBE TO DEPENDENCY [Shop].[Reviews] WHERE [Id] = @id";
        try (Connection shop = Mnemic.connect(System.getenv("MNEMIC_URL"));
                Subscription product = shop.subscribe(reviewed, Map.of("id", review))) {
            shop.execute("""
                    UPDATE [Shop].[Products]
                    SET ([Stock]: 12)
                    WHERE [Sku] = 'ELE-2001'""");
            ChangeNotification change =
                    (ChangeNotification) product.poll(Duration.ofSeconds(10)).orElseThrow();
            System.out.println(product.kind() + " " + change.collection() + " " + change.key());
            System.out.println(change.changeType() + " " + change.sourceCollection() + " "
                    + change.sourceKey());
        }
    }
}
```

It prints:

```text
DEPENDENCY [Shop].[Reviews] 40000000-0000-4000-8000-000000000001
UPDATE [Shop].[Products] ELE-2001
```

The notification's `collection()` and `key()` name the review, and its `sourceCollection()` and `sourceKey()` the product whose change reached it, with `sourceKeyType()` the type of that key. `isDependency()` holds, and its `changeType()` and `committedAt()` are the product's change.

A dependency subscription takes a `WHERE` always. The review's own changes reach a change subscription to it, `SUBSCRIBE TO [Shop].[Reviews] WHERE [Id] = @id`.

## Plugin channels

A plugin running on the server can publish events on channels of its own, and a plugin-channel subscription receives those of one channel: `SUBSCRIBE TO PLUGIN @plugin CHANNEL @channel`. It names the plugin by the `UUID` that `LIST PLUGINS` lists as its `Id`, and the channel by its name, compared exactly.

Each notification is a `PluginNotification`, carrying the `pluginId()`, the `channel()` and the `payload()`, the bytes the plugin published, which the client hands on as they are. The subscription's `kind()` is `SubscriptionKind.PLUGIN`, and a plugin's documentation names its channels and what their payloads hold:

```java title="src/main/java/Main.java"
import io.mnemic.client.Connection;
import io.mnemic.client.Mnemic;
import io.mnemic.client.Notification;
import io.mnemic.client.PluginNotification;
import io.mnemic.client.Subscription;
import java.nio.charset.StandardCharsets;
import java.time.Duration;
import java.util.Map;
import java.util.Optional;
import java.util.UUID;

public class Main {
    public static void main(String[] args) {
        UUID workflow = UUID.fromString("0f8c6e2a-5b1d-4a3e-9c7f-2d4b6a8e1c30");
        Map<String, Object> channel = Map.of("plugin", workflow, "channel", "task_ready");
        try (Connection shop = Mnemic.connect(System.getenv("MNEMIC_URL"));
                Subscription tasks = shop.subscribe(
                        "SUBSCRIBE TO PLUGIN @plugin CHANNEL @channel", channel)) {
            Optional<Notification> next = tasks.poll(Duration.ofSeconds(1));
            if (next.isEmpty()) {
                System.out.println(tasks.kind() + " subscription: no task became ready");
            } else {
                PluginNotification task = (PluginNotification) next.get();
                System.out.println(task.pluginId() + " " + task.channel() + " "
                        + new String(task.payload(), StandardCharsets.UTF_8));
            }
        }
    }
}
```

It prints:

```text
PLUGIN subscription: no task became ready
```

The server makes the subscription whether or not the plugin runs on it, or ever publishes on the channel, so a subscription that receives nothing is no error. On a server without the plugin, as a server is unless its operator installed one, the program prints the line above.

## Reading notifications

`poll(timeout)` returns the next notification, in the order they arrived, waiting up to the timeout. It is empty when none came or the subscription ended.

A `Subscription` is also `Iterable`, once, and `stream()` streams it, the iteration waiting for each notification until the subscription ends. An interrupt of the waiting thread ends the wait with a `CancelledException` and leaves the subscription open:

```java title="src/main/java/Main.java"
import io.mnemic.client.ChangeNotification;
import io.mnemic.client.Connection;
import io.mnemic.client.Mnemic;
import io.mnemic.client.Notification;
import io.mnemic.client.Subscription;

public class Main {
    public static void main(String[] args) throws Exception {
        String url = System.getenv("MNEMIC_URL");
        try (Connection shop = Mnemic.connect(url);
                Connection writer = Mnemic.connect(url);
                Subscription changes = shop.subscribe("SUBSCRIBE TO [Shop].[Products]")) {
            Thread reader = Thread.ofVirtual().start(() -> {
                for (Notification notification : changes) {
                    ChangeNotification change = (ChangeNotification) notification;
                    System.out.println(change.changeType() + " " + change.key());
                    break;
                }
            });
            writer.execute("""
                    UPDATE [Shop].[Products]
                    SET ([Stock]: 45)
                    WHERE [Sku] = 'CMP-1102'""");
            reader.join();
        }
    }
}
```

It prints:

```text
UPDATE CMP-1102
```

Notifications wait in the subscription until you read them. Once a subscription holds its notification buffer unread, 1,024 notifications by default, the connection stops reading the socket, so the server holds the rest until you take them. `ConnectionOptions.notificationBuffer` changes the buffer for each subscription of the connection.

While a statement on the connection awaits its answer, the connection reads on past the buffer, so the answer never waits behind notifications nobody reads. The server ends a session that leaves more unread than its own bound ([unread pushes](../../Protocol/push.md#unread-pushes)). So read each subscription on a thread of its own, or give it a connection of its own.

## How a subscription ends

When you end a subscription, it ends without an error: the iteration ends, `poll` returns empty, and the notifications you have not read are dropped. End it in any of these ways:

- `close()`, which sends `UNSUBSCRIBE` with the subscription's identifier and returns once the server answered;
- `reset()` of the connection, which ends every subscription of the session;
- closing the connection;
- giving back the lease it was made on.

The subscription also ends on its own, and the iteration and `poll` then throw the end once the notifications that arrived before it are read:

- The server ends it when a drop commits that removes its collection, or a relation its condition reads: a `ServerException` of class `User`, code [`COLLECTION_NOT_FOUND`](../../MqlReference/errors.md#collection_not_found).
- A connection that fails ends its subscriptions with its failure, such as a `ConnectionException`. The client does not subscribe again on its own, so to go on, connect again, subscribe again and read what you may have missed.

`isOpen()` says whether the subscription still delivers. Closing a subscription that already ended sends nothing.

## Subscriptions on a pool

`pool.subscribe` leases a connection to the subscription alone, which no other caller gets while the subscription lives. It gives the connection back, through a reset, once the subscription is closed or ended:

```java title="src/main/java/Main.java"
import io.mnemic.client.ChangeNotification;
import io.mnemic.client.ConnectionPool;
import io.mnemic.client.Mnemic;
import io.mnemic.client.Subscription;
import java.time.Duration;
import java.util.Map;
import java.util.UUID;

public class Main {
    public static void main(String[] args) {
        try (ConnectionPool pool = Mnemic.pool(System.getenv("MNEMIC_URL"))) {
            UUID order = UUID.randomUUID();
            try (Subscription changes = pool.subscribe("SUBSCRIBE TO [Shop].[Orders]")) {
                pool.execute(
                        "INSERT INTO [Shop].[Orders] ([Id]: @id, [CustomerId]: 3)",
                        Map.of("id", order));
                ChangeNotification change =
                        (ChangeNotification) changes.poll(Duration.ofSeconds(10)).orElseThrow();
                int used = pool.statistics().used();
                System.out.println(change.changeType() + " while " + used + " lease is out");
            }
            System.out.println(pool.statistics().used() + " leases out once it closed");
            // Delete the order, so the sample stays as the README made it.
            pool.execute("""
                    DELETE FROM [Shop].[Orders]
                    WHERE [Id] = @id""",
                    Map.of("id", order));
        }
    }
}
```

It prints:

```text
INSERT while 1 lease is out
0 leases out once it closed
```

## See also

- [Subscriptions](../../MqlReference/subscriptions.md)
- [Push frames](../../Protocol/push.md)
- [Subscriptions](../conventions.md#subscriptions)
- [The pool](pooling.md)
