# Build an index in a cluster

Available in: **Mnemic Enterprise**, license capability `cluster`.

Build an index on every server of a cluster while your applications go on, and follow or end a build that takes long.

## Build an index

On a collection of more than 10,000 rows, build the index online and outside a migration:

```sql
CREATE INDEX ON [Shop].[Orders] ([CustomerId]) WITH (ONLINE = ON)
```

It prints:

```text
Index created on '[Shop].[Orders]' (CustomerId).
```

Every server builds the index itself, beside its other work. The leader goes on taking writes, and the followers go on applying them. When the servers that count have built it, the index takes effect on all of them together and the statement returns. By default those are [all voters that hold data](#choose-whom-a-build-waits-for).

`ALTER INDEX … ADD INCLUDE` and `DROP INCLUDE` with `ONLINE = ON` work the same way. On a busy collection they can take up to a minute longer.

### When a migration is refused

A migration commits all its changes at once, so an index inside it would hold up every server until it is built. On a collection of more than 10,000 rows the cluster therefore refuses it with [`ONLINE_INDEX_BUILD_REQUIRED`](errors.md#online_index_build_required). This migration fails at its `CREATE INDEX`, and nothing of it is left:

```sql
BEGIN MIGRATION 7;
ALTER COLLECTION [Shop].[Orders] ADD FIELD [Priority] INT DEFAULT 0;
CREATE INDEX ON [Shop].[Orders] ([CustomerId]);
COMMIT MIGRATION;
```

Take the index out and build it first:

```sql
CREATE INDEX ON [Shop].[Orders] ([CustomerId]) WITH (ONLINE = ON)
```

```sql
BEGIN MIGRATION 7;
ALTER COLLECTION [Shop].[Orders] ADD FIELD [Priority] INT DEFAULT 0;
COMMIT MIGRATION;
```

For an index on a field that the migration adds, run the migration first and the online statement after it.

What changes for your deployment:

- **There are two steps now.** Between them the database has one and not the other. Order them so that whatever runs meanwhile works with either.
- **The schema level says nothing of the index.** Let the deployment run the online statement itself, each time.
- **You can repeat the statement.** While the build goes on, the same statement joins it. When the index is there, it fails with `DUPLICATE_NAME`, which a deployment can take for done.
- **Test with a collection of the real size.** A small test database takes the first form without complaint.

### Details

- A migration may still build indexes on collections it creates and on collections of up to 10,000 rows. Several in one migration add up.
- The limit counts rows, not the elements of an array. An index on an array field has an entry for each distinct element, so 10,000 rows with 200 elements each can hold up every server for half a minute. Build such an index online too, unless the arrays are short.
- While a build is under way, another change of the collection's definition, or its drop, is refused with [`INDEX_BUILD_IN_PROGRESS`](../MqlReference/errors.md#index_build_in_progress).
- An index of a plugin's own kind is built the same way, and every server needs the plugin. Its build refuses only a drop or a replacement of the collection.
- A schema change that rewrites a collection's rows is not built this way. It holds up each server's changes while it runs there.
- During an upgrade of the cluster an online build can be refused with [`CLUSTER_VERSION_NOT_ACTIVE`](errors.md#cluster_version_not_active). [Finalize the upgrade](upgrades.md) first.

## Build a vector index

`CREATE VECTOR INDEX` is always built this way, whatever the size of the collection. Until the index is in effect, `NEAREST APPROXIMATE` reads every row: slower, and never wrong.

A server that is down does not hold up a vector index. The leader waits five seconds for it, or up to about fifteen when the server went silent without closing its connection. The index then takes effect without it, and the server builds its own when it is back. Until then, searches on that server read every row, and so do all searches if it becomes the leader.

`LIST VECTOR INDEXES … WITH (IN_SERVICE = ON)` shows in `InService` whether the server you are connected to uses its index. After a crash that can read `FALSE` for a while.

## Follow a build

```sql
SHOW CLUSTER INDEX BUILDS
```

On the leader it answers a row for each build on each server. A build on a collection of 312,000 rows, a moment after it began (some columns left out):

| Collection | NodeId | Counted | Phase | RowsScanned | Quorum |
|---|---|---|---|---|---|
| `[Shop].[Clicks]` | `node-1` | true | `not-reported` | NULL | `voters` |
| `[Shop].[Clicks]` | `node-2` | true | `building` | 4666 | `voters` |
| `[Shop].[Clicks]` | `node-3` | true | `not-reported` | NULL | `voters` |

The build waits for the servers whose `Counted` is true and whose `Phase` is neither `ready` nor `builds-again`. [The view's columns](views.md#show-cluster-index-builds) lists every phase.

These also tell of builds. The health reasons show at `/health/replication` on the server, not in `SHOW CLUSTER HEALTH` ([health reasons](health.md)):

| Where | What it says |
|---|---|
| [Event 1960](replication-events.md#event-1960), on each server | The build began there, with its id. |
| [Event 1964](replication-events.md#event-1964), on each server | The index took effect there. |
| [Event 1963](replication-events.md#event-1963), on each server | The build was dropped. On the leader it says why. |
| [Event 1962](replication-events.md#event-1962) | One attempt failed on this server. |
| [Event 1965](replication-events.md#event-1965), and the health reason `INDEX_BUILD_HOLDING_APPLY` | The index took effect before this server had built it, so its database waits until it has. This ends by itself. |
| [Event 1961](replication-events.md#event-1961), and the health reason `INDEX_BUILD_STALLED` | A server that the build waits for makes no progress. |
| [Event 1967](replication-events.md#event-1967), on the leader | Every server has built the index, but the database has taken no commit for 10 minutes. |
| [Event 1968](replication-events.md#event-1968), and the health reason `INDEX_BUILD_STALLED` | Something has kept the build from its next step for 10 minutes. |
| The health reason `INDEX_BUILD_FAILING` | Three attempts in a row failed on this server, or its record of the build is defective. |
| `[Mnemic].[IndexBuildStates]`, in the database | The builds on the server you are connected to. |

## End a build

A build belongs to the database, not to the statement that began it. When the statement is cancelled, its session ends or another server takes over, the build goes on. Run the same statement again to wait for it.

To end a build, take its `BuildId` from the view and run, on the leader:

```sql
CANCEL INDEX BUILD '46f479af-ae3c-420b-9c18-49a81be4497f'
```

Every server drops the build, and every statement that waits for it fails.

## When a build waits for long

A build waits as long as it takes. After 10 minutes without progress on a server it waits for, the leader logs event 1961 and reports `INDEX_BUILD_STALLED`. Look at `SHOW CLUSTER INDEX BUILDS` on the leader, and choose:

1. **A server is down or keeps restarting.** Bring it back. It builds the index, and the build goes on.
2. **The server will stay away.** [Demote or remove it](members.md). The build stops waiting for it.
3. **You cannot wait.** [Let a majority decide](#choose-whom-a-build-waits-for), or [end the build](#end-a-build).

If `RefusedSince` holds a time, the build is held up by something else, which `LastFailureCode` names:

| `LastFailureCode` | What holds it up | What to do |
|---|---|---|
| `LOCK_TIMEOUT` | An open transaction that wrote to the collection. | Find it in `[Mnemic].[Transactions]` on that server. End it, or wait for it. |
| `REPLICATION_TIMEOUT`, `REPLICATION_UNAVAILABLE`, `NO_LEADER` or `LEADERSHIP_CHANGED` | The cluster did not take the commit that puts the index into effect, or the leader had too much to send at that moment. The build tries again by itself. | If it lasts, look at [the leader's health](health.md) and for [event 1914](replication-events.md#event-1914). |

The build keeps what it has done and tries again by itself.

## When a server cannot build the index

A failed attempt is repeated after a pause. When three in a row fail on a server the build waits for, as on a full disk, every server drops the build. The statement fails with [`INDEX_BUILD_FAILED_ON_MEMBER`](errors.md#index_build_failed_on_member), which names the server and the cause. Mend that server and run the statement again. A cause that passes by itself, such as `LOCK_TIMEOUT`, is repeated for as long as it takes.

`ADD INCLUDE` and `DROP INCLUDE` can fail in one more way. A server keeps track of at most 262,144 rows that change during such a build. When more change, the build is dropped with the same code, and event 1963 says `outrun`. Run the statement again when every voter is up and the collection is quieter. `CREATE INDEX` has no such limit.

## Choose whom a build waits for

`cluster.replication.index-build-quorum` is one setting for the whole cluster, and builds under way follow a change at once:

```sql
ALTER CLUSTER SET 'cluster.replication.index-build-quorum' = 'majority'
```

| Value | The index takes effect when | What it means |
|---|---|---|
| `voters`, the default | Every voter that holds data has built it. | Whichever server leads next has the index. A voter that is down holds up every build but that of a vector index. |
| `majority` | A majority of those voters has built it. | One voter that is down holds nothing up. A voter without the index stops applying that database until it has built it. If it becomes the leader, the database takes no writes until then. |

Keep `voters` unless a build must not wait for a server that is down. Witnesses and learners never count. A learner that has not built the index stops applying the database until it has, so its reads grow old meanwhile.

### Restarts during a build

An attempt that was not finished when its server stopped starts again from the beginning. In a restart of one server after another, wait until the builds on each restarted server are `ready` before you restart the next.

### Details

**A defective record.** A server keeps a record of each build and continues it after a restart. If it cannot, it reports `INDEX_BUILD_FAILING` and logs [event 1966](replication-events.md#event-1966), and `Phase` says `defective`. A damaged file causes this, or a server that started without the plugin of the index's kind.

- **On a follower**, do nothing. The leader drops the build or puts the index into effect without that server, and either clears the record. Run the statement again if the build was dropped.
- **On the leader**, end the build with `CANCEL INDEX BUILD` and run the statement again, or [move leadership](members.md) to a server that can go on with it.

## See also

- [Indexes](../MqlReference/indexes.md) — which indexes there are, and every clause of the statements
- [Cluster views](views.md#show-cluster-index-builds) — every column of `SHOW CLUSTER INDEX BUILDS`
- [Migrations](../MqlReference/migrations.md) — schema changes in a transaction of their own
