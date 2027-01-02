# Repair a server that stopped

Available in: **Mnemic Enterprise**, license capability `cluster`.

Find out why a server of a cluster stopped applying changes or stalled, and bring it back, most often by reinstalling it from the others.

The rest of the cluster goes on without the server as long as a majority of the voters is up. So take the time to read before you act, and keep the other servers running meanwhile.

## At a glance

| What you see | What it means | Go to |
|---|---|---|
| `SHOW CLUSTER STATUS` on the server has a `HaltCode`, and its health says `APPLY_HALTED` or `DIVERGED` | It halted: it could not apply a change, and stopped rather than skip it. | [A server halted](#a-server-halted) |
| Health says `NO_DATA_LEADER` | A witness leads, as no server with data can. | [Every server with data halted](#every-server-with-data-halted) |
| Health says `REINSTALLING` | It is repairing itself. | Wait, and [follow it](#reinstall-a-server) |
| Health says `REINSTALL_HELD` | Its repair waits for something. | [The reinstall waits](#the-reinstall-waits) |
| Health says `LOG_BACKLOG_HIGH` or `LOG_RETENTION_LIMIT` | Its log grows and fills the disk. | [The log keeps growing](#the-log-keeps-growing) |
| Health says `SNAPSHOT_QUARANTINED` | A snapshot on its disk is damaged. | [A damaged snapshot](#a-damaged-snapshot) |
| Health says `DRIVER_STALLED`, or the server ended with exit status 3 | Its disk or processor stopped answering. | [A server stalls](#a-server-stalls) |
| The server does not start, with exit status 2 | Its settings and its directories do not fit. | [A server's two directories](directories.md) |
| No server leads, and most of the voters are lost for good | The cluster lost its majority. | [Recover a cluster that lost its majority](break-glass.md) |
| The servers refuse each other's certificates | Their certificates do not lead to an authority the cluster trusts. | [Secure a cluster](security.md) |

Every other reason that `SHOW CLUSTER HEALTH` can give is in [Health reasons](health.md).

## Connect to one server

Many steps on this page run on the server that has the trouble. A session on a follower is handed on to the leader, also for a statement about the server itself, such as `ALTER SERVER RELEASE FORMAT LEVEL`. So ask for a session that stays, with `direct=true` and `set.cluster.route=local` in the URL:

1. On that server's machine, read the fingerprint of its certificate:

   ```sh
   curl http://127.0.0.1:5151/tls
   ```

2. Open the shell with it. The shell asks for the password of `sa`:

   ```sh
   mnemic-shell \
     "tcps://sa@localhost/?direct=true&set.cluster.route=local&fingerprint=<fingerprint>"
   ```

For the rows of one database, or a backup of it, add `-d` and its name, such as `-d shop`. In [a container](containers.md) the command is the same. `NodeId` in the answer of `SHOW CLUSTER STATUS` says which server you are on.

## A server halted

A halted server serves no reads, takes no writes and never leads. It goes on voting and storing the log, so the cluster keeps its majority.

1. [On that server](#connect-to-one-server), read why it halted:

   ```sql
   SHOW CLUSTER STATUS
   ```

   `HaltCode` names the reason, `HaltIndex` the position in the log, and `HaltReason` says more. The server logs the same as event `CLUSTER_APPLY_HALTED` ([1730](events.md#event-1730)), or `CLUSTER_DIVERGENCE_DETECTED` ([1731](events.md#event-1731)).

2. Look the code up in [Halt codes](#halt-codes). Some need a step of their own first.

3. Do what `HaltCure` says:

   | `HaltCure` | What to do |
   |---|---|
   | `reinstall` | The server reinstalls itself after 30 seconds. If it does not, [reinstall it](#reinstall-a-server). |
   | `reinstall-if-corroborated` | Restart the server. If it halts again at the same `HaltIndex` while the other servers went past it, [reinstall it](#reinstall-a-server). |
   | `none` | No reinstall helps. Clear the cause the code names, and restart the server. A server whose cause is gone goes on, and one whose cause remains halts again at once. |

The log writes the cures as `Reinstall`, `ReinstallIfCorroborated` and `None`.

If the server logs event [1730](events.md#event-1730) a second time after its first halt, it cannot apply changes to the cluster's membership either. Its cure is then `none`, whatever the first halt's was. Fix its storage and restart it.

## Every server with data halted

With a [witness](members.md) up, the cluster can lose every server that holds data and still have a leader: the witness. It takes no writes, and the health of each server says [`NO_DATA_LEADER`](health.md#no_data_leader). A halted server then has nobody to reinstall itself from, and waits as `NO_DATA_SOURCE`. Nothing is deleted.

1. **Restart each server that holds data, once.** A halt whose cause has passed does not come back. One healthy server is enough beside a witness: it takes the lead, and the others reinstall themselves from it.

2. **If one runs without a halt, but the cluster has no majority,** go on with [break-glass](break-glass.md).

3. **If all halt again, choose the one to go on with.** Read `HaltCode` and `VisibleIndex` in `SHOW CLUSTER STATUS` on [each server itself](#connect-to-one-server), after the restart of step 1:

   | `HaltCode` | What its databases are | What to do |
   |---|---|---|
   | `DIVERGED`, `LOG_GAP`, `COMMITTED_ENTRIES_LOST`, `COMMITTED_ENTRY_CONTRADICTED`, `APPLY_FAILED`, `INSTALL_NEEDS_WIPE` | Whole | Of these, take the server with the highest `VisibleIndex`. |
   | `SNAPSHOT_INSTALL_FAILED` | Whole, if the install changed nothing yet | Treat it like the row above. If the server refuses to leave, because an install was cut off, its databases are parts of two states: take another. |
   | `ENTRY_UNREADABLE` | Whole, up to its `VisibleIndex` | Do not go on below while a newer release may read the entry: install that release, and restart the server. If there is none, treat it like the first row. |
   | `CLUSTER_VERSION_ABOVE_BUILD`, `FORMAT_CEILING_BELOW_CUT`, `FORMAT_CEILING_NOT_RAISED`, `FORMAT_LEVEL_ABOVE_BUILD`, `METADATA_SAVE_FAILED`, `INSTALL_KEY_REFUSED`, `MASTER_COMMITS_HALTED`, `APPLY_OUT_OF_MEMORY` | Whole once the server goes on after a restart | Do not go on below. Clear the cause that [Halt codes](#halt-codes) names, and restart it. |
   | `CHANGESET_DIVERGED`, `PORTABLE_STATE_REFUSED`, `DATABASE_CHANGED_OUTSIDE_CLUSTER`, `ENGINE_QUARANTINED`, `MASTER_QUARANTINED`, `CONSISTENCY_MISMATCH`, `RESTORE_INSTALL_FAILED`, `UNKNOWN_DATABASE`, `HELD_FILE_DAMAGED`, `HELD_ENTRY_COMPACTED` | Partly in doubt | Take it only when there is no better one, and check its data. |
   | `INSTALL_INTERRUPTED` | Perhaps parts of two states | Never take it. |

   Whatever the code, a server whose databases may be parts of two states refuses to leave the cluster, and says so. It also refuses when [nothing can say it](directories.md#nothing-says-whether-an-install-was-cut-off). Never force it while a better copy or a backup is there.

   If none can be taken, [restore the cluster from a backup](backups.md#restore-the-whole-cluster).

4. **Stop every server, and copy the directories** of the one you chose to another disk.

5. **Have it [leave the cluster and form a new one](directories.md#this-server-holds-the-only-copy).** It leaves with the `cluster.data-dir` it has, and forms the new cluster with a new one. Keep the old one, since [the copies of earlier reinstalls](#the-copy-a-reinstall-keeps) lie in it. The server keeps its databases and users. Add the others to it anew. Set the cluster's [settings](settings.md) again, and make each [asynchronous collection](replication.md#asynchronous-collections) asynchronous again: in the new cluster, all are synchronous.

## Reinstall a server

A reinstall replaces the databases of a halted server with the leader's, together with the users, roles and grants. The server first keeps a copy of what it had, and catches up from the leader afterwards.

> [!CAUTION]
> Every database of the server is replaced, with any write that never reached the rest of the cluster. If its code is `DIVERGED` and your application uses asynchronous commits, [list and export the lost writes](lost-writes.md) first.

1. Start it, from a session with any server:

   ```sql
   ALTER CLUSTER REINSTALL NODE 'mnemic-2'
   ```

   `Outcome` in the answer says what happened:

   | `Outcome` | Meaning |
   |---|---|
   | `started` | The reinstall runs. |
   | `already-reinstalling` | One runs already. The other columns describe it. |
   | `forced` | One was waiting, and goes on because you gave `FORCE`. |
   | `not-needed` | The server is not halted. |

2. Follow it [on that server](#connect-to-one-server) with `SHOW CLUSTER STATUS`. `ReinstallPhase` goes through `waiting`, `pulling`, `receiving`, `installing` and `catching-up`, and is null once the server has caught up. `ReinstallHeld` has a value when the reinstall waits.

3. Check it. In the same session, `SHOW CLUSTER HEALTH` says `healthy`, and the log has `CLUSTER_STATE_MACHINE_REINSTALLED` ([1732](events.md#event-1732)).

### It reinstalls itself

By default a server whose cure is `reinstall` starts its own reinstall 30 seconds after it halted, at most three times in 24 hours. Three settings change that ([cluster settings](settings.md)):

| Setting | Default | Meaning |
|---|---|---|
| `cluster.recovery.auto-reinstall` | `diverged` | `diverged` reinstalls the halts whose cure is `reinstall`. `all` adds those whose cure is `reinstall-if-corroborated`. `off` leaves all to you. |
| `cluster.recovery.auto-reinstall-delay` | `30s` | How long the server waits first. |
| `cluster.recovery.auto-reinstall-limit` | `3` | How many reinstalls it makes by itself in 24 hours. |

### The reinstall waits

The server reports `REINSTALL_HELD`, and logs `CLUSTER_REINSTALL_HELD` ([1754](events.md#event-1754)), which says what lifts it. `ReinstallHeld` names the reason:

| `ReinstallHeld` | Why it waits | What to do |
|---|---|---|
| `NOT_CORROBORATED` | It is not known yet that the fault is this server's alone. A majority of the voters that hold data must have applied the change it failed on. | Wait, since it tries again by itself. With only two such voters there is never a majority without this one, so see [force it](#force-a-reinstall). |
| `OPERATOR_NEEDED` | The server does not reinstall this halt by itself. | Restart the server. If it halts again at the same place, run `ALTER CLUSTER REINSTALL NODE`. |
| `RATE_LIMITED` | It has reinstalled itself as often as it may in 24 hours. | Find out why it keeps halting. Then run `ALTER CLUSTER REINSTALL NODE`, which also starts the count again. |
| `INSTALL_FAILING`, `REINSTALL_LOOP` | Three attempts in a row failed, or the halt came back as the server caught up. | Find the cause, most often its storage, and fix it. Then run `ALTER CLUSTER REINSTALL NODE`. |
| `NO_SPACE` | The volume of `cluster.data-dir` has too little room. Event [1756](events.md#event-1756) gives the bytes free and needed. | Free room. It tries again by itself. |
| `PRESERVE_LIMIT` | The server holds as many copies of earlier states as it may. | [Drop one](#the-copy-a-reinstall-keeps), or run `ALTER CLUSTER REINSTALL NODE`, which drops the oldest. |
| `PRESERVE_WAITS` | A database is still opening, and the server copies its present state once it is open. | Wait. It goes on by itself, and a restart begins the opening again. |
| `PRESERVE_FAILED` | The copy of the present state could not be made, as when a file is damaged. The server tried up to five times, or once if the disk or the storage key refused it. Nothing is replaced. | Restart the server to try again, or [go on without the copy](#go-on-without-the-copy). |
| `STORAGE_KEY_MISMATCH` | The server lacks the storage key that the leader uses. | Add that key to its key file, below the keys it has, and restart it. Take none away, since its own files need them ([rotate the storage key](security.md#rotate-the-storage-key)). |
| `NO_DATA_SOURCE` | No server with data leads, so there is nothing to take. The server keeps what it has. | Bring a server with data back. It then goes on by itself. If [all of them halted](#every-server-with-data-halted), a forced reinstall does not help. |
| `NOT_CURABLE`, `STATE_LOST` | No reinstall repairs this server. | Follow its [halt code](#halt-codes), or [remove it and add it anew](#remove-a-server-and-add-it-anew). |

#### Force a reinstall

`FORCE` skips the question whether the fault is this server's alone. Use it only once you know that it is, because its data is replaced even if the leader's is the wrong one. Run it as `sa`, [on the server itself](#connect-to-one-server):

```sql
ALTER CLUSTER REINSTALL NODE 'mnemic-2' FORCE
```

If only one other voter holds data, `Detail` warns you: should the reinstall fail, no server can lead until this one has caught up.

#### Go on without the copy

> [!CAUTION]
> What the server held is lost for good after this, since no copy is kept of it.

Run it as `sa`, [on the server itself](#connect-to-one-server). `FORCE` alone does not do this:

```sql
ALTER CLUSTER REINSTALL NODE 'mnemic-2' WITHOUT PRESERVE
```

### The reinstall is refused

[`CLUSTER_REINSTALL_REFUSED`](errors.md#cluster_reinstall_refused) names the reason:

- **The server leads.** Move leadership away first, with `ALTER CLUSTER TRANSFER LEADERSHIP TO` another server, and ask again.
- **The server is a witness.** It holds no databases to reinstall.
- **The server was removed from the cluster.** [Add it anew](#remove-a-server-and-add-it-anew).
- **The server lost entries it had confirmed.** [Remove it and add it anew](#remove-a-server-and-add-it-anew).
- **No reinstall cures the halt**, as its cure is `none`. Fix the cause and restart the server. If the message says `MASTER_STATE_NOT_CARRIED`, the fault is in the server's own database. If a restart does not help, remove the server and add it anew.

### The copy a reinstall keeps

Before a reinstall replaces anything, the server saves what it had to `preserved/<time>-<code>/` in its `cluster.data-dir`, and logs `CLUSTER_STATE_PRESERVED` ([1755](events.md#event-1755)). Nothing uses the copy again. It is there to find out what went wrong.

List the copies of every server that holds data, or of one with `ON NODE`:

```sql
SHOW CLUSTER PRESERVED ON NODE 'mnemic-2'
```

`Name` and `Bytes` say what it is called and how large it is. `Complete` and `Readable` say whether it is whole, and whether the server has the keys to read it. `HeldEntriesOmitted` is true when it lacks changes the server had received and not applied. A server that could not be asked has a row with the reason in `Error`.

To drop one now, run this as `sa`, [on the server itself](#connect-to-one-server):

> [!CAUTION]
> The copy is deleted at once and cannot be brought back.

```sql
ALTER CLUSTER DROP PRESERVED '20261218T101500Z-APPLY_FAILED' ON NODE 'mnemic-2'
```

- **How many.** A server keeps three, `cluster.recovery.preserved-limit`. A reinstall you ask for drops the oldest when there are more, and one that the server starts itself waits as `PRESERVE_LIMIT`. When you lower the limit, the server drops the oldest beyond it at its next start.
- **How long.** Seven days, `cluster.recovery.preserved-retention`. The newest copy stays whatever its age. Each drop is logged as `CLUSTER_PRESERVED_COPY_DROPPED` ([1759](events.md#event-1759)).
- **Room.** A reinstall needs room for the copy, for the snapshot it receives, for twice the snapshot's largest file, and `cluster.recovery.min-free-space` (1 GiB) beyond that, all on the volume of `cluster.data-dir`.
- **Keys.** A copy stays under the storage key it was written with. Keep an old key on the server until the copies under it are gone. Event [1767](events.md#event-1767) names a copy whose key is missing.
- **Changing these three settings** takes a restart of the server.

## Remove a server and add it anew

Do this when no reinstall helps. The server comes back as a new one and takes everything from the leader.

> [!CAUTION]
> The server's own copy of the data is gone after step 4. If its code is `COMMITTED_ENTRY_CONTRADICTED` or `COMMITTED_ENTRIES_LOST`, it may hold the only copy of some writes. Move its directories away in step 4 rather than empty them.

1. On the leader, remove it:

   ```sql
   ALTER CLUSTER REMOVE MEMBER 'mnemic-2'
   ```

2. Stop the server.

3. Move `preserved` and `rollback` out of its `cluster.data-dir`, if you want to keep them.

4. Empty its `cluster.data-dir` and its data directory.

5. Give it a new `cluster.node-id`, which no server of the cluster has ever had, and [a certificate for that id](security.md).

6. Start it. It joins, takes a snapshot from the leader and becomes a voter once it has caught up.

[Add, replace and remove servers](members.md) says more about each step.

## Halt codes

Find the `HaltCode` of your server here. Where a row says "reinstall it", follow [Reinstall a server](#reinstall-a-server). With the cure `reinstall` the server does it by itself, unless you turned that off.

| Code | Cure | What happened, and what to do |
|---|---|---|
| <a id="apply_failed"></a>`APPLY_FAILED` | `reinstall-if-corroborated` | A change failed on an error that the reason names. It may have been passing, as a full disk is. Clear the cause and restart the server. If it halts again at the same place, reinstall it. |
| <a id="apply_out_of_memory"></a>`APPLY_OUT_OF_MEMORY` | `none` | The server ran out of memory at the same change ten times over some minutes, as it applied the change or took it in. Or it ran out once in its own database, or in a step it cannot repeat, such as dropping a database or a write to its journal. Its data is whole. Restart it. If it stops so again, give it more memory and restart it. [Large transactions](replication.md#large-transactions) says how much one change needs. Do not reinstall it: that gives it no more memory. |
| <a id="changeset_diverged"></a>`CHANGESET_DIVERGED` | `reinstall-if-corroborated` | A change does not fit the server's data, so its copy differs from the leader's. Event [1905](replication-events.md#event-1905) names the database. Restart the server. If it halts again at the same place, reinstall it. |
| <a id="cluster_version_above_build"></a>`CLUSTER_VERSION_ABOVE_BUILD` | `none` | The cluster was upgraded past what this server's release supports. Install the release the other servers run, and restart it ([upgrades](upgrades.md#go-back-to-the-previous-release)). |
| <a id="committed_entries_lost"></a>`COMMITTED_ENTRIES_LOST` | `none` | The server's disk lost entries of the log that were already committed. Its databases may hold the only copy of some of them. **Clear no directory yet.** Find out which servers hold the confirmed writes, and then [remove this server and add it anew](#remove-a-server-and-add-it-anew). |
| <a id="committed_entry_contradicted"></a>`COMMITTED_ENTRY_CONTRADICTED` | `none` | Another voter's log contradicts an entry this server has committed. One of the two lost confirmed writes, and this server may hold the only copy. Do as for `COMMITTED_ENTRIES_LOST`. |
| <a id="consistency_mismatch"></a>`CONSISTENCY_MISMATCH` | `reinstall` | The [consistency check](consistency-check.md#one-server-is-wrong) found that this server's copy differs from the majority's. With the detail `INDEX_DAMAGED`, a disk damaged an index, which event [1992](replication-events.md#event-1992) names. Check the disk, and reinstall it. |
| <a id="database_changed_outside_cluster"></a>`DATABASE_CHANGED_OUTSIDE_CLUSTER` | `reinstall` | Something changed a database while the server was down, or replaced its files. Event [1941](replication-events.md#event-1941) or 1916 names it. The server reinstalls itself from the leader, and waits without another event while there is none. The changed state is in [the copy it keeps](#the-copy-a-reinstall-keeps) ([writes from outside](directories.md#writes-from-outside-the-cluster)). |
| <a id="diverged"></a>`DIVERGED` | `reinstall` | The server holds writes the cluster did not commit, as an old leader can after a failover. They are kept in `rollback`. [List them](lost-writes.md) if you use asynchronous commits, and reinstall it. If the reason says that the log aborted a commit, most of the other servers lost a saved change from their disks. Check those disks. That change is in [the copy the reinstall keeps](#the-copy-a-reinstall-keeps). If every other server with data is lost for good, do not reinstall it: [start it by force](break-glass.md), and it keeps the change. |
| <a id="engine_quarantined"></a>`ENGINE_QUARANTINED` | `reinstall-if-corroborated` | A database is quarantined, as for damaged files. `ALTER ENGINE RESUME` does not clear the halt. Restart the server. If it halts again at the same place, reinstall it, and check its disk. When only a lack of memory was behind it, the server opens the database again by itself, and halts at the tenth time in a row: then restart it and give it more memory. |
| <a id="entry_unreadable"></a>`ENTRY_UNREADABLE` | `none` | The server's release cannot read an entry the cluster committed. Install the release the other servers run, and restart it. |
| <a id="format_ceiling_below_cut"></a>`FORMAT_CEILING_BELOW_CUT` | `none` | The server's write format is held at level 1, so it cannot install the leader's snapshot. Run `ALTER SERVER RELEASE FORMAT LEVEL` as `sa`, [on the server itself](#connect-to-one-server), and restart it. |
| <a id="format_ceiling_not_raised"></a>`FORMAT_CEILING_NOT_RAISED` | `none` | The cluster's format level rose, and the server could not save the new level. Fix the storage of its data directory, and restart it. If that fails the same way, the server stops with event [1530](events.md#event-1530), which names this code. |
| <a id="format_level_above_build"></a>`FORMAT_LEVEL_ABOVE_BUILD` | `none` | The cluster's format level is above what this server's release writes. Do as for `CLUSTER_VERSION_ABOVE_BUILD`. |
| <a id="held_entry_compacted"></a>`HELD_ENTRY_COMPACTED` | `reinstall` | A database that was behind needed an entry that the log has dropped. This is a fault in Mnemic. Reinstall the server, and send Mnemic the event. |
| <a id="held_file_damaged"></a>`HELD_FILE_DAMAGED` | `reinstall` | A file of changes that waited to be applied is damaged on the disk. The cluster holds all of them. Reinstall the server, and check its disk. |
| <a id="install_interrupted"></a>`INSTALL_INTERRUPTED` | `reinstall` | The server went down while it installed a snapshot, and the snapshot is gone. Reinstall it. |
| <a id="install_key_refused"></a>`INSTALL_KEY_REFUSED` | `none` | The server's storage key or archive key is not the cluster's. Event [1921](replication-events.md#event-1921) names the setting, `MNEMIC_STORAGE_KEY_FILE` or `MNEMIC_ARCHIVE_KEY_FILE`. Add the other servers' keys to the file it names, below the keys it has, and restart it. Take none away. |
| <a id="install_needs_wipe"></a>`INSTALL_NEEDS_WIPE` | `reinstall` | The server's own database is newer than the snapshot it received, which would undo changes. Nothing was changed. Reinstall it. |
| <a id="log_gap"></a>`LOG_GAP` | `reinstall` | The server's databases need entries that its log has dropped, and no snapshot on its disk covers them. Reinstall it. |
| <a id="master_commits_halted"></a>`MASTER_COMMITS_HALTED` | `none` | The server's own database stopped committing, as after a failed write to its log. Fix the cause, such as the free space of its data directory, and restart it. |
| <a id="master_quarantined"></a>`MASTER_QUARANTINED` | `none` | The server's own database is quarantined, for damage or because the audit failed while the server is set to stop then. The server's log names the cause. Fix it and restart the server. If it halts again at the same place, [remove it and add it anew](#remove-a-server-and-add-it-anew). |
| <a id="metadata_save_failed"></a>`METADATA_SAVE_FAILED` | `none` | The server could not save the cluster's membership in `cluster.data-dir`. Fix its storage, such as free space or permissions, and restart it. |
| <a id="portable_state_refused"></a>`PORTABLE_STATE_REFUSED` | `reinstall-if-corroborated` | The server could not take a change of users, roles or grants, because its own differ from the leader's. Event [1924](replication-events.md#event-1924) names the plugin that refused. Restart the server. If it halts again at the same place, reinstall it. |
| <a id="restore_install_failed"></a>`RESTORE_INSTALL_FAILED` | `reinstall` | The cluster [restored a database](backups.md#restore-one-database), and this server could not install it. Fix what `HaltReason` names, such as the disk, and restart the server. If it halts again at the same place, reinstall it. Until then a reopen of that database is refused with `CLUSTER_RESTORE_IN_PROGRESS`. |
| <a id="snapshot_install_failed"></a>`SNAPSHOT_INSTALL_FAILED` | `reinstall` | Installing a snapshot failed. Event [1728](events.md#event-1728) names the kind of error. Check the server's storage, and reinstall it. |
| <a id="unknown_database"></a>`UNKNOWN_DATABASE` | `none` | A change is for a database the server does not hold, as when its files were removed. Event [1917](replication-events.md#event-1917) gives the database's id. [Remove the server and add it anew](#remove-a-server-and-add-it-anew). |

A halt can carry a second code, the detail, which says what failed underneath. It is `UNCLASSIFIED` when the error had no code. Three codes have details of their own:

| Code | Detail | Meaning |
|---|---|---|
| `ENTRY_UNREADABLE` | `HOST_OPERATION` | A create or a drop of a database that the server cannot apply. |
| `ENTRY_UNREADABLE` | `DATA_PARTS_MISSING` | The parts of a large transaction did not all arrive in order. |
| `ENTRY_UNREADABLE` | `CHANGE_SET_UNREADABLE`, `ENTRY_MALFORMED`, `ENTRY_NOT_APPLIED` | The server cannot decode the change, cannot read the entry, or does not apply its kind. |
| `APPLY_FAILED` | `COMMIT_ORIGIN_UNREADABLE` | The server's own database cannot say how far it is saved. A restart reads it again. |
| `RESTORE_INSTALL_FAILED` | `RESTORE_ORIGIN_MISMATCH` | The restored database stands at another position than the cluster decided. |

A single database that stops committing, as after a failed write to its log, does not halt the server. Its commits are refused with `REPLICATION_UNAVAILABLE`, which clients send again. The server reopens the database by itself, which ends its sessions, and applies what it missed. Events [1903](replication-events.md#event-1903) and [1904](replication-events.md#event-1904) report it.

## The log keeps growing

A server keeps its log from the first change it has not applied and saved. So the log grows when the server is halted, when a transaction stays open for long, or when a database cannot keep up. `LogBacklogBytes` in `SHOW CLUSTER STATUS` and the metric `mnemic_cluster_log_backlog_bytes` show how much it holds.

| Health | At the default settings | What to do |
|---|---|---|
| `LOG_BACKLOG_HIGH`, event [1650](events.md#event-1650) | Above 512 MiB | Find what holds the log: a halt, whose code the event names, an open transaction, or a database that lags (event [1970](replication-events.md#event-1970)). A server that still catches up after a reinstall needs nothing. It clears below half, with event [1651](events.md#event-1651). |
| `LOG_RETENTION_LIMIT`, event [1652](events.md#event-1652) | Above 4 GiB, and the server may not drop any of it | Watch the free space of the volume, and clear the reason below. It clears below half, with event [1658](events.md#event-1658). |

Event [1652](events.md#event-1652) gives one of these reasons:

| Reason | What to do |
|---|---|
| `NOT_HALTED` | The server is healthy and something holds its log. End the open transaction, or find the database that lags. |
| `NOT_CURABLE_BY_REINSTALL` | The server is halted with a cure of `none`. Clear the cause and restart it. |
| `FLOOR_TOO_LOW` | The other servers have not saved far enough either, as when two of three halted at the same change. Repair the others. |

**A halted server gives up its log.** When a follower is halted with a cure of `reinstall` or `reinstall-if-corroborated`, and its log passes 4 GiB, it drops what the other servers have applied. It logs `CLUSTER_REPLAY_HOLD_RELEASED` ([1653](events.md#event-1653)), and `ReplayHoldReleased` in its status is true. When its volume is low on space, it does so earlier.

It goes on voting. But from then on a restart does not cure it, and only a reinstall does, which then needs no `FORCE`. So restart a server whose halt may have been passing, such as `APPLY_FAILED` from a full disk, before event [1653](events.md#event-1653).

A halt with the cure `none` never gives up the log, since a restart is what cures it: `APPLY_OUT_OF_MEMORY`, `CLUSTER_VERSION_ABOVE_BUILD`, `ENTRY_UNREADABLE`, `FORMAT_CEILING_NOT_RAISED`, `FORMAT_LEVEL_ABOVE_BUILD`, `METADATA_SAVE_FAILED` and the others. Neither do `COMMITTED_ENTRIES_LOST` and `COMMITTED_ENTRY_CONTRADICTED`, whose log may hold the only copy of a write.

The limits follow two settings. With M the larger of `cluster.snapshots.log-size-threshold` and `cluster.replication.max-held-bytes`, both 256 MiB by default, the first is 2 × M, and the second the larger of 4 GiB and 4 × M.

## A damaged snapshot

A server that finds a snapshot damaged on its own disk does not stop. It sets the snapshot aside, logs `CLUSTER_SNAPSHOT_QUARANTINED` ([1660](events.md#event-1660)), and uses an older one where it can (`CLUSTER_SNAPSHOT_FALLBACK_USED`, [1661](events.md#event-1661)). Nothing is lost. For a day it reports `SNAPSHOT_QUARANTINED` and is degraded.

1. Check the server's disk. Such damage is what a failing disk does.
2. If more snapshots are set aside, move the server to other storage. `mnemic_cluster_snapshot_quarantined_total` counts them. [Remove it and add it anew](#remove-a-server-and-add-it-anew) there.
3. To look at the damaged file, find it in `snapshots` in `cluster.data-dir`, with a name that ends in `.broken`. It is deleted after a day, or at once when the volume is low on space.

If the server has no usable snapshot left at its start and needs one, it halts with `LOG_GAP`. Reinstall it. An encrypted snapshot that someone changed is no damage: the server then stops.

## A server stalls

A server stalls when its disk stops answering a write, or when its process gets no processor time. It notices by itself within an election timeout.

- It refuses new writes and current reads, so your clients try another server.
- It reports `DRIVER_STALLED`, is not ready, and logs `CLUSTER_DRIVER_STALLED` ([1795](events.md#event-1795)) with how long it was stuck. `mnemic_cluster_driver_stalled` is 1.
- If it led, the others elect a new leader, and the cluster goes on taking writes.

When the stall ends, the server goes on by itself and logs `CLUSTER_DRIVER_RESUMED` ([1796](events.md#event-1796)). If stalls come back, look at the server's disk, its processor and the host it runs on. A virtual machine or container that is paused as a whole is no stall, and goes on when it resumes.

### The disk does not answer

When a write to the disk takes longer than `cluster.storage.max-sync-duration`, the server gives up. That is 20 seconds by default, or four election timeouts if that is longer. It logs `CLUSTER_STORAGE_STALLED` ([1797](events.md#event-1797)) at Critical, reports `STORAGE_STALLED`, and ends its process at once with exit status 3. It closes no database first, since that would wait for the same disk. Nothing committed is lost.

1. Check the disk and the volume. The event names what was waiting. `DatabaseWrite` means the log of the database it names.
2. When the disk answers again, start the server, unless systemd has done so already. It recovers each database from its log.
3. If the process does not end, kill it. A write that is stuck in the operating system can delay the end.
4. If the disk is known to pause for longer, raise `cluster.storage.max-sync-duration`. It must be at least four election timeouts.

A disk that is slow but completes its writes never makes a server give up. If the server cannot write event [1797](events.md#event-1797) because its log is on the same disk, its stop request, event [1530](events.md#event-1530), says so. Event [1799](events.md#event-1799) warns that a database's writes are not watched.

A server whose work stops for as long without waiting for the disk ends the same way, with `RAFT_FAILED` (event [1764](events.md#event-1764)).

## See also

- [Health reasons](health.md) — every reason that `SHOW CLUSTER HEALTH` gives.
- [A server's two directories](directories.md) — why a server refuses to start, and what to do when a disk is lost.
- [Recover writes a failover lost](lost-writes.md) — list and export them before you reinstall a server.
- [Recover a cluster that lost its majority](break-glass.md) — start again from one server.
- [Add, replace and remove servers](members.md) — put a new server in a broken one's place.
- [Cluster events](events.md) — every event this page names by its number.
