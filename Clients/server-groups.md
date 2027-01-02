# Several servers

Available in: **Mnemic Enterprise**, license capability `cluster`.

Connect a client to several servers that hold the same data, and let it find the one that takes writes.

Only the servers need Mnemic Enterprise, which makes them a [cluster](../Clustering/README.md): one of them, the leader, takes the writes, and the others, its followers, hold the same data. When the leader fails, another server takes over by itself. Every client works with a cluster as it is, and needs no other package. The license is the servers' alone. A client is connected to a server without the add-on as to any single server.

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

Available in: **Mnemic Enterprise**, license capabilities `cluster` and `follower-reads`.

A write always goes to the server that takes writes, and so does every transaction and batch. A query goes there too, unless `reads` says otherwise, in the URL, the options or the call. A query that `reads` lets go elsewhere is a *declared read*. With `writable` it is none, also when a `staleness` is set, and is sent like a write.

| `reads` | A declared read goes to |
|---|---|
| `writable` | It is no declared read, and goes to the server that takes writes. |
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
| Several fingerprints | `CertificateFingerprints` | `CertificateFingerprints` | `certificate_fingerprints` | `with_certificate_fingerprints` | `fingerprints` |
| Where reads go, `writable` | `Reads` | `Reads` | `reads` | `with_reads` | `reads` |
| Age of a read, none | `Staleness` | `Staleness` | `staleness` | `with_staleness` | `staleness` |
| Stay on one address, off | `Direct` | `Direct` | `direct` | `with_direct` | `direct` |
| The only group, none | `Group` | `Group` | `group` | `with_group` | `group` |
| Read own writes, on | `OwnWrites` | `IgnoreOwnWrites`, whose zero value is on | `own_writes` | `with_own_writes` | `ownWrites` |
| Wait for a server, 15 s | `SelectTimeout` | `SelectTimeout` | `select_timeout` | `with_select_timeout` | `selectTimeout` |
| Settle a lost commit, 30 s | `SettleTimeout` | `SettleTimeout` | `settle_timeout` | `with_settle_timeout` | `settleTimeout` |
| For one call | `ReadAsync(work, reads)` | `RequestOptions` | A keyword argument | On the `Statement` | `RequestOptions` |
| A lease that only reads | `AcquireAsync(reads)` | `AcquireRead` | `acquire(reads=…)` | `acquire_read` | `acquire` with `reads`, in Java `acquireRead` |
| The server a lease is on | – | `Server()` | – | `server_address` | – |
| Position of an answer | `Position` | `Position` | `position` | `position()` | `position` |
| Read at a position | `After` | `After` | `after` | `with_after` | `after` |
| What became of a transaction | `TransactionOutcomeAsync` | `TransactionOutcome` | `transaction_outcome` | `transaction_outcome` | `transactionOutcome` |
| The servers known now | `Servers` | `Servers()` | `servers` | `servers()` | `servers` |
| Told of a change | `ServersChanged` | `OnServersChanged` | `on_servers_changed` | `with_servers_changed` | `onServersChanged` |

Java sets them on its options builder and reads them by methods. TypeScript gives times in milliseconds, in names that end in `Ms`: `stalenessMs`, `selectTimeoutMs`, `settleTimeoutMs`. The values of `reads` are the language's own enumeration or, in Python, TypeScript and PHP, the text the URL uses. Rust bounds a transaction function with all its attempts by `TransactionOptions::with_timeout`.

An option for one host and port, where a client has it, stands for the first address. Beside `addresses` it is left out or says the same, and so it is with the option for one fingerprint beside the one for several.

The time to wait for a server holds for a single connection and a lease too, which choose theirs when they open. It is also how long a pool goes on with a call while [another server takes over](#when-another-server-takes-over).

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

The client makes these errors itself, so no server's error catalog lists them. It writes "Nothing was sent." only where that is true. When every server refuses the credentials or the certificate, the call fails at once with that error instead. When the wait ends and no server is `Up`, such a refusal by one of them comes before `NO_SERVER_ANSWERED`.

In [telemetry](conventions.md#telemetry), `error.type` is `NoServer`, and `server.address` and `server.port` are those of the server that was used.

## What is sent again

A pool that follows a group sets flag [`0x08`](../Protocol/requests.md#flags) on every statement, and names the transaction of each lone statement that is not a declared read (flag `0x10`). An answer then says whether anything may have taken effect.

| What ended the attempt | A statement that is not a declared read, or a batch | A declared read | A transaction function |
|---|---|---|---|
| Nothing of it was written | Sent again | Sent again | Runs again |
| A SessionEnded or SessionTerminated failed it, so the server never ran it | Sent again | Sent again | Runs again |
| Class `Transient`, `outcome` 0 | Sent again | Sent again | Runs again |
| Class `Conflict` or `ResourcePressure`, `outcome` 0 | Fails | Fails | Runs again |
| Any other class, `outcome` 0 | Fails | Fails | Fails |
| Any class, `outcome` 1 | `TransactionOutcomeUnknown` with the id | Fails | It is [settled](#a-lost-commit) |
| Any class, without an `outcome` | Fails | As with `outcome` 0 | Before its `COMMIT` was written, as with `outcome` 0. After, it is settled |
| [`AUTHENTICATION_FAILED`](../MqlReference/errors.md#authentication_failed) or [`INSUFFICIENT_PRIVILEGE`](../MqlReference/errors.md#insufficient_privilege) from a server that only reads | – | Once on the server that takes writes, whose answer is final | – |
| The answer was lost after the request was written | `TransactionOutcomeUnknown` with the id | Sent again | Before its `COMMIT` was written, runs again. After, it is settled |

*Fails* means with the error that ended the attempt. A class the client does not know is one of the others, so it is never sent again. The kit holds the table [whole](../Protocol/conformance.md#what-is-sent-again), every combination in one row.

- **After a row.** A statement or a declared read that handed a row to the application is never sent again. It fails, or its outcome is unknown, as the table says.
- **Written.** A request counts as written from its first byte, since a client cannot know how much of it arrived. A transaction counts as not written until its `BEGIN` is.
- **Where.** The attempt [chooses](#choosing-a-server) anew, and the server of the one that ended goes last. After a `Conflict` or a `ResourcePressure` it does not, since they say nothing about the server.
- **How often.** Five attempts that met a conflict, and 15 s while the servers change ([how often it is sent again](#how-often-it-is-sent-again)).
- **A batch** is one transaction and one request, so the table treats it as one statement. A client that sends it as `BEGIN`, its statements and `COMMIT` sends it again when it failed before that `COMMIT` was written, and otherwise its outcome is unknown, named by the transaction that `COMMIT` was sent into ([batches](conventions.md#batches)).
- **A batch whose statements may commit by themselves** is sent again only when nothing of it was written, not even its `BEGIN`. Otherwise it fails with what ended it, also when that is an error of the class `Transient` with `outcome` 0. When its connection ended, that is the batch's error, the connection's failure or an unknown outcome ([which one](conventions.md#batches)). The end of a session takes back a transaction, and nothing a statement has committed. So when the server says that the named transaction did not commit, a `COMMIT` among the statements may still have saved a part of the batch, and running it whole again would save that part twice.
- **Which batches those are.** A `COMMIT` among the statements saves those before it. After a `ROLLBACK` among them, each further one commits by itself. Others commit beside the open transaction, such as `GRANT`, an online index build or a statement a plugin adds. No list of them stays complete, so the client goes by the statements it knows to be safe. A batch cannot commit by itself when each of its statements has one of these as its [first word](conventions.md#a-statements-first-word): `FROM`, `WITH`, `INSERT`, `UPDATE`, `REPLACE`, `DELETE`, `SEAL`, `UNSEAL`.
- **A server that stops** ends its statements with [`STATEMENT_DRAINED`](../MqlReference/errors.md#statement_drained) before anything of them was committed, and answers the requests it never started so too, when the client asked for [`StatementDrained`](../Protocol/connection.md#features). Every client asks for it on every `Connect`, so such work is sent again. What has no answer when the session ends is as the table says.
- **A function given a connection without a transaction**, where a client offers one, has statements that commit one by one. It runs again only when it sent one statement there, that statement failed, and its failure ended the function. A failure from elsewhere, such as another pool's, decides nothing, even when it looks the same. A transaction function is another matter: its attempt is rolled back first, so it runs again by the failure that [decides the attempt](conventions.md#retrying-transactions), which may come from elsewhere.
- **Never sent again:** what runs on a lease, in a transaction begun by hand or on a single connection.
- **One time limit.** A caller's timeout covers choosing, pauses and repeats together, and ends them whatever time is left for a change. Nothing is sent again after the caller cancelled, nor a batch after the timeout of one of its statements stopped it. That holds whatever comes of the statement then: no answer in time, the end of the connection or an error that would be sent again. A pause ends when the pool closes, and the call then fails as for a closed pool, whatever was decided about it before. Only a `COMMIT` in doubt [stays in doubt](#a-lost-commit).

### How often it is sent again

What ended an attempt says how its call goes on:

| What ended the attempt | The next attempt begins | The call fails |
|---|---|---|
| Class `Conflict` or `ResourcePressure`, after which only a transaction function runs again | After a pause, on the server that fits then | After the fifth attempt that ended so |
| Nothing of it was written | At once after the first such attempt in a row, and after a pause from the second on | When the time to choose a server ends, which such attempts in a row share |
| Anything else after which it is sent again. Its server changed or went away. | At once on another server that fits, and after a pause on one it failed on | 15 s after the end of the first such attempt in a row |

- **Five attempts are for conflicts.** Another server may need seconds to take over, and five attempts are over in 0.3 s. So only an attempt that ended in a `Conflict` or a `ResourcePressure` counts among the five. The number of attempts and the pauses an application sets for its transaction functions are for these alone. With a number of 1, a function that ran never runs again, whatever ended it.
- **A change has a time.** That time is the one to [choose a server](#timers), and it begins when the first attempt in a row ended after which the server had changed or gone away. All choosing, opening and pausing until the row ends is part of it, and a server that loses the right to take writes does not start it again. An attempt that has its connection runs on past the end.
- **A conflict ends the row.** After one, the next change has 15 s and pauses of its own. An attempt of which nothing was written ends no row and counts in none. Within a row it shares the time of the row.
- **A pause after a change is for the servers the call failed on.** None of them is asked before the pause is over. Another server that fits gets the call at once, also when it comes to fit during the pause. So a call goes on in the moment another server takes over. The pause after a conflict holds for every server.
- **The pauses** are drawn from zero up to 20 ms after the first attempt, up to twice as much after each further one, and up to 1 s at most. Conflicts are counted for theirs, the attempts of a row for theirs, and attempts in a row of which nothing was written for theirs.
- **What the call fails with** is what failed last. When a server that fits is known, but the call waits out a pause after it failed there, that is the failure that ended its last attempt. When none fits, it is the [error](#errors) that says so, and the failure of the last attempt can be reached from it as its cause.
- **A `COMMIT` that did not commit.** When a [lost `COMMIT`](#a-lost-commit) turns out not to have committed, its attempt ended as after a change, in the moment the client learned it.
- **On one connection.** The transaction function of a single connection or a lease stays where it is. It has the attempts of [retrying transactions](conventions.md#retrying-transactions) and no time for a change.

### A lost COMMIT

When the answer to a transaction function's `COMMIT` is lost, the client asks the server that takes writes [what became of the transaction](../MqlReference/transactions.md#ask-what-became-of-a-transaction), by the id its `BEGIN TRANSACTION` returned:

```sql
SHOW TRANSACTION OUTCOME '0193f2a1-7b5c-7d11-8e2a-91b7c4d05f13' OPTION(AGE '12s', WAIT '5s')
```

- **`AGE` is always given:** the time since the moment before the client sent `BEGIN`, rounded up. Without it the server answers `unknown` for a transaction that never reached it. With too short a time it may take one it forgot for one it never saw, answer `not-committed`, and the work would be saved twice. So the client measures by two clocks, the one its [timers](#timers) use and the wall clock, and gives the longer time: the first may stand still while the machine sleeps, and the second may be set back.
- **Past one day** the client does not ask, and the outcome is unknown.
- **When the application asks** and gives an age, it is the age at the call. The client adds the time the question waited for a server, and leaves `AGE` out when the sum passes one day.
- **`WAIT`** is `'5s'`, or what is left of the settling time when that is less.

| Answer | What the function does |
|---|---|
| `committed` | Returns the value its work returned. |
| `not-committed` | Runs the work again, as [after a change](#how-often-it-is-sent-again). When the time for that is over, it fails with the error that ended the attempt. |
| `running` | Asks again after a pause, until the settling time ends. |
| None: the answer was lost, or it is an error of class `Transient` | Asks again, the same. |
| `unknown`, any other word or any other error | Fails with `TransactionOutcomeUnknown` and the id. |

It fails so too when the server does not answer outcomes, or the settling time ends, also while an answer is on its way or when that answer is then an error. That time alone bounds the questions, and not a number of attempts. The pauses are those of retrying transactions. While no server takes writes, the client waits for one until the settling time ends.

It does the same when the answer says that the outcome is in doubt. When the caller cancels meanwhile, the function fails with `TransactionOutcomeUnknown` too, since a cancellation would say that nothing happened.

So it does when the pool closes meanwhile: it ends at once, with `TransactionOutcomeUnknown` and the id, and says that the pool was closed as the cause of the error or in its text. An error that says only that the pool is closed would hide a commit that may have taken effect. The same goes for a question the application asked before the pool closed. One it asks of a pool that is closed already fails as any call then does, with the error that says so: nothing was asked, and the application has the id.

An application asks the same by the client's own [method](#options-in-each-language), with the id `TransactionOutcomeUnknown` carries and the age of the transaction. It has to give an age that is never too short. Without one, the answer is `unknown` for a transaction the server has no trace of. The question changes nothing, so the client asks again when its answer is lost or has the class `Transient`, until the settling time ends. Then it fails with `TransactionOutcomeUnknown` and the id that was asked about, never with that of the question's own transaction.

## When another server takes over

A change can be made on purpose, as for maintenance, or come when a server dies. Until another server takes writes, the one before may refuse them, end its connections or answer nothing. A pool's transaction functions, declared reads and the writes a server refused wait for the change and go on by themselves, for up to 15 s ([how often](#how-often-it-is-sent-again)). An application sees no error of a change that is over sooner, unless the outcome of a write is unknown. Give a call a timeout longer than a change takes.

- **A transaction is open.** The server refuses its next statement with a retryable class or ends the connection. A transaction function runs again on the new server. A transaction begun by hand gets the error.
- **A database is not ready.** A server that says it serves reads may refuse one for a moment, with the class `Transient`, while it opens the database again. A declared read goes to another server that fits, and else asks the same one until it is ready.
- **Rows are arriving.** They go on when the server does. When the connection ends, the caller gets that error. A declared read starts again only when no row was handed out.
- **A subscription lives.** It stays on its server. When that server ends it, it fails as on a single server. The client never subscribes again by itself, since it would lose what happened in between without a word.

## The rules

A client keeps what it knows of the servers in one part without I/O, clock or thread of its own: events go in with a time, and decisions come out. The kit's [`group-rules.json`](../Protocol/conformance.md#group-rulesjson) plays the same events to every client.

### States

For the group:

| State | Meaning |
|---|---|
| `Finding` | No address has answered yet. |
| `Single` | The only address told of no group, or `direct` is `true`. |
| `Following` | A server told of the client's group. |
| `Split` | A given address tells of another group than the client's, or of none. Every call fails with `SERVERS_NOT_ONE_GROUP`, those that wait too. |

The client's group is the one of the option `group`, or else the first one a server told of. It stays the same until the pool closes.

**One address and no group.** While one address is given and no group is known, the client works as with any single server. Each call opens the address itself, and a failure there is the failure of that call alone. There is no watch, no check and no timer, and nothing is sent again but by the rules of a single server.

The option `group` changes none of this: the group is known only once a server told of it. When the address told of another group, or of none, and then nothing answers there, the client works like this again and no check runs. The first report of its group ends that. The client then follows the group and opens a watch to each server, also to the first.

**Split.** An address splits the group when no server of the client's group has ever answered there, and its last answer told of another group or of none. That is a mistake in the addresses, also when the list of the client's group names the address: which group the client follows depends on who answered first, and the outcome must not. A call that has its connection runs on. One that has none yet fails like those that wait, and so does one that is being [carried on](#choosing-a-server).

The state ends when the address tells of the client's group, stops answering, refuses the user, or belongs to a server that answers for the group at another address. The client then reaches that server, whichever of its addresses answered first. A given address whose server belonged to the group once is only `Refused` when it tells of another later, and so is a server at an address only the list named. One address that tells of no group splits nothing unless the option `group` is set.

**`direct`.** The state is always `Single`. Nobody asks what became of a [lost `COMMIT`](#a-lost-commit), which fails as on [a single server](conventions.md#unknown-commit-outcomes). A report then only fills [the servers known](#options-in-each-language) and gives a declared read its bounds. The list brings no server, and nothing [starts again](#who-takes-writes), so the pool keeps its [own writes](#own-writes) for its life. When `group` is set too and the server tells of another group or of none, the calls under way fail with `SERVERS_NOT_ONE_GROUP`.

For each server:

| State | Gets new work | Leaves the state |
|---|---|---|
| `New` | No | By its first check: to `Up`, `Refused` or `Down`. |
| `Up` | Yes | By a failure: to `Suspect`, or to `Refused` when it refuses the client. |
| `Suspect` | No | By the check that starts at once: to `Up`, `Refused` or `Down`. |
| `Down` | No | By a check that succeeds. Checks come after 0.5 s, then twice as long each time, up to 10 s. |
| `Refused` | No | By a check: to `Up`, or to `Down` when nothing answers. One runs each 10 s. The server refused the password or presented the wrong certificate, or it tells of another group or of none. |

A check opens the server's [watch](#pools-and-watches). It succeeds with a Connect-Ok whose report is of the client's group, also when the client has that report already. A newer report on another connection makes a server `Up` as well, unless it is `Refused`.

### Who takes writes

A server is believed only about itself. The server that takes writes is the one that is `Up` and whose own newest report says so, with the highest `epoch` of any report the client accepted. A report with a lower epoch never wins, so a server that took writes before and was cut off from the others is passed over. Two servers that claim the same epoch break the protocol: the first believed stays while it claims it, and after it the one whose claim came first.

What other servers name as `writable` decides three things only:

- A `Down` server that a new report of the highest epoch names is checked at once, and its waits start again at 0.5 s.
- A call may be [carried on](#choosing-a-server) to a named server the client cannot reach.
- A client without watches [checks](#pools-and-watches) the named server first, unless it is silent.

The server list is the one of the report with the highest `revision`.

**Starting again.** A group that was set up again under its old id starts its numbers low. The client starts again when, for two heartbeats without a break:

- an `Up` server says that it takes writes, in an epoch below the highest one the client knows, and
- no `Up` server says a higher epoch than that one.

The client then goes on from that epoch. The list becomes the newest one of those who say it, and all [positions](#own-writes) are forgotten. As long as no such server speaks, the client keeps the epoch and the positions, and calls wait. A server that only reads may be cut off from the others, and one that started a moment ago may know no epoch, so neither means that anything started again.

A group that was made anew has a new id, so it is another group and not this one started again. A pool never goes over to it. Once all its servers tell of the new group, each call fails with `SERVERS_NOT_ONE_GROUP`, and the application makes a new pool.

A list that no `Up` server has had for two heartbeats is replaced by the newest one they have. The time runs from the first moment it is so, and anew after a moment when no server was `Up`. A server that a check makes `Up` again brings its last report back into both.

### Which server answered

A server is known by its id, which its own reports name as `self`. A given address has no id until a server answers there. For each server the client keeps the given addresses that led to it, in the order it found them, and after them the one the list names. It uses the one that answered last. When a check fails there, or the server refuses the client, on a call's connection too, it turns to the next in that order, and after the last to the first. A failure at another address than the one in use, as of a check that began before the server answered elsewhere, turns to nothing.

A given address belongs to the server that answered there last, also when the connection was opened for another one before the address led elsewhere. So it is never the given address of two servers. A pool keeps its idle connections by server and not by address for the same reason: one to the server that answered there before serves no call to the one that does now.

Whether the list names a server goes by its id in the list the client holds, whenever it is asked. A server the list names is never forgotten.

| Who answers | What the client does |
|---|---|
| At a given address, a server it knows by another address | Adds the address to that server. |
| At a given address, another server than before | Moves the address to the server that answered. The one before is reached by the address the list names, though it be the same one, and becomes `Suspect` when it has no other. It is forgotten when the list does not name it. |
| At a told address, another server than the list says, or one that names nobody yet | Counts the check as failed, also when the address is a given one that belongs to the server that answered. A connection of a call counts as an opening that failed, unless the server has left that address meanwhile, which says nothing about it. |
| A server that names nobody, since it is in no list yet | Takes it for the server it expected, when the report has the `instance` of the last one that named that server, or when neither the client's list nor the report's names that server. Otherwise it is another server, without an id. |

An address in the list that is also a given one belongs to the listed server as soon as the client takes the list, before that server answered, also when the client knows it by another address. A server that then answers there without a name parts the two again, and they stay apart until it names itself or a new list comes. When a new list names a server whose last report named nobody, the client checks it at once, since that report may have been another server's.

A server that is not `Up` and is told another address than before is checked at once, starting at its first address. A watch whose server turns out to be another is closed, and each of the two gets its own.

### Events

| Event | What the client does |
|---|---|
| A report, on any connection that asked for `ServedHere` | Ignores it when it is not [newer](../Protocol/server-groups.md#when-reports-arrive), for the epoch and the list too, unless a check brought it. Otherwise the server is `Up`, the choice is worked out again and waiting calls go on. |
| A server the list did not name before | Checks it. Its pool is made when it is first used. |
| A server gone from the list | Forgets it, and closes its watch and idle connections. Leased ones finish their work and are closed, and a report that comes on one is ignored. A server with a given address stays known as a place to begin: its idle connections close and it gets no read, but it keeps its watch. It is asked at the address that answered last, when that is a given one. |
| A report of a higher epoch names another server that takes writes | Asks the one that took them before whether it still answers: its watch and its connections that await an answer send a Ping at once, with the [short time](#timers) for a sign of life. Once for each server that took over, whichever server told it. When the one before told it, nothing is asked, since that was an answer. |
| A connection cannot be opened, or a watch answers no Ping within 5 s | `Up` to `Suspect`. The connections of that server that await an answer send a Ping at once. In any other state, only a check changes the state. |
| A connection ends in use, or reads SessionEnded or SessionTerminated, a watch too, and also in place of the answer to a `Connect` | The same. |
| [Without background work](#pools-and-watches), a connection opened for a call is not open after 1 s, or an idle one answers no Ping in that time | `Up` to `Suspect`, and the server is silent. The opening goes on as its check. |
| A server refuses the sign-in with [`AUTHENTICATION_FAILED`](../MqlReference/errors.md#authentication_failed), or its certificate is not trusted, on any connection | The server is `Refused`. |
| A server refuses a `Connect` with the class `Transient` or `ResourcePressure`, as when its places are taken | It says nothing about the server. A call [asks again](#choosing-a-server). A check leaves an `Up` server `Up` and comes again after the waits of a `Down` one. In any other state it is a check that failed. |
| A server refuses the `Connect` of a call with any other error, such as one for a database it does not have | It says nothing about the server either. The call [asks another, or fails](#choosing-a-server). A check refused so has failed. |
| A server becomes `Down` or `Refused` | Its round trip is forgotten, and its idle connections close. One that never was `Up` has none. Without watches, one that is `New` again may still have them. |
| A watch ends while idle | Opens it again at once, and the server stays `Up`. Only a failed opening counts, since an idle limit may have ended the watch. |
| [`STATEMENT_DRAINED`](../MqlReference/errors.md#statement_drained), or a conflict | Nothing. It says nothing about the server. |
| A call finds no server | Checks every `Down` server now, and their waits start again at 0.5 s. Only the first of the calls that wait does so. One that begins to wait beside another changes no check, so the waits grow while calls wait. |
| The pool closes | Closes every connection and watch. Waiting calls fail as for a closed pool, and a settlement ends as unknown. Nothing that happens later changes anything. |

What one event leads to does not hang together: when a part of it fails, such as a listener of the application that throws, the client does the rest all the same.

*At once* always leaves the gap between two checks of a server. A server that has neither a watch nor a check to come is checked too, whatever took its watch away.

### Timers

Timers use a clock that never goes back.

| Timer | Value |
|---|---|
| Heartbeat | A Ping on each watch as soon as it is open and then every 10 s, which also measures the round trip. The first value is the average, and each later one weighs 0.2. |
| Liveness | A connection that awaits an answer sends a Ping every 10 s, and at once when its server becomes `Suspect`. When nothing moves for 5 s, the client closes the connection. The Ping waits behind the statement being sent and the Pong behind the rows on their way, so bytes that leave ahead of the Ping and bytes that arrive begin the 5 s anew. A system may take megabytes at once and send them for long afterwards. So on a connection whose silence it counts, a client bounds what the system holds to about 128 KiB. Linux has `TCP_NOTSENT_LOWAT` for that. On macOS and Windows a write heeds no such option, so there it is the size of the send buffer. Or the client asks the system how much it still holds, and counts what leaves of it. A client that can neither bound nor ask waits longer for the sign of life while bytes it wrote ahead of the Ping may still be on their way, by at most 16 s. What the client sends behind the Ping proves nothing, since it may leave although the server is silent. Time in which the client reads nothing, since the application has not taken the rows it has, does not count. Nor does time in which the client's process stood still, as when a laptop sleeps: it counts the 5 s in steps of which none counts for more than its length. After the last step it lets what reads the connection take what waits there, and only then decides. |
| Liveness after another server took over | 2 s in place of the 5 s, for the one Ping that asks the [server before](#events). A server that froze or was cut off would otherwise hold what is under way there for up to 15 s, though the client knows the next one. All else of the row above holds. A Ping that is waiting for its Pong already is not sent twice: its time becomes 2 s from now. A server that answers keeps its connections and its calls. |
| Opening | The [defaults](conventions.md#defaults) for TCP, TLS and the Connect answer, within the time to choose a server. |
| A check | 5 s until its `Connect` is written, and then 30 s for the answer, the server's own limit for a sign-in. A server that many clients sign in to at once is slow, and one that gives up early only comes back to the end of the queue. |
| Gap between checks | 0.5 s at least from the start of one check of a server to the start of the next. |
| The next check, [without background work](#pools-and-watches) | When the check begun last has ended, or 1 s after it began. |
| Choosing a server | 15 s, for every opening and pause of one attempt together. A failed opening does not start it again. |
| A change | As long as choosing a server, from the end of the first attempt in a row that ended since its server [changed or went away](#how-often-it-is-sent-again). |
| Pause before the next attempt | From zero up to 20 ms, doubling to 1 s with each attempt of its [kind](#how-often-it-is-sent-again), drawn at random from the whole of the step. |
| Checks of a `Down` server | 0.5 s after the failure, doubling to 10 s with each check that fails, each drawn at random between half of the step and the whole. |
| Checks of a `Refused` server | 10 s after the refusal, not drawn. The same refusal on another connection meanwhile puts none off. |
| Pause before a `Connect` that was refused for now | 20 ms, doubling to 1 s with each such refusal of one call, each drawn at random between half of the step and the whole. |
| Settling a lost commit | 30 s. |

### Choosing a server

1. When the group is `Split`, or every server is `Refused`, the call fails at once. All refused, it fails with the latest refusal of the user or the certificate, and with `SERVERS_NOT_ONE_GROUP` when there is none.
2. A write takes the server that takes writes, whether the list names it or not. A declared read takes, by its `reads`, that one or the others that serve it.
3. A server that only reads serves a declared read when it is `Up`, the list names it and its report has the highest epoch. A current read needs the flag for current reads. A read with a `staleness` needs the flag for reads within one, and a reported age of at most the larger of `staleness` and 2 s.
4. The servers this call already failed on count only when no other fits, and not before the [pause](#how-often-it-is-sent-again) after its last attempt is over. A declared read with `prefer-read-only` or `nearest` that failed on a server takes the one that takes writes next, and another reader only after it. When it failed on every server, the one that takes writes is next too.
5. Of several, the client keeps those whose round trip is within 15 ms of the fastest, and those not measured yet. It draws two different ones at random and takes the one with fewer connections in use, the first drawn when they have the same number.
6. When none fits, the call may be carried on by another server. That needs a call that may go to the one that takes writes, and the newest report of the highest epoch to name one that is `Down` or `Refused`. The client then opens a connection to another server that is `Up`, listed and of that epoch, without [`ServedHere`](../Protocol/server-groups.md#what-a-client-asks-for), so that it may take the session to the right one. When it refuses the `Connect`, or none comes about, nothing was sent. The server stays `Up`. The call tries each such server once, those it already failed on last, and then waits. The client closes such connections when a server that takes writes is `Up` again.
7. Otherwise the call waits for a change. After the time to choose a server it fails with one of the [errors](#errors) above, or with the failure to open when it had a server and the connection did not open in time. While it waits out a pause, it fails with [what ended its last attempt](#how-often-it-is-sent-again).

**The draw.** With the servers in the order of their ids, counted from 0, and *n* of them, the client draws two numbers *x* and *y* from 0 up to 1, 1 not included. The first place is ⌊*x*·*n*⌋. The second is ⌊*y*·(*n*−1)⌋, and one more when that is not below the first place.

**A refused sign-in.** A server that only reads may not know a new user yet. A declared read it refused goes to the server that takes writes, whatever its `reads`. When that server refuses the user, the call fails at once with that refusal. When none takes writes in time, the call fails with the first refusal.

**A `Connect` refused for now.** An error of the class `Transient` or `ResourcePressure` counts as an opening that failed, also at the server that takes writes. The call takes another server that fits, and when there is none, the same one again after a [pause](#timers). All of it is part of the time to choose a server, and when that is over, the call fails with the last such error. With one address and no group, the call fails with it at once.

**A `Connect` refused for good.** A server that only reads may not have a database yet that was made a moment ago, or may not open it. A declared read whose `Connect` it refused with any other error than these and `AUTHENTICATION_FAILED` counts it as a server it failed on and does not ask it again. When no other that only reads is left, the read goes to the server that takes writes, whatever its `reads`. The refusal of that server is final: the call fails at once with it, as each write does. When none takes writes in time, the call fails with the first refusal. With one address and no group, every refusal is final.

The report in a new connection's own Connect-Ok is taken like any other. When the server does not fit after all, the connection goes to the pool of the server that answered, and the call chooses again.

### Pools and watches

- **One pool for each server**, of the [size](conventions.md#defaults) the application set for an address. At most 2 connections are being opened to one server at once, so a takeover does not bring every client to one server's sign-in in the same moment. A check, whose connection becomes the watch, does not count among them. The size and these two turns are the server's, at whichever of its addresses it is reached. A call that waits for its turn takes a connection that is given back meanwhile, so it never waits behind a slow sign-in alone.
- **What a connection needs before a call**, such as the collections an application registered with the client, goes over the connection the call got, and not over one of its own. Otherwise each call would wait for a server twice.
- **One watch for each server and pool.** It is a [server-level connection](../Protocol/connection.md#server-level-connections) that asks for `ServerGroup` and `ServedHere` and gives no session parameters. For the server it is a [watch](../Protocol/connection.md#watches), which counts toward `MNEMIC_MAX_WATCHES` and not toward its connections. That limit is five watches for each connection the server allows, unless it is set. It holds for a `Connect` of exactly this kind, and only until the first statement: that one takes a session's place, or is refused when there is none. So a client sends no statement on a watch.
- **A call moves with the group.** A call that has no connection yet gives up a server that stops fitting and chooses again at once. It does so too when its server moved to another address, and is told the new one. When the server it had lost the right to take writes, which its own report or a higher epoch says, the time to choose a server starts again, once for each attempt. The time of a [change](#how-often-it-is-sent-again) does not. A server that failed starts nothing again. A call that has its connection stays there.
- **An opening the client ends itself**, since its server stopped fitting, is no failure: not the server's, not the call's, and no cancellation the caller sees. The server may fit again before the call goes on. Then the call opens a new connection to it. So the client notes on the opening that it ended it, since by then the call's server is the same as before.
- **A full pool** fails with `PoolExhausted`, since that is the application's own limit. The time a call waits for a place there and the time to choose a server run together. When the second ends first, the call fails with `PoolExhausted` too, for no server failed it. A call refused there for another reason, such as a group that is `Split`, fails with that reason.

**Without background work.** PHP without an event loop and Cloudflare Workers keep no watch, and send no Ping between calls. They read the report of each Connect-Ok, and of any push a connection holds when it is used. A call that awaits its answer does send a Ping, as the [liveness](#timers) of any connection asks.

- What a server said, a refusal too, counts for 10 s after its last answer, to a statement too. After that it is `New` for the next call.
- A check runs only while a call waits. The checks begin one after another: the next when the one begun last has ended, or beside it once that one has run for 1 s. A check that takes longer stays open for the time of [any check](#timers), since a server that many clients sign in to at once is only slow. The waits of a `Down` server start again as with watches.
- A server whose check has run for 1 s is *silent* until it answers anything. The server named as taking writes is checked first, then the others in the order the client learned of them, and last the silent ones, also when one of them is the named one. While another server [carries a call on](#choosing-a-server), the named one is checked beside it, silent or not, and no other: the call goes there directly when it answers first.
- The first answer that serves the call wins. For a write that is the server that takes writes, and for a declared read one that [fits](#choosing-a-server). As soon as no call is without a connection, the client closes the checks that still run. None of them counts as failed: the server stays in its state and is checked again when a later call waits, a silent one at the [next of its addresses](#which-server-answered). So a server that accepts connections and never answers costs one call 1 s, and the next call asks it last. A process that keeps nothing from one request to the next pays that second in each, unless it keeps which address served the last one.
- The connection of a check is of the kind the waiting call needs, and then serves that call, so a request signs in once.
- A server that answered less than 10 s ago may be silent now. When the connection opened for a call is not open after 1 s, the server is `Suspect` and silent, and the opening goes on as its check. The call takes another server that fits, or waits while the other checks begin. An idle connection that answers no Ping within 1 s is closed, and says the same of its server. The second does not hold for a connection that another server [carries on](#choosing-a-server), which needs two servers to answer.
- A call that waits also reads what its idle connections hold, since a server pushes its report there. An `Up` server to which the client has no connection left is checked as well, for it would hear of nothing from it.
- The two heartbeats before the epoch or the list [starts again](#who-takes-writes) run on while no server is `Up`. They end when a server says the highest epoch, or has the list.

### Own writes

A pool keeps, for each database, the highest `mnemic.position` of all answers, errors too. A lower one never replaces it. Two names that differ only in the case of ASCII letters are one database. A declared read that has a `staleness` gives it as `minPosition`, or the position of `after` when that is higher. A current read gives none, since current data has every write.

The position of a write is unknown in each of these cases:

- Its answer was lost, or the caller stopped waiting for it by a timeout or a cancellation, or left some of its rows unread.
- The answer is in doubt, with `outcome` 1, or its code is [`COMMIT_OUTCOME_UNKNOWN`](../MqlReference/errors.md#commit_outcome_unknown).
- Such an answer told a position, or one that broke off did. It is the position the group had then, and the write may take effect behind it.
- The answer reports success without a position. The server leaves it out when it cannot tell it in time. That goes for each answer to a statement that is not a declared read, since the client cannot know that it wrote nothing. Inside a transaction only the answer to its `COMMIT` counts, and one that was lost or is in doubt to a statement that may commit beside the transaction, such as `GRANT`. That is each statement but a `ROLLBACK` whose first word is not one of the [safe ones](#what-is-sent-again). The client's own question about a lost `COMMIT` writes nothing.

That holds whoever sent the write: the pool, a function that caught the failure, or the holder of a lease. It holds with `direct` too when the server tells of a group, since that server may only read a moment later.

The pool then sends declared reads as current until an answer says `mnemic.current`, to a statement it sent after it knew of the loss. An answer to a statement already under way may not cover the write. The client compares the exact moments and not whole milliseconds, so the answer to a statement sent right after counts.

When a [lost COMMIT](#a-lost-commit) is settled as `committed`, the `Position` of that answer is the position of the write. Without one it is unknown. When it is settled as `not-committed`, nothing was written.

Positions that were [forgotten](#who-takes-writes) stay so: a position in the answer to a statement the client sent before that moment is ignored.

With own writes turned off, only `after` counts, and a lost answer changes nothing.

**A position as text** is the group's id in lower case with its hyphens, the position in decimal digits without a leading zero, and the database's name, joined by colons:

```text
00000000-0000-4000-8000-000000000001:4711:shop
```

The name is all that follows the second colon. An application passes the text on and reads nothing from it. A client refuses an `after` that is not of this form, or is of another group or database, before it sends anything, and compares the database without regard to ASCII case. On a server without a group it refuses every `after`.

### Servers that misbehave

- **One that never answers** delays nothing: all given addresses are checked at once, each for its own [time](#timers), and the first that answers starts the work. A client [without background work](#pools-and-watches) waits 1 s for it, and then asks the next server beside it.
- **One that says it takes writes and refuses them** is asked and refuses, so nothing is written. While another server claims the same epoch too, a call that was refused goes there. While it alone does, each call ends with its refusal once the time for a [change](#how-often-it-is-sent-again) is over.
- **One that lies about the group** can name at most 64 addresses, each checked as a URL's host is. It can send a client elsewhere, but it already read the client's password. A server of another group is `Refused`.

### TLS

A client that follows a group signs in to every address its servers tell it, with the user and the password of the URL. So use `tcps` in any network you do not trust: with `tcp`, the password goes in clear to each of them. With `tcps`, a server gets it only after the client has checked its certificate.

The URL's scheme holds for every server, so no report turns TLS off. The name a client sends and checks is the host of the address it connects to: the given host for a given address, and the told host for one a report named. A name the application set in its TLS options holds for every server instead.

The given address wins over the told one for the server that [answered there](#which-server-answered), until another server answers there, or it fails while the told one works. That keeps forwarded ports working: give an address for every server that is reachable only through one.

When the application trusts by [fingerprint](conventions.md#certificate-fingerprints), a client also trusts the one the list names for a server, for that server only, so one fingerprint is enough for a group. It read the list over TLS from a server it trusts. When an authority vouches for the certificates, the client ignores the fingerprints of a report.
