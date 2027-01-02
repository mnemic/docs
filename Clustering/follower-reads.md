# Read on the followers

Available in: **Mnemic Enterprise**, license capabilities `cluster` and `follower-reads`.

Take reads off the leader by letting the followers answer them, with current data or with data up to an age you choose.

## At a glance

| What | Default | Where |
|---|---|---|
| Follower reads | Off | [Turn them on](#turn-follower-reads-on) with `cluster.follower-reads.enabled` |
| Age of a read that names none | 5 s | `cluster.follower-reads.default-max-staleness` |
| Which server an application's reads go to | The leader | [`reads` in the connection URL](#read-from-an-application) |
| How old a read's data may be | Current | `staleness` in the URL, or [`MAX_STALENESS`](#set-the-age-in-a-statement) in the statement |

## Turn follower reads on

Run this as `sa`, on the leader. It holds for the whole cluster, and needs no restart:

```sql
ALTER CLUSTER SET 'cluster.follower-reads.enabled' = TRUE
```

Every server that holds databases must have started with a license that grants `follower-reads`. The leader refuses the change with `CLUSTER_SETTING_UNLICENSED` otherwise. A new license counts here once it is installed and the server has started again with it ([licensing](../licensing.md)).

## Read from an application

Let the pool send its reads to the followers, and say how old their data may be:

```text
tcps://app:secret@mnemic-1.example.com,mnemic-2.example.com/shop?reads=prefer-read-only&staleness=5s
```

- **Without `staleness`, the data is current.** The follower asks the leader how far the cluster has come, and waits until it shows that much. That costs a round trip to the leader, and the leader is spared the read itself.
- **With `staleness`, the follower answers at once** when its data is young enough.
- **Your own writes are there in both cases.** The pool remembers its last write, and the follower waits until it has it.

Transactions and writes go to the leader whatever `reads` says. [Where reads go](../Clients/server-groups.md#choose-where-reads-go) lists the values of `reads` and how to set them for one call.

While follower reads are off or not licensed, the leader serves such a read as a current one. An application need not know the license.

## Set the age in a statement

A statement can name its own limits, on a session that [stays on a follower](connect.md#stay-on-one-server):

```sql
FROM [Shop].[Products]
ORDER BY [Price]
LIMIT 2
SELECT [Sku], [Price]
OPTION(MAX_STALENESS '5s')
```

Returns:

| Sku | Price |
|---|---|
| `HOM-3002` | 290 |
| `CMP-1102` | 690 |

| Option | Meaning |
|---|---|
| `MAX_STALENESS '<duration>'` | The data may be this old, from `'1ms'` to `'1h'`. |
| `MAX_STALENESS DEFAULT` | The data may be as old as `cluster.follower-reads.default-max-staleness`. |
| `MIN_POSITION <position>` | Wait until the server shows this [position](connect.md#when-the-answer-to-a-commit-is-lost) too, such as that of a write made elsewhere. It needs no license for `follower-reads`. |

Both go together as `OPTION(MAX_STALENESS '5s', MIN_POSITION 75)`. Every server refuses `MAX_STALENESS` while follower reads are off, and the leader does too.

Neither may stand on a statement inside a transaction, which reads as of its `BEGIN TRANSACTION`. That fails with `CLUSTER_READ_OPTION_IN_TRANSACTION`.

## Set the age for a session

These session parameters hold for every read of the session. Give them as you connect, as `set.<name>=<value>` in the URL, or later with `SET`:

```sql
SET cluster.follower_reads = 'on';
SET cluster.max_staleness = '10s';
```

| Parameter | Values | Default |
|---|---|---|
| `cluster.follower_reads` | `on`: the session's reads take its age limit. `off`: they are current. | `off` |
| `cluster.max_staleness` | `default`, or a duration from `1ms` to `1h` | `default`, the cluster's 5 s |
| `cluster.min_position` | `none`, or a position each read waits for | `none` |

A statement's own option wins over them. A session that turns follower reads on as it connects stays on the server it reached, if that server serves them.

## Details

**When a read is current.** A plain read on the leader or on any follower sees every write the cluster acknowledged before the read began, whether or not follower reads are on. The leader first confirms with a majority that it still leads, and reads that arrive together share that round. With the lease on (`cluster.timing.lease`), the leader needs no such round ([the lease](settings.md#the-leaders-lease)).

**When a server is too far behind.** A follower may answer by age when its last word from the leader is no older than the limit, and it shows what the leader had then. Otherwise it asks the leader as for a current read, for up to four election timeouts (1.2 s with the default timing), and then fails with `STALE_READ`.

**What a read waits for.** A read waits for its own database only, so an index build in one does not delay another. A read of the server's own `[Mnemic]` views alone, without a filter or a join, shows that server's state and does not ask the leader. So does a read of the server's own database. A [subscription](../MqlReference/subscriptions.md) on a follower starts once the follower is current, and then delivers the changes as it applies them.

**A database that is not ready.** Right after a start, an election or a fault, a server may lack the latest changes of a database for a moment. A read then waits up to 2 s, or up to four election timeouts on a leader, and never longer than its own limits. After 2 s without the database, the server tells its clients that it serves no reads, and they go to another.

**Turning it off.** `SET cluster.follower_reads = 'on'` and `SET cluster.max_staleness` then fail with `INVALID_VALUE`. A session that turned them on before goes on, and its reads are current. On a server whose license did not grant `follower-reads` when it started, the two parameters do not exist, and setting them fails with `UNKNOWN_OBJECT`.

**What clients ask for.** The limits a client sends by itself, from `staleness` and from its own writes, count beside the statement's, and the stricter holds.

### Errors

A refused read never returns data it must not see. The clients try the ones of class `Transient` again, on another server where one fits.

| Code | Class | When, and what to do |
|---|---|---|
| `STALE_READ` | Transient | The follower is further behind than the read allows, and could not reach the leader. Read elsewhere, or allow older data. |
| `NO_LEADER` | Transient | No leader confirmed the read in time, as on a server cut off from the others. |
| `CLUSTER_POSITION_AHEAD` | Transient | The server has not heard of the position in time. Read again later, or on another server. |
| `REPLICATION_UNAVAILABLE` | Transient | The database is not ready on this server, or the server receives a snapshot, stalls or stops. It also ends a read that waited while the server applied a change of the schema or a migration began. |
| `STATEMENT_DRAINED` | Transient | The same, for a read that was already running. A client that does not ask for this code gets `CANCELLED`. |
| `REPLICATION_BUSY` | ResourcePressure | 16,384 reads and transactions already wait on this server. Try again after a pause. |
| `CLUSTER_NOT_DATA_NODE` | User | The server is a witness and holds no data. |
| `CLUSTER_FOLLOWER_READS_OFF` | User | `MAX_STALENESS` while follower reads are off. |
| `CLUSTER_FOLLOWER_READS_UNLICENSED` | User | `MAX_STALENESS` on a server whose license did not grant `follower-reads` when it started. |
| `CLUSTER_READ_OPTION_IN_TRANSACTION` | User | An option on a statement inside a transaction or a migration. Give it before the transaction begins. |
| `INVALID_STATEMENT` | User | An option on a statement that does not read. |

A server logs its transient refusals as `REPLICATION_READS_REFUSED` (1935), at most once a minute for each database. If you see it often, look at how far the server is behind with [`SHOW CLUSTER STATUS`](views.md).

## See also

- [Connect an application to a cluster](connect.md) — addresses, and a session that stays on one server.
- [Where reads go](../Clients/server-groups.md#choose-where-reads-go) — the clients' options.
- [How writes are replicated](replication.md) — when a write is safe, and what a transaction waits for.
- [Cluster settings](settings.md) — every setting, with its default and range.
