# Errors

Catch what the client throws: every exception implements `MnemicException`, and a statement the server refuses throws a `ServerException` that names its error.

These examples run on the sample database your [README](README.md#the-examples-collections) created.

## Catch a refused statement

A statement the server refuses throws a `ServerException`, and the connection goes on to run the next statement:

```php title="refused.php"
<?php

declare(strict_types=1);

use Mnemic\Connection;
use Mnemic\Exception\UserException;

require __DIR__ . '/vendor/autoload.php';

$shop = Connection::connect((string) getenv('MNEMIC_URL'));
try {
    $shop->execute(
        "INSERT INTO [Shop].[Products]
        ([Sku]: 'ELE-2001', [Name]: 'Again', [Price]: 1, [Stock]: 0)",
    );
} catch (UserException $error) {
    if ($error->errorCode !== 'UNIQUE_VIOLATION') {
        throw $error;
    }
    echo 'That SKU exists: ', $error->errorCode, ' of class ', $error->errorClass->name, "\n";
}
$count = $shop->execute('FROM [Shop].[Products]')->rowCount;
echo $count, " products, and the connection carries on\n";
$shop->close();
```

```shell
php refused.php
```

It prints:

```text
That SKU exists: UNIQUE_VIOLATION of class User
5 products, and the connection carries on
```

A `ServerException`'s `errorCode` names the error, such as [`UNIQUE_VIOLATION`](../../MqlReference/errors.md#unique_violation), and its `errorClass` says what kind of failure it is, such as `ErrorClass::User` ([errors](../../MqlReference/errors.md)). `getMessage()` is the server's text for people. `sessionState` is what the session held once the statement settled, and `null` for an error that ended a subscription or the session rather than answering a statement. Each class throws its own subclass:

| Error class | Exception |
|---|---|
| `User` | `UserException` |
| `Transient` | `TransientException` |
| `Conflict` | `ConflictException` |
| `Cancellation` | `CancellationException`, and `SessionTerminatedException` for [`SESSION_TERMINATED`](../../MqlReference/errors.md#session_terminated), a session the server ended ([closing](connecting.md#closing)) |
| `Validation` | `ValidationException` |
| `ResourcePressure` | `ResourcePressureException` |
| `StructuralCorruption` | `StructuralCorruptionException` |
| `ContractViolation` | `ContractViolationException` |
| `PluginFault` | `PluginFaultException` |
| `Internal` | `InternalException` |

Every one of them is in `Mnemic\Exception`, and so is every other exception the client throws, but the code generator's own.

## Catch a refused sign-in

A Connect the server refuses throws a `UserException` of code [`AUTHENTICATION_FAILED`](../../MqlReference/errors.md#authentication_failed) and message `Authentication failed.`, for a wrong password, a user that does not exist or is disabled, or once failed attempts spent the server's limit. The message does not say which ([authentication](../../Protocol/connection.md#authentication)):

```php title="password.php"
<?php

declare(strict_types=1);

use Mnemic\Connection;
use Mnemic\ConnectionOptions;
use Mnemic\Exception\UserException;

require __DIR__ . '/vendor/autoload.php';

try {
    $options = new ConnectionOptions(password: 'not-the-password');
    $shop = Connection::connect((string) getenv('MNEMIC_URL'), $options);
    $shop->close();
} catch (UserException $refused) {
    if ($refused->errorCode !== 'AUTHENTICATION_FAILED') {
        throw $refused;
    }
    echo $refused->errorClass->name, ' ', $refused->errorCode, ': ', $refused->getMessage(), "\n";
}
```

```shell
php password.php
```

It prints:

```text
User AUTHENTICATION_FAILED: Authentication failed.
```

`Connection::connect` throws it, and so does a pool's call that opens a connection. It is no `ConnectionFailedException`, since the server was reached and refused. A Connect of any user but `sa` to a database the server does not hold is refused with [`INSUFFICIENT_PRIVILEGE`](../../MqlReference/errors.md#insufficient_privilege) instead, and creates nothing ([the connection URL](connecting.md#the-connection-url)).

## The client's exceptions

The client's own failures are exceptions of their own classes, each with a `getMessage()` for people and the members that say what happened:

| Exception | What failed | Its members |
|---|---|---|
| `ConnectionFailedException` | The connection could not be opened: the host resolved to no address that connected, the TLS handshake failed or refused the server's certificate, or a bound passed, before the Connect was sent or answered ([timeouts](connecting.md#timeouts-and-the-heartbeat)). | `getPrevious()`, the cause, a `TimeoutException` for a bound that passed. |
| `CertificateException`, a `ConnectionFailedException` | The server's certificate has another fingerprint than the one the connection trusts, lies outside its validity period, or names no address of a host that is an IP address, before the password is sent ([connecting](connecting.md#a-servers-own-certificate)). | |
| `ConnectionLostException` | The connection ended after a statement was written and before its answer arrived, so its outcome is unknown: a write it carried may have committed. | `getPrevious()`, the cause. |
| `ConnectionClosedException` | A statement never reached the server, since the connection was closed or had ended before it was written, or the connection's close cut its answer short. | `getPrevious()`, the failure that ended the connection, none after `close` ([closing](connecting.md#closing)). |
| `ProtocolException` | A frame from the server broke the protocol, which ended the connection. | |
| `CancelledException` | A statement its cancel handle or a loop left early cancelled, as the cancellation table reports it ([cancellation](cancellation.md)). Its subclass `RequestTimeoutException` is a statement its `timeout` cancelled. | `written` says whether the statement reached the server. `server` is the server's error that says so, a `ServerException` such as the `CancellationException` of code [`CANCELLED`](../../MqlReference/errors.md#cancelled), when it answered with one. `sessionState` is what the session held once the server answered. |
| `TransactionOutcomeUnknownException`, a `ServerException` | Whether a commit took effect cannot be known ([unknown commit outcomes](transactions.md#unknown-commit-outcomes)). | `transactionId`, the transaction that may have committed. `getPrevious()`, the connection's failure when no answer came. |
| `SessionEndedException`, a `TransientException` | A server plugin ended the session for a reason of its own, between statements. None of the statements it failed ran. | `reason`, the plugin's code, such as `MAINTENANCE`. |
| `TimeoutException` | A bound of the client's passed: a `ping` unanswered in its time, and the cause of the `ConnectionFailedException`, `ConnectionLostException` or `ConnectionClosedException` of a connect, a cancelled statement's grace or a reset that took too long. | |
| `BatchException` | A statement of a batch failed, or its `COMMIT` was refused, and nothing of the batch committed but what its statements commit by themselves ([batches](transactions.md#batches)). | `index` is the failing statement's. `outcomes` holds the answers before it, and `getPrevious()` is the failure. |
| `RollbackFailedException` | The `ROLLBACK` after a failed attempt of `runTransaction` was answered with an error too, or the one after a failed statement at `commit` failed, so the connection was closed ([transactions](transactions.md#when-transactions-collide)). | `errorClass` and `errorCode` are those of the server's error the failure holds, `null` when it holds none. `failure` is the attempt's failure, also `getPrevious()`, and `rollback` is the rollback's. |
| `PoolExhaustedException` | An acquire found every connection of the pool leased for its whole wait ([the pool](pooling.md)). | `address`, `database`, `maxConnections` and `waited`. |
| `NoServerException` | Among [several servers](several-servers.md#when-no-server-fits), none that fits the call was found in its time. | `errorCode`, one of the [codes](../server-groups.md#errors) every client has, `waited`, `servers`, and `nothingSent`, whether the call sent nothing. `isRetryable()` says whether a later try can succeed. |
| `UrlException` | The client cannot read a connection URL, before anything is sent ([connecting](connecting.md#the-connection-url)). | `rule`, the `UrlRule` it breaks, its value the rule's name in the conformance kit's `urls.json`. |
| `ValueException` | A value or an option the client cannot use, before anything is sent. A value cannot be a parameter, or a conversion would lose what it holds ([binding values](values.md#binding-values)). An option is out of its range, or the TLS options do not fit the URL ([a server's own certificate](connecting.md#a-servers-own-certificate)). That is options on a `tcp://` URL, a malformed fingerprint, a fingerprint beside a `caFile` or `caPath`, or a fingerprint of another key than the URL's. A pool refuses such options when it is made. | |
| `NameException` | A name MQL reads as none, written or read by `BracketedName` or the statement builder ([names](queries.md#names)). | `rule`, the `NameRule` it breaks, such as `NameRule::Empty`. |
| `InvalidOperationException` | A call the connection's state does not allow, such as a statement on a transaction that ended or on a lease given back. | |
| `ShapeException` | A row of another shape than the class it is decoded into ([when a row has another shape](types.md#when-a-row-has-another-shape)). | `path`, where the row first differs, such as `ProductName.Stock`. |
| `Mnemic\Codegen\CodegenException` | A catalog the code generator cannot read or generate from, or a choice that names nothing in it ([code generation](codegen.md)). | |

`ConnectionFailedException`, `ConnectionLostException` and `ConnectionClosedException` extend `ConnectionException`, so one `catch` takes every failure of a connection that could not carry a statement.

## What to retry

An error of class `Transient`, `Conflict` or `ResourcePressure` names a failure a new attempt may cure, and `ServerException::isRetryable()` says so. It says no for a [commit of unknown outcome](transactions.md#unknown-commit-outcomes), whatever its class. `runTransaction` runs its function again for them, and for the end of a pool's connection before the `COMMIT` was written ([when transactions collide](transactions.md#when-transactions-collide)). Every other class names a failure that comes back unchanged, as [should I retry?](../../MqlReference/errors.md#should-i-retry) sets out class by class.

Decide on a failure by its class and its members, never by its message, which is written for people and may change.

## See also

- [Errors](../../MqlReference/errors.md) — every code the server answers with, by class
- [Retrying transactions](../conventions.md#retrying-transactions) — the rule every client follows
- [Transactions](transactions.md) — what `runTransaction` runs again
- [Cancellation](cancellation.md) — what a cancelled statement throws
