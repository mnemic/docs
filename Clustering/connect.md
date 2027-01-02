# Connect an application to a cluster

Available in: **Mnemic Enterprise**, license capability `cluster`.

Give each server the address its clients reach it at, and give your application the addresses of the servers.

Every standard Mnemic client finds the servers of a cluster by itself, sends writes to the one that takes them, and goes on when another takes over. You need no other client and no other package.

## At a glance

| What | Where it is set |
|---|---|
| The address a server's clients use | `cluster.client-advertise`, on [each server](#give-each-server-its-address) |
| The servers an application begins with | [The connection URL](#connect) |
| Reads on the followers | [Follower reads](follower-reads.md), and `reads` in the URL |
| A session that stays on one server | [`cluster.route`](#stay-on-one-server) |

## Connect

Name every server in one URL, separated by commas:

```text
tcps://app:secret@mnemic-1.example.com,mnemic-2.example.com,mnemic-3.example.com/shop
```

- **One server that answers is enough.** The client learns the others from it. Name them all, so that the application also starts while one is down.
- **Each server has a certificate of its own**, unless you gave them one together. Where the client does not trust an authority that issued them, add the fingerprint of each: `?fingerprint=<first>,<second>,<third>`.

[Several servers](../Clients/server-groups.md) says what every client does: its options, where reads go, what is sent again and which errors it reports. Each language has a page with programs: [.NET](../Clients/DotNet/several-servers.md), [TypeScript](../Clients/TypeScript/several-servers.md), [Python](../Clients/Python/several-servers.md), [Go](../Clients/Go/several-servers.md), [Java and Kotlin](../Clients/Java/several-servers.md), [Rust](../Clients/Rust/several-servers.md) and [PHP](../Clients/PHP/several-servers.md).

## Give each server its address

Set `cluster.client-advertise` on every server to the name and port its clients reach it at, then restart that server:

```yaml
cluster:
  advertise: mnemic-1.internal:5160
  client-advertise: mnemic-1.example.com:5150
```

- **Use a name every client can resolve and reach**, from where the clients are. Behind a proxy or in containers, that is the address outside.
- **Give each server its own.** The address of a load balancer in front of them all is no server's address.
- **Put the name in the server's certificate** for clients. A client checks each server it was told of against the name it was told.
- **Do not confuse it with `cluster.advertise`.** The servers use that one among themselves, and no client is told it.

A server without an address, or with the address of another, is left out of what clients are told. After ten seconds each server of the cluster logs `ENTERPRISE_SERVERS_NOT_TOLD` (1536) with its name and the reason. The cluster works all the same, but clients reach that server only where their own URL names it.

### Check what clients are told

Ask any server, on a connection to a database you may read:

```sql
FROM [Mnemic].[Servers]
SELECT [ServerId], [Host], [Port], [IsThisServer], [TakesWrites], [ServesReads]
```

Returns:

| ServerId | Host | Port | IsThisServer | TakesWrites | ServesReads |
|---|---|---|---|---|---|
| `mnemic-1` | `mnemic-1.example.com` | 5150 | true | true | true |
| `mnemic-2` | `mnemic-2.example.com` | 5150 | false | false | NULL |
| `mnemic-3` | `mnemic-3.example.com` | 5150 | false | false | NULL |

A server knows only of itself whether it serves reads, so the column is NULL for the others. An operator sees more of each member with [`SHOW CLUSTER MEMBERS`](views.md).

## Connect through NAT, a port forward or a container's port

An address in the URL wins over the one the servers tell. When clients reach the servers by other addresses than `cluster.client-advertise` says, name the outside address of **every** server in the URL.

Such a client cannot reach a server that joins later, since it is told the inside address. Add the new server's outside address to the URL, and restart the application or make a new pool.

## Let reads go to the followers

With [follower reads](follower-reads.md) licensed and turned on, add `reads` and, if older data will do, `staleness`:

```text
tcps://app:secret@mnemic-1.example.com,mnemic-2.example.com/shop?reads=prefer-read-only&staleness=5s
```

A pool still reads its own writes. Without follower reads, such a read runs on the leader, and one that insists on a follower (`reads=read-only`) fails with `NO_READABLE_SERVER`.

## Stay on one server

A session goes to the leader, even when the client names only a follower. The follower signs the user in and passes the session on. To look at a follower itself, or to back it up, ask to stay:

```text
tcps://sa@mnemic-2.example.com/?direct=true&set.cluster.route=local
```

`direct=true` keeps the client on that address, and `cluster.route=local` keeps the session on that server. Give both. A client with `direct=true` works as with a single server: it does not send a statement again by itself, and does not ask what became of a lost `COMMIT`.

| `cluster.route` | Where the session runs |
|---|---|
| `auto` (default) | On the leader, whichever server it connects to. |
| `local` | On the server it connected to. Its writes are refused there while another server leads. |
| `leader` | On the leader alone. A follower refuses it with [`LEADERSHIP_CHANGED`](errors.md), naming the leader, instead of passing it on. With no leader it is refused with `NO_LEADER`. |

Give it as the client connects. A later `SET cluster.route` fails with `OBJECT_NOT_IN_PREREQUISITE_STATE`. A server that is no member of a cluster does not know the parameter, and refuses the connection.

`BACKUP TO`, `CANCEL QUERY` and `ALTER ENGINE RESUME` act on the server the session runs on, so they need `local` to reach a follower.

## When an application notices the cluster

- **The leader changes.** Open sessions on the old leader end once their transaction does, within 12 seconds with the default settings. The client opens new ones, and a transaction function runs again. A transaction begun by hand gets a retryable error.
- **The cluster was formed again**, as in some [recoveries](break-glass.md). It is another cluster, even over the same databases. A client that knew the old one fails with `SERVERS_NOT_ONE_GROUP`. Restart the application, or make a new pool.
- **A server is being restarted.** It tells its clients before it refuses anything, and they go to another.

### What a follower does with a session

This matters for a client that names one server, or that connects through a load balancer.

| The server it reaches | What happens |
|---|---|
| The leader | It serves the session. |
| A follower, also a drained one | It passes the session on to the leader, where it runs as the same user with the same permissions. Administrators' sessions and those without a database are passed on too, so `CREATE DATABASE` works on any server. |
| A follower that serves [follower reads](follower-reads.md), for a session that takes them | It serves the session itself. |
| A follower that knows no leader | It waits for one, up to 1.2 s with the default timing. Then it serves the session itself, and refuses its writes with `NO_LEADER` or `LEADERSHIP_CHANGED` until it learns of a leader. |
| A follower that cannot reach the leader it knows | It refuses the connection with `LEADERSHIP_CHANGED`, naming the leader. The client connects again. |
| A server that is not ready, or stopped applying changes | It serves the session itself, so that you can read its views, and refuses writes. Once it is ready again and another server leads, it ends the session. |
| A follower whose leader runs an earlier release | It serves the session itself, and ends it once an upgraded server leads. |
| A witness | It holds no databases and has users of its own. It serves a session without a database, and refuses any other with `LEADERSHIP_CHANGED`, or with `NO_LEADER` when it knows no leader. |

To pass sessions on, every server must trust the add-on to vouch for them. A server with these variables missing refuses to start as a member, and names the one it needs:

| Variable | Value |
|---|---|
| `MNEMIC_TRUSTED_SESSION_PLUGINS` | `6d1f8a3c-2b47-4e0e-9c55-1f7d0b8e4a21`, the add-on's id |
| `MNEMIC_TRUSTED_SESSION_ALLOW_ADMINISTRATORS` | `true` |

### Details

**Waiting for a leader.** The wait is four times `cluster.timing.election-timeout`, and six times while a leader hands over. A write or a `BEGIN TRANSACTION` waits the same way on a server that was elected a moment ago, hands over or knows no leader. Then it runs, or fails with `NO_LEADER`, `LEADERSHIP_CHANGED` or `REPLICATION_UNAVAILABLE`. Where another server leads, it fails with `LEADERSHIP_CHANGED` at once. Reads go on while a leader hands over. A wait that runs out is logged as `REPLICATION_LEADER_WAIT_EXPIRED` (1943), at most every 10 seconds.

**Sessions a new leader ends.** Each server ends the sessions a change of the leader left behind, and logs `REPLICATION_SESSIONS_ENDED_FOR_LEADER_CHANGE` (1942).

- It happens after a failover, a transfer, a step-down and a stop. It happens once the open transaction ends, at most `cluster.replication.commit-timeout` plus 5 seconds later.
- The old leader ends them as it begins to hand over. A transfer the target never takes up so costs the clients one reconnect to the same leader.
- A `COMMIT` that meets the change is refused with `LEADERSHIP_CHANGED`. A later statement of a transaction the change rolled back gets `LEADERSHIP_CHANGED`, `NO_LEADER` or `REPLICATION_UNAVAILABLE`, and a transaction function runs it again. A client that does not ask for these codes gets `TX_ABORTED`.
- A session with `cluster.route=local`, or one that takes follower reads, is never ended this way.
- A server keeps count of up to 65,536 open sessions of its clients. Past that it sets the least recently active aside, logs `REPLICATION_SESSION_LEDGER_FULL` (1944), and ends those at the next change of the leader. Past twice that, it ends them at once.

**A leader that falls silent.** A session passed on to the leader ends when either of the two servers stops. It also ends once the leader has answered the follower nothing for `cluster.replication.commit-timeout` (7 s by default, and never less than 6 s). A statement or `COMMIT` that waited then has an unknown outcome. A statement whose leader still answers runs as long as it needs.

**New users and grants.** A user, password, grant or database made on the leader counts on a follower at once. Before a follower refuses a sign-in or a statement, or finds a database missing, it catches up with the leader and decides again. That takes at most four election timeouts, and never more than 4 s. A success does not wait, so an old password may work for some milliseconds more. A witness, a follower cut off from the leader and one that stopped applying changes decide by what they have. The metric `mnemic.replication.portable_state.catch_ups` counts the waits.

## What a server tells its clients

Clients read this by themselves. It helps you when a client's error names a state or a reason.

| It says | When |
|---|---|
| It takes writes | It leads, and a majority confirmed that within about twice the election timeout (0.6 s with the default timing). |
| Another server takes writes | It follows that server and still hears from it. |
| Nobody takes writes | It knows no leader, or its leader has been silent for two election timeouts, and never longer than `cluster.replication.commit-timeout`. |
| It serves reads | It leads, or it is a ready follower with [follower reads](follower-reads.md) on, and none of its databases has been catching up for 2 s or more. |
| How old its data is at most | In steps from a second to an hour. An older age is told at once, and one that is a single step younger after ten seconds. |

Witnesses are not listed, nor is a server that joins until it holds the data. A drained server stays in the list and says that it serves nothing. A server that takes no writes gives a reason where it is more than that another one does:

| Reason | What it means |
|---|---|
| `STARTING`, `STOPPING` | The server starts or stops. |
| `NO_LEADER` | It knows no server that leads now. |
| `CATCHING_UP` | It is behind, was elected a moment ago and is not ready yet, or has a database that is not ready. |
| `HANDING_OVER` | It hands its leadership to another server. |
| `LEADERSHIP_UNCONFIRMED`, `STALLED` | It led, and no majority confirms it now, or it is held up itself. |
| `FORMAT_LEVEL_PENDING` | It leads, but takes no writes until the cluster's format level rises ([upgrade a cluster](upgrades.md)). |
| `DRAINING`, `JOINING`, `REMOVED` | It is [drained](operations.md#take-a-server-out-for-maintenance), joins, or was removed. |
| `HALTED` | It stopped applying changes ([repair it](recovery.md)). |

Every signed-in user is told this, and nobody before the sign-in: the servers' names and client addresses, which one takes writes, what each serves, the age of its data and the reason. No address the servers use among themselves, no license, token or certificate leaves the server this way.

## When the answer to a commit is lost

A client that loses the answer to a `COMMIT` asks the leader itself what became of the transaction ([a lost COMMIT](../Clients/server-groups.md#a-lost-commit)). You can ask too, on the leader, in the transaction's database, with the id the client's error names:

```sql
SHOW CLUSTER TRANSACTION '64a2af2b-7be6-469e-80ad-e2501fa5fff2' WAIT '5s'
```

Returns, among other columns:

| TransactionId | Database | Outcome | Position | DecidedAt | Reason |
|---|---|---|---|---|---|
| `64a2af2b-7be6-469e-80ad-e2501fa5fff2` | `shop` | `committed` | 790 | `2026-12-31 14:18:16 +00:00` | NULL |

| `Outcome` | What it means |
|---|---|
| `committed` | It took effect. `Position` is the place in the log from which a server shows it. |
| `aborted` | It did not, and `Reason` says why, such as `REPLICATION_TIMEOUT`. |
| `in-progress` | The leader is still deciding it. `WAIT` waits up to `'60s'` for the end. |
| `not-found` | It will never commit. The question itself settles that: from then on every server refuses its commit with `TRANSACTION_SETTLED`. |
| `unknown` | The id belongs to a statement that does not commit under it, such as `RESTORE DATABASE`. Look at what the statement was to change. |

> [!IMPORTANT]
> `not-found` is final only for a transaction that began less than `HorizonAgeMilliseconds` ago, another column of the answer. For an older one the outcome may have been forgotten, so look for the change in the database before you run the work again. NULL there means that no outcome was forgotten, and `not-found` is final for all.

The statement needs write permission on the database. Asking again is always safe.

### Details

**How long outcomes are kept.** Each server keeps an outcome for `cluster.replication.outcome-retention` (1 h), and at most `cluster.replication.outcome-cap` of them (1,000,000). Both are read at a server's start, so give every server the same values.

- `HorizonAt` is when the newest forgotten outcome was decided, or when a cluster was formed over databases that existed before. `HorizonAgeMilliseconds` is how long ago that was, less a minute for clocks that differ. Both are NULL when nothing was forgotten.
- An outcome younger than the commit timeout plus one minute (67 s by default) is never dropped. Above the cap the server keeps it all the same, logs `REPLICATION_OUTCOMES_OVER_CAP` (1937) at most once a minute, and counts it in `mnemic.replication.outcomes.over_cap`.
- Raise `cluster.replication.commit-timeout` in steps of at most a minute, a minute apart. A larger step may let a transaction commit after it was reported as `not-found`.

**When the question is refused.** Ask the leader again after any of these:

| Code | Why |
|---|---|
| `LEADERSHIP_CHANGED`, `NO_LEADER` | This server does not lead, or was elected a moment ago. |
| `REPLICATION_TIMEOUT` | The leader could not confirm in time that it leads. |
| `CLUSTER_CHANGE_PENDING` | The answer was not settled in time, and may still be settled as not committed. |
| `REPLICATION_BUSY` | The leader settles at most 64 transactions at once for one user, and 1,024 in all. |

**What the clients' own question answers.** `SHOW TRANSACTION OUTCOME` ([its page](../MqlReference/transactions.md#ask-what-became-of-a-transaction)) says `unknown` with one of these reasons:

| Reason | What it means |
|---|---|
| `RECORD_EXPIRED` | The transaction began longer ago than outcomes are kept, or before the cluster was formed or in its first minute. |
| `AGE_MISSING` | Nothing is recorded, and the question does not say how long ago the transaction began. |
| `OTHER_DATABASE` | The transaction was in another database than the one asked in. |
| `OUTCOME_UNKNOWN` | The id belongs to a statement that does not commit under it, such as `CREATE USER` or `ALTER CLUSTER`, or to one that acts on one server, such as `BACKUP TO`. |

**Statements of one server.** `BACKUP TO`, `CANCEL QUERY` and `ALTER ENGINE RESUME` also run on a server that knows no leader, after up to two seconds in which it looks for one. Only that server then remembers the id, until it restarts, and another may say `not-committed` though the statement ran. Running it again does no harm. For an `ALTER CLUSTER` statement that acts on one server, look at that server first with [`SHOW CLUSTER STATUS`](views.md). The same holds during an upgrade while the leader is still of the earlier release.

**The position of a server.** `SHOW CLUSTER POSITION` answers how far this server shows the session's database, and needs read permission on it:

```sql
SHOW CLUSTER POSITION
```

Returns:

| Position | IsLeader | NodeId | ClusterId |
|---|---|---|---|
| 75 | false | `mnemic-2` | `prod` |

On the leader the position covers every commit it has answered. `IsLeader` is true only on a leader that accepts writes. Clients get the same two values with every answer, as `cluster.position` and `cluster.leader`, and use them to read their own writes on a follower.

## See also

- [Several servers](../Clients/server-groups.md) — what every client does with a cluster, option by option.
- [Read on the followers](follower-reads.md) — take reads off the leader.
- [Cluster settings](settings.md) — every setting, with its default and range.
- [Cluster errors](errors.md) — what each code means and what to do.
- [Server groups](../Protocol/server-groups.md) — the report as it travels to a client.
