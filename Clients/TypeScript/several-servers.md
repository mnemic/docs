# Several servers

Available in: **Mnemic Enterprise**, license capability `cluster`.

Give one client the addresses of several servers that hold the same data, and let it find the one that takes writes.

Only the servers need Mnemic Enterprise, which makes them a server group: one of them takes the writes, and the others hold the same data. When that server fails, another takes over by itself. The TypeScript client works with a server group as it is, and needs no other package. The license is the servers' alone.

What every client does with several servers, and the parts of a URL that names them, are in [several servers](../server-groups.md). Reads on the servers that take no writes also need the license capability `follower-reads` ([where reads go](../server-groups.md#choose-where-reads-go)). This page is what is particular to TypeScript. Its examples run on the sample database your [README](README.md#the-examples-collections) created, on the one server the quickstart started: a client works with one server as it does with several, so the same program runs in both places.

## One client for the application

A URL may name several servers, separated by commas:

```text
tcps://app:secret@db1.example.com,db2.example.com:5151/shop
```

Make one client and keep it for the life of the application. Each call goes to a server that fits it:

```ts
import { createClient, mql } from '@mnemic/client';

await using shop = createClient(process.env['MNEMIC_URL'] ?? '');

// A write goes to the server that takes writes.
await shop.execute(mql`UPDATE [Shop].[Products]
SET ([Stock]: ${45})
WHERE [Sku] = ${'CMP-1102'}`);

// This query may go to a server that only reads, and its data may be five seconds old.
const mice = shop.query(
  `FROM [Shop].[Products]
WHERE [Sku] = @sku
SELECT [Name], [Stock]`,
  { sku: 'CMP-1102' },
  { reads: 'prefer-read-only', stalenessMs: 5_000 },
);
for await (const { Name, Stock } of mice) {
  console.log(`${String(Name)}: ${String(Stock)} in stock`);
}
```

It prints:

```text
Ergonomic mouse: 45 in stock
```

The query sees the write before it, though its data may be old: a client reads its own writes unless `ownWrites` is `false`.

| Call | Where it runs |
|---|---|
| `query` | Where `reads` says, in its own options or the client's. The server that takes writes by default. |
| `execute` | On the server that takes writes, unless `reads` is given for this call. The client's own `reads` does not move it. |
| `transaction`, `batch`, `subscribe` | On the server that takes writes. |
| `acquire` | On the server that takes writes, or where `acquire({ reads })` says. Every `query` on such a lease only reads. |

The server refuses a statement that writes when `reads` sent it elsewhere, so `query` with an `INSERT … RETURNING` needs `{ reads: 'writable' }` on a client whose `reads` is another.

### Options

`createClient` takes these beside its other options. All but the last three may stand in the URL instead, and one given in both must be the same in both, or `createClient` throws a `TypeError`.

| Option | Default | What it does |
|---|---|---|
| `addresses` | The URL's | The servers to begin with, each `host` or `host:port`. A URL always names one, so the two name the same. |
| `reads` | `'writable'` | Where a query goes ([the values](../server-groups.md#choose-where-reads-go)). |
| `stalenessMs` | None: data is current | How many milliseconds old the data of a read may be, from 1 to 3,600,000. The URL calls it `staleness`. |
| `direct` | `false` | Stay on the one address given, whatever its group. |
| `group` | None | Refuse the servers of any other group than this one, a GUID. |
| `selectTimeoutMs` | 15,000 | Milliseconds a call waits for a server that fits. |
| `ownWrites` | `true` | Whether a read whose data may be old still holds what this client wrote. |
| `settleTimeoutMs` | 30,000 | Milliseconds `transaction` spends finding out what became of a `COMMIT` whose answer was lost. |
| `onServersChanged` | None | A function the client calls with the new `servers` when they changed. |

`pool.maxConnections` holds for each server. `stats` counts the connections to all of them.

### Certificates

The URL's scheme, user and password hold for every server, also for one the client was told of. So use `tcps`, and give a [fingerprint](connecting.md#a-servers-own-certificate) unless an authority issued the certificates. One is enough when the servers tell each other's, and otherwise the URL's `fingerprint` takes several, separated by commas, as does `tls.fingerprints`. `tls.fingerprint` stands for the first of them, so leave it out beside `tls.fingerprints` or give the first again.

A certificate that an authority issued must carry the host the client connects to, which for a server it was told of is the host the others named. With `tls.serverName`, every server's certificate must carry that name instead.

## Read what another process wrote

A client reads its own writes, but not those of another process, when a read's data may be old. Send that process's position along, as text, and give it as `after`:

```ts
import { createClient, mql } from '@mnemic/client';

const url = process.env['MNEMIC_URL'] ?? '';
await using writer = createClient(url);
await using reader = createClient(url, { reads: 'nearest', stalenessMs: 60_000 });

const { position } = await writer.execute(mql`UPDATE [Shop].[Products]
SET ([Stock]: ${30})
WHERE [Sku] = ${'CMP-1101'}`);

const keyboards = reader.query(
  `FROM [Shop].[Products]
WHERE [Sku] = 'CMP-1101'
SELECT [Stock]`,
  undefined,
  position === null ? {} : { after: position },
);
console.log(await keyboards.all());
```

It prints:

```text
[ { Stock: 30 } ]
```

A server that belongs to no group tells no position, so `position` is `null` there and there is nothing to wait for. `client.position` is the highest position the client has seen.

## When no server fits

A call waits up to `selectTimeoutMs` for a server that fits and then fails with `MnemicNoServerError`, whose `code` is one of the [codes](../server-groups.md#errors) every client has:

```ts
import { createClient, isRetryableError, MnemicNoServerError } from '@mnemic/client';

await using shop = createClient(process.env['MNEMIC_URL'] ?? '', { selectTimeoutMs: 5_000 });

try {
  await shop.execute(`DELETE FROM [Shop].[Reviews]
WHERE [Stars] = 0`);
  console.log('Deleted');
} catch (error) {
  if (!(error instanceof MnemicNoServerError)) {
    throw error;
  }
  console.log(`${error.code}, retryable: ${String(isRetryableError(error))}`);
  for (const { host, port, state } of error.servers) {
    console.log(`${host}:${port} ${state}`);
  }
}
```

It prints:

```text
Deleted
```

While no server answers, the same program prints this:

```text generated
NO_SERVER_ANSWERED, retryable: true
db1.example.com:5150 Down
db2.example.com:5151 Down
```

`client.servers` gives the servers as the client knows them at any time: for each its `id`, `host`, `port`, `state`, whether it `takesWrites`, its `epoch`, `stalenessMs`, `reason` and `roundTripMs`, and its `lastFailure`. `onServersChanged` is called with the same list. The client waits for the promise it returns before it calls it again, and passes over what changed meanwhile.

When another server takes over, the client asks the one before whether it still answers, and gives up what waits there after 2 seconds of silence. In [Workers](#cloudflare-workers) it does not ask, since nothing runs there between the calls.

A server may refuse a connection only for now, such as one whose places are all taken. The client then asks another server that fits, or the same one again after a pause. When `selectTimeoutMs` is over, the call fails with that server's `MnemicError`.

A server whose connections are all leased is not such a failure: the call then ends with [`MnemicPoolExhaustedError`](pooling.md#sizing-and-waiting), as with one server.

With one address and no group, a call opens the address itself and fails as `connect` does ([errors](errors.md)).

## When the outcome is unknown

The client sends a statement again only when it knows that the first had no effect ([what is sent again](../server-groups.md#what-is-sent-again)). When the server that takes writes goes away or another takes over, it does so for up to `selectTimeoutMs`, and at once where another server fits ([how often](../server-groups.md#how-often-it-is-sent-again)). A transaction function runs again as long. Its `retry` option holds for attempts that ended in a `Conflict` or a `ResourcePressure`, but with `retry: false` or one attempt a function that ran never runs again.

When the answer to a write is lost, the call fails with `MnemicTransactionOutcomeUnknownError`, whose `txId` names the transaction. `transaction` asks what became of its own by itself, for up to `settleTimeoutMs`, and then returns the function's value, runs it again or fails the same way.

For any other, ask with `transactionOutcome`. Its second argument is how many milliseconds ago the transaction began, counted at the time of the call. It must never be too short, since the server may then answer `not-committed` for one it has forgotten:

```ts
import { createClient, mql, MnemicTransactionOutcomeUnknownError } from '@mnemic/client';

await using shop = createClient(process.env['MNEMIC_URL'] ?? '');

const began = Date.now();
try {
  await shop.execute(mql`UPDATE [Shop].[Products]
SET ([Stock]: ${12})
WHERE [Sku] = ${'ELE-2001'}`);
  console.log('Saved');
} catch (error) {
  if (!(error instanceof MnemicTransactionOutcomeUnknownError) || error.txId === null) {
    throw error;
  }
  const { state } = await shop.transactionOutcome(error.txId, Date.now() - began + 1_000);
  console.log(state === 'committed' ? 'Saved' : `Not known to be saved: ${state}`);
}
```

It prints:

```text
Saved
```

`state` is `committed`, `not-committed`, `running` or `unknown`. The client asks again when the answer to the question is lost or the server is busy, and waits for a server while none takes writes. When none has answered within `settleTimeoutMs`, or the client closes meanwhile, `transactionOutcome` fails with `MnemicTransactionOutcomeUnknownError` for the same transaction. A server that belongs to no group refuses the question with [`FEATURE_NOT_SUPPORTED`](../../MqlReference/errors.md#feature_not_supported).

## What stays on one server

A lease, a subscription and a connection opened with `connect` stay on the server chosen when they began, and nothing that runs on them is sent again.

- **A lease** that outlives its server fails, and the next `acquire()` gets a connection to the server that took over.
- **A subscription** ends with its server's error, and the client never subscribes again by itself: what changed in between would be lost without a word.
- **`connect`** takes a URL of several addresses too. It opens one connection to a server that fits and does not follow the others. Each such call looks for the server anew, so an application that opens often uses a client.

## Cloudflare Workers

A Worker does nothing between its requests, so the client keeps no connection of its own open to watch the servers there. It learns of a change when a call meets it: from an answer, from a connection that ended, or by asking the servers again once what it knew is old. The calls and their errors are the same.

**A server that is frozen costs a second.** Its process was stopped or its machine hangs, so it takes the connection and never answers. After 1 second the client asks the next server beside it and works with the first that answers. Each such server before the one that answers costs a second more. A client that serves several calls asks the frozen server last from then on. One that is made anew for each request begins with the URL's first address each time and pays the second in each, until the server is back or stands later in the URL.

## See also

- [Several servers](../server-groups.md) — where reads go, what is sent again and every rule the client follows.
- [Transactions](transactions.md) — functions that run again, and batches.
- [The pool](pooling.md) — the connections a client keeps to each server.
- [Telemetry](telemetry.md) — the spans of a call, each attempt one of its own.
