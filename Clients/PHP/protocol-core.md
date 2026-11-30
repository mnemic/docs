# The protocol core

Drive `Mnemic\Protocol\ClientProtocol`, the client's core without sockets, fibers or clocks, over a transport of your own.

The core keeps every rule of the [protocol](../../Protocol/README.md) for one connection. That is its request identifiers, the window of requests awaiting their answers, the answers each request expects and their order, the session state, the schema level, the routing of pushes and the faults that end a connection. `Connection` is that core with a socket, a waiter and a heartbeat around it. These examples run on the sample database your [README](README.md#the-examples-collections) created.

## Drive the core over a socket

A program with a transport of its own, a proxy or a test harness calls `connect`, `execute` and `resetSession`, which return the request's identifier, and `cancel` and `ping`. It writes what `dataToSend` returns, and feeds what it reads to `receiveData`, the end of the stream to `receiveEof` and a failure of its transport to `connectionLost`, then acts on the events those three return. Here the program opens its own TLS socket and checks the certificate's fingerprint itself:

```php title="core.php"
<?php

declare(strict_types=1);

use Mnemic\ConnectionUrl;
use Mnemic\Decimal;
use Mnemic\Protocol\ClientProtocol;
use Mnemic\Protocol\ConnectOk;
use Mnemic\Protocol\ErrorFrame;
use Mnemic\Protocol\Event\ConnectionClosed;
use Mnemic\Protocol\Event\Event;
use Mnemic\Protocol\Event\RequestFailed;
use Mnemic\Protocol\Event\RowReceived;
use Mnemic\Protocol\ResultEnd;

require __DIR__ . '/vendor/autoload.php';

$url = ConnectionUrl::parse((string) getenv('MNEMIC_URL'));
$host = str_contains($url->host, ':') ? '[' . $url->host . ']' : $url->host;
// A fingerprint takes the place of the authority: the program checks it after the handshake.
$trustAuthority = $url->fingerprint === null;
$context = stream_context_create(['ssl' => [
    'peer_name' => $url->host,
    'verify_peer' => $trustAuthority,
    'verify_peer_name' => $trustAuthority,
    'capture_peer_cert' => true,
    'crypto_method' => STREAM_CRYPTO_METHOD_TLSv1_2_CLIENT | STREAM_CRYPTO_METHOD_TLSv1_3_CLIENT,
]]);
$address = ($url->tls ? 'tls://' : 'tcp://') . $host . ':' . $url->port;
$stream = stream_socket_client($address, $code, $reason, 10.0, STREAM_CLIENT_CONNECT, $context);
if ($stream === false) {
    throw new RuntimeException($reason);
}
if (!$trustAuthority) {
    $certificate = stream_context_get_options($stream)['ssl']['peer_certificate'];
    $key = openssl_pkey_get_details(openssl_pkey_get_public($certificate))['key'];
    $spki = (string) base64_decode((string) preg_replace('/-----[^-]+-----|\s+/', '', $key), true);
    if (strtoupper(hash('sha256', $spki)) !== $url->fingerprint) {
        throw new RuntimeException("The server's certificate has another fingerprint.");
    }
}

$session = new ClientProtocol();
// $next writes what the core has to send, then reads until the core reports something.
$next = static function () use ($session, $stream): array {
    while (true) {
        $out = $session->dataToSend();
        while ($out !== '') {
            $written = fwrite($stream, $out);
            if ($written === false || $written === 0) {
                return $session->connectionLost(new RuntimeException('The stream failed.'));
            }
            $out = substr($out, $written);
        }
        $data = fread($stream, 65536);
        if ($data === false || ($data === '' && feof($stream))) {
            return $session->receiveEof();
        }
        $events = $session->receiveData($data);
        if ($events !== []) {
            return $events;
        }
    }
};
// $fail throws the failure an event reports.
$fail = static function (Event $event): void {
    if ($event instanceof ErrorFrame) {
        throw $event->toException();
    }
    $ended = $event instanceof ConnectionClosed && $event->error !== null;
    if ($event instanceof RequestFailed || $ended) {
        throw $event->error;
    }
};

$session->connect($url->database, (string) $url->user, (string) $url->password);
for ($connected = false; !$connected;) {
    foreach ($next() as $event) {
        $fail($event);
        $connected = $connected || $event instanceof ConnectOk;
    }
}
echo 'Connected, schema level ', $session->schemaLevel(), "\n";

$query = $session->execute(
    'FROM [Shop].[Products]
    WHERE [Price] < @limit
    ORDER BY [Sku]
    SELECT [Sku], [Price]',
    ['limit' => Decimal::fromInt(3000)],
);
for ($ended = false; !$ended;) {
    foreach ($next() as $event) {
        $fail($event);
        if ($event instanceof RowReceived) {
            echo $event->row['Sku'], ' ', $event->row['Price'], "\n";
        }
        $ended = $ended || ($event instanceof ResultEnd && $event->requestId === $query);
    }
}
$session->close();
fclose($stream);
```

```shell
php core.php
```

It prints:

```text
Connected, schema level 1
CMP-1101 1490
CMP-1102 690
ELE-2001 2490
HOM-3001 540
HOM-3002 290
```

The program hashes the public key's bytes as OpenSSL writes them, which are the certificate's own for the keys a Mnemic server makes. A transport for any certificate takes them from the certificate's DER, as the client does ([certificate fingerprints](../conventions.md#certificate-fingerprints)), and checks the certificate's validity period too.

## What the core does

An event is a frame of a request's answer, an `Answer` with its `requestId()`, such as a `ConnectOk`, a `SchemaReceived`, a `RowReceived`, a `ResultEnd`, an `MqlOk` or an `ErrorFrame`. It can also be:

- a `Push` the server sent on its own, such as a `ChangeNotification` or a `SchemaChanged`;
- the `RequestFailed` of a request that will get no answer;
- the `RouteClosed` of a subscription the core stopped routing;
- the `ConnectionClosed` that ends every connection.

The core refuses a statement for what it holds before it queues it, as the client does, and `check` refuses one the same way without queuing it. It holds a statement back while the window is full, writing it once an answer makes room, and `withdraw` takes back one it still holds. It decodes each row by its result's schema. Its failures are the client's [exceptions](errors.md), an `ErrorFrame`'s `toException()` the `ServerException` of its class, and a frame that breaks the protocol faults the connection, failing every request still awaiting its answer with the `ProtocolException`.

`Mnemic\Protocol` also holds what the core is made of, for a tool that reads or writes frames itself:

- `ClientFrames`, which builds every client frame, and each server frame's class with its `parse`, such as `ResultEnd::parse`;
- the `FrameReader` that cuts a stream into frames, `Schema\SchemaDecoder` and `RowDecoder`;
- `Parameters`, the parameter tags both ways, and `Text`, whose `sameName` and `foldName` compare names as MQL does.

A transport of your own also keeps a connection inside the server's idle limit with `ping` ([heartbeat](../../Protocol/connection.md#heartbeat)).

## See also

- [Protocol](../../Protocol/README.md) — the frames and rules the core keeps
- [Client conventions](../conventions.md) — what every client does on top of the protocol
- [Connecting](connecting.md) — the client's own sockets and waiters
