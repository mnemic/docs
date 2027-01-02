# Cluster errors

Available in: **Mnemic Enterprise**, license capability `cluster`.

Look up a code that a cluster statement, a write or a read failed with, and see what to do.

An error names its code, its class and what happened:

```text
ERROR CLUSTER_MEMBER_UNKNOWN (User): Removing node-9: node-9 is not a member of the cluster.
```

Search this page for the code. The codes that every server knows, such as `SYNTAX_ERROR`, are in [the errors of MQL](../MqlReference/errors.md).

## Can I repeat the statement?

The class says so:

| Class | What it means | What to do |
|---|---|---|
| `Transient` | Nothing took effect, and nothing will. | Repeat it after a short wait. The clients can do so by themselves. |
| `ResourcePressure` | Nothing took effect, since the server had no room. | Wait longer before each attempt. |
| `Conflict` | Nothing took effect, since somebody else's change came first. | Look at that change, then decide again. |
| `User` | The statement, the account or the state of the cluster is the reason. | Change what the message names. Repeating it alone does not help. |
| `Internal` | The server itself needs attention. | Repair it first. |
| `Cancellation` | The statement ended before its change did. With `CANCELLED`, nothing ran. With any other code the change may have taken effect, or still may. | [Look what became of it](#what-became-of-a-change) before you repeat it. |

## What became of a change

After [`CLUSTER_CHANGE_PENDING`](#cluster_change_pending), or another code of the class `Cancellation` but `CANCELLED`, look before you repeat the statement. Look on the leader where the table names no server. If you see nothing yet, wait until the cluster has a leader and look again: a waiting change is decided soon after.

| Statement | Where to look |
|---|---|
| `ADD MEMBER`, `PROMOTE MEMBER`, `DEMOTE MEMBER`, `REMOVE MEMBER` | `SHOW CLUSTER MEMBERS`: `MemberRole`. `PendingChange` names a change that still waits. |
| `TRANSFER LEADERSHIP`, `STEP DOWN` | `SHOW CLUSTER STATUS`: `LeaderId`, `Term` and `LeaderChangedAt`. While it goes on, `HandingOff` is true. |
| `DRAIN NODE`, `RESUME NODE` | `SHOW CLUSTER STATUS` on that server: `Draining` and `FrozenUntil`. |
| `SET` and `RESET` of a setting, `SET AUTO PROMOTION` | `SHOW CLUSTER SETTINGS`. |
| `SET MEMBER … LEADERSHIP`, a collection's replication mode | Run it again. It answers `unchanged` if the change was made. |
| `CREATE SNAPSHOT` | `SHOW CLUSTER SNAPSHOTS` on that server: `creating`, then `published`. |
| `COMPACT LOG` | `SHOW CLUSTER STATUS` on that server: `FirstIndex` and `LogBytes`. |
| The trust and join token statements | `SHOW CLUSTER TRUST`. |
| `RELOAD CERTIFICATES` | Run it again. Each server reads its files as they are now. |
| `REINSTALL NODE` | `SHOW CLUSTER STATUS` on that server: `ReinstallPhase` and `ReinstallTrigger`. |
| `DROP PRESERVED` | `SHOW CLUSTER PRESERVED ON NODE '<node-id>'`. If the copy is gone, run the statement once more, and it answers `already-dropped`. |
| `FINALIZE UPGRADE` | `SHOW CLUSTER STATUS`: `ActiveClusterVersion` and `FormatLevel`. |
| `CREATE DATABASE`, `DROP DATABASE` | `SHOW CLUSTER DATABASES`: whether it lists the database. A server that answered `COMMIT_OUTCOME_UNKNOWN` has stopped applying changes: restart it. |
| `RESTORE DATABASE` | `SHOW CLUSTER DATABASES`: `Restore` and `RestoreId`. |
| `CHECK CONSISTENCY`, `CLEAR CONSISTENCY ALARM` | `SHOW CLUSTER DATABASES`: `CheckRequestedAt`, `CheckState` and `ConsistencyAlarm`. |
| An application's own transaction | [`SHOW CLUSTER TRANSACTION`](views.md#show-cluster-transaction), which the clients ask by themselves. |

## Writes and transactions

[How writes are replicated](replication.md#what-a-write-waits-for) explains what a write waits for. A write refused with one of these codes did not happen.

### `NO_LEADER`

Class `Transient`. No server leads, or this one cannot reach the leader, as during an election, while it starts, or when the cluster has lost its majority. Try again. If it lasts longer than a few seconds, look at `SHOW CLUSTER MEMBERS` and bring servers back.

### `LEADERSHIP_CHANGED`

Class `Transient`. Another server leads, and the message names it if this one knows it. Or leadership moved before the statement took effect. Run the statement again, or the whole transaction from its `BEGIN`, on the leader. A client that knows the servers does so by itself.

### `REPLICATION_TIMEOUT`

Class `Transient`. No majority had the transaction within `cluster.replication.commit-timeout`, 7 s by default. It was rolled back on every server. Run it again. If it repeats, look at the network and the disks of the servers, and at the [size of the transaction](replication.md#large-transactions). `SHOW CLUSTER TRANSACTION` fails with it when the leader cannot confirm in time that it leads.

### `REPLICATION_UNAVAILABLE`

Class `Transient`. This server cannot take the write, or answer the read, now:

- it became the leader a moment ago, or the database was opened a moment ago, is being dropped or recovers from a fault;
- it is stopping, installing a snapshot, or its disk does not answer;
- it stopped applying changes ([repair it](recovery.md));
- its commit deadline is too short ([a longer commit timeout](settings.md#a-longer-commit-timeout-or-election-timeout)), which [event 1925](replication-events.md#event-1925) says.

Try again shortly, or read on another server.

### `REPLICATION_BUSY`

Class `ResourcePressure`. Too much waits on this server already: changes to be sent, large transactions, reads, or lookups of transactions. A restore also fails with it while commits of its database are under way. Wait before you repeat the statement, and longer each time.

### `TRANSACTION_SETTLED`

Class `Transient`. Somebody asked with `SHOW CLUSTER TRANSACTION` about this transaction before its commit arrived, and the answer was that it did not commit. Now it cannot. Run its work again in a new transaction.

### `CLUSTER_OPERATION_NOT_REPLICATED`

Class `User`. The statement would change this server alone and set it apart from the others: a restore of one server, or a `CREATE DATABASE` that adopts files already on the disk. No server of a cluster takes it. To restore, run [`RESTORE DATABASE`](backups.md) on the leader.

## Reads

[Read on the followers](follower-reads.md) explains the options. `NO_LEADER`, `REPLICATION_UNAVAILABLE` and `REPLICATION_BUSY` above also refuse reads.

### `STALE_READ`

Class `Transient`. This follower is further behind than the read allows, and no leader could confirm the read in time. Try again, read on another server, or allow older data.

### `CLUSTER_POSITION_AHEAD`

Class `Transient`. The read or `BEGIN` asked for a position that this server had not heard of in time. Try again, or read on the leader. If it repeats, check that the position comes from this cluster and this database.

### `CLUSTER_FOLLOWER_READS_OFF`

Class `User`. The read gives `MAX_STALENESS`, and `cluster.follower-reads.enabled` is off. Turn it on, or leave the option out.

### `CLUSTER_FOLLOWER_READS_UNLICENSED`

Class `User`. The read gives `MAX_STALENESS`, and the server's license did not grant `follower-reads` when it started. Install [a license that does](../licensing.md) and restart the server, or leave the option out.

### `CLUSTER_READ_OPTION_IN_TRANSACTION`

Class `User`. `MAX_STALENESS` or `MIN_POSITION` stands on a statement inside a transaction or a migration, whose reads all see the data as of its `BEGIN`. Set `cluster.min_position` for the session before `BEGIN` instead.

## Where a statement runs

### `CLUSTER_NODE_REQUIRED`

Class `User`. The statement changes one server and names none, as `ALTER CLUSTER DRAIN` does. Name it: `ALTER CLUSTER DRAIN NODE 'node-2'`. Nothing ran.

### `CLUSTER_IN_TRANSACTION`

Class `User`. The statement cannot run inside a transaction: an `ALTER CLUSTER`, an `EXPORT CLUSTER ROLLBACK`, or a `SHOW CLUSTER MEMBERS` that waits. End the transaction first.

### `CLUSTER_NODE_NOT_RUNNING`

Class `Transient`. The server's part in the cluster is starting, could not start, or is stopping, and the message says which. While it starts, repeat the statement. If it could not start, read the server's log.

### `CLUSTER_NODE_UNAVAILABLE`

Class `Transient`. The server that should run the statement cannot do so now: it starts or stops, it is not ready, it stopped applying changes, or it cannot check your permissions at the moment. Nothing ran. Try again. If it lasts, look at `SHOW CLUSTER HEALTH` there.

### `CLUSTER_NODE_REMOVED`

Class `User`. The server you are connected to was removed from the cluster. Connect to another one. An application's own reads and writes there fail with `NO_LEADER` or `STALE_READ`, which send its client to another server.

### `CLUSTER_CHANGE_NOT_ON_WITNESS`

Class `User`. You are connected to a witness, which runs no `ALTER CLUSTER` on a session of its own and passes none on. Connect to a server that holds data.

### `CLUSTER_NOT_DATA_NODE`

Class `User`. The server is a witness and holds no data, so it answers no reads, takes no snapshot on request and keeps no copies. Name another server.

### `CLUSTER_MEMBER_UNREACHABLE`

Class `Transient`. The server the statement names could not be reached, so it was never asked. Check that it runs and that its port for the other servers is open.

### `CLUSTER_NOT_AUTHORIZED`

Class `User`. The statement had to run on another server, and that server refused you. One of these is the reason:

- You lack the permission there. A grant made a moment ago counts once that server has applied it.
- The statement names a witness, which does not know the cluster's operators. [Run it as `sa`](permissions.md#a-statement-for-a-witness).
- The statement needs the root user, whom a server cannot check for another one. [Reach the server itself](statements.md#reach-one-server-itself), then run it there.

### `CLUSTER_AUTHORIZATION_FAILED`

Class `Internal`. The statement had to run on another server, and that server failed to look up your permissions. Look for the event `CLUSTER_AUTHORIZATION_FAILED` in its log. Nothing ran.

### `CLUSTER_SERVER_STATE_BEHIND`

Class `Transient`. Users or grants changed a moment ago, and the server you are connected to had not applied the change when it checked your statement. Nothing ran. Run it again.

## Members and leadership

### `CLUSTER_CHANGE_PENDING`

Class `Cancellation`. The change was sent, and it is not known whether it took effect. It still may. [Look what became of it](#what-became-of-a-change) before you repeat it.

- After a `TRANSFER LEADERSHIP` or `STEP DOWN` that names no server, the message can name a new leader. Then leadership has moved: do not repeat it.
- `CHECK CONSISTENCY` and `CLEAR CONSISTENCY ALARM` fail with it when one database failed after others were done. The message names those.
- `SHOW CLUSTER TRANSACTION` can fail with it too. Asking again is always safe.

### `CLUSTER_CHANGE_IN_PROGRESS`

Class `Transient`. Another change of the members, or another transfer, step-down or drain, is under way. Or a new leader has not finished taking over. Repeat the statement when that has ended.

### `CLUSTER_CHANGE_UNSAFE`

Class `User`. The change would leave the cluster without a majority that answers, or without a server that can lead. The message names what to do first, such as bringing a server back, adding a voter or resuming a drained one. Nothing changed.

### `CLUSTER_MEMBER_INVALID`

Class `User`. The server's id or address has the wrong form. An id has 1 to 63 lowercase letters, digits and inner hyphens. An address is `host:port`, with an IPv6 address in brackets.

### `CLUSTER_MEMBER_UNKNOWN`

Class `User`. The cluster has no server with this id. `SHOW CLUSTER MEMBERS` lists them.

### `CLUSTER_MEMBER_REFUSED`

Class `User`. The cluster does not take this server. Most often its id belonged to a server that was removed, and an id is never used again. Give the server a new `cluster.node-id`.

### `CLUSTER_MEMBER_IDENTITY_MISMATCH`

Class `User`. Another server answered at the address that `ADD MEMBER` gives, or one of another cluster, or one whose certificate the leader refuses. Check the address and that server's settings.

### `CLUSTER_KIND_MISMATCH`

Class `User`. The change does not fit the kind of server. A witness cannot be demoted: remove it instead. Nor can it be marked never to lead. Or `ADD MEMBER` names a server that is a member of the other kind already.

### `CLUSTER_MEMBER_HELD`

Class `User`. The server may not lead now, since it is drained, has stepped down for a time, or writes a newer format than the cluster. The message says how to end that, as with `ALTER CLUSTER RESUME NODE`.

### `CLUSTER_LEARNER_BEHIND`

Class `Transient`. The learner has not caught up enough to vote, or the leader still waits for its report that it runs the cluster's timing. The message says which. Repeat the statement when it has. `SHOW CLUSTER MEMBERS DETAIL` on the leader shows how far it is.

### `CLUSTER_TRANSFER_TARGET_INVALID`

Class `User`. The server that `TRANSFER LEADERSHIP TO` names cannot lead: it is a learner, a witness, or a voter marked never to lead. Or no other voter may lead.

### `CLUSTER_TRANSFER_TARGET_UNREACHABLE`

Class `Transient`. No voter can take over from the leader now. The message names each and why. Nothing changed, and the leader leads on. Bring another voter back, then repeat the statement.

### `CLUSTER_TRANSFER_ABANDONED`

Class `Cancellation`. The other server did not take over in time, so the leader leads on. A drain, removal or demotion that needed the transfer changed nothing. The other server may still take over late: [look who leads](#what-became-of-a-change), then repeat the statement.

### `CLUSTER_LICENSE_LIMIT`

Class `User`. The cluster would have more servers than a license allows, or the learner's own license does not allow it to vote. The message names the server, its license and the numbers. Install [a license for more servers](../licensing.md) there.

### `CLUSTER_LICENSE_UNKNOWN`

Class `Transient`. The leader has not heard yet which license a server runs under. The message names the server. Repeat the statement when it has reported, or remove a server that is gone.

## Snapshots and repair

### `CLUSTER_SNAPSHOT_IN_PROGRESS`

Class `Cancellation`. The snapshot was still being written when your statement stopped waiting. It goes on. Run the statement again to wait for it.

### `CLUSTER_SNAPSHOT_FAILED`

Class `Internal`. The snapshot was not taken, and the server keeps those it had. The message says why:

- **A database is not open there.** Open it, then repeat the statement.
- **`CHANGE_SET_IN_PARTS`.** A large transaction is under way. Repeat the statement when it has ended.
- **`DATABASE_REOPENING`.** The server is reopening a database by itself. Repeat the statement when [event 1904](replication-events.md#event-1904) says that it has recovered.
- **Anything else.** Look at the server's disk and at [event 1721](events.md#event-1721).

### `CLUSTER_APPLY_HALTED`

Class `Internal`. The server stopped applying changes, so it takes no snapshot. [Repair it](recovery.md).

### `CLUSTER_REINSTALL_REFUSED`

Class `User`. The server cannot be reinstalled now, or the copy cannot be dropped, and the message says why. The usual reasons:

- It leads. Move leadership away first.
- It is a witness, or was removed.
- It lost entries it had acknowledged ([`STATE_LOST`](health.md#state_lost)).
- It stopped for a reason that a reinstall does not mend ([repair](recovery.md)).
- The copy is used by the reinstall that is under way.

## Settings and versions

### `CLUSTER_SETTING_UNKNOWN`

Class `User`. No setting has this name. The message suggests the nearest.

### `CLUSTER_SETTING_NOT_RUNTIME`

Class `User`. The setting cannot change while the cluster runs. The message names its environment variable. Set it on the server, and restart that server. Not so `cluster.timing.tick`, which is fixed when the cluster is formed: leave it as it is.

### `CLUSTER_SETTING_INVALID`

Class `User`. The value has the wrong form or is out of range, a setting is named twice, or the settings do not fit together. [Cluster settings](settings.md) gives each range.

### `CLUSTER_SETTING_CHANGED`

Class `Conflict`. Somebody changed the same setting a moment before. The message says who and when. Read `SHOW CLUSTER SETTINGS`, and run the statement again if you still want to: it replaces the other change.

### `CLUSTER_SETTING_UNLICENSED`

Class `User`. The change turns on a feature that a server's license does not grant, such as follower reads. The message names the servers. Give each [a license that does](../licensing.md) and restart it.

### `LICENSE_RELOAD_REFUSED`

Class `User`. `ALTER LICENSE RELOAD` did not take the license file, and the running license stays. The message gives the reason: the new license is not valid, or lacks a capability that the server runs with. Correct the file, then repeat the statement ([renew a license](../licensing.md#renew-a-license)).

### `CLUSTER_MODE_FIXED`

Class `User`. A replication mode was set in the server's own database, whose commits always wait for a majority.

### `CLUSTER_VERSION_NOT_ACTIVE`

Class `User`. The statement needs a newer cluster version than the cluster runs, as in the middle of an upgrade. When every server runs the new release, [finalize the upgrade](upgrades.md), then repeat the statement.

### `CLUSTER_UPGRADE_NOT_READY`

Class `Transient`. `FINALIZE UPGRADE` found a server that did not answer. The message names it. Start or remove that server, then repeat the statement.

## Index builds

### `ONLINE_INDEX_BUILD_REQUIRED`

Class `User`. The index is on a collection of more than 10,000 rows, and the statement runs in a migration. Run it `WITH (ONLINE = ON)` outside the migration ([how to rewrite it](index-builds.md#when-a-migration-is-refused)).

### `INDEX_BUILD_FAILED_ON_MEMBER`

Class `User`, or `ResourcePressure` when a server lacked room or too many rows changed. A server that the build waits for cannot build the index, so every server dropped it. The message names the server and the cause. [Mend it](index-builds.md#when-a-server-cannot-build-the-index), then repeat the statement.

## Trust and join tokens

[Secure a cluster](security.md) explains the statements.

### `CLUSTER_TRUST_INVALID`

Class `User`. The certificate or fingerprint is not one the cluster can take, and the message names the check that failed. To trust an authority, give exactly one CA certificate in PEM, valid now, of at most 16 KiB, without a private key. A fingerprint has 64 hexadecimal digits. A certificate that the cluster has not seen is revoked by its PEM. A trusted authority is not revoked but removed.

### `CLUSTER_TRUST_IN_USE`

Class `User`. After the change, the other servers would refuse a server that is in use, or the leader cannot tell whether they would. The message names it. To remove an authority, give that server a certificate of another one first. To revoke a certificate, follow [the steps](security.md#shut-a-certificate-out), which begin with keeping the old file. For the leader's own, [move the leadership](members.md#move-the-leadership) first. `FORCE` goes on all the same, but never when the leader or a majority of the voters would be refused, or for the last authority.

### `CLUSTER_TRUST_LIMIT`

Class `User`. The cluster trusts 16 authorities or holds 1,000 revocations already. Remove one first.

### `CLUSTER_TRUST_UNAVAILABLE`

Class `User`. The cluster has no store of trusted certificates to change. Either its servers use no TLS, and joins are checked against `cluster.join-token`. Or the leader could not fill the store, since others may write to its `cluster.tls.trusted-ca-file`: correct the file's owner and mode.

### `CLUSTER_JOIN_TOKEN_INVALID`

Class `User`. A join token has 16 to 1,024 bytes, and its `VALID FOR` is 1 minute to 365 days. To remove one, give its id from `SHOW CLUSTER TRUST`: 8 hexadecimal digits, or `bootstrap`. The message never shows the token.

### `CLUSTER_JOIN_TOKEN_LIMIT`

Class `User`. The cluster accepts 4 join tokens already. Remove one first.

### `CLUSTER_CERTIFICATE_RELOAD_FAILED`

Class `User`. The server could not use its new certificate, key or trust files, and keeps what it had. The message names the setting, and [event 1775](events.md#event-1775) in its log names the file. Correct it, then repeat the statement.

## Restores

[Back up and restore a cluster](backups.md) explains `RESTORE DATABASE`.

### `CLUSTER_RESTORE_IN_PROGRESS`

Class `User`. A database is being restored. The cluster restores one at a time, and that database can be neither dropped nor reopened meanwhile. Wait until `SHOW CLUSTER DATABASES` shows that the restore ended.

### `CLUSTER_RESTORE_IN_DOUBT`

Class `Cancellation`. Your statement ended, and the restore goes on. Do not run it again. The message names the restore's id, and `SHOW CLUSTER DATABASES` shows how it ends.

### `CLUSTER_RESTORE_REFUSED`

Class `User`. The servers with data refused the restore, or it was given up. None installed it, and the database keeps its data. The message names the code, and [event 1977](replication-events.md#event-1977) on the servers says more.

### `CLUSTER_RESTORE_NO_SPACE`

Class `ResourcePressure`. The leader's cluster directory needs room for two more copies of the backup's image. Free space, then repeat the statement.

### `CLUSTER_RESTORE_SPACE_UNKNOWN`

Class `Transient`. The leader started a moment ago and has not measured its free space yet. Repeat the statement shortly.

### `CLUSTER_RESTORE_ORIGIN_AHEAD`

Class `User`. The backup comes from a position that this cluster has not reached, as one of another cluster does. Restore a backup of this cluster. Or restore this one on a server outside the cluster, and [form a new cluster from it](backups.md).

## Exporting lost writes

[Recover writes a failover lost](lost-writes.md) explains `EXPORT CLUSTER ROLLBACK`. When it fails, it has written nothing.

### `ROLLBACK_FILE_NOT_FOUND`

Class `User`. The server you are connected to has no such file. `SHOW CLUSTER ROLLBACK` lists them in its column `File`.

### `ROLLBACK_FILE_UNREADABLE`

Class `Internal`. The file, or the part of it that holds the transaction, cannot be read. [Event 1973](replication-events.md#event-1973) says where and why.

### `ROLLBACK_TRANSACTION_NOT_FOUND`

Class `User`. The file holds no such transaction, or none of the database that `DATABASE` names.

### `ROLLBACK_TRANSACTION_NOT_EXPORTABLE`

Class `User`. The transaction cannot be written as a script. The message gives the reason, as [`NotExportableReason`](views.md#show-cluster-rollback) does. For `SETTLEMENT_UNCERTAIN` and `ANSWER_UNKNOWN`, add `INCLUDING UNCERTAIN`.

### `ROLLBACK_EXPORT_SPANS_DATABASES`

Class `User`. The file holds transactions of several databases, and a script runs in one. Export each with `DATABASE '<name>'`.

### `ROLLBACK_SETTLEMENT_UNKNOWN`

Class `Transient`. No leader could say how the transactions ended. Repeat the statement when the cluster has a leader.

### `ROLLBACK_EXPORT_TARGET_REFUSED`

Class `User`. The script cannot be written at this path. The folder must exist, outside the server's own directories, and the server must be able to write there. No file or link may have the name already. The message does not say which of these failed.

## Codes that every server knows

A cluster statement can also fail with these.

### `CANCELLED`

Class `Cancellation`. The statement was cancelled before anything was sent. Nothing ran.

### `INVALID_VALUE`

Class `User`. An argument is outside what its clause takes. Nothing ran. The usual cases:

- `STEP DOWN … FOR` takes a duration of up to `'1h'`.
- `SHOW CLUSTER LOG` takes a `LIMIT` of 1 to 1000 and a `FROM` of 1 or more.
- `SHOW CLUSTER EVENTS` takes a `LIMIT` of 1 to 2000 and a `SINCE` in ISO 8601.
- `DROP PRESERVED` takes the name that `SHOW CLUSTER PRESERVED` shows.
- `EXPORT CLUSTER ROLLBACK … TO` takes a full path without `.`, `..` or a separator at its end.
- An account whose name is longer than 1,024 bytes cannot run a cluster statement on another server.

[`INSUFFICIENT_PRIVILEGE`](../MqlReference/errors.md#insufficient_privilege), [`COLLECTION_NOT_FOUND`](../MqlReference/errors.md#collection_not_found), [`COMMIT_OUTCOME_UNKNOWN`](../MqlReference/errors.md#commit_outcome_unknown) and [`STATEMENT_DRAINED`](../MqlReference/errors.md#statement_drained) mean what they do on one server.

## See also

- [Cluster statements](statements.md) — the form of every statement, and what it answers
- [Health reasons](health.md) — look up why a server reports that it is not well
- [Cluster events](events.md) — look up an event that a message names
- [Errors](../MqlReference/errors.md) — every other code
