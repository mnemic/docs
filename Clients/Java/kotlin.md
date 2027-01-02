# Kotlin

Use the client from coroutines with `io.mnemic:mnemic-client-kotlin`: suspend functions over its calls, flows of rows and notifications, and a `transaction { }` builder.

These examples run on the sample database your [README](README.md#the-examples-collections) created.

## Suspend instead of block

Add the artifact to a Kotlin build:

```kotlin
dependencies {
    implementation("io.mnemic:mnemic-client-kotlin:1.0.0")
}
```

To run the examples, make an empty folder with these two files, a project like the README's that compiles Kotlin:

```kotlin title="settings.gradle.kts"
rootProject.name = "shop"
```

```kotlin title="build.gradle.kts"
plugins {
    kotlin("jvm") version "2.4.21"
    application
}

repositories {
    mavenCentral()
}

dependencies {
    implementation("io.mnemic:mnemic-client-kotlin:1.0.0")
}

application {
    mainClass = "MainKt"
}
```

Each program on this page is the file `src/main/kotlin/Main.kt` of this project, whose class is `MainKt`, and `gradle --quiet run` compiles and runs it.

The artifact adds functions to the client's own types in the package `io.mnemic.client.kotlin`. `connect` opens a connection, and `awaitExecute` runs a statement:

```kotlin title="src/main/kotlin/Main.kt"
import io.mnemic.client.kotlin.awaitExecute
import io.mnemic.client.kotlin.connect
import io.mnemic.client.kotlin.queryFlow
import java.math.BigDecimal
import kotlinx.coroutines.runBlocking

fun main(): Unit = runBlocking {
    connect(System.getenv("MNEMIC_URL")).use { shop ->
        shop.awaitExecute(
            """
            INSERT INTO [Shop].[Products]
              ([Sku]: @sku, [Name]: @name, [Price]: @price, [Stock]: @stock)
            ON CONFLICT DO NOTHING
            """,
            mapOf("sku" to "HOM-3001", "name" to "Pour-over coffee set",
                "price" to BigDecimal(540), "stock" to 8),
        )
        val cheap = """
            FROM [Shop].[Products]
            WHERE [Price] < @limit
            ORDER BY [Name]
            SELECT [Sku], [Name]
            """
        shop.queryFlow(cheap, mapOf("limit" to BigDecimal(3000)))
            .collect { product -> println("${product.get("Sku")}: ${product.get("Name")}") }
    }
}
```

```shell
gradle --quiet run
```

It prints:

```text
ELE-2001: Aurora headphones
HOM-3002: Ceramic mug set
CMP-1102: Ergonomic mouse
CMP-1101: Mechanical keyboard
HOM-3001: Pour-over coffee set
```

`awaitExecute`, `awaitBatch`, `awaitPing`, `awaitReset`, `awaitBegin`, `awaitSubscribe` and `awaitClose` suspend where the client's calls block. Their names differ from the client's because a member always wins over an extension: `shop.execute(…)` is the blocking call, which a coroutine on a dispatcher's few threads must not make. Every value is what the client decodes ([values](values.md)), and every parameter binds as the client binds it ([queries](queries.md)).

The artifact depends on the client, the Kotlin standard library and `kotlinx-coroutines-core`. It is built with Kotlin 2.4 and kotlinx.coroutines 1.11, for Java 21: its POM names `org.jetbrains.kotlin:kotlin-stdlib` 2.4.21 and `org.jetbrains.kotlinx:kotlinx-coroutines-core-jvm` 1.11.0.

## No dispatcher thread waits

Each blocking call runs on a virtual thread of its own, so a coroutine waiting for an answer holds no thread of its dispatcher, not even the one thread of a UI's dispatcher. A coroutine keeps its context: the code after a call runs where the coroutine runs.

## Cancellation

Cancelling a coroutine cancels the statement it waits for, and the statement's answer decides what the coroutine gets, as the client's [cancellation](cancellation.md) does:

- A statement the server cancelled throws the coroutine's `CancellationException`, with the client's `CancelledException` suppressed in it.
- A write that completed before the cancellation reached the server returns its outcome, and the cancellation surfaces at the coroutine's next suspension.
- A connection, lease, transaction or subscription that a cancelled call opened anyway is closed.

```kotlin title="src/main/kotlin/Main.kt"
import io.mnemic.client.kotlin.awaitExecute
import io.mnemic.client.kotlin.awaitPing
import io.mnemic.client.kotlin.connect
import kotlinx.coroutines.TimeoutCancellationException
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout

fun main(): Unit = runBlocking {
    connect(System.getenv("MNEMIC_URL")).use { shop ->
        val slow = """
            FROM SERIES 0 TO 2000000000 [s]
            WHERE [Value] < 0
            SELECT COUNT(*) AS [Count]
            """
        try {
            withTimeout(200) {
                shop.awaitExecute(slow)
            }
        } catch (timedOut: TimeoutCancellationException) {
            println("cancelled: ${timedOut.message}")
        }
        shop.awaitPing()
        println("the connection goes on")
    }
}
```

```shell
gradle --quiet run
```

It prints:

```text
cancelled: Timed out waiting for 200 ms
the connection goes on
```

`withTimeout` discards an outcome that arrives after its time, including a committed write's. A `RequestOptions` timeout reports that outcome instead.

## Flows

`queryFlow` is a cold flow of a statement's rows. Each collection runs the statement once and emits its rows as they arrive, through a buffer. A collector that stops early, by `take` or by its own cancellation, cancels the rest of the statement, which the flow closes before it completes.

`subscriptionFlow` is a flow of a `SUBSCRIBE` statement's notifications, which subscribes when it is collected and unsubscribes when the collection ends. `Subscription.asFlow()` turns a subscription made already into a flow to collect once. A subscription that `awaitSubscribe` made exists once it returns, so every change committed after it reaches it, while a `subscriptionFlow` subscribes only once it is collected:

```kotlin title="src/main/kotlin/Main.kt"
import io.mnemic.client.ChangeNotification
import io.mnemic.client.kotlin.asFlow
import io.mnemic.client.kotlin.awaitExecute
import io.mnemic.client.kotlin.awaitSubscribe
import io.mnemic.client.kotlin.connect
import io.mnemic.client.kotlin.queryFlow
import kotlinx.coroutines.async
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.take
import kotlinx.coroutines.flow.toList
import kotlinx.coroutines.runBlocking

fun main(): Unit = runBlocking {
    val url = System.getenv("MNEMIC_URL")
    connect(url).use { shop ->
        val first = shop.queryFlow("""
                FROM SERIES 0 TO 1000000 [s]
                SELECT [Value]""")
            .take(3)
            .map { it.get("Value") }
            .toList()
        println(first)
        val products = shop.awaitSubscribe("SUBSCRIBE TO [Shop].[Products]")
        val change = async { products.asFlow().first() as ChangeNotification }
        val restock = """
                UPDATE [Shop].[Products]
                SET ([Stock]: 12)
                WHERE [Sku] = 'ELE-2001'"""
        connect(url).use { writer -> writer.awaitExecute(restock) }
        println("${change.await().changeType()} ${change.await().key()}")
    }
}
```

```shell
gradle --quiet run
```

It prints:

```text
[0, 1, 2]
UPDATE ELE-2001
```

## Transactions

`transaction { }` runs its block in a transaction and commits it when the block returns, by the client's [transactions](transactions.md). The block runs again as the failure that decides its attempt says: after an error of a retryable class, or on a pool after the end of the connection before the `COMMIT` was written. It never runs again after a `COMMIT` whose outcome is unknown.

The block runs in the calling coroutine, with the `Transaction` as its receiver, and runs its statements with `awaitExecute` and `queryFlow`. It must not commit or roll back, which the builder does. What the block throws rolls the transaction back and reaches the caller as itself, and cancelling the coroutine cancels the statement in flight and rolls back:

```kotlin title="src/main/kotlin/Main.kt"
import io.mnemic.client.TransactionOptions
import io.mnemic.client.kotlin.awaitExecute
import io.mnemic.client.kotlin.connect
import io.mnemic.client.kotlin.transaction
import java.util.UUID
import kotlinx.coroutines.runBlocking

fun main(): Unit = runBlocking {
    connect(System.getenv("MNEMIC_URL")).use { shop ->
        val order = UUID.randomUUID()
        val lines =
            shop.transaction(TransactionOptions.defaults()) {
                awaitExecute(
                    "INSERT INTO [Shop].[Orders] ([Id]: @id, [CustomerId]: 3)",
                    mapOf("id" to order),
                )
                awaitExecute(
                    """
                    INSERT INTO [Shop].[Lines]
                      ([OrderId]: @order, [Sku]: 'ELE-2001', [Quantity]: 1, [UnitPrice]: 2490)
                    """,
                    mapOf("order" to order),
                ).affectedCount()
            }
        println("placed an order with $lines line")
        // Delete the order and its line, so the sample stays as the README made it.
        shop.awaitExecute(
            """
            DELETE FROM [Shop].[Lines]
            WHERE [OrderId] = @order
            """,
            mapOf("order" to order),
        )
        shop.awaitExecute(
            """
            DELETE FROM [Shop].[Orders]
            WHERE [Id] = @order
            """,
            mapOf("order" to order),
        )
    }
}
```

```shell
gradle --quiet run
```

It prints:

```text
placed an order with 1 line
```

`awaitBegin` begins a transaction to end by hand with `awaitCommit` and `awaitRollback`.

## Pools

The pool's calls suspend the same way: `awaitExecute`, `queryFlow`, `awaitBatch`, `subscriptionFlow` and `transaction { }` lease a connection for the call. `awaitAcquire` leases one, and `withConnection { }` leases one for its block and gives it back when the block ends, also when the coroutine is cancelled:

```kotlin title="src/main/kotlin/Main.kt"
import io.mnemic.client.Mnemic
import io.mnemic.client.kotlin.awaitExecute
import io.mnemic.client.kotlin.withConnection
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.runBlocking

fun main(): Unit = runBlocking {
    Mnemic.pool(System.getenv("MNEMIC_URL")).use { pool ->
        val counts =
            listOf("[Shop].[Products]", "[Shop].[Customers]")
                .map { collection ->
                    async {
                        pool.awaitExecute("""
                                FROM $collection
                                SELECT COUNT(*) AS [Count]""")
                            .rows()[0]
                            .get("Count")
                    }
                }
                .awaitAll()
        val session =
            pool.withConnection { lease ->
                lease.awaitExecute("SET STATEMENT TIMEOUT '30s'")
                lease.sessionState().holdsSettings()
            }
        println("$counts, settings held: $session")
    }
}
```

```shell
gradle --quiet run
```

It prints:

```text
[5, 3], settings held: true
```

## See also

- [Transactions](transactions.md)
- [Cancellation](cancellation.md)
- [Subscriptions](subscriptions.md)
- [The pool](pooling.md)
- [Several servers](several-servers.md#kotlin) — **Enterprise.** A pool that finds the server that takes writes.
