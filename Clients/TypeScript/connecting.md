# Connecting

Connect to a database with `createClient`, which pools connections, or open one connection with `connect`.

These examples run on the sample database your [README](README.md#the-examples-collections) created.

## Connect to a database

Most applications make one client per database and share it:

```ts
import { createClient } from '@mnemic/client';

await using shop = createClient(process.env['MNEMIC_URL'] ?? '');

const customers = await shop.query(`FROM [Shop].[Customers]
ORDER BY [Id]
SELECT [Name]`).all();
console.log(customers.map((customer) => customer['Name']).join(', '));
```

It prints:

```text
Ada Lindqvist, Bruno Costa, Chen Wei
```

A client opens no connection until a call needs one, and keeps the connections it opened for the next calls ([the pool](pooling.md)). `connect` opens a single connection, which suits a script or a tool. It settles once the server accepted the user and opened the database:

```ts
import { connect } from '@mnemic/client';

await using db = await connect(process.env['MNEMIC_URL'] ?? '');

console.log(`Connected to ${db.database}, schema level ${db.schemaLevel}`);
```

It prints:

```text
Connected to shop, schema level 1
```

A connection is one session: its statements run one after another, in the order they were sent, also when several callers send them at once. A transaction, a migration and settings made with `SET` belong to it.

## The connection string

```text
tcps://user:password@host:port/database?fingerprint=<fingerprint>&set.<name>=<value>
```

- `tcps` connects over TLS 1.2 or 1.3. `tcp` connects without TLS, which a server refuses unless its operator turned TLS off and accepted that passwords travel in the clear ([configuration](../../configuration.md#standalone-server-environment)).
- The host is a name, an IPv4 address or an IPv6 address in brackets, such as `[::1]`. The client tries every address a name resolves to, IPv6 and IPv4 taking turns, and starts the next one when the one before has failed or has not connected within 250 milliseconds, so the first that connects is used. In a Worker the runtime resolves the name and chooses the address itself, and the client makes one attempt ([Cloudflare Workers](#cloudflare-workers)).
- The port may be left out, which names `5150`, the port a server listens on unless its operator chose another.
- Several servers that hold the same data are named one after another, separated by commas, and `reads`, `staleness`, `direct` and `group` in the query say how the client chooses among them ([several servers](several-servers.md)).
- The database is the one the connection opens. A connection as `sa` to a database the server does not have creates it. Any other user's is refused with [`INSUFFICIENT_PRIVILEGE`](../../MqlReference/errors.md#insufficient_privilege).
- The query, on a `tcps` string alone, may hold one `fingerprint` parameter: the fingerprint of the server's certificate, by which the client trusts a server that runs its own certificate ([a server's own certificate](#a-servers-own-certificate)). With several servers it may hold several, separated by commas.
- On either scheme, `set.` parameters, such as `?set.slow_query_threshold=500ms`, start the session with their values ([session parameters at connect](#session-parameters-at-connect)).
- A user name, password or database name with a character a URL reserves, such as a space, `@`, `:`, `/`, `?`, `#` or `%`, is percent-encoded, as `encodeURIComponent` does.
- The client reads the string by the [grammar](../../Protocol/connection.md#urls) every client shares. Before it connects, it refuses a string that breaks it, such as one with a query parameter it does not know, a fingerprint on a `tcp` string, a fragment or a second path segment. The refusal is a `MnemicUrlError`, a `TypeError` whose `rule` names the rule the string breaks, such as `query`.

`parseConnectionUrl` reads a connection string by the same grammar without connecting. It returns whether the string is `secure`, its `host`, an IPv6 address without its brackets, its `port` and its `database`. It also returns the decoded `user` and `password` and the `fingerprint` in upper case, each `null` where the string has none, and the `sessionParameters` its `set.` parameters give. Of a string with several servers, `addresses` and `fingerprints` hold them all, and `host`, `port` and `fingerprint` are the first:

```ts
import { MnemicUrlError, parseConnectionUrl } from '@mnemic/client';

const target = parseConnectionUrl('tcps://app:p%40ss@[::1]/shop');
console.log(target.secure, target.host, target.port, target.database, target.user, target.password);

try {
  parseConnectionUrl('tcps://app:app-password@db.example.com:5150/shop?ssl=true');
} catch (error) {
  console.log(error instanceof MnemicUrlError ? error.rule : error);
}
```

It prints:

```text
true ::1 5150 shop app p@ss
query
```

## A certificate an authority issued

The client accepts the server's certificate when an authority the operating system trusts issued it for the host name in the address, as a browser does. Node.js before 22.15, which cannot read the operating system's authorities, trusts its own bundled ones instead. The client sends the host as the TLS server name, and none for a host that is an IP address, whose certificate must then name the address. An application that trusts another authority names it, in PEM text or DER bytes, with `tls.ca`.

An application that reaches the server by another name than its certificate carries, such as by its address or through a tunnel, names the certificate's name with `tls.serverName`. The client sends that name and checks the certificate for it. Beside a fingerprint, it is only the name the client sends.

## A server's own certificate

A server given no certificate makes a self-signed one on its first start, keeps it with its data and logs its fingerprint at every start, in a log row whose message begins `TLS enabled — certificate fingerprint`. No authority vouches for the certificate, so the client trusts it by that fingerprint. The connection string gives it, as the quickstart's `MNEMIC_URL` does:

```text
tcps://sa:change-this-local-password@localhost:5150/shop?fingerprint=<fingerprint>
```

The fingerprint is 64 hexadecimal digits, such as `9F86D081884C7D659A2FEAA0C55AD015A3BF4F1B2B0B822CD15D6C15B0F00A08`.

The fingerprint is the SHA-256 of the certificate's public key, taken from the certificate's own `subjectPublicKeyInfo` bytes. It takes the place of the authority and the host name: the client accepts the certificate with that fingerprint and no other, and only inside the certificate's validity period. The host in the address is still the server name the client sends.

`tls.fingerprint` gives the fingerprint in code instead, for an application that keeps it apart from the connection string. This program takes it out of `MNEMIC_URL` and gives it to `createClient`:

```ts
import { createClient } from '@mnemic/client';

// MNEMIC_URL without its query, and the fingerprint it held, given in the options instead.
const url = new URL(process.env['MNEMIC_URL'] ?? '');
const fingerprint = url.searchParams.get('fingerprint') ?? '';
url.search = '';

await using shop = createClient(url, { tls: { fingerprint } });
const [count] = await shop.query(`FROM [Shop].[Customers]
SELECT COUNT(*) AS [Count]`).all();
console.log(`${String(count?.['Count'])} customers`);
```

It prints:

```text
3 customers
```

`connect` takes the same `tls` options. A fingerprint is 64 hexadecimal digits in either case, with an optional `:` between two pairs. `normalizeFingerprint` reads one by that grammar and returns its 64 digits in upper case.

Give the fingerprint in the connection string or in `tls.fingerprint`, or the same bytes in both, and never beside `tls.ca`. Every client shares this rule ([certificate fingerprints](../conventions.md#certificate-fingerprints)). Before a socket opens, the client refuses anything else:

| Given | Refused with |
|---|---|
| A fingerprint of another form in the connection string | A `MnemicUrlError` whose `rule` is `fingerprint`. |
| A fingerprint of another form in `tls.fingerprint` | A `TypeError`. |
| Fingerprints in both that name different bytes | A `TypeError`. |
| A fingerprint beside `tls.ca`, since each would decide alone which certificate to trust | A `TypeError`. |

A certificate with another fingerprint fails the connection with a [`MnemicConnectionError`](errors.md) whose `reason` is `certificate-fingerprint-mismatch`, before the client sends its password. A certificate with that fingerprint but outside its validity period fails it with the reason `certificate-expired`.

The server renews its certificate before it expires over the same key, so the fingerprint stays the same through renewals and restarts. It changes only when the operator rotates the certificate to a new key or supplies another one ([certificate fingerprints](../../security.md#certificate-fingerprints)).

## Revocation

No runtime the client runs on lets it check whether a certificate was revoked without an added dependency, so the client checks no revocation, whether it trusts the certificate by its fingerprint or an authority issued it:

| Runtime | What is checked | Statuses that refuse a certificate | A status that cannot be determined |
|---|---|---|---|
| Node.js, Bun, Deno | Nothing: no CRL, no OCSP query and no stapled OCSP response. | None: a revoked certificate is accepted while its chain, its name and its validity period hold. | Nothing is asked, so no status is undetermined. |
| Cloudflare Workers | Whatever the runtime's own TLS checks, which Cloudflare does not document and the client cannot see. | Those the runtime refuses, which fail the connection like any other certificate it refuses. | What the runtime does. |

An operator who revokes a server's certificate therefore also replaces it, over a new key, and an application that trusts the server by its fingerprint takes the new certificate's fingerprint.

## Mutual TLS

A server whose operator requires client certificates asks for one during the handshake. The client presents the one `tls.clientCertificate` gives, beside the fingerprint or the authority. That is a PEM certificate chain and its key as `cert` and `key`, or a PKCS #12 archive's bytes as `pfx`, with the `passphrase` of an encrypted key or archive:

```ts
import { readFileSync } from 'node:fs';
import { connect } from '@mnemic/client';

await using db = await connect(process.env['MNEMIC_URL'] ?? '', {
  tls: {
    clientCertificate: {
      cert: readFileSync('client.pem', 'utf8'),
      key: readFileSync('client-key.pem', 'utf8'),
    },
  },
});

console.log(`Connected to ${db.database}`);
```

It prints:

```text
Connected to shop
```

## Credentials outside the connection string

A password in the connection string ends up wherever the string is kept. The `user` and `password` options take the credentials instead, and they take the place of any in the string. This program takes them out of `MNEMIC_URL` to show the options, where an application reads them from its secret store:

```ts
import { connect } from '@mnemic/client';

const url = new URL(process.env['MNEMIC_URL'] ?? '');
const user = decodeURIComponent(url.username);
const password = decodeURIComponent(url.password);
url.username = '';
url.password = '';

await using db = await connect(url, { user, password });
console.log(`Connected to ${db.database} as ${user}`);
```

It prints:

```text
Connected to shop as sa
```

## Session parameters at connect

A session can start with values of its own for the session parameters `SET` sets ([session parameters](../../MqlReference/maintenance.md#set-show-and-reset)). Give them as the `sessionParameters` option, each a `name` and a `value`:

```ts
import { connect } from '@mnemic/client';

await using db = await connect(process.env['MNEMIC_URL'] ?? '', {
  sessionParameters: [{ name: 'slow_query_threshold', value: '250ms' }],
});

for (const row of await db.query('SHOW slow_query_threshold').all()) {
  console.log(`slow_query_threshold is ${row['Value']}, from ${row['Source']}`);
}
```

It prints:

```text
slow_query_threshold is 250ms, from connect
```

The values are the session's starting point. `SET` changes one for a while, and `SET slow_query_threshold = DEFAULT`, `RESET` and the reset of a pooled connection return it to the value the connect gave. So give at connect what every unit of work wants, and `SET` what one operation needs.

### Details

- `{ name, value, optional: true }` gives an optional parameter. A database that does not have an optional parameter, or refuses its value, skips it. A required one fails the connect with [`UNKNOWN_OBJECT`](../../MqlReference/errors.md#unknown_object) or [`INVALID_VALUE`](../../MqlReference/errors.md#invalid_value).
- A connection string gives required ones as `set.` query parameters, such as `?set.slow_query_threshold=250ms`, percent-encoded as a database name is. A name the string and the option both give must have the same value in both, required in both, or the connect is refused before a socket opens.
- Two names that differ only in case are the same parameter. A name given twice, an empty name, a name over 127 bytes, a value over 4,096 bytes and more than 64 parameters are refused before a socket opens. So is a name with a character other than an ASCII letter, a digit, `_` and `.`.
- A server that predates session parameters at connect fails a connect that gives a required one with [`UNKNOWN_OPCODE`](../../MqlReference/errors.md#unknown_opcode). When every one is optional, the client connects without them.
- `createClient` takes the same option, and every connection of its pool gives the parameters ([the pool](pooling.md#session-parameters)).
- A session parameter is never a credential. Its value shows in `SHOW` and in the audit record of a `SET`, so put no secret in one.

## A connection to the server

A connection string without a database opens no database, and neither does one whose database is [white space](../../Protocol/framing.md#white-space) alone, including a no-break space or an ideographic space. Any other database is opened by the name the connection string decodes to, including the white space around it. A connection to no database runs the statements that act on the server itself, such as listing its databases, `shop` among them:

```ts
import { connect } from '@mnemic/client';

// The same server and user as MNEMIC_URL, without a database.
const url = new URL(process.env['MNEMIC_URL'] ?? '');
url.pathname = '/';

await using server = await connect(url);
for (const database of (await server.execute('LIST DATABASE')).rows) {
  console.log(database['Name']);
}
```

It prints:

```text
...
shop
...
```

## Timeouts and the heartbeat

Each step of opening a connection has a bound of its own, in milliseconds:

| Option | Default | What it bounds |
|---|---|---|
| `connectTimeout` | 5,000 | Opening the TCP connection, in total: resolving the host's name and trying every address it resolves to. |
| `tlsTimeout` | 10,000 | The TLS handshake. |
| `authenticationTimeout` | 30,000 | The server's answer to the client's sign-in, which is the server's own deadline. |
| `heartbeatInterval` | 20,000 | How long a connection sends nothing before it sends a ping, which keeps it inside the server's idle limit. |
| `cancellationGrace` | 5,000 | How long a cancelled statement's answer may take ([cancellation](cancellation.md)). |

A bound that passes closes the connection and fails it with `MnemicConnectionError`, reason `timeout`. A client's pool that opens a new connection for a call is bounded by the first three together. `ping()` sends a ping on demand and returns the round trip in milliseconds.

In a Worker, the runtime resolves the name, opens the TCP connection and runs TLS in one step. `connectTimeout` and `tlsTimeout` together bound that step, 15,000 milliseconds by default.

A `signal` in the options stops opening the connection when it aborts, at any of these steps: `connect` closes what it opened and rejects with the signal's reason:

```ts
import { connect } from '@mnemic/client';

await using db = await connect(process.env['MNEMIC_URL'] ?? '', {
  connectTimeout: 2_000,
  signal: AbortSignal.timeout(10_000),
});

console.log(`Connected to ${db.database}`);
```

It prints:

```text
Connected to shop
```

## Cloudflare Workers

In a Worker the client connects through the runtime's own TCP sockets, with the same API. The package's `workerd` and `worker` export conditions give a Worker's bundler that build of `@mnemic/client`, and `@mnemic/client/workers` names it for a bundler or a test runner that applies neither. A Worker reads its connection string from a binding, here `MNEMIC_URL`:

```ts
import { connect } from '@mnemic/client';

export default {
  async fetch(_request: Request, env: { MNEMIC_URL: string }): Promise<Response> {
    await using db = await connect(env.MNEMIC_URL);
    const products = await db.query(`FROM [Shop].[Products]
ORDER BY [Sku]
SELECT [Sku], [Name]`).all();
    return Response.json(products);
  },
};
```

Workers runs TLS itself. It validates the server's certificate against the public authorities for the host it connects to, and shows the certificate to no one. A Worker therefore connects over TLS only to a server whose certificate a public authority issued, and its `MNEMIC_URL` holds no fingerprint. It cannot check a server's own certificate by its fingerprint, trust another authority or present a client certificate. Rather than ignore these options there, the client refuses each with a `TypeError`:

- A fingerprint, in `tls.fingerprint` or in the connection string.
- `tls.ca`.
- `tls.clientCertificate`.
- A `tls.serverName` other than the host it connects to.

A server reached over the public internet needs its own certificate from an authority, or a route that ends TLS for it.

The runtime resolves the host's name and connects once, to the address it chooses, and runs TLS as part of opening the connection, which `connectTimeout` and `tlsTimeout` together bound ([timeouts](#timeouts-and-the-heartbeat)). A Worker's bundle holds no OpenTelemetry package for the client to find, so a Worker passes the API to the client itself ([telemetry options](telemetry.md#options)).

## Closing

`close()` closes a client or a connection, and `await using` calls it at the end of the block. Closing a connection fails what it still has in flight, and the server rolls back what the session left open, so an application reads every answer it needs first. Closing a client waits for the connections it leased to be released.

## See also

- [Sessions](../../MqlReference/connecting.md) — what a session holds, in MQL.
- [Connection URLs](../conventions.md#connection-urls) — the connection string rules every client shares.
- [Certificate fingerprints](../conventions.md#certificate-fingerprints) — how every client trusts a server's own certificate.
- [The pool](pooling.md) — the connections a client lends to each call.
