# How writes are replicated

Available in: **Mnemic Enterprise**, license capability `cluster`.

See when a write is safe, what a write waits for, and what you risk with an asynchronous collection.

## When a write is safe

An application commits on the leader. The leader sends the change to the other servers and answers once a majority of the servers that vote has it on disk. From then on the write survives the loss of any one server of three, or of any two of five.

That is a **synchronous** commit, and it is the default for every collection. An answer means one of three things:

| The application gets | The write |
|---|---|
| Success | is on a majority, and every later leader has it. |
| An error such as [`REPLICATION_TIMEOUT`](errors.md#replication_timeout) | did not happen, on any server. Run the transaction again. |
| No answer, or `COMMIT_OUTCOME_UNKNOWN` | may have happened. [Ask the cluster what became of it](connect.md#when-the-answer-to-a-commit-is-lost), as the clients do by themselves. |

An **asynchronous** commit can be answered sooner, before another server has it. If the leader fails at that moment, the write is lost although the application was told that it succeeded. You choose this for a collection, never by accident ([below](#asynchronous-collections)).

## What a write waits for

In the everyday case a commit waits for one thing: the faster half of the other servers that vote. In a cluster of three that is one follower, so a slow or stopped second follower holds nothing up.

A commit never waits without end. These settings bound it:

| Setting | Default | What it bounds |
|---|---|---|
| `cluster.replication.commit-timeout` | 7 s | How long the leader tries to get a transaction to a majority. After that the transaction is refused with [`REPLICATION_TIMEOUT`](errors.md#replication_timeout) and never commits. |
| `cluster.replication.max-queued-bytes` | 64 MiB | The changes that wait on the leader to be sent. A commit beyond it is refused at once with [`REPLICATION_BUSY`](errors.md#replication_busy). |
| `cluster.replication.max-change-set-bytes-in-flight` | 256 MiB | The changes of all commits under way at once. A commit beyond it is refused in the same way, but one alone is taken whatever its size. |

The commit timeout has one value for the whole cluster, and you change it while the cluster runs ([settings](settings.md#change-a-setting-of-the-whole-cluster)):

```sql
ALTER CLUSTER SET 'cluster.replication.commit-timeout' = '5s'
```

A transaction that is already being replicated keeps the timeout it began with. How long the timeout may be is under [the longest commit timeout](#the-longest-commit-timeout).

### When a write is refused

A refusal is definite: the transaction did not commit. Every client's transaction function runs it again by itself where that can help.

| Code | What happened | What to do |
|---|---|---|
| [`NO_LEADER`](errors.md#no_leader) | No server leads, as during an election or without a majority. | Try again. If it lasts, bring servers back. |
| [`LEADERSHIP_CHANGED`](errors.md#leadership_changed) | Another server leads, or leadership moved before the commit was decided. | Run the transaction again on the leader. |
| [`REPLICATION_TIMEOUT`](errors.md#replication_timeout) | No majority had the write within the commit timeout. | Try again, and look at the network and the disks if it repeats. |
| [`REPLICATION_UNAVAILABLE`](errors.md#replication_unavailable) | The leader cannot take commits of this database now. | Try again shortly. |
| [`REPLICATION_BUSY`](errors.md#replication_busy) | Too much waits on the leader already. | Wait a little longer before each attempt. |

### When leadership moves

Before a leader hands over on purpose, it refuses new commits with `LEADERSHIP_CHANGED` and lets those under way finish, for up to four times `cluster.timing.election-timeout`. The next leader first receives everything the old one has. So a change made on purpose loses nothing, and the clients send the refused writes to the next leader.

A leader whose server stops first hands leadership to the follower that holds the most, unless `cluster.transfer-on-stop` is off. It then has 10 seconds to finish its commits. What is undecided after that is refused or ends with `COMMIT_OUTCOME_UNKNOWN`.

## Asynchronous collections

Make a collection asynchronous when a write must be fast and losing the last few in a failover does no harm, as for page views or measurements.

Two things are needed. The collection must be asynchronous, and the leader must hold a **lease**: the certainty that no other server can lead at this moment. The switch `cluster.timing.lease` is off by default. While it is off, the writes of an asynchronous collection wait for a majority as all others do.

1. Turn on the lease, as the root user. Read [when to leave the lease off](#when-to-leave-the-lease-off) first.

   ```sql
   ALTER CLUSTER SET 'cluster.timing.lease' = TRUE
   ```

2. In the collection's database, make the collection asynchronous, as the root user:

   ```sql
   ALTER CLUSTER SET REPLICATION MODE ASYNC FOR COLLECTION [Shop].[Reviews]
   ```

It returns:

| Database | Collection | Mode | Outcome | Index |
|---|---|---|---|---|
| `shop` | `[Shop].[Reviews]` | `async` | `set` | 94 |

To make the collection synchronous again, or to let it follow the cluster's own setting:

```sql
ALTER CLUSTER SET REPLICATION MODE SYNC FOR COLLECTION [Shop].[Reviews]
```

```sql
ALTER CLUSTER RESET REPLICATION MODE FOR COLLECTION [Shop].[Reviews]
```

A server operator may make a collection synchronous. The other two forms need the root user. [Cluster statements](statements.md#replication-mode-of-a-collection) has the exact rules.

### What a failover can lose

> [!WARNING]
> An asynchronous write that no other server had when the leader failed is lost, although the application was told that it succeeded.

- **How much, when the leader's machine fails.** The writes of the last moments before. The leader sends them on right away, so on a healthy network that is a matter of milliseconds. If the network or the followers' disks are slower than the writes, it is more, up to about 64 MiB of changes.
- **How much, when the network cuts the leader off.** Also what it accepts until its lease ends, which takes at most one `cluster.timing.election-timeout` (300 ms by default). If the leader's disk stalls at that moment, the answer to such a write can arrive later.
- **Where they are.** Only on the old leader's disk. If that is lost too, so are they. When that server comes back, it does not serve them: it stops applying changes, reports `CLUSTER_DIVERGENCE_DETECTED` ([event 1731](events.md#event-1731)) and keeps the writes in a file. [Recover them there](lost-writes.md).
- **What it does to the old leader.** One lost write is enough to stop it. By default it takes a fresh copy from the leader by itself after 30 seconds ([a server that halted](recovery.md#a-server-halted)). Until it has caught up, the cluster has one server fewer.
- **What a read sees.** A read that begins after such a write was answered waits until a majority has the write. So no read returns a value that a failover can still lose.

### Which commits are asynchronous

| The commit | Is |
|---|---|
| Touches only asynchronous collections | Asynchronous |
| Touches one synchronous collection or more | Synchronous |
| Changes a collection's structure, as creating a collection or an index does | Synchronous |
| Changes users, roles or databases | Synchronous |
| Changes no collection | As `cluster.replication.mode` says |

A collection without a mode of its own follows `cluster.replication.mode`, which is `sync` by default. A collection that is dropped and created again starts without one.

### Make one session wait

A session can make all its own commits synchronous, whatever its collections say. It cannot do the opposite.

```sql
SET cluster.replication_mode = 'sync'
```

- Set it to `'default'` to follow the collections again. `'async'` is refused with `INVALID_VALUE`.
- In a connection URL it is `set.cluster.replication_mode=sync`.
- What counts is the value when the transaction commits, not when it began.
- A server notes at most 65,536 such statements at once. One beyond that is refused with [`REPLICATION_BUSY`](errors.md#replication_busy).

### When to leave the lease off

The lease counts time, so it needs clocks that run at the same rate and count every pause. Leave it off where a virtual machine can be paused or moved while it runs. A leader that was paused without knowing it can answer a read with old data, and confirm asynchronous writes that the cluster never gets. [The leader's lease](settings.md#the-leaders-lease) has the rules and what to watch.

### Details

- **When an asynchronous write waits anyway.** The leader holds no lease, and the write waits for a majority, in these cases:
  - the switch is off;
  - the leader runs on Windows, whose clock does not count the time a machine was suspended;
  - a new leader is still measuring the clocks of the voters, which takes about 38 seconds after an election;
  - leadership is being handed over, and for the rest of that leader's term;
  - a change of the cluster's timing is on its way to the voters;
  - the leader is cut off from the others, and its lease has ended.
- **A lease that ends while a write is being stored.** The write then waits for a majority. If it gets none in time, it ends with `COMMIT_OUTCOME_UNKNOWN`.
- **A read on a follower.** If the leader fails while such a read waits, the follower asks the next leader which position to read at.
- **How often it helped.** The metric `mnemic_replication_async_acks_total` counts asynchronous commits by `path`: `lease` for those answered early, `commit` and `sync` for those that waited for a majority.

## What is replicated

| Replicated to every server | Stays on each server |
|---|---|
| Every user database, with its collections, indexes and enums | The audit log |
| Users, roles, role members and grants | Each user's last sign-in |
| Creating and dropping a database | The settings in the server's own file and environment |

Run `CREATE USER`, `GRANT` and the like on any server that holds data, and the user can sign in on every one of them. A witness keeps users of its own.

A plugin of yours may keep state for one server alone. A server names it as it starts, in [event 1923](replication-events.md#event-1923) (`REPLICATION_PLUGIN_STATE_NOT_REPLICATED`), and [`SHOW CLUSTER STATUS`](views.md#show-cluster-status) lists it in `PluginStateNotReplicated`. Event 1923 is a warning where the plugin does not say whether its state should be replicated.

### The root password

The cluster has one root user. It is the one of the server that formed the cluster, with its password. A server that joins takes it over, ignores the `MNEMIC_ROOT_PASSWORD` it was given, and logs that in [event 1927](replication-events.md#event-1927).

Once it is a member, do not change that variable. A member that restarts with another value sets it as the root password of the whole cluster.

Change the password with `ALTER USER [sa]`, which applies on every server. If it is lost, [reset it](break-glass.md).

### Create and drop a database

`CREATE DATABASE` and `DROP DATABASE` succeed once a majority has them. Every server then creates or drops the database itself.

- From the moment the leader takes a drop, it refuses further commits of that database with `REPLICATION_UNAVAILABLE`.
- A `CREATE DATABASE` that would adopt files already on the leader's disk is refused with [`CLUSTER_OPERATION_NOT_REPLICATED`](errors.md#cluster_operation_not_replicated), since the other servers would create it empty. To bring in a database, [restore a backup](backups.md) or [start the cluster from the server that has it](setup.md#start-from-a-server-that-has-databases).

## Transactions

`BEGIN` and `BEGIN MIGRATION` run on the leader. Before the transaction starts, the leader checks with a majority that it still leads. So a transaction sees every write that was answered before its `BEGIN`, and a leader that is cut off from the others starts none: it answers [`NO_LEADER`](errors.md#no_leader).

A transaction ends with the leadership it began under. After a change, every later statement of it is refused with [`LEADERSHIP_CHANGED`](errors.md#leadership_changed), also when the same server leads again. Only `ROLLBACK` and `ABORT MIGRATION` still work. Run the transaction again from its `BEGIN`, as the clients' transaction functions do.

- With `cluster.min_position` set, a `BEGIN` also waits until the database shows that position. A position that does not exist yet is refused with [`CLUSTER_POSITION_AHEAD`](errors.md#cluster_position_ahead).
- A server holds at most 16,384 waiting reads and `BEGIN` statements. One more is refused with [`REPLICATION_BUSY`](errors.md#replication_busy): wait, then run it again.
- [Event 1929](replication-events.md#event-1929) says how many open transactions a change of leadership ended.

## Large transactions

A transaction of any size the server takes can be replicated, up to 256 MiB of changes. It must reach a majority within the commit timeout, so the network between the servers sets the real limit:

| Network between the servers | About the largest transaction with a commit timeout of 7 s |
|---|---|
| 100 Mbit/s | 60 MB |
| 20 Mbit/s | 12 MB |

These figures are calculated, not measured. A larger transaction is refused with [`REPLICATION_TIMEOUT`](errors.md#replication_timeout) or [`REPLICATION_UNAVAILABLE`](errors.md#replication_unavailable) and rolled back on every server. Split it, or raise the commit timeout.

- Changes above about 4 MiB are sent in parts. Meanwhile only the later writes of the same database wait.
- A follower keeps the parts in files until the transaction ends, under the same protection as its other files.
- Every server needs memory for the largest transaction, beside its caches, also one that applies it later as it catches up. Plan about 4 KB for each row it changes, and ten times the row's own size. In measurements, an update of 80,000 rows of 200 bytes needed 500 MB on every server, and one of 40,000 rows of 1,000 bytes 560 MB. A server that catches up applies many such transactions one after another, and needs more memory than one that applies them as they come. Split larger changes into transactions of some 10,000 rows, or give the servers more memory.
- A server takes no snapshot while such a transaction is open. Under a steady stream of them, the leader holds new ones back until it has taken its snapshot, for at most the commit timeout, and logs [event 1938](replication-events.md#event-1938).

## How the followers keep up

Every server applies each database's changes in order and on its own. A database that is slow on one server, as while it builds an index, holds up only itself there.

[`SHOW CLUSTER DATABASES`](views.md#show-cluster-databases) shows how far each database is on a server. Three things can happen there without your doing:

- **A change cannot be applied for a moment**, as when a session holds the rows. The server tries again until it works, first after 50 ms and then up to every 5 s. It logs [event 1907](replication-events.md#event-1907) as a warning after 10 s and as an error after 60 s.
- **A database falls far behind.** The server holds at most `cluster.replication.max-held-bytes` (256 MiB) of waiting changes in memory. Past that it reads them back from its disk later (events 1970 and 1971), and the other databases go on.
- **A database is reopened to recover it.** Its changes wait meanwhile, and nothing is lost.

If a server stops applying altogether, [repair it](recovery.md).

## The longest commit timeout

The commit timeout must fit into the time that each server gives a commit, `MNEMIC_COMMIT_PARTICIPANT_DEADLINE`. With the default of 15 s, that is a commit timeout of up to 7.5 s. [A longer commit timeout](settings.md#a-longer-commit-timeout-or-election-timeout) says how to raise it.

### Details

- The leader refuses a longer commit timeout or election timeout that a voter or learner could not hold, and names that server. It never refuses a shorter one.
- A learner is promoted, and a voter allowed to lead, only when its deadline holds the commit timeout.
- Once the last step of a commit has begun, it ends as the cluster decides, never by the timeout. If the leader loses its majority for too long then, the commit ends with `COMMIT_OUTCOME_UNKNOWN` ([event 1902](replication-events.md#event-1902)).

## See also

- [Connect an application to a cluster](connect.md) — what a client does after a lost answer
- [Read on the followers](follower-reads.md) — how current a read is, and the codes a read fails with
- [Recover writes a failover lost](lost-writes.md) — list and export the writes that a failover or a forced start lost
- [Cluster settings](settings.md) — every setting this page names, with its range
- [Transactions](../MqlReference/transactions.md) — what a transaction does on every server
