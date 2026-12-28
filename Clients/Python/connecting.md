# Connecting

Open a connection to a database on a Mnemic server with `mnemic.connect`, or with `AsyncConnection.connect` for asyncio.

These examples run on the sample database your [README](README.md#the-examples-collections) created.

## Connect to a database

`connect` takes the URL `MNEMIC_URL` holds, and `with` closes the connection at the end of the block:

```python
import os

import mnemic

with mnemic.connect(os.environ["MNEMIC_URL"]) as shop:
    print(f"Connected at schema level {shop.schema_level}")
    print(f"A ping takes {shop.ping():.3f} s")
```

It prints:

```text
Connected at schema level 1
A ping takes <n> s
```

A connection is one session on the server. `schema_level` is the level its database's migrations reached, and `ping()` returns the round trip in seconds.

## The connection URL

```text
tcps://user:password@host:port/database?fingerprint=<fingerprint>&set.<name>=<value>
```

- `tcps` connects over TLS 1.2 or 1.3. `tcp` connects without TLS, which a server refuses unless its operator turned TLS off and accepted that passwords travel in the clear ([configuration](../../configuration.md#standalone-server-environment)).
- The port is `5150` when the URL names none.
- The database is the one the connection opens. A connection as `sa` to a database the server does not have creates it, and any other user's is refused with [`INSUFFICIENT_PRIVILEGE`](../../MqlReference/errors.md#insufficient_privilege).
- `?fingerprint=` trusts a server that runs its own certificate ([a server's own certificate](#a-servers-own-certificate)).
- The URL may name several servers that hold the same data, separated by commas, and say with `reads`, `staleness`, `direct` and `group` how to use them ([several servers](several-servers.md#give-the-addresses)).
- `?set.slow_query_threshold=500ms` starts the session with that value ([session parameters at connect](#session-parameters-at-connect)).
- A user name, password or database name that holds a character a URL reserves, a space, `@`, `:`, `/`, `?`, `#` or `%`, is percent-encoded, as `urllib.parse.quote(name, safe="")` encodes it.

### Details

- The host is a name, an IPv4 address or an IPv6 address in brackets, such as `[::1]`. The client tries every address a name resolves to, IPv6 and IPv4 taking turns. It starts the next one when the one before has failed or has not connected within 250 milliseconds, so the first that connects is used. The blocking and the asyncio API do the same.
- A name that resolves to no address raises `ConnectionFailedError`, and so does one with an empty label or a label over 63 characters.
- The client refuses a URL that breaks the [grammar](../../Protocol/connection.md#urls) every client shares before it sends anything, with `mnemic.UrlError`. It is a `ValueError` whose `rule` names the rule the URL breaks: `scheme`, `query`, `fragment`, `path`, `at`, `user`, `ipv6`, `host`, `port`, `percent`, `utf8`, `fingerprint`, `duplicate`, `tls`, `set`, `address`, `reads`, `staleness`, `direct` or `group`.
- A `tcps` URL takes one `fingerprint` query parameter, and a URL of either scheme takes `set.` parameters and those for several servers. Any other query breaks `query`, and a parameter named twice breaks `duplicate`.
- A `set.` parameter without `=`, with an empty name, a name over 127 bytes or a value over 4,096 bytes, or named twice without regard to case breaks `set`, and so do more than 64. So does a `set.` name with a character other than an ASCII letter, a digit, `_` and `.`.
- A fingerprint that is not 64 hexadecimal digits, with an optional `:` between two pairs, breaks `fingerprint`, and a fingerprint on a `tcp` URL breaks `tls`.
- A lone surrogate, as Python reads an undecodable byte of a POSIX argument, breaks `utf8` in any part of a URL, including the host.

## Blocking or asyncio

A `Connection` blocks the thread that calls it:

```python
import os

import mnemic

with mnemic.connect(os.environ["MNEMIC_URL"]) as shop:
    rows = shop.query(
        """
        FROM [Shop].[Customers]
        ORDER BY [Id]
        SELECT [Name]
        """
    )
    print([customer["Name"] for customer in rows])
```

It prints:

```text
['Ada Lindqvist', 'Bruno Costa', 'Chen Wei']
```

An `AsyncConnection` awaits on the running event loop and never blocks a thread:

```python
import asyncio
import os

import mnemic


async def main() -> None:
    async with await mnemic.AsyncConnection.connect(os.environ["MNEMIC_URL"]) as shop:
        rows = await shop.query(
            """
            FROM [Shop].[Customers]
            ORDER BY [Id]
            SELECT [Name]
            """
        )
        print([customer["Name"] async for customer in rows])


asyncio.run(main())
```

It prints:

```text
['Ada Lindqvist', 'Bruno Costa', 'Chen Wei']
```

Every blocking class has an asyncio twin with the same methods and arguments, awaited: `AsyncConnection`, `AsyncRows`, `AsyncTransaction`, `AsyncSubscription`, `AsyncConnectionPool` and `AsyncLease`. Their rows and subscriptions close with `aclose()`, as an asynchronous iterator does. Both run on one protocol core, so they send the same frames and answer the same way.

Either connection is one session. Its statements run one after another in the order they were sent, also when several threads or tasks send them at once. A transaction, a migration and the settings `SET` makes belong to the session. To run many units of work at once, lease connections from a [pool](pooling.md) instead.

## A certificate an authority issued

The client accepts the server's certificate when an authority the operating system trusts issued it for the host name in the URL, as a browser does. To trust another authority, name its PEM file with `mnemic.TlsOptions(ca_file="authority.pem")`. When the server answers to another name than the URL's host, give that name as `server_name`.

## A server's own certificate

A server given no certificate makes a self-signed one on its first start and keeps it with its data. It logs the certificate's fingerprint at every start, in a log row whose message begins `TLS enabled — certificate fingerprint`. No authority vouches for the certificate, so the client trusts it by that fingerprint, which the quickstart's `MNEMIC_URL` carries:

```text
tcps://sa:change-this-local-password@localhost:5150/shop?fingerprint=<fingerprint>
```

To keep the fingerprint apart from the URL, give it to `mnemic.TlsOptions(fingerprint=...)` instead, in either API. This program takes it out of `MNEMIC_URL` to show the option:

```python
import os

import mnemic

url, _, fingerprint = os.environ["MNEMIC_URL"].partition("?fingerprint=")
tls = mnemic.TlsOptions(fingerprint=fingerprint)
with mnemic.connect(url, tls=tls) as shop:
    print(f"Trusted by its fingerprint, at schema level {shop.schema_level}")
```

It prints:

```text
Trusted by its fingerprint, at schema level 1
```

The fingerprint is the SHA-256 of the certificate's public key, taken from the certificate's own `subjectPublicKeyInfo` bytes. It takes the place of the authority and the host name: the client accepts the certificate with that fingerprint and no other, and only inside the certificate's validity period. The host in the URL is still the server name the client sends.

The server renews its certificate before it expires, over the same key, so the fingerprint stays the same through renewals and restarts. It changes only when the operator rotates the certificate to a new key or supplies another one ([certificate fingerprints](../../security.md#certificate-fingerprints)).

### Details

- A fingerprint is 64 hexadecimal digits in either case, with an optional `:` between two pairs, in the URL and in the option.
- The client refuses a fingerprint of another form before a socket opens: in the URL with a `mnemic.UrlError` whose `rule` is `fingerprint`, and in the option with a `ValueError`.
- Give the fingerprint in the URL or in `TlsOptions`, or the same bytes in both. Never give it beside a `ca_file` or a `context` of your own, since each would decide alone which certificate to trust ([certificate fingerprints](../conventions.md#certificate-fingerprints)).
- Any other combination raises `ValueError` before a socket opens. `TlsOptions` that holds a fingerprint and a `ca_file` or a `context` raises it as it is made.
- A certificate with another fingerprint raises `ConnectionFailedError` before the client sends its password.

## Revocation

The client checks no certificate's revocation, on Linux, macOS and Windows. Python's `ssl` verifies through OpenSSL, which asks no OCSP responder, fetches no CRL from a distribution point and requests no stapled OCSP answer. Checking any of these would take a dependency the client does not have. So no revocation status refuses a certificate, and none is ever undetermined, whether the client trusts the certificate by its fingerprint or an authority issued it.

To check CRLs you keep yourself, pass your own `ssl.SSLContext` as `context`, with the CRLs loaded by `load_verify_locations` and `verify_flags` holding `ssl.VERIFY_CRL_CHECK_LEAF` or `ssl.VERIFY_CRL_CHECK_CHAIN`. OpenSSL then refuses a certificate a loaded CRL lists as revoked. It also refuses one for which it holds no CRL, since it cannot determine its status.

## Mutual TLS

A server whose operator requires client certificates asks for one during the handshake. The client presents a PEM certificate and its key, beside the fingerprint or the authority. They come from an authority that server trusts for clients, such as the one [mutual TLS](../../security.md#mutual-tls) sets up.

To try the program on the quickstart's server, which asks for no client certificate, make a certificate and its key in your project folder with the `cryptography` package, which pip installs:

```shell
pip install cryptography
```

This program writes a key and a certificate over it, valid for a day, as `client-key.pem` and `client.pem`:

```python
import datetime

from cryptography import x509
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import ec
from cryptography.x509.oid import NameOID

key = ec.generate_private_key(ec.SECP256R1())
name = x509.Name([x509.NameAttribute(NameOID.COMMON_NAME, "app")])
now = datetime.datetime.now(datetime.UTC)
certificate = (
    x509.CertificateBuilder()
    .subject_name(name)
    .issuer_name(name)
    .public_key(key.public_key())
    .serial_number(x509.random_serial_number())
    .not_valid_before(now)
    .not_valid_after(now + datetime.timedelta(days=1))
    .sign(key, hashes.SHA256())
)
pem = serialization.Encoding.PEM
with open("client-key.pem", "wb") as file:
    file.write(
        key.private_bytes(
            pem, serialization.PrivateFormat.PKCS8, serialization.NoEncryption()
        )
    )
with open("client.pem", "wb") as file:
    file.write(certificate.public_bytes(pem))
print("wrote client.pem and client-key.pem")
```

It prints:

```text
wrote client.pem and client-key.pem
```

This program presents them:

```python
import os

import mnemic

url, _, fingerprint = os.environ["MNEMIC_URL"].partition("?fingerprint=")
tls = mnemic.TlsOptions(
    fingerprint=fingerprint,
    client_certificate="client.pem",
    client_key="client-key.pem",
)
with mnemic.connect(url, tls=tls) as shop:
    print(f"Connected with a client certificate, at schema level {shop.schema_level}")
```

It prints:

```text
Connected with a client certificate, at schema level 1
```

A server that asks for no client certificate never sees it. `client_key_password` opens an encrypted key. To use your own `ssl.SSLContext`, pass it as `context`. It must still refuse anything below TLS 1.2.

## Credentials outside the URL

A password in the URL ends up wherever the URL is kept. Give `user` and `password` instead, which take the place of any credentials in the URL. Set `SHOP_DB_USER` and `SHOP_DB_PASSWORD` to a user and its password, here the quickstart's `sa`:

```bash
export SHOP_DB_USER=sa
export SHOP_DB_PASSWORD=change-this-local-password
```

In PowerShell:

```powershell
$env:SHOP_DB_USER = "sa"
$env:SHOP_DB_PASSWORD = "change-this-local-password"
```

This program reads them:

```python
import os

import mnemic

with mnemic.connect(
    os.environ["MNEMIC_URL"],
    user=os.environ["SHOP_DB_USER"],
    password=os.environ["SHOP_DB_PASSWORD"],
) as shop:
    print(f"Signed in at schema level {shop.schema_level}")
```

It prints:

```text
Signed in at schema level 1
```

## Session parameters at connect

A session can start with values of its own for the session parameters `SET` sets ([session parameters](../../MqlReference/maintenance.md#set-show-and-reset)). Give them as `session_parameters`, a list of `mnemic.SessionParameter`, each a name and a value:

```python
import os

import mnemic

with mnemic.connect(
    os.environ["MNEMIC_URL"],
    session_parameters=[mnemic.SessionParameter("slow_query_threshold", "250ms")],
) as shop:
    for row in shop.query("SHOW slow_query_threshold"):
        print(f"slow_query_threshold is {row['Value']}, from {row['Source']}")
```

It prints:

```text
slow_query_threshold is 250ms, from connect
```

The values are the session's starting point. `SET` changes one for a while, and `SET slow_query_threshold = DEFAULT`, `RESET` and the reset of a pooled connection return it to the value the connect gave. So give at connect what every unit of work wants, and `SET` what one operation needs.

### Details

- `mnemic.SessionParameter(name, value, optional=True)` gives an optional parameter. A database that does not have an optional parameter, or refuses its value, skips it. A required one fails the connect with [`UNKNOWN_OBJECT`](../../MqlReference/errors.md#unknown_object) or [`INVALID_VALUE`](../../MqlReference/errors.md#invalid_value).
- A URL gives required ones as `set.` query parameters, such as `?set.slow_query_threshold=250ms`, percent-encoded as a database name is. A name the URL and `session_parameters` both give must have the same value in both, required in both, or the connect raises `ValueError` before a socket opens.
- Two names that differ only in case are the same parameter. A name given twice, an empty name, a name over 127 bytes, a value over 4,096 bytes and more than 64 parameters are refused before a socket opens. So is a name with a character other than an ASCII letter, a digit, `_` and `.`.
- A server that predates session parameters at connect fails a connect that gives a required one with [`UNKNOWN_OPCODE`](../../MqlReference/errors.md#unknown_opcode). When every one is optional, the client connects without them.
- The asyncio API and `ConnectionPool` take the same argument, and every connection of a pool gives the parameters ([the pool](pooling.md#session-parameters)).
- A session parameter is never a credential. Its value shows in `SHOW` and in the audit record of a `SET`, so put no secret in one.

## A connection to the server

A URL without a database opens no database. Such a connection runs the statements that act on the server itself, such as listing its databases:

```python
import os
import urllib.parse

import mnemic

url = urllib.parse.urlsplit(os.environ["MNEMIC_URL"])
database = url.path.removeprefix("/")
with mnemic.connect(url._replace(path="/").geturl()) as server:
    names = [row["Name"] for row in server.query("LIST DATABASE")]
    print(f"The server holds the database: {database in names}")
```

It prints:

```text
The server holds the database: True
```

A database that is [white space](../../Protocol/framing.md#white-space) alone, including a no-break space or an ideographic space, opens no database either. A database that is not blank is sent as the URL decodes it, including the white space around its name.

## Timeouts and the heartbeat

| Option | Default | What it bounds |
|---|---|---|
| `connect_timeout` | 5 s | Opening the TCP connection: resolving the host's name and trying each address it resolves to share the one bound. |
| `TlsOptions(handshake_timeout=...)` | 10 s | The TLS handshake. |
| `connect_answer_timeout` | 30 s | The server's answer to the Connect, the server's own deadline for a client to sign in. |
| `heartbeat_interval` | 20 s | The silence after which the connection sends a ping, which keeps it inside the server's idle limit. |
| `cancel_grace` | 5 s | How long a cancelled statement's answer may take ([cancellation](cancellation.md)). |

A connection that fails to open within these bounds raises `ConnectionFailedError`, whose cause is the `TimeoutError`. `connect_timeout=None` or `connect_answer_timeout=None` waits as long as that step takes, and `heartbeat_interval=None` sends no heartbeat. `ping()` sends a ping on demand and returns the round trip in seconds. `ping(timeout)` raises `TimeoutError` when no answer came within the time, and leaves the connection as it was, in either API.

## Closing

`close()` closes a connection, and `with` or `async with` calls it at the end of the block.

- Closing fails the statements still awaiting their answers, so read every answer you need first.
- The server rolls back what the session left open.
- `reset()` keeps the connection and returns its session to the state a new connection has: it rolls back a transaction or a migration, ends subscriptions and clears what `SET` changed.
- A reset cannot be cancelled, so one given up on closes the connection. `reset(timeout=2.0)` raises `TimeoutError` when the server has not answered within the time, in either API.

## See also

- [Sessions](../../MqlReference/connecting.md) — what a session holds, on every client.
- [Connection URLs](../conventions.md#connection-urls) — the URL rules every client shares.
- [Certificate fingerprints](../../security.md#certificate-fingerprints) — where the server's fingerprint comes from.
- [The pool](pooling.md) — connections leased to units of work.
