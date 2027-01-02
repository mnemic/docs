# Cluster statements

Available in: **Mnemic Enterprise**, license capability `cluster`.

Look up every statement that runs a cluster: its form, where it runs, who may run it and what it answers.

Run them as you run any statement, in [the shell](../shell.md) or in [Studio](../studio.md):

```sql
ALTER CLUSTER DRAIN NODE 'node-3'
```

Returns:

| NodeId | Draining | FrozenUntil | Leader | Outcome |
|---|---|---|---|---|
| `node-3` | true | NULL | `node-1` | `drained` |

A server that is not part of a cluster does not know these statements and answers `SYNTAX_ERROR`. The views, `SHOW CLUSTER …`, are on [a page of their own](views.md), and every code a statement can fail with is under [cluster errors](errors.md).

## Before you run one

- **Any server will do, mostly.** A statement goes to the server it runs on by itself: a change of the cluster to the leader, a change of one server to the server it names. Each table says which. For the few that run where your session is, [reach that server itself](#reach-one-server-itself).
- **Not on a witness.** It refuses every `ALTER CLUSTER` on a session of its own with [`CLUSTER_CHANGE_NOT_ON_WITNESS`](errors.md#cluster_change_not_on_witness). Sign in on a server with data, and name the witness from there.
- **Name the server.** A statement that changes one server must say which, or it is refused with [`CLUSTER_NODE_REQUIRED`](errors.md#cluster_node_required). You cannot know which server a load balancer gave you.
- **Not in a transaction.** `ALTER CLUSTER` and `EXPORT CLUSTER ROLLBACK` are refused there with [`CLUSTER_IN_TRANSACTION`](errors.md#cluster_in_transaction), since a rollback could not undo them.
- **Safe to repeat.** A statement that finds its change already made answers so, as `already-voter` or `unchanged`. The exceptions are `TRANSFER LEADERSHIP` and `STEP DOWN` without a server's name, which move leadership again each time.
- **If you do not know whether it worked**, as after [`CLUSTER_CHANGE_PENDING`](errors.md#cluster_change_pending), [look before you repeat it](errors.md#what-became-of-a-change).

In the tables, "operator" is an account with the server operator permission and "root" the root user ([who may run cluster statements](permissions.md)). The forms use the notation of [reading the syntax](../MqlReference/syntax.md#reading-the-syntax).

## Reach one server itself

An ordinary session on a follower is handed on to the leader, which then runs your statements. To have one server answer for itself, as for its own views, its license or a forced reinstall, connect to its address and ask to stay there:

```bash
mnemic-shell \
  "tcps://sa@mnemic-2.example.com/?direct=true&set.cluster.route=local"
```

`direct=true` keeps the client on that address, and `set.cluster.route=local` keeps the session on that server. Give both. With `direct=true` alone the shell still reaches the leader. [Stay on one server](connect.md#stay-on-one-server) has the rules.

Check it with `SHOW CLUSTER HEALTH`: its `NodeId` names the server that answered.

## Members

[Add, replace and remove servers](members.md) shows how to use them. All of them run on the leader.

| Statement | What it does | Who |
|---|---|---|
| `ALTER CLUSTER ADD MEMBER '<node-id>' AT '<host:port>' [AS WITNESS]` | Registers a server, before or after it starts. It joins as a learner. | Operator |
| `ALTER CLUSTER PROMOTE MEMBER '<node-id>'` | Makes a learner that has caught up a voter or, by its kind, a witness. | Operator |
| `ALTER CLUSTER DEMOTE MEMBER '<node-id>'` | Makes a voter a learner, which stays one until you promote it. | Operator |
| `ALTER CLUSTER REMOVE MEMBER '<node-id>'` | Takes a server out for good. Its id can never be used again. | Operator |
| `ALTER CLUSTER SET MEMBER '<node-id>' LEADERSHIP { NORMAL \| NEVER }` | Says whether a voter may lead. | Operator |
| `ALTER CLUSTER SET AUTO PROMOTION { ON \| OFF }` | Says whether learners that are to vote are promoted by themselves. | Operator |

The first four answer one row:

| Column | Type | Meaning |
|---|---|---|
| `NodeId` | String | The server. |
| `MemberRole` | String | Its role now: `voter`, `learner`, `witness`, or `none` once it is removed. |
| `DesiredRole` | String? | The role it is configured for, where the leader knows it. |
| `Index` | Int64? | The change's position in the cluster's log. Null when nothing changed. |
| `Term` | Int64 | The leader's term. |
| `NodeAddress` | String? | For an addition, the server's address. |
| `AddressCheck` | String? | For an addition, `verified` when the server answered there, or `unreachable`. An unreachable server is added all the same, and joins once it runs. |
| `Leader` | String? | The leader. |
| `Outcome` | String | `added`, `promoted`, `demoted` or `removed`. Or, when it held already: `already-member`, `already-voter`, `already-witness`, `already-learner` or `already-removed`. |

`SET MEMBER … LEADERSHIP` answers `NodeId`, `Leadership` (`normal` or `never`), `Outcome` (`set` or `unchanged`) and `Index`. `SET AUTO PROMOTION` answers as [a setting](#settings) does.

- `REMOVE MEMBER` and `DEMOTE MEMBER` of the leader first hand leadership to another voter.
- `ADD MEMBER` of a server that is a member already does not change its address. The server corrects it when it joins.
- A learner cannot be promoted in the first moments after it was demoted, with [`CLUSTER_LEARNER_BEHIND`](errors.md#cluster_learner_behind). Repeat the statement after a few seconds.

## Leadership

They run on the leader. [Move leadership](members.md) explains when to use which.

| Statement | What it does | Who |
|---|---|---|
| `ALTER CLUSTER TRANSFER LEADERSHIP [FROM '<node-id>'] [TO '<node-id>']` | Hands leadership to the voter `TO` names, or to the one that holds the most. | Operator |
| `ALTER CLUSTER STEP DOWN [NODE '<node-id>'] [FOR '<duration>']` | Ends the leader's leadership. With `FOR`, at most `'1h'`, it does not take it back for that long. | Operator |

`FROM` and `NODE` name the server that you believe leads. If it does not, nothing moves, so a script can repeat the statement. They answer one row:

| Column | Type | Meaning |
|---|---|---|
| `OldLeader` | String | The leader before. |
| `NewLeader` | String? | The leader now. Null when none has taken over yet. |
| `Term` | Int64 | The term now. |
| `FrozenUntil` | DateTimeOffset? | Until when the old leader does not take leadership back. |
| `Outcome` | String | `transferred`, or `stepped-down` when the voters still elect the next. Or `already-transferred`, `already-leader` or `already-stepped-down` when nothing was to be done. |

## Maintenance of one server

They run on the server they name. `EXPORT CLUSTER ROLLBACK` names none and runs on the server that your session is on.

| Statement | What it does | Who | Explained in |
|---|---|---|---|
| `ALTER CLUSTER DRAIN NODE '<node-id>'` | Keeps a server from leading and takes it out of the load balancer. | Operator | [Day to day](operations.md#take-a-server-out-for-maintenance) |
| `ALTER CLUSTER RESUME NODE '<node-id>'` | Ends a drain, and the wait a `STEP DOWN … FOR` set. | Operator | [Day to day](operations.md#take-a-server-out-for-maintenance) |
| `ALTER CLUSTER CREATE SNAPSHOT ON NODE '<node-id>'` | Takes a snapshot now, then shortens the log. | Operator | [Day to day](operations.md) |
| `ALTER CLUSTER COMPACT LOG ON NODE '<node-id>'` | Removes the log that the newest snapshot covers. | Operator | [Day to day](operations.md) |
| `ALTER CLUSTER RELOAD CERTIFICATES [ON NODE '<node-id>']` | Reads the certificate files again, on one server or on every one in turn. | Operator | [Security](security.md) |
| `ALTER CLUSTER REINSTALL NODE '<node-id>'` | Replaces what a stopped server holds with the leader's snapshot. | Operator | [Repair](recovery.md) |
| `ALTER CLUSTER REINSTALL NODE '<node-id>' [FORCE] [WITHOUT PRESERVE]` | The same without the check that the fault is this server's alone, or without keeping a copy of its state. | Root, on that server | [Repair](recovery.md) |
| `ALTER CLUSTER DROP PRESERVED '<name>' ON NODE '<node-id>'` | Deletes a copy that a reinstall kept. | Root, on that server | [Repair](recovery.md) |
| `EXPORT CLUSTER ROLLBACK '<file>' [DATABASE '<name>'] [TRANSACTION '<id>'] [INCLUDING UNCERTAIN] TO '<path>'` | Writes the lost writes in a file as an MQL script, on the server you are connected to. | Root | [Lost writes](lost-writes.md) |

"Root, on that server" means that you must [be connected to the server itself](#reach-one-server-itself). A server cannot check the root user for another one, and refuses with [`CLUSTER_NOT_AUTHORIZED`](errors.md#cluster_not_authorized).

"Operator" holds for a server with data. A witness does not know the cluster's operators and refuses them with the same code. Run a statement that names a witness as `sa`, which counts as an operator there ([a statement for a witness](permissions.md#a-statement-for-a-witness)).

What each answers, in the order of its columns:

| Statement | Columns | `Outcome` |
|---|---|---|
| `DRAIN NODE`, `RESUME NODE` | `NodeId`, `Draining`, `FrozenUntil`, `Leader`, `Outcome` | `drained`, `already-draining`, `resumed`, `already-serving` |
| `CREATE SNAPSHOT` | `NodeId`, `SnapshotId`, `Index`, `Term`, `SizeBytes`, `CreatedAt`, `Outcome` | `created`, or `unchanged` when the newest snapshot holds everything already |
| `COMPACT LOG` | `NodeId`, `CompactedThrough` (the last position removed), `FirstIndex` (the first kept), `ReleasedBytes`, `Outcome` | `compacted`, or `unchanged` when nothing could be removed yet |
| `RELOAD CERTIFICATES`, a row for each server | `NodeId`, `Outcome`, `Id` (the certificate's fingerprint), `NotAfter`, `Error`, `Detail` | `certificate-reloaded`, `trust-reloaded` or `unchanged`. Null with a code in `Error` when the server refused. |
| `REINSTALL NODE` | `NodeId`, `Phase`, `HaltCode`, `Forced`, `HeldReason`, `Detail`, `Outcome` | `started`, `forced`, `already-reinstalling` or `not-needed` |
| `DROP PRESERVED` | `NodeId`, `Name`, `Outcome` | `dropped`, `already-dropped` |

`EXPORT CLUSTER ROLLBACK` answers `File`, `Transactions`, `NotExportable`, `Statements`, `ValuesWithNoMqlForm`, `Damaged` and `Outcome`.

## Settings

| Statement | What it does | Who |
|---|---|---|
| `ALTER CLUSTER SET '<setting>' = <value> [, ...]` | Changes settings of the whole cluster at once. A value is a string, a number, `TRUE` or `FALSE`. | Operator or root |
| `ALTER CLUSTER RESET '<setting>' [, ...]` | Returns settings to the values the cluster began with. | Operator or root |

They run on the leader. Those that decide whether a write survives a failover, or how old a read may be, need the root user. [The settings](settings.md#change-a-setting-of-the-whole-cluster) say which. A row for each setting holds `Path`, `OldValue`, `NewValue`, `Index` (null when nothing changed) and `Outcome`: `set`, `reset` or `unchanged`.

```sql
ALTER CLUSTER SET 'cluster.replication.index-build-quorum' = 'majority'
```

Returns:

| Path | OldValue | NewValue | Index | Outcome |
|---|---|---|---|---|
| `cluster.replication.index-build-quorum` | `voters` | `majority` | 773 | `set` |

## Replication mode of a collection

Run them on a connection to the collection's database. The leader makes the change. [Asynchronous collections](replication.md#asynchronous-collections) explains what you risk.

| Statement | What it does | Who |
|---|---|---|
| `ALTER CLUSTER SET REPLICATION MODE SYNC FOR COLLECTION <collection>` | Every commit that touches the collection waits for a majority. | Operator |
| `ALTER CLUSTER SET REPLICATION MODE ASYNC FOR COLLECTION <collection>` | Its commits may be answered sooner. | Root |
| `ALTER CLUSTER RESET REPLICATION MODE FOR COLLECTION <collection>` | The collection follows `cluster.replication.mode` again. | Root |

They answer `Database`, `Collection`, `Mode` (`sync`, `async` or `default`), `Outcome` (`set`, `reset` or `unchanged`) and `Index`. A commit that began before the answer may still use the old mode.

## Trust between the servers

They need the root user and run on the leader. [Secure a cluster](security.md) shows when you need them.

| Statement | What it does |
|---|---|
| `ALTER CLUSTER TRUST ADD CERTIFICATE '<pem>'` | Trusts a certificate authority. |
| `ALTER CLUSTER TRUST REMOVE '<fingerprint>' [FORCE]` | Trusts an authority no more. |
| `ALTER CLUSTER TRUST REVOKE CERTIFICATE { '<fingerprint>' \| '<pem>' } [FORCE]` | Refuses one certificate. |
| `ALTER CLUSTER TRUST REMOVE REVOCATION '<fingerprint>'` | Accepts a revoked certificate again. |
| `ALTER CLUSTER JOIN TOKEN ADD { '<token>' \| @<parameter> } [VALID FOR '<duration>']` | Accepts a token with which new servers may join. |
| `ALTER CLUSTER JOIN TOKEN REMOVE '<token-id>'` | Accepts that token no more. |

They answer `Outcome`, `Id`, `Subject`, `NotAfter`, `ExpiresAt`, `Index`, `Stranded` and `Unknown`. `Stranded` names the servers that nothing trusts any more after the change, and `Unknown` those the leader cannot judge. The outcomes:

| Statement | Changed | Held already |
|---|---|---|
| `TRUST ADD CERTIFICATE` | `anchor-added` | `already-trusted` |
| `TRUST REMOVE` | `anchor-removed` | `anchor-already-removed` |
| `TRUST REVOKE CERTIFICATE` | `revoked` | `already-revoked` |
| `TRUST REMOVE REVOCATION` | `unrevoked` | `revocation-already-removed` |
| `JOIN TOKEN ADD` | `token-added` | `token-present` |
| `JOIN TOKEN REMOVE` | `token-removed` | `token-already-removed` |

## Upgrades and the consistency check

They run on the leader.

| Statement | What it does | Who |
|---|---|---|
| `ALTER CLUSTER FINALIZE UPGRADE` | Turns on what a new release brings, once every server runs it. There is no way back after it ([upgrades](upgrades.md)). | Operator |
| `ALTER CLUSTER CHECK CONSISTENCY [FOR DATABASE '<name>']` | Compares a database on every server soon, or all of them ([the check](consistency-check.md)). | Operator |
| `ALTER CLUSTER CLEAR CONSISTENCY ALARM [FOR DATABASE '<name>'] [ON NODE '<node-id>']` | Lets servers lead again although their copies differ. | Root |

| Statement | Columns | `Outcome` |
|---|---|---|
| `FINALIZE UPGRADE` | `PreviousVersion`, `ActiveVersion`, `TargetVersion`, `PreviousFormatLevel`, `FormatLevel`, `Outcome`, `WaitingFor` (the servers it waits for) | `raised` or `unchanged` |
| `CHECK CONSISTENCY`, a row for each database | `Database`, `Outcome`, `RequestedAt` | `requested` or `already-requested` |
| `CLEAR CONSISTENCY ALARM`, a row for each database | `Database`, `Outcome`, `NodeId` | `cleared` or `not-alarmed` |

## The license

They run on the server that your session is on, so [reach each server itself](#reach-one-server-itself). They need no cluster. [Licensing](../licensing.md) explains them.

| Statement | What it does | Who |
|---|---|---|
| `SHOW LICENSE` | Shows what the server is licensed for, a row for each capability. | Server monitor |
| `ALTER LICENSE RELOAD` | Reads the license file again, without a restart. | Operator |

## The server's own statements

Every other statement works in a cluster as it does on one server. Those that act on the whole server differ:

| Statement | On the leader | On another server with data | On a witness |
|---|---|---|---|
| `CREATE DATABASE`, `DROP DATABASE` | Runs, and [every server follows](replication.md#create-and-drop-a-database). | [`LEADERSHIP_CHANGED`](errors.md#leadership_changed) or [`NO_LEADER`](errors.md#no_leader) | `LEADERSHIP_CHANGED` |
| `RESTORE DATABASE` | [Restores the database on every server](backups.md). | `LEADERSHIP_CHANGED` or `NO_LEADER` | `LEADERSHIP_CHANGED` |
| `RESTORE SERVER`, `RESTORE DATABASE [_master]`, `DISCARD RESTORE DATABASE`, a database's own `RESTORE FROM` | Refused with [`CLUSTER_OPERATION_NOT_REPLICATED`](errors.md#cluster_operation_not_replicated) | Refused with it too | Refused with it too |
| `REOPEN DATABASE` | Runs, on this server alone. | Runs, on that server alone. | Runs. A witness has no database to reopen. |
| `LIST DATABASE`, `LIST PLUGINS`, `BACKUP SERVER`, `ALTER SERVER ROTATE CERTIFICATE`, `ALTER SERVER HOLD FORMAT LEVEL`, `ALTER SERVER RELEASE FORMAT LEVEL` | Runs, on this server alone. | Runs, on that server alone. | Runs. |

The third column seldom shows. A connection to a follower is [served by the leader](connect.md#what-a-follower-does-with-a-session), so `CREATE DATABASE` works on any server. You meet these refusals on a connection that asked to stay where it is, with `cluster.route=local`, on one that takes follower reads, and while no server leads.

- **Restores.** Restoring one server alone would set it apart from the others for good, so the cluster refuses it. Verifying a backup still works everywhere.
- **A reopen or a drop during a restore.** `REOPEN DATABASE` and `DROP DATABASE` of a database that is being restored are refused with [`CLUSTER_RESTORE_IN_PROGRESS`](errors.md#cluster_restore_in_progress).
- **A restore left from before.** A server that had staged a restore before it joined the cluster does not start. Its message names the database and what to do: remove the server from the cluster and add it back with an empty data directory.
- **A statement of a newer server.** One that the add-on does not know yet is refused with `CLUSTER_OPERATION_NOT_REPLICATED`.
- **Permissions first.** An account that may not run a statement gets `INSUFFICIENT_PRIVILEGE`, whatever the server's part in the cluster.

## See also

- [Cluster views](views.md) — see what the cluster does, with `SHOW CLUSTER …`
- [Cluster errors](errors.md) — look up the code a statement failed with
- [Who may run cluster statements](permissions.md) — make an account that runs or watches a cluster
- [Licensing](../licensing.md) — install, renew and replace a license
