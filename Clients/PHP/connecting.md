# Connecting

Connect to a Mnemic server from a URL, trust its certificate, and choose how a connection waits: blocking a script or suspending a fiber.

These examples run on the sample database your [README](README.md#the-examples-collections) created.

## Connect to a database

`Connection::connect` opens a connection to the database a URL names, here the one `MNEMIC_URL` names, and a `ConnectionOptions` gives it what no URL carries:

```php title="connect.php"
<?php

declare(strict_types=1);

use Mnemic\Connection;

require __DIR__ . '/vendor/autoload.php';

$shop = Connection::connect((string) getenv('MNEMIC_URL'));
$over = $shop->url()->tls ? 'TLS' : 'plain TCP';
echo 'Connected over ', $over, ', schema level ', $shop->schemaLevel(), "\n";
printf("A round trip takes %.1f ms\n", $shop->ping() * 1000);
$shop->close();
```

```shell
php connect.php
```

It prints:

```text
Connected over TLS, schema level 1
A round trip takes <n> ms
```

`schemaLevel()` counts the migrations committed to the database ([schema levels](codegen.md#schema-levels)), and `ping()` returns a round trip in seconds. Each call blocks its caller until its answer arrives ([blocking or fibers](#blocking-or-fibers)).

## The connection URL

```text
tcps://user:password@host:port/database?fingerprint=<fingerprint>&set.<name>=<value>
```

`ConnectionUrl::parse` reads a URL by the same grammar `Connection::connect` does, and `Connection::connect` takes the result as it takes the text:

```php title="parse.php"
<?php

declare(strict_types=1);

use Mnemic\ConnectionUrl;

require __DIR__ . '/vendor/autoload.php';

$url = ConnectionUrl::parse('tcps://app:app-password@db.example.com:5150/shop');
echo $url->host, ' ', $url->port, ' ', $url->database, ' ', $url->tls ? 'TLS' : 'plain', "\n";
```

```shell
php parse.php
```

It prints:

```text
db.example.com 5150 shop TLS
```

### Details

- A URL may name several servers that hold the same data, separated by commas, and say where reads go ([several servers](several-servers.md)).
- `tcps` connects over TLS 1.2 or 1.3, which needs `ext-openssl`. Without it, a `tcps://` connection fails with a `ConnectionFailedException`.
- `tcp` connects without TLS, which a server refuses unless its operator turned TLS off and accepted that passwords travel in the clear ([configuration](../../configuration.md#standalone-server-environment)).
- The port is `5150` when the URL names none, the port a server listens on unless its operator chose another.
- The database is the one the connection opens. A connection as `sa` to a database the server does not hold creates it, and any other user's is refused with [`INSUFFICIENT_PRIVILEGE`](../../MqlReference/errors.md#insufficient_privilege).
- The host is a name, an IPv4 address, or an IPv6 address in brackets in any of its text forms, such as `[::1]` or `[::ffff:192.0.2.1]`, without a zone ([host names](#host-names)).
- The user name, when the URL has user information, is never empty: `tcp://:pw@host` is refused. A URL without user information leaves the credentials to the options.
- A `?fingerprint=` on a `tcps://` URL trusts a server that runs its own certificate by that fingerprint ([a server's own certificate](#a-servers-own-certificate)).
- `set.` parameters, such as `?set.slow_query_threshold=500ms`, start the session with their values, on either scheme ([session parameters at connect](#session-parameters-at-connect)).
- A user name, password or database name with a character a URL reserves, such as a space, `@`, `:`, `/`, `?`, `#` or `%`, is percent-encoded in a URL, as `rawurlencode` does. The options' `user`, `password` and `database` take it as it is.
- A `?` left unencoded begins the query, so `tcps://app:pa?ss@db.example.com/shop` names the host `app` and the port `pa`, and the client refuses it.

The client refuses a URL that breaks the grammar with a [`UrlException`](errors.md) before anything is sent. Its `rule` is the `UrlRule` the URL breaks, named as the conformance kit's `urls.json` names it, such as `UrlRule::Port`, `port` ([URLs](../../Protocol/connection.md#urls)). The grammar refuses:

- another scheme than `tcp` or `tcps`, a fragment, a second path segment and a second `@`;
- an empty user name, an empty host or port, and a port outside 1 to 65535;
- a malformed IPv6 address or one with a zone, a `%` without two hexadecimal digits behind it, and decoded text that is not UTF-8;
- a query other than `fingerprint`, `set.` parameters and those for [several servers](../server-groups.md), one of these named twice, and a fingerprint that is malformed or on a `tcp://` URL;
- a `set.` parameter without `=`, with an empty name, a name over 127 bytes or a value over 4,096 bytes, named twice without regard to case, and more than 64 of them, which break `UrlRule::Set`, `set`;
- a `set.` name with a character other than an ASCII letter, a digit, `_` and `.`, which breaks `UrlRule::Set` too.

## A server's own certificate

A server given no certificate makes a self-signed one on its first start, keeps it with its data and logs its fingerprint at every start, in a log row whose message begins `TLS enabled — certificate fingerprint`. No authority vouches for the certificate, so the client trusts it by that fingerprint. The URL can carry it, as `MNEMIC_URL` does, or `TlsOptions`' `fingerprint` gives it in code, for a program that keeps it apart from the URL:

```php title="fingerprint.php"
<?php

declare(strict_types=1);

use Mnemic\Connection;
use Mnemic\ConnectionOptions;
use Mnemic\ConnectionUrl;
use Mnemic\TlsOptions;

require __DIR__ . '/vendor/autoload.php';

// The program takes the fingerprint out of MNEMIC_URL and gives it in the options instead.
$given = ConnectionUrl::parse((string) getenv('MNEMIC_URL'));
$url = new ConnectionUrl(
    $given->tls,
    $given->host,
    $given->port,
    $given->user,
    $given->password,
    $given->database,
);
$tls = new TlsOptions(fingerprint: (string) $given->fingerprint);
$shop = Connection::connect($url, new ConnectionOptions(tls: $tls));
$inOptions = $shop->url()->fingerprint === null ? 'yes' : 'no';
echo 'Trusted by the fingerprint in the options: ', $inOptions, "\n";
$shop->close();
```

```shell
php fingerprint.php
```

It prints:

```text
Trusted by the fingerprint in the options: yes
```

The fingerprint is the SHA-256 of the certificate's public key, taken from the certificate's own `subjectPublicKeyInfo` bytes. It takes the place of the authority and the host name: the client accepts the certificate with that fingerprint and no other, and only inside its validity period. A certificate that does not match, or whose validity period does not hold the current time, fails the connection with a [`CertificateException`](errors.md) before the client sends its password.

The server renews its certificate before it expires over the same key, so the fingerprint stays the same through renewals and restarts. It changes only when the operator rotates the certificate to a new key or supplies another one ([certificate fingerprints](../../security.md#certificate-fingerprints)).

### Details

- A fingerprint is 64 hexadecimal digits in either case, with an optional `:` between two pairs, in the URL and in the options. `TlsOptions::parseFingerprint` reads one by the same grammar, and `ConnectionUrl::parse` reads a URL's into its `fingerprint`, as its 64 digits in upper case.
- The client refuses a fingerprint of another form before a socket opens: in the URL with a [`UrlException`](errors.md) of `UrlRule::Fingerprint`, and in the options with a [`ValueException`](errors.md).
- The client still sends the URL's host as the TLS server name, or the options' `serverName` when they give one, and sends none when that name is an IP address.

When the URL has a fingerprint and the connection is given `TlsOptions` too, the client combines them before a socket opens:

| The URL's fingerprint beside options that give | What the connection trusts |
|---|---|
| No fingerprint, `caFile` or `caPath` | The URL's fingerprint. The options' client certificate and server name still apply. |
| A fingerprint of the same key, in either case or with colons | That key. |
| A fingerprint of another key | Nothing. The client refuses the options with a [`ValueException`](errors.md). |
| A `caFile` or `caPath` | Nothing. The client refuses the options with a [`ValueException`](errors.md). |

A pool refuses the same options with the same `ValueException` when it is made.

## A certificate an authority issued

The client accepts the server's certificate when an authority the system trusts issued it for the host name in the URL, as a browser does. A program that trusts another authority names it with `TlsOptions`' `caFile`, a PEM file, or `caPath`, a folder of hashed PEM files, which replace the system's authorities.

The quickstart's server signed its own certificate, so that certificate is its own authority. To try `caFile` against it, save the certificate as `authority.pem`. This program takes it from the server, and keeps it only when its key has the fingerprint `MNEMIC_URL` carries, hashed as [the protocol core](protocol-core.md#drive-the-core-over-a-socket) hashes it:

```php title="save-authority.php"
<?php

declare(strict_types=1);

use Mnemic\ConnectionUrl;

require __DIR__ . '/vendor/autoload.php';

$url = ConnectionUrl::parse((string) getenv('MNEMIC_URL'));
$host = str_contains($url->host, ':') ? '[' . $url->host . ']' : $url->host;
// The fingerprint vouches for the certificate, so the handshake itself checks nothing.
$context = stream_context_create(['ssl' => [
    'verify_peer' => false,
    'verify_peer_name' => false,
    'capture_peer_cert' => true,
]]);
$address = 'tls://' . $host . ':' . $url->port;
$stream = stream_socket_client($address, $code, $reason, 10.0, STREAM_CLIENT_CONNECT, $context);
if ($stream === false) {
    throw new RuntimeException($reason);
}
$certificate = stream_context_get_options($stream)['ssl']['peer_certificate'];
fclose($stream);
$key = openssl_pkey_get_details(openssl_pkey_get_public($certificate))['key'];
$spki = (string) base64_decode((string) preg_replace('/-----[^-]+-----|\s+/', '', $key), true);
if ($url->fingerprint === null || strtoupper(hash('sha256', $spki)) !== $url->fingerprint) {
    throw new RuntimeException("The server's certificate is not the one MNEMIC_URL names.");
}
openssl_x509_export_to_file($certificate, 'authority.pem');
echo "Saved the server's certificate as authority.pem\n";
```

```shell
php save-authority.php
```

It prints:

```text
Saved the server's certificate as authority.pem
```

A fingerprint names the one certificate to trust instead of an authority, so a `caFile` goes on a URL without one. This program connects by `MNEMIC_URL` without its fingerprint, and trusts the server by the authority in `authority.pem`:

```php title="authority.php"
<?php

declare(strict_types=1);

use Mnemic\Connection;
use Mnemic\ConnectionOptions;
use Mnemic\ConnectionUrl;
use Mnemic\TlsOptions;

require __DIR__ . '/vendor/autoload.php';

$given = ConnectionUrl::parse((string) getenv('MNEMIC_URL'));
$url = new ConnectionUrl(
    $given->tls,
    $given->host,
    $given->port,
    $given->user,
    $given->password,
    $given->database,
);
$tls = new TlsOptions(caFile: 'authority.pem');
$shop = Connection::connect($url, new ConnectionOptions(tls: $tls));
echo 'Trusted by its authority, schema level ', $shop->schemaLevel(), "\n";
$shop->close();
```

```shell
php authority.php
```

It prints:

```text
Trusted by its authority, schema level 1
```

### Details

- The client sends the URL's host as the TLS server name. A host that is an IP address sends none, and the certificate must name that address. A server that answers to another name than the URL's host is given that name as `serverName`.
- On Windows the system's authorities are the Windows certificate store, unless PHP's `openssl.cafile` or `openssl.capath` setting names authorities, which then take its place.
- Elsewhere they are OpenSSL's default locations, `SSL_CERT_FILE`, `SSL_CERT_DIR` or PHP's `openssl.cafile` setting. Where a build's OpenSSL finds no certificate there, the client takes the first CA bundle found where the Linux distributions keep one.
- The client refuses TLS options on a `tcp://` URL, and an empty file name, with a [`ValueException`](errors.md) before a socket opens.

## Revocation

The client checks a certificate's revocation as far as PHP can check it without a dependency, and that depends on the platform and on what the certificate is validated against:

| Validated | What is checked | What a status that cannot be determined does |
|---|---|---|
| On Windows, through the Windows certificate store: with no `caFile` or `caPath`, and PHP's `openssl.cafile` and `openssl.capath` settings empty, as they are unless `php.ini` sets them | Every certificate of the chain but the root, online: PHP builds the chain through CryptoAPI with revocation checking, which asks the OCSP responders and fetches the CRLs the certificates name. A certificate reported revoked is refused. | Refused. Microsoft's SSL chain policy reports such a status as an error, as when the certificate's CRL or OCSP server cannot be reached. PHP refuses the certificate on every error the policy reports, and sets none of the policy's flags that would ignore this one. |
| On Windows against a `caFile`, a `caPath` or the `openssl.cafile` or `openssl.capath` setting, and on Linux, macOS and every other platform | Nothing: PHP's OpenSSL streams set no revocation flag and expose no CRL, OCSP request or stapled OCSP answer, and its `openssl` functions parse none. A revoked certificate is accepted while its chain, its name and its validity period hold. | Nothing is asked, so no status is undetermined. |
| A certificate trusted by its fingerprint, on every platform | Nothing: the fingerprint and the validity period alone decide. | Nothing is asked. |

On Windows, a server whose authority's CRL and OCSP endpoints the client cannot reach, as behind a firewall that blocks them, fails to connect. The program then gives that authority as a `caFile`, which validates through OpenSSL and checks no revocation. An operator who revokes a server's certificate also replaces it, and a program that trusts the server by its fingerprint then takes the fingerprint of the replacement.

## Mutual TLS

A server whose operator requires client certificates asks for one during the handshake. The client presents a PEM certificate and its key, beside the fingerprint or the authority. The quickstart's server asks for none, so to try the program on it, make a certificate and its key. This program signs one for itself, valid for one day:

```php title="client-certificate.php"
<?php

declare(strict_types=1);

// OpenSSL reads its settings from a file to make a key and sign a certificate, and PHP for
// Windows finds none, so the program writes one of its own.
$config = (string) tempnam(sys_get_temp_dir(), 'openssl');
file_put_contents($config, "[req]\ndistinguished_name = subject\n[subject]\n");
$options = ['config' => $config, 'digest_alg' => 'sha256'];
$key = openssl_pkey_new($options + [
    'private_key_type' => OPENSSL_KEYTYPE_RSA,
    'private_key_bits' => 2048,
]);
$request = openssl_csr_new(['commonName' => 'shop-app'], $key, $options);
$certificate = openssl_csr_sign($request, null, $key, 1, $options);
openssl_x509_export_to_file($certificate, 'client.pem');
openssl_pkey_export_to_file($key, 'client-key.pem', null, $options);
unlink($config);
echo "Wrote client.pem and client-key.pem\n";
```

```shell
php client-certificate.php
```

It prints:

```text
Wrote client.pem and client-key.pem
```

This program presents them:

```php title="mutual.php"
<?php

declare(strict_types=1);

use Mnemic\Connection;
use Mnemic\ConnectionOptions;
use Mnemic\TlsOptions;

require __DIR__ . '/vendor/autoload.php';

$tls = new TlsOptions(certificate: 'client.pem', privateKey: 'client-key.pem');
$shop = Connection::connect((string) getenv('MNEMIC_URL'), new ConnectionOptions(tls: $tls));
echo "Connected, with client.pem to present when the server asks for it\n";
$shop->close();
```

```shell
php mutual.php
```

It prints:

```text
Connected, with client.pem to present when the server asks for it
```

The client loads the certificate and its key as the connection opens, so a key that is not the certificate's, or a file it cannot read, fails the connection with a `ConnectionFailedException`. A server that asks for no certificate, such as the quickstart's, never sees it. A server that requires client certificates trusts the authorities its operator gave it ([mutual TLS](../../security.md#mutual-tls)), so a program there presents a certificate one of them issued. `passphrase` opens an encrypted key, and a `certificate` file that holds the key as well needs no `privateKey`.

## Credentials outside the URL

A password in the URL ends up wherever the URL is kept. `ConnectionOptions`' `user`, `password` and `database` take the place of the URL's, and `var_dump` leaves the password out:

```php title="credentials.php"
<?php

declare(strict_types=1);

use Mnemic\Connection;
use Mnemic\ConnectionOptions;
use Mnemic\ConnectionUrl;

require __DIR__ . '/vendor/autoload.php';

// A program reads its password from a secret store. This one takes it out of MNEMIC_URL.
$given = ConnectionUrl::parse((string) getenv('MNEMIC_URL'));
$url = new ConnectionUrl(
    $given->tls,
    $given->host,
    $given->port,
    database: $given->database,
    fingerprint: $given->fingerprint,
);
$options = new ConnectionOptions(user: $given->user, password: $given->password);
$shop = Connection::connect($url, $options);
echo 'Connected as ', $options->user, ', the URL naming no user: ', $url->user ?? 'none', "\n";
$shop->close();
```

```shell
php credentials.php
```

It prints:

```text
Connected as sa, the URL naming no user: none
```

A user name and a password are sent as they are given, including any white space.

## Session parameters at connect

A session can start with values of its own for the session parameters `SET` sets ([session parameters](../../MqlReference/maintenance.md#set-show-and-reset)). Give them as `ConnectionOptions`' `sessionParameters`, each a `SessionParameter` with a name and a value:

```php title="session-parameters.php"
<?php

declare(strict_types=1);

use Mnemic\Connection;
use Mnemic\ConnectionOptions;
use Mnemic\SessionParameter;

require __DIR__ . '/vendor/autoload.php';

$options = new ConnectionOptions(
    sessionParameters: [new SessionParameter('slow_query_threshold', '250ms')],
);
$shop = Connection::connect((string) getenv('MNEMIC_URL'), $options);
foreach ($shop->query('SHOW slow_query_threshold') as $row) {
    echo 'slow_query_threshold is ', $row['Value'], ', from ', $row['Source'], "\n";
}
$shop->close();
```

```shell
php session-parameters.php
```

It prints:

```text
slow_query_threshold is 250ms, from connect
```

The values are the session's starting point. `SET` changes one for a while, and `SET slow_query_threshold = DEFAULT`, `RESET` and the reset of a pooled connection return it to the value the connect gave. So give at connect what every unit of work wants, and `SET` what one operation needs.

### Details

- `new SessionParameter($name, $value, optional: true)` gives an optional parameter. A database that does not have an optional parameter, or refuses its value, skips it. A required one fails the connect with [`UNKNOWN_OBJECT`](../../MqlReference/errors.md#unknown_object) or [`INVALID_VALUE`](../../MqlReference/errors.md#invalid_value).
- A URL gives required ones as `set.` query parameters, such as `?set.slow_query_threshold=250ms`, percent-encoded as a database name is, and `ConnectionUrl`'s `sessionParameters` holds them. A name the URL and the options both give must have the same value in both, required in both, or the connect is refused before a socket opens.
- Two names that differ only in case are the same parameter. A name given twice, an empty name, a name over 127 bytes, a value over 4,096 bytes and more than 64 parameters are refused before a socket opens. So is a name with a character other than an ASCII letter, a digit, `_` and `.`.
- A server that predates session parameters at connect fails a connect that gives a required one with [`UNKNOWN_OPCODE`](../../MqlReference/errors.md#unknown_opcode). When every one is optional, the client connects without them.
- A pool's connections give the parameters of the `ConnectionOptions` its `PoolOptions` hold ([the pool](pooling.md#session-parameters)).
- A session parameter is never a credential. Its value shows in `SHOW` and in the audit record of a `SET`, so put no secret in one.

## A connection to the server

A connection without a database runs the statements that act on the server itself, such as listing its databases. `ConnectionOptions`' `database: ''` opens one on the URL's server:

```php title="server.php"
<?php

declare(strict_types=1);

use Mnemic\Connection;
use Mnemic\ConnectionOptions;
use Mnemic\ConnectionUrl;

require __DIR__ . '/vendor/autoload.php';

$url = ConnectionUrl::parse((string) getenv('MNEMIC_URL'));
$server = Connection::connect($url, new ConnectionOptions(database: ''));
$listed = false;
foreach ($server->query('LIST DATABASE') as $database) {
    $listed = $listed || $database['Name'] === $url->database;
}
echo $listed ? "LIST DATABASE lists the database MNEMIC_URL names\n" : "It is not listed\n";
$server->close();
```

```shell
php server.php
```

It prints:

```text
LIST DATABASE lists the database MNEMIC_URL names
```

A URL without a database, or whose database is [white space](../../Protocol/framing.md#white-space) alone, opens no database either. White space here is Unicode's White_Space set, including a no-break space and an ideographic space. A database that is not blank is sent as it is percent-decoded, including any white space around its name.

## Timeouts and the heartbeat

`ConnectionOptions` bounds each step of opening a connection, in seconds:

| Option | Default | What it bounds |
|---|---|---|
| `connectTimeout` | 5 | Opening the TCP connection: resolving the host's name and trying every address it resolves to, together ([host names](#host-names)). |
| `tlsHandshakeTimeout` | 10 | The TLS handshake. |
| `connectAnswerTimeout` | 30 | The server's answer to the Connect, the server's own authentication deadline. A Connect cannot be cancelled, so the connection then closes. |
| `heartbeatInterval` | 20 | Seconds without a frame sent, after which the connection sends a Ping to stay inside the server's idle limit. `0` turns it off. |
| `cancelGrace` | 5 | A cancelled statement's answer ([cancellation](cancellation.md)). |
| `cancelledRowBytes` | 1 MiB | The rows a cancelled statement's answer holds undelivered ([cancellation](cancellation.md)). |
| `subscriptionBuffer` | 1,024 | The notifications a subscription holds unread ([subscriptions](subscriptions.md)). |

A bound that passes while the connection opens fails it with a `ConnectionFailedException` whose previous exception is a `Mnemic\Exception\TimeoutException`. The heartbeat sends its Ping whenever a call waits, and under the Revolt waiter also while nothing waits. `ping()` sends one on demand.

## Blocking or fibers

A connection waits for its socket through its waiter, the one thing that differs between a process that blocks and an event loop. Every call is the same over either, so a statement is one blocking-looking call wherever PHP runs. `ConnectionOptions`' `waiter` chooses it, once, for the connection:

- `Mnemic\Transport\SelectWaiter`, the default, blocks the process in `stream_select` until the socket is ready, as a CLI script, an FPM request and a worker that serves one request at a time do.
- `Mnemic\Transport\RevoltWaiter` suspends the calling fiber on the [Revolt](https://revolt.run/) event loop, which AMPHP v3 runs on and ReactPHP reaches through its Revolt adapter. It runs the loop when it is called outside a fiber. Other fibers run while a call waits, on other connections or on the same one.

An event loop's connections take the Revolt waiter, since one left on the default blocks the whole loop while it waits. The Revolt waiter needs the `revolt/event-loop` package:

```shell
composer require revolt/event-loop
```

Here two fibers share one connection, whose statements are pipelined and run in the order they were sent:

```php title="fibers.php"
<?php

declare(strict_types=1);

use Mnemic\Connection;
use Mnemic\ConnectionOptions;
use Mnemic\Transport\RevoltWaiter;
use Revolt\EventLoop;

require __DIR__ . '/vendor/autoload.php';

$options = new ConnectionOptions(waiter: new RevoltWaiter());
$shop = Connection::connect((string) getenv('MNEMIC_URL'), $options);
$collections = ['[Shop].[Products]', '[Shop].[Customers]'];
$counts = [];
foreach ($collections as $collection) {
    EventLoop::queue(static function () use ($shop, $collection, &$counts): void {
        $rows = $shop->query(
            "FROM {$collection}
            SELECT COUNT(*) AS [Count]",
        )->toList();
        $counts[$collection] = $rows[0]['Count'];
    });
}
EventLoop::run();
foreach ($collections as $collection) {
    echo $collection, ': ', $counts[$collection], "\n";
}
$shop->close();
```

```shell
php fibers.php
```

It prints:

```text
[Shop].[Products]: 5
[Shop].[Customers]: 3
```

Under AMPHP, `async()` runs a function on a fiber of the same loop, as `EventLoop::queue` does here. Neither waiter is chosen behind the program's back: a fiber running is no sign that a loop runs it.

### Details

- Under the default waiter, nothing runs while a call waits, so the client does nothing between the program's calls. The heartbeat runs only while a call waits, so an idle connection sends no Ping. A connection the server closed meanwhile for being idle is found by the pool's probe or by the next statement before it is sent.
- Under the default waiter, a pool evicts its idle connections as it is used, and an acquire that finds every connection of a pool leased fails at once, since no other code could give one back ([the pool](pooling.md)).
- The Revolt waiter's timers are unreferenced, so they never keep a loop alive. A heartbeat pings a connection nothing waits on, a pool evicts its idle connections every interval, and an acquire waits for a connection another fiber gives back.
- The client reads nothing in a destructor or a generator's cleanup, under either waiter and on any PHP release. Rows left early or dropped, a transaction dropped open, a lease given back and a subscription's loop left early write what they must, and the answer is read by the loop once the code running lets it.
- PHP 8.3 lets no fiber switch while a destructor runs, including a generator's cleanup when a loop over it is left early. What the program itself waits for there, a statement or an acquire, blocks the process, and the loop with it, until it arrives.

### The waiter contract

A waiter is an interface, `Mnemic\Transport\Waiter`, which a program implements for another loop. A connection waits through its waiter and nothing else, and its pool's timers and waits go through the waiter its connections' options name. A waiter of your own implements:

- `now()`, a monotonic clock in seconds, which every deadline the client passes the waiter is read on.
- `wait($stream, $events, $deadline, $cancel, $key)`, which returns the events that are ready once `$stream` is ready for what `$events` asks, `Waiter::READ`, `Waiter::WRITE` or both. It returns `0` once `$deadline` passes, `$cancel` is cancelled or `notify($key)` wakes it, whichever comes first. Without a stream or events it waits only for the rest. A wait that nothing could ever end is refused with an `InvalidOperationException`. On Windows, a connection attempt that failed is reported as `WRITE`, as `stream_select` reports it among the exceptions.
- `notify($key)`, which wakes every wait of `$key`: the fiber that reads a connection wakes the ones whose answers it read, and a lease given back wakes an acquire waiting for one.
- `isConcurrent()`, whether other code runs while a call waits. On a waiter that runs none, an acquire that finds every connection of a pool leased fails at once, and a pool's `close` closes the connections still leased without waiting for them.
- `repeat($interval, $tick)`, which runs `$tick` every `$interval` seconds without keeping the process alive for it and returns the timer's identifier, or `null` from a waiter that runs no timers. `cancelRepeat($id)` stops it.
- `defer($task)`, which runs `$task` in a fiber of its own once the code running lets it and returns `true`, or returns `false` and runs nothing on a waiter that runs no loop. A destructor and a generator's cleanup hand it the answer they would read, so that they read nothing themselves.

A waiter of your own can also wrap one of the client's, here to count how often a connection waits:

```php title="waits.php"
<?php

declare(strict_types=1);

use Mnemic\CancelHandle;
use Mnemic\Connection;
use Mnemic\ConnectionOptions;
use Mnemic\Transport\SelectWaiter;
use Mnemic\Transport\Waiter;

require __DIR__ . '/vendor/autoload.php';

final class CountingWaiter implements Waiter
{
    public int $waits = 0;

    public function __construct(private readonly Waiter $inner = new SelectWaiter()) {}

    public function now(): float
    {
        return $this->inner->now();
    }

    public function wait(
        mixed $stream,
        int $events,
        ?float $deadline,
        ?CancelHandle $cancel = null,
        ?object $key = null,
    ): int {
        $this->waits++;
        return $this->inner->wait($stream, $events, $deadline, $cancel, $key);
    }

    public function notify(object $key): void
    {
        $this->inner->notify($key);
    }

    public function isConcurrent(): bool
    {
        return $this->inner->isConcurrent();
    }

    public function repeat(float $interval, Closure $tick): ?string
    {
        return $this->inner->repeat($interval, $tick);
    }

    public function cancelRepeat(string $id): void
    {
        $this->inner->cancelRepeat($id);
    }

    public function defer(Closure $task): bool
    {
        return $this->inner->defer($task);
    }
}

$waiter = new CountingWaiter();
$shop = Connection::connect((string) getenv('MNEMIC_URL'), new ConnectionOptions(waiter: $waiter));
$count = $shop->query(
    'FROM [Shop].[Products]
    SELECT COUNT(*) AS [Count]',
)->toList()[0]['Count'];
echo $count, ' products after ', $waiter->waits, " waits\n";
$shop->close();
```

```shell
php waits.php
```

It prints:

```text
5 products after <n> waits
```

## Host names

A host that is an IPv4 or IPv6 address is connected to as it is. A host name is resolved first, and how depends on `ext-sockets`:

- With `ext-sockets`, the client resolves the name through `getaddrinfo` to every IPv6 and IPv4 address in the resolver's order, then races them. IPv6 and IPv4 take turns, and the next attempt starts when the one before has failed or has not connected within 250 milliseconds, so the first that connects is used. The lookup itself always blocks the process, and an event loop with it, since PHP resolves a name only by a call that waits for the resolver. The attempts that follow do not block a loop.
- Without `ext-sockets`, PHP lists only the IPv4 addresses of a name. The client races the address PHP's own connect takes for the name, which may be an IPv6 one, and those IPv4 addresses in the same way. The lookups block the process, and an event loop with it. The attempts do not.

PHP resolves a name only by a call that takes no timeout, so the connect timeout bounds the attempts to connect, not a lookup that hangs, as when the resolver does not answer. A host given as an address is looked up by nothing. With [several servers](several-servers.md#under-fpm) and no event loop, a lookup that hangs also holds up the connections to the other servers, so give addresses there, or use a resolver on the same machine.

## Closing

`close()` closes a connection after a TLS close_notify, and a connection dropped unclosed closes too. Closing fails the statements still awaiting their answers with a `ConnectionClosedException`, and the server rolls back what the session left open, so a program reads every answer it needs first.

- `isClosed()` says whether the connection stopped serving, by `close` or by a failure, and `error()` is then the failure that stopped it.
- A statement sent on a closed connection throws a `ConnectionClosedException` whose previous exception is that failure, none after `close`. After a SessionTerminated notice, whatever came after it, the previous exception is the notice's `SessionTerminatedException`, of code [`SESSION_TERMINATED`](../../MqlReference/errors.md#session_terminated).
- `reset()` keeps the connection and returns its session to the state a new connection has: it rolls back a transaction or a migration, ends subscriptions and clears what `SET` changed.
- `sessionState()` is what the session held after the last answer, and `holdsSessionState()` whether an answer since the Connect or the last reset reported state, which a pool resets when the connection comes back to it ([the pool](pooling.md)).

## See also

- [Sessions](../../MqlReference/connecting.md) — what a session holds, and the request options
- [Connection URLs](../conventions.md#connection-urls) — the grammar every client reads
- [Certificate fingerprints](../conventions.md#certificate-fingerprints) — the rule every client follows
- [Security](../../security.md) — the server's TLS and its certificates
- [The pool](pooling.md) — connections lent to each unit of work
