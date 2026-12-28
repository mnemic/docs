# Errors

Tell what failed by the exception the client throws, and decide what to do by its class and its code.

These examples run on the sample database your [README](README.md#the-examples-collections) created.

## Catch a refused statement

Every failure of a call for a database reason is an unchecked `MnemicException`. A statement the server refuses throws a `ServerException`. Its `code()` names the error, such as [`UNIQUE_VIOLATION`](../../MqlReference/errors.md#unique_violation), and its `errorClass()` says what kind of failure it is ([errors](../../MqlReference/errors.md)):

```java title="src/main/java/Main.java"
import io.mnemic.client.Connection;
import io.mnemic.client.Mnemic;
import io.mnemic.client.ServerException;

public class Main {
    public static void main(String[] args) {
        try (Connection shop = Mnemic.connect(System.getenv("MNEMIC_URL"))) {
            shop.execute("""
                    INSERT INTO [Shop].[Products]
                      ([Sku]: 'ELE-2001', [Name]: 'Again', [Price]: 1, [Stock]: 1)""");
        } catch (ServerException refused) {
            if (!refused.code().equals("UNIQUE_VIOLATION")) {
                throw refused;
            }
            System.out.println(refused.errorClass().mqlName() + " " + refused.code()
                    + ": that SKU exists.");
        }
    }
}
```

It prints:

```text
User UNIQUE_VIOLATION: that SKU exists.
```

`serverMessage()` is the server's text for people, and `sessionState()` is what the session held once the statement settled, when the answer said. Decide on a failure by its class and its members, never by its message, which is written for people and may change.

## Catch a refused sign-in

A sign-in the server refuses throws from `Mnemic.connect`, and from a pool's call that opens a connection. It is a `ServerException` of class `ErrorClass.USER` and code [`AUTHENTICATION_FAILED`](../../MqlReference/errors.md#authentication_failed), for a wrong password, an unknown or disabled user or too many failed attempts. It does not say which ([authentication](../../Protocol/connection.md#authentication)):

```java title="src/main/java/Main.java"
import io.mnemic.client.Connection;
import io.mnemic.client.ConnectionOptions;
import io.mnemic.client.ErrorClass;
import io.mnemic.client.Mnemic;
import io.mnemic.client.ServerException;

public class Main {
    public static void main(String[] args) {
        ConnectionOptions options = ConnectionOptions.builder()
                .credentials("app", "not-the-password")
                .build();
        try (Connection shop = Mnemic.connect(System.getenv("MNEMIC_URL"), options)) {
            System.out.println("signed in to " + shop.database());
        } catch (ServerException refused) {
            boolean signIn = refused.errorClass() == ErrorClass.USER
                    && refused.code().equals("AUTHENTICATION_FAILED");
            if (!signIn) {
                throw refused;
            }
            System.out.println("The server refused the user name or the password.");
        }
    }
}
```

It prints:

```text
The server refused the user name or the password.
```

## The client's exceptions

Every exception the client throws for a database reason is one of these, each with a `getMessage()` for people and the members that say what happened:

| Exception | What failed | Its members |
|---|---|---|
| `ServerException` | The server refused a statement or the sign-in, or ended a subscription. | `errorClass()`, the error's class, whose `mqlName()` names it as MQL does, such as `Conflict`.<br>`code()`, the stable code a program decides by.<br>`serverMessage()`, for people.<br>`sessionState()`, when the answer reported it.<br>`isRetryable()`, whether the class is one `runTransaction` runs again on.<br>Its `getMessage()` is the class, the code and the server's message, such as `Conflict/TX_CONFLICT_FWW: …`. |
| `SessionTerminatedException`, a `ServerException` | The server ended the session with a SessionTerminated notice, because its database was dropped or closed or the server is stopping. Every statement still waiting fails with it, and every statement sent after it. | Class `ErrorClass.CANCELLATION`, code [`SESSION_TERMINATED`](../../MqlReference/errors.md#session_terminated). |
| `SessionEndedException`, a `ServerException` | A server plugin ended the session for a reason of its own, between statements. None of the statements it failed ran. | `reason()`, the plugin's code, such as `MAINTENANCE`.<br>Class `ErrorClass.TRANSIENT`, code `SESSION_ENDED`. |
| `TransactionOutcomeUnknownException`, a `ServerException` | Whether a commit took effect cannot be known ([unknown commit outcomes](transactions.md#unknown-commit-outcomes)). | `transactionId()`, the transaction that may have committed.<br>`getCause()`, the connection's failure when no answer came. |
| `ConnectionException` | A connection could not be opened or stopped working: the server could not be reached, the TLS handshake or the fingerprint refused it, a bound passed, the socket failed or you closed it. | `outcome()`, `RequestOutcome.NOT_SENT` for a statement never written, which therefore had no effect, and `UNKNOWN` for one written whose answer never came, which may have committed.<br>`getCause()`, the failure underneath. |
| `ProtocolException`, a `ConnectionException` | A frame from the server broke the protocol, which ended the connection. | `category()`, the rule the frame broke, a `FaultCategory` such as `GRAMMAR`.<br>`outcome()`. |
| `CancelledException` | A statement was cancelled by a `CancelHandle`, an interrupt or closing its rows ([cancellation](cancellation.md)). | `serverError()`, the server's `Cancellation` error when it answered with one.<br>`sessionState()`. |
| `RequestTimeoutException`, a `CancelledException` | A statement's or a batch's own timeout passed. | Those of `CancelledException`. |
| `PoolExhaustedException` | An acquire found every connection of the pool leased for its whole acquire timeout ([the pool](pooling.md#sizing-and-waiting)). | `maxSize()`, the pool's size.<br>`waited()`, how long it waited. |
| `NoServerException` | None of several servers fitted a call within the time to choose one, or the addresses given are not of one group ([several servers](several-servers.md#when-no-server-fits)). | `code()`, one of the class's constants.<br>`isRetryable()`.<br>`waited()`, how long it waited.<br>`servers()`, each with its address, state and last failure. |
| `BatchException` | A statement of a batch failed, or its `COMMIT` was refused, and nothing of the batch committed but what a statement commits by itself ([batches](transactions.md#batches)). | `index()`, the statement's.<br>`outcomes()`, the answers before it.<br>`failure()`, the failure, also its cause. |

The client refuses some calls before anything is sent:

- A row of another shape than its decoder holds it to is refused with a `ShapeException`, an `IllegalArgumentException` whose message names where the row first differs ([another shape](types.md#when-a-row-has-another-shape)).
- A URL the client cannot read and a value it cannot bind are refused with an `IllegalArgumentException`.
- A statement on a connection that already ended is refused with the failure of that end, a `ConnectionException` once you closed it.
- A statement on a pool you closed, a lease you gave back or a transaction that ended is refused with an `IllegalStateException`.
- The code generator's own failures are a `CodegenException` ([code generation](codegen.md#choosing-what-to-generate)).

## What to retry

A `ServerException` of class `Conflict`, `Transient` or `ResourcePressure` is one `isRetryable()` holds, and `runTransaction` runs the whole transaction again after it ([when transactions collide](transactions.md#when-transactions-collide)). Fix the statement after an error of class `User` or `Validation`, and check the server's health after a fault ([errors](../../MqlReference/errors.md)).

## See also

- [Errors](../../MqlReference/errors.md)
- [Transactions](transactions.md)
- [Cancellation](cancellation.md)
- [Defaults](../conventions.md#defaults)
