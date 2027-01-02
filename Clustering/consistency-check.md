# Check that every server holds the same data

Available in: **Mnemic Enterprise**, license capability `cluster`.

Let the cluster compare the copies of your databases every day, and repair a server whose copy differs from the others.

Every voter and learner applies the same changes, so all of them should hold the same data. A failing disk or bad memory can still make one copy wrong. The consistency check finds that: it reads each database on every server as it stood at the same moment, and compares what they read.

You do not have to turn it on. The cluster compares each database once a day, one after another, while reads and writes go on. A server reads at most 32 MiB a second for it, and pauses while it is busy.

## Before you start

- To ask for a check you must be a server operator ([who may run cluster statements](permissions.md)). To clear an alarm you must be `sa`.
- Run them in [the shell](../shell.md) on any server. The leader answers them, whichever server you connect to. Where a step says "on that server", open a session that stays there ([connect to one server](recovery.md#connect-to-one-server)).

## See the last result

```sql
SHOW CLUSTER DATABASES
```

`CheckState` says how the last check of each database ended:

| `CheckState` | Meaning | What to do |
|---|---|---|
| `passed` | Every copy is the same. | Nothing. |
| `running`, `never` | The check is under way, or has not come to this database yet. | Nothing. |
| `incomplete` | No copy was found wrong, but not every copy was compared in full. | Look at `CheckMissed` ([a server could not be compared](#a-server-could-not-be-compared)). |
| `mismatch` | One server's copy was wrong, and that server stopped serving. | See [one server is wrong](#one-server-is-wrong). |
| `inconsistent` | The copies differ, and the cluster cannot tell which one is right. | Act now: [no majority agrees](#no-majority-agrees). |

Alert on two things:

- Events `REPLICATION_CONSISTENCY_MISMATCH` ([1982](replication-events.md#event-1982)) and `REPLICATION_CONSISTENCY_UNRESOLVED` ([1983](replication-events.md#event-1983)), both at Critical.
- The metric `mnemic_replication_consistency_last_passed_age_seconds` above twice the interval, which is 48 hours by default. It is the age in seconds of the oldest last pass of any database. Then some database is never compared to its end.

## Ask for a check now

```sql
ALTER CLUSTER CHECK CONSISTENCY FOR DATABASE 'shop'
```

It answers at once, and the check itself takes its time:

```text
 Database | Outcome   | RequestedAt
----------+-----------+----------------------------
 shop     | requested | 2026-12-31 14:12:38 +00:00
```

`Outcome` is `already-requested` while an earlier request waits. Without `FOR DATABASE`, the statement asks for every database, including the server's own. A request outlasts a change of leader, and works also where the daily check is turned off.

## One server is wrong

When a majority of the servers holds the same data and one server holds something else, that server's copy is wrong. The cluster looks twice before it decides. Then it acts by itself:

1. Every server logs event [1982](replication-events.md#event-1982) at Critical. It names the server that is wrong, and where its copy first differs.
2. The server stops with the halt code `CONSISTENCY_MISMATCH` and serves nothing more. If it led, another server takes over.
3. After 30 seconds it reinstalls itself from the leader, keeps a copy of what it had, and catches up.

**What you do:**

1. On that server, look at its state. `HaltCode` is null again once it is repaired:

   ```sql
   SHOW CLUSTER STATUS
   ```

2. If it does not reinstall itself, as with `cluster.recovery.auto-reinstall: off`, tell it to:

   ```sql
   ALTER CLUSTER REINSTALL NODE 'mnemic-2'
   ```

3. If `ReinstallHeld` says `PRESERVE_FAILED`, a damaged file keeps the server from saving its old copy. [Reinstall it without that copy](recovery.md#reinstall-a-server), as `sa` on that server.

4. Find out why. A copy does not go wrong by itself, so check the server's disk and memory. Send Mnemic the event and the [copy the server kept](recovery.md#the-copy-a-reinstall-keeps).

Event [1982](replication-events.md#event-1982) tells the place as a range of rows, such as `from the rows of [Shop].[Orders] to index Name of [Shop].[Customers]`. The difference is somewhere between the two. `in the indexes it lists` means another set of indexes, and `in the catalog` any other definition, such as a field, a default, an enum or a setting of a collection.

### The reinstall is refused

Only a leader whose own copy agreed with the majority may hand it out, since a wrong copy could spread otherwise. A leader that was away at the check refuses. `SHOW CLUSTER EVENTS` on it then shows event [1758](events.md#event-1758) with `SourceNotAgreed: not-compared`.

The leader compares the database by itself, and the server tries again. A large database takes a while, and `FORCE` does not get past this. To go faster, or where it does not help:

- **The event says that the leader writes above the cluster's format level.** Finish the upgrade ([a server writes above its cluster](upgrades.md#a-server-writes-above-its-cluster)). The stopped server does not hold that back.
- **`CheckMissed` names the leader with `builds-differ`.** Finish the upgrade, or move leadership to a server that is not named.
- **Another server logged event [1982](replication-events.md#event-1982) with `agreed`.** Move leadership to it:

  ```sql
  ALTER CLUSTER TRANSFER LEADERSHIP TO 'mnemic-3'
  ```

- **You know that the leader's copy is right.** [Replace the stopped server's copy](#replace-a-servers-copy), which installs the leader's whatever it is.

## No majority agrees

With only two servers that hold data, or when all differ, the check shows that a copy is wrong but not which. The cluster then raises an alarm. No server is stopped:

- Every server that holds data logs event [1983](replication-events.md#event-1983) at Critical, which says who holds the same as whom, and reports `REPLICATION_INCONSISTENT`.
- The leader goes on leading, and reads and writes go on.
- No other server that holds data takes the lead, since that would change which copy your applications see.

> [!WARNING]
> Do not stop or restart the leader now. While the alarm stands, no other server takes over, and the cluster would have no leader until you act. Draining the leader or having it step down is refused with `CLUSTER_CHANGE_UNSAFE`.

The leader first waits up to five minutes for a voter that is away and could settle it. It logs event [1989](replication-events.md#event-1989) with the server it waits for. Bring that server back, and most often a majority then says which copy is wrong.

### 1. Find out which copy is right

Event [1983](replication-events.md#event-1983) names a range of collections. Read their rows on each server, in a session of that database [that stays there](recovery.md#connect-to-one-server), and compare them. Where it says `in the indexes it lists` or `in the catalog`, compare what these answer on each server:

```sql
FROM [Mnemic].[Indexes];
FROM [Mnemic].[Collections];
FROM [Mnemic].[Constraints];
FROM [Mnemic].[Enums];
FROM [Mnemic].[Types];
```

Look also at which server had trouble with its disk. If the event says `in the indexes it lists, which are all of the others' and more` of a server, that server's copy is most often the right one. The others may have lost an index to damage.

### 2. Make that copy the cluster's

Follow the one part below that fits, as `sa`. Each ends with every server holding the copy you chose.

**The leader's copy is right.**

1. On the leader, free it, so that it can lead again should it restart meanwhile:

   ```sql
   ALTER CLUSTER CLEAR CONSISTENCY ALARM ON NODE 'mnemic-1'
   ```

2. [Replace the copy](#replace-a-servers-copy) of each other server that holds data, one after another.

**Another server's copy is right.**

1. On that server, free it:

   ```sql
   ALTER CLUSTER CLEAR CONSISTENCY ALARM ON NODE 'mnemic-2'
   ```

2. On the leader, have that server lead:

   ```sql
   ALTER CLUSTER TRANSFER LEADERSHIP TO 'mnemic-2'
   ```

   If this is refused because the server may not lead, the leader has not heard of the first step yet. Run it again.

3. [Replace the copy](#replace-a-servers-copy) of the old leader, and of each other server that holds data, one after another.

**No copy is right, or you cannot tell.** [Restore the database from a backup](backups.md#restore-one-database). That replaces it on every server and ends the alarm.

**The leader is gone.** The others wait for you.

1. Choose the server whose copy you want to go on with. On that server, free it:

   ```sql
   ALTER CLUSTER CLEAR CONSISTENCY ALARM ON NODE 'mnemic-2'
   ```

   This needs no leader. It is refused on every other server. That server alone may then lead, and does so once a majority of the voters is up.

2. [Replace the copies](#replace-a-servers-copy) of the others. An old leader that comes back follows the new one.

**A server that holds data is gone for good.** While the alarm stands, its removal is refused with [`CLUSTER_CHANGE_UNSAFE`](errors.md#cluster_change_unsafe), since too few voters would be left that may lead.

- **You have a server to spare.** Add it first, wait until it votes, and then remove the lost one.
- **You have none.** Once the server you chose leads, [clear the alarm everywhere](#clear-the-alarm-everywhere), and then remove the lost one.

Then replace the copies of the others.

### Replace a server's copy

Do this for one server at a time.

1. On the leader, remove the server:

   ```sql
   ALTER CLUSTER REMOVE MEMBER 'mnemic-3'
   ```

2. Stop the server. Move its `cluster.data-dir` and its data directory away, and keep them until you know what went wrong.

3. Give it a new `cluster.node-id`, since a removed one is never used again, and [a certificate for it](security.md). Start it with empty directories. It joins and takes the leader's copy.

4. Wait until `SHOW CLUSTER MEMBERS` lists it as `voter` before you go on to the next server.

`ALTER CLUSTER REINSTALL NODE` does not do this. It repairs a server that stopped, and answers `not-needed` for one that did not.

### Clear the alarm everywhere

```sql
ALTER CLUSTER CLEAR CONSISTENCY ALARM FOR DATABASE 'shop'
```

> [!WARNING]
> Any server may lead after this, whatever its copy holds, so your applications may read a wrong copy. Clear the alarm everywhere only when you accept every copy as it is, or where a step above tells you to.

Without `FOR DATABASE` it clears the alarm of every database. It answers a row for each, with `Outcome` `cleared` or `not-alarmed`. `NodeId` names the one server it was cleared on, and is null for every server. The next check looks again, and raises a new alarm if the copies still differ.

The alarm also ends by itself. The leader compares the place again every ten minutes. Once every voter that holds data agrees there and on the rest of the database, event [1984](replication-events.md#event-1984) says that the alarm is over. While the servers run two releases, it stands, so finish the upgrade.

## A server could not be compared

A server that is down, far behind or busy is left out, and the others are compared without it. That does not mean that anything is wrong. `CheckMissed` names each server that was left out, with the reason. The metric `mnemic_replication_consistency_missed_total` counts them, with the same words in its label `reason`. Event [1985](replication-events.md#event-1985) says so when too few were left to compare, and event [1981](replication-events.md#event-1981) when the check passed without some.

The next check compares the database again. Event [1990](replication-events.md#event-1990) names a server that was left out twice in a row: nobody then knows whether its copy is right.

| Reason | What it means |
|---|---|
| `unreachable`, `no-report` | The leader did not hear the server, or not in time. |
| `lagging` | The server was behind, and had still to apply changes from before the moment compared. |
| `busy`, `timed-out` | The server was too busy or too slow to read its part within `cluster.consistency-check.round-timeout`. |
| `passed` | The server was already past the moment compared, as after a restart or a snapshot. |
| `history-released` | Many writes made the server let go of the old versions it needed. A smaller `cluster.consistency-check.slice-bytes` needs fewer. |
| `migration` | [An open migration](#a-migration-that-stays-open) held a collection on the server, or began or committed meanwhile. |
| `schema-changed` | The database's schema changed meanwhile, or an index took effect. |
| `index-rebuild` | The server lists other indexes than another, and may be building a damaged one again, as in the first minutes after a start. |
| `builds-differ` | The rows and index keys were compared, and the definitions were not, since the servers run different releases ([upgrades](upgrades.md)). |
| `plugins-differ` | A plugin keeps its collections in another form there than on most servers, as while you upgrade it. |
| `not-open` | The database is not open on the server. |
| `format`, `unsupported` | The server's release cannot take part. |
| `invalidated`, `unstable`, `failed` | The read went wrong. The server's log says more at debug level. |

### A migration that stays open

A migration that writes a collection's rows anew, as `ADD FIELD`, `DROP FIELD` or `SET TEMPORAL` do, holds the collection until it ends. The leader, where the migration runs, is then left out for that collection, and `CheckMissed` says `mnemic-1 migration`. With only two servers that hold data nothing is left to compare, and the check ends `incomplete`. Other migrations do no harm.

If event [1990](replication-events.md#event-1990) names the leader for this, look for a session that began a migration and never ended it. This has a row while one is open:

```sql
FROM [Mnemic].[MigrationDrains]
```

Commit or abort the migration, or end the session, and ask for a check.

### A difference that was not confirmed

A difference counts only when the same servers disagree in the same way a second time. If one of them goes down or is too busy, the leader tries for five minutes and goes on. No server is stopped. Event [1988](replication-events.md#event-1988) says who held what, the check ends `incomplete`, and `CheckDiffering` begins with `not confirmed:`.

Find what kept the server away and bring it back. The database is compared again about ten minutes later, so look at that result.

## Settings

A server operator can change these for the whole cluster while it runs ([cluster settings](settings.md)).

| Setting | Default | Meaning |
|---|---|---|
| `cluster.consistency-check.interval` | `24h` | How often each database is compared, from 1 hour to 720 hours. `0` turns the daily check off. |
| `cluster.consistency-check.max-bytes-per-second` | `32MiB` | How fast each server reads. Lower it if commits take longer during a check, since the check reads from the same disk. |
| `cluster.consistency-check.slice-bytes` | `64MiB` | How much is compared at a time. |
| `cluster.consistency-check.round-timeout` | `2m` | How long a server may take for one such part, from 10 seconds to 1 hour. A value too short to read a part at `max-bytes-per-second` is refused. |

By default a terabyte takes about nine hours, and longer on a disk that is slower than the rate. A database with 10,000 collections takes about half a minute for each part instead of two seconds. If its checks end with `timed-out`, raise `round-timeout` or lower `slice-bytes`.

## Details

**What is compared.** Every row with its metadata, every stored version of a temporal row, the keys of every index, the definitions of collections, indexes, types, triggers and views, and the migration history. Of the server's own database, `_master`, the users with a hash of their password verifiers, the roles, the grants and the permissions.

**What is not compared:**

- What each server keeps for itself in `_master`: the last sign-in of each user, the authorization audit, its certificate and its settings.
- The list of databases. A server that lacks a database is named in `CheckMissed` for it.
- The data of a plugin that does not replicate it.
- Vector indexes, which each server builds from the rows. The rows with their vectors are compared.
- Statistics, slow-query and admission settings, auto-increment counters, the ids of indexes and the layout of pages.
- Whether a key is `SEQUENTIAL`, which only decides the order of new random keys.
- Definitions between two releases, while an upgrade runs.

`SHOW CLUSTER DATABASES` has more columns on the check, such as how much it read and when the next one is due ([cluster views](views.md)).

## See also

- [Repair a server that stopped](recovery.md) — how a reinstall works, and every halt code.
- [Back up and restore a cluster](backups.md) — take a database back when no copy is right.
- [Add, replace and remove servers](members.md) — remove a server and add it anew.
- [Replication events](replication-events.md) — every event of the check, 1981 to 1992.
- [Cluster views](views.md) — every column of `SHOW CLUSTER DATABASES`.
