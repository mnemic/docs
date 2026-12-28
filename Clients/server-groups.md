# Several servers

Connect a client to several servers that hold the same data, and let it find the one that takes writes.

Mnemic Enterprise provides such servers: a cluster in which one server, the leader, takes the writes and the others, its followers, hold the same data. When the leader fails, another server takes over by itself, and reads can go to the followers. Every client works with a cluster as it is, and needs no other package. A Mnemic server without Enterprise works alone, and a client is connected to it as to any single server.

The protocol calls the servers of a cluster a [server group](../Protocol/server-groups.md), and so do the clients' options and errors. The first half of this page is for an application. The second, from [the rules](#the-rules) on, states what every client does, and the [conformance kit](../Protocol/conformance.md#group-rulesjson) tests it.

## Connect to several servers

Give the addresses in one URL, separated by commas:

```text
tcps://app:secret@db1.example.com,db2.example.com:5151,[fd00::3]/shop?reads=read-only
```

The addresses are where the client begins. One that answers is enough, since a server tells the client of the others. A single address also follows the group it is told of.

| Part of the URL | Values | Default | Meaning |
|---|---|---|---|
| Addresses | 1 to 64, separated by commas | port 5150 for each | The user, password, database and scheme are the same for all. None is given twice. |
| `reads` | `writable`, `prefer-writable`, `read-only`, `prefer-read-only`, `nearest` | `writable` | Which server a declared read goes to ([where reads go](#choose-where-reads-go)). |
| `staleness` | `1ms` to `1h` | None: reads are current | How old the data of a declared read may be. |
| `direct` | `true`, `false` | `false` | `true` stays on the one address given, whatever its group. |
| `group` | A GUID | None | Refuse the servers of any other group. Without it, the client keeps the first group it finds for the pool's life. |
| `fingerprint` | Up to 64, separated by commas, with several addresses | None | A server's [certificate](conventions.md#certificate-fingerprints) must match one of them. |

The grammar is in [URLs](../Protocol/connection.md#urls). Each setting is an option of the program too ([options](#options-in-each-language)). When a URL and an option both give one, the client treats the two as it treats a fingerprint given twice.

A pool follows the group: each statement goes to a fitting server. A single connection and a lease choose a server when they open and then stay on it.

## Choose where reads go

A write always goes to the server that takes writes, and so does every transaction and batch. A query goes there too, unless `reads` says otherwise, in the URL, the options or the call. A query that `reads` lets go elsewhere is a *declared read*.

| `reads` | A declared read goes to |
|---|---|
| `writable` | The server that takes writes. |
| `prefer-writable` | The server that takes writes, or one that only reads while there is none. |
| `read-only` | A server that only reads. |
| `prefer-read-only` | A server that only reads, or the one that takes writes while there is none. |
| `nearest` | Any of them, the fastest to answer. |

The server refuses a declared read that writes with [`INVALID_STATEMENT`](../MqlReference/errors.md#invalid_statement) before it runs. So an `INSERT … RETURNING` sent as a declared read is an error, and never a write that got lost or ran twice.

Without `staleness`, a declared read is current wherever it runs: the server waits until its data is. With it, the server may answer from data up to that age, and answers sooner.

### Read your own writes

A pool reads its own writes by default, also with a `staleness`. It remembers the highest [position](../Protocol/server-groups.md#positions) any answer reported, and the next declared read waits until its server has reached it. Turn it off when many unrelated users share one pool and read more than they write.

To read a write another process made, pass that process's `position` on as text and give it as `after`.

## Options in each language

| | .NET | Go | Python | Rust | TypeScript, Java, Kotlin, PHP |
|---|---|---|---|---|---|
| The pool | `MnemicPool` | `Pool` | `ConnectionPool`, `AsyncConnectionPool` | `Pool` | The pool each has |
| Addresses | `Addresses` | `Addresses` | `addresses` | `with_addresses` | `addresses` |
| Where reads go, `writable` | `Reads` | `Reads` | `reads` | `with_reads` | `reads` |
| Age of a read, none | `Staleness` | `Staleness` | `staleness` | `with_staleness` | `staleness` |
| Stay on one address, off | `Direct` | `Direct` | `direct` | `with_direct` | `direct` |
| The only group, none | `Group` | `Group` | `group` | `with_group` | `group` |
| Read own writes, on | `OwnWrites` | `IgnoreOwnWrites`, whose zero value is on | `own_writes` | `with_own_writes` | `ownWrites` |
| Wait for a server, 15 s | `SelectTimeout` | `SelectTimeout` | `select_timeout` | `with_select_timeout` | `selectTimeout` |
| Settle a lost commit, 30 s | `SettleTimeout` | `SettleTimeout` | `settle_timeout` | `with_settle_timeout` | `settleTimeout` |
| For one call | `ReadAsync(work, reads)` | `RequestOptions` | A keyword argument | On the `Statement` | `RequestOptions` |
| Position of an answer | `Position` | `Position` | `position` | `position()` | `position` |
| Read at a position | `After` | `After` | `after` | `with_after` | `after` |
| What became of a transaction | `TransactionOutcomeAsync` | `TransactionOutcome` | `transaction_outcome` | `transaction_outcome` | `transactionOutcome` |
| The servers known now | `Servers` | `Servers()` | `servers` | `servers()` | `servers` |
| Told of a change | `ServersChanged` | `OnServersChanged` | `on_servers_changed` | `with_servers_changed` | `onServersChanged` |

Java sets them on its options builder and reads them by methods. TypeScript gives times in milliseconds, in names that end in `Ms`: `stalenessMs`, `selectTimeoutMs`, `settleTimeoutMs`. The values of `reads` are the language's own enumeration or, in Python, TypeScript and PHP, the text the URL uses.

The servers known now are, for each, its id, address, [state](#states), whether it takes writes, its epoch, how old its data may be, its reason, its round trip and its last failure. The callback gets the same view. The client runs one callback at a time and passes over a view a newer one replaced.

## Errors

Each client has one error type for a call that found no server, beside its `PoolExhausted`. It has a code, says whether it is retryable, gives the time waited, and for each server its address, state and last failure:

| Code | Class | When |
|---|---|---|
| `NO_WRITABLE_SERVER` | `Transient` | Servers answer, and none takes writes within the wait. |
| `NO_READABLE_SERVER` | `Transient` | Servers answer, and none fits `reads` and `staleness` within the wait. |
| `NO_SERVER_ANSWERED` | `Transient` | None of several addresses answers within the wait. |
| `SERVERS_NOT_ONE_GROUP` | `User` | The addresses tell of two groups, or of no group though they are several, or not of `group`. The call fails at once. |

```text generated
No server takes writes: db1.example.com:5150 reads only (MAINTENANCE), db2.example.com:5151 did not answer (connection refused, 12 s ago), [fd00::3]:5150 reads only. Waited 15 s. Nothing was sent.
```

The client makes these errors itself, so no server's error catalog lists them. It writes "Nothing was sent." only where that is true. When every server refuses the credentials or the certificate, the call fails at once with that error instead.

In [telemetry](conventions.md#telemetry), `error.type` is `NoServer`, and `server.address` and `server.port` are those of the server that was used.

## What is sent again

A pool that follows a group sets flag [`0x08`](../Protocol/requests.md#flags) on every statement, and names the transaction of each lone statement that is not a declared read (flag `0x10`). An answer then says whether anything may have taken effect.

| What happened | A write by itself | A query, not declared | A declared read | A transaction function |
|---|---|---|---|---|
| The request was never written, or a SessionEnded or SessionTerminated failed it | Sent again | Sent again | Sent again | Runs again |
| Answered with class `Transient`, `outcome` 0 | Sent again | Sent again, if no row was handed out | Sent again, if no row was handed out | Runs again |
| [`AUTHENTICATION_FAILED`](../MqlReference/errors.md#authentication_failed) or [`INSUFFICIENT_PRIVILEGE`](../MqlReference/errors.md#insufficient_privilege) from a server that only reads | – | – | Once on the server that takes writes, whose answer is final | – |
| The answer was lost after the request was written | Never. `TransactionOutcomeUnknown` with the id | Never, the same | Sent again, if no row was handed out | Before its `COMMIT` was written, runs again. After, it is [settled](#a-lost-commit) |
| Class `Conflict` or `ResourcePressure` | Never | Never | Never | Runs again |
| Anything else | Never | Never | Never | Never |

- **Where.** A write goes to the server that takes writes by then. A declared read goes on to the writable server for `prefer-read-only`, `prefer-writable` and `nearest`, and to another reader for `read-only`.
- **How often.** At most 5 attempts, with the pauses of [retrying transactions](conventions.md#retrying-transactions). When a report already names another server, the first move has no pause. A move because a request was never written counts as no attempt, and the wait for a server bounds it.
- **A batch** is one transaction. It is sent again when none of it was written, or when an answer says that nothing committed. Otherwise its outcome is unknown.
- **Never sent again:** what runs on a lease, in a transaction begun by hand or on a single connection.
- **One time limit.** A caller's timeout covers choosing, pauses and repeats together.

### A lost COMMIT

When the answer to a transaction function's `COMMIT` is lost, the client asks the server that takes writes [what became of the transaction](../MqlReference/transactions.md#ask-what-became-of-a-transaction), by the id its `BEGIN TRANSACTION` returned:

| Answer | What the function does |
|---|---|
| `committed` | Returns the value its work returned. |
| `not-committed` | Runs the work again. |
| `running` | Asks again after a pause, until the settling time ends. |
| `unknown`, or the server does not answer outcomes, or the settling time ended | Fails with `TransactionOutcomeUnknown` and the id. |

It does the same when the answer says that the outcome is in doubt. When the caller cancels meanwhile, the function fails with `TransactionOutcomeUnknown` too, since a cancellation would say that nothing happened.

## When another server takes over

- **A transaction is open.** The server refuses its next statement with a retryable class or ends the connection. A transaction function runs again on the new server. A transaction begun by hand gets the error.
- **Rows are arriving.** They go on when the server does. When the connection ends, the caller gets that error. A declared read starts again only when no row was handed out.
- **A subscription lives.** It stays on its server. When that server ends it, it fails as on a single server. The client never subscribes again by itself, since it would lose what happened in between without a word.

## The rules

A client keeps what it knows of the servers in one part without I/O, clock or thread of its own: events go in with a time, and decisions come out. The kit's [`group-rules.json`](../Protocol/conformance.md#group-rulesjson) plays the same events to every client.

### States

For the group:

| State | Meaning |
|---|---|
| `Finding` | No address has answered yet. |
| `Single` | The only address told of no group, or `direct` is `true`. The client does what it does for one server: no watch, no timer, nothing sent again but by the rules of a single server. |
| `Following` | A group is known. |
| `Split` | The present answers of the given addresses do not make one group. Every call fails with `SERVERS_NOT_ONE_GROUP`. The state ends when the answers agree. |

A present answer is the last one of a server that has not failed since. `Split` holds while two given addresses tell of different groups, one tells of a group and another of none, several are given and one tells of none, or one tells of another group than the option `group`.

For each server, by its id, or by its address until one is known:

| State | Gets new work | Leaves the state |
|---|---|---|
| `New` | No | By its first check: to `Up`, `Refused` or `Down`. |
| `Up` | Yes | By a failure: to `Suspect`. |
| `Suspect` | No | By the check that starts at once: to `Up`, `Refused` or `Down`. |
| `Down` | No | By a check that succeeds. Checks come after 0.5 s, then twice as long each time, up to 10 s. |
| `Refused` | No | By a check that succeeds, one each 10 s. The server refused the password or presented the wrong certificate, or it tells of another group or of none. |

A check opens the server's [watch](#pools-and-watches), and succeeds with its Connect-Ok.

### Who takes writes

A server is believed only about itself. The server that takes writes is the one whose own newest report says so with the highest `epoch` of any report the client accepted. What other servers name as `writable` only decides which one is asked first.

A report with a lower epoch than the highest never wins, so an old leader that was cut off from the others is passed over. When every server that is `Up` reports less than the highest epoch for two heartbeats, as after a group was set up again under its old id, the highest epoch and the server list start again from what they report. Two servers that claim the same epoch break the protocol: the first believed stays.

The server list is the one of the report with the highest `revision`.

### Events

| Event | What the client does |
|---|---|
| A report, on any connection | Ignores it when it is not [newer](../Protocol/server-groups.md#when-reports-arrive). Otherwise the server is `Up`, the choice is worked out again and waiting calls go on. A report of another group makes the server `Refused`. |
| A server the list did not name before | Checks it. Its pool is made when it is first used. |
| A server gone from the list | Closes its watch and idle connections. Leased ones finish their work and are closed. A given address stays known as a place to begin. |
| A connection cannot be opened, or a watch answers no Ping within 5 s | `Up` to `Suspect`. A `Suspect` or `New` server that fails its check is `Down`, and its idle connections close. |
| A connection ends in use, or reads SessionEnded or SessionTerminated | `Up` to `Suspect`. |
| A watch ends while idle | Opens it again at once, and the server stays `Up`. Only a failed opening counts, since an idle limit may have ended the watch. |
| [`STATEMENT_DRAINED`](../MqlReference/errors.md#statement_drained), or a conflict | Nothing. It says nothing about the server. |
| A call finds no server | Checks every server that is not `Up` now, but none sooner than 0.5 s after its last check began. |
| The pool closes | Closes every idle connection and watch. Waiting calls fail as for a closed pool, and a settlement ends as unknown. |

With one address given and no answer yet, a call's own opening is the check. When it fails, the call fails with that failure, as with a single server, and no check runs between calls.

### Timers

| Timer | Value |
|---|---|
| Heartbeat | A Ping on each watch every 10 s, which also measures the round trip. The average gives a new value a weight of 0.2. |
| Liveness | A connection that awaits an answer sends a Ping every 10 s, and at once when its server becomes `Suspect`. When no Pong arrives within 5 s the client closes the connection. |
| Opening | The [defaults](conventions.md#defaults) for TCP, TLS and the Connect answer, within the time to choose a server. A check has 5 s in all. |
| Gap between checks | 0.5 s at least from the start of one check of a server to the start of the next. |
| Choosing a server | 15 s, for every opening and pause of one attempt together. |
| Checks of a `Down` server | 0.5 s after the failure, doubling to 10 s, each drawn at random between half of the step and the whole. |
| Settling a lost commit | 30 s. |
| Working out the choice | At most once in 100 ms while reports arrive in a flood. |

### Choosing a server

1. When the group is `Split`, or every server is `Refused`, the call fails at once.
2. A write takes the server that takes writes. A declared read takes, by its `reads`, the server that takes writes, or the others that are `Up`, report the highest epoch and serve the read. A current read needs the flag for current reads. A read with a `staleness` needs the flag for reads within one, and a reported age of at most the larger of `staleness` and 2 s.
3. Of several, the servers this call already failed on go last. The client keeps those whose round trip is within 15 ms of the fastest, draws two at random, and takes the one with fewer connections in use, the first drawn when they have the same number.
4. When a server that takes writes is named but cannot be reached from here, and another is `Up`, the client opens a connection there without [`ServedHere`](../Protocol/server-groups.md#what-a-client-asks-for). That server may carry the session on to the right one. When it refuses the `Connect` instead, nothing was sent, and the call goes on waiting. The client closes such a connection when the direct way works again.
5. Otherwise the call waits for a change, up to the time to choose a server, and then fails with one of the [errors](#errors) above.

The report in a new connection's own Connect-Ok is taken like any other. When the server does not fit after all, the connection goes to that server's pool and the client chooses again.

### Pools and watches

- **One pool for each server**, of the [size](conventions.md#defaults) the application set for an address. At most 2 connections are being opened to one server at once, so a takeover does not bring every client to the new leader's sign-in in the same moment.
- **One watch for each server and pool.** It is a [server-level connection](../Protocol/connection.md#server-level-connections) that asks for `ServerGroup` and `ServedHere` and gives no session parameters. It counts toward the server's [connection limit](../configuration.md), 1,000 by default.
- **A call moves with the group.** A call that waits for a connection of a server that stops fitting gives it up and chooses again at once. The first such move starts the time to choose a server again. A full pool still fails with `PoolExhausted`, since that is the application's own limit.

**Without background work.** PHP without an event loop and Cloudflare Workers keep no watch. They read the report of each Connect-Ok, and of any push a connection holds when it is used. When what they know is older than 10 s, the next call that opens a connection checks it. They try the servers one after another, the one named as taking writes first, each for at most 5 s.

### Own writes

A pool keeps, for each database, the highest `mnemic.position` of all answers, errors too, and gives it as `minPosition` with each declared read that has a `staleness`. When the answer to a write was lost, its position is unknown. The pool then sends declared reads as current until a later statement is answered with `mnemic.current`.

A position given to an application is text that also names its group and database. A client refuses an `after` of another group or database before it sends anything.

### Servers that misbehave

- **One that never answers** delays nothing: all given addresses are checked at once, each for its own 5 s, and the first that answers starts the work.
- **One that says it takes writes and refuses them** is asked and refuses, so nothing is written. While another server claims writes too, the one that refused is passed over. While it alone does, calls end with `NO_WRITABLE_SERVER`.
- **One that lies about the group** can name at most 64 addresses, each checked as a URL's host is. It can send a client elsewhere, but it already read the client's password. A server of another group is `Refused`.

### TLS

The URL's scheme holds for every server, so no report turns TLS off. The name a client sends and checks is the host of the address it connects to: the given host for a given address, and the told host for one a report named.

The given address wins over the told one for the server that answered there, until another server answers there, or it fails while the told one works. That keeps forwarded ports working: give an address for every server that is reachable only through one.

When the application trusts by [fingerprint](conventions.md#certificate-fingerprints), a client also trusts the fingerprints of a report it read over TLS from a server it trusts, so one fingerprint is enough for a group. When an authority vouches for the certificates, the client ignores the fingerprints of a report.
