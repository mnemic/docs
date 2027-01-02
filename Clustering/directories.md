# A server's two directories

Available in: **Mnemic Enterprise**, license capability `cluster`.

Know what the two directories of a cluster server hold, and what to do when one is lost or the server leaves.

## At a glance

| Directory | What it holds | In [Set up a cluster](setup.md) |
|---|---|---|
| The server's data directory, `--data-dir` | The databases, and the server's own, `_master`. It also records which server of which cluster it is. | `/var/lib/mnemic/server` |
| `cluster.data-dir` | The server's part in the cluster: its votes, its log and its snapshots. | `/var/lib/mnemic/cluster` |

The two belong together, and a server needs both. Every start compares them first. If they do not fit, the server refuses to start with exit status 2, says which setting to look at, and changes nothing. It never forms a second cluster or takes writes on its own because a directory is missing.

- **Keep `cluster.data-dir` on a local disk**, never on a network file system.
- **Give each server its own**, also when two run on one machine.
- **Back up the databases, not these directories** ([back up a cluster](backups.md)).

## The server refuses to start

Read the last line of its log. It names the directory or the setting. Most often a volume is not mounted, or a path is wrong: put that right and start the server again.

This table is for a server that is in a cluster. What a start does with a new server or a single one, by its settings and its license, is in [What a start does](setup.md#what-a-start-does).

| Its data directory | `cluster.data-dir` | The start |
|---|---|---|
| Its own | Its own, as its last stop left it | Runs, whatever `cluster.bootstrap` says. |
| Its own | Empty, missing or incomplete | Refused. Mount the volume, or [go on without it](#go-on-after-clusterdata-dir-is-lost). |
| Its own | An older copy of its own | Refused, since a server that goes back could vote twice. Put the current one back. |
| Its own | Another server's | Refused. Name the server's own. |
| An older copy of its own | Its own, as its last stop left it | Runs, finds its databases behind and halts. With other servers up, it [reinstalls itself](recovery.md#reinstall-a-server). |
| Released with `--release-required-plugin` | Its own | Refused, since a server without the add-on may have written to it. [Go on without it](#go-on-after-clusterdata-dir-is-lost). |
| New, or of a server that left its cluster | Another server's | Refused, also with the cluster turned off. Name that server's own data directory, or another `cluster.data-dir`. |
| Its own, from a first start that was cut off | Whatever that start wrote | Goes on, and forms its cluster or joins. |

A server without the add-on refuses the data directory of a cluster server too, so a missing add-on never opens the databases beside the cluster. `--check-config` does not open the data directory, so it finds few of these cases.

### Another process holds the directory

A server locks the file `LOCK` in its `cluster.data-dir` while it runs. A second one on the same directory is refused with "The cluster directory '<dir>' is in use by another node process: its LOCK file is held."

- Stop the other process, or give each server its own directory.
- A `LOCK` file left after a crash does no harm. The next start takes it over. Do not delete it while a server runs.
- "The cluster directory '<dir>' cannot be locked" means that the file system has no working locks. Use a local volume, and do not set `DOTNET_SYSTEM_IO_DISABLEFILELOCKING`.

## Go on after `cluster.data-dir` is lost

If the volume is gone for good, the server cannot come back as it was, since its votes and its log are lost. What to do depends on whether other servers hold the data.

### Other servers hold the data

The server joins them as a new one, and takes the cluster's databases in place of its own.

> [!CAUTION]
> The databases on this server are deleted as it joins. Check first that another server leads and holds them.

1. On the leader, remove the lost server:

   ```sql
   ALTER CLUSTER REMOVE MEMBER 'mnemic-2'
   ```

2. Give the server a new `cluster.node-id`, and [a certificate for it](security.md).

3. In its settings, name the other servers in `cluster.seeds`, set `cluster.bootstrap: false`, and name an empty `cluster.data-dir`.

4. Let it give up its own databases:

   ```yaml
   cluster:
     join:
       discard-local-databases: true
   ```

5. Start it. Once it has joined, take `discard-local-databases` out again.

### This server holds the only copy

This is so when it was the only one that held data, as beside a witness. It leaves the cluster, and forms a new one from its databases.

1. Start it once with `cluster.enabled: false` and `cluster.leave: true`. If it refuses to leave, it asks you to confirm that its databases [may not be whole](#nothing-says-whether-an-install-was-cut-off). Once it started, it is a single server, with everything its databases held. A change that was in its log and not in its databases yet is lost.
2. Look at your data, and [back it up](../backup-restore.md).
3. Stop every other machine of the old cluster, the witness too, and empty both directories on each. While one that still belongs to the old cluster answers, this server refuses to form a new one.
4. On this server, set `cluster.enabled: true`, `cluster.leave: false`, `cluster.bootstrap: true`, and an empty `cluster.data-dir`. Start it, and then the others. It waits until its seeds answer, forms a new cluster, and they join it.
5. Take `cluster.bootstrap: true` out again. The new cluster knows nothing of the old one's own settings: set them again with [`ALTER CLUSTER SET`](settings.md), and make each [asynchronous collection](replication.md#asynchronous-collections) asynchronous again.

## Go on after the data directory is lost

A server that lost its databases is a new server.

1. On the leader, remove it with `ALTER CLUSTER REMOVE MEMBER`.
2. Give it a new `cluster.node-id`, a certificate for it, and an empty `cluster.data-dir` too.
3. Start it. It joins and takes every database from the leader.

## Put a directory back

You can put directories back only as a pair, whole, and as the server's last stop left them. That fits a move to another machine. Otherwise go on without them, as above.

> [!WARNING]
> Never put back a copy that was made while the server ran, an older copy, or single files. The server cannot always tell them from the right ones. It may vote again on what it voted before, until a leader finds that confirmed entries are missing and stops it with `CLUSTER_STATE_LOST` ([1765](events.md#event-1765)). In a cluster of one server nothing notices.

If a start names a file whose format it cannot read, an older release is reading what a newer one wrote. Nothing is damaged. Start the newer release, and discard nothing.

## Writes from outside the cluster

The databases of a cluster change through the cluster alone. Never put an old backup or another server's file in place of a database, and never open one with another tool.

If something did change one while the server was down, the server halts at its next start with [`DATABASE_CHANGED_OUTSIDE_CLUSTER`](recovery.md#halt-codes). It then reinstalls itself from the leader, and keeps the changed state [in a copy](recovery.md#the-copy-a-reinstall-keeps). If you want what was written there, write it again through the cluster.

A single commit is enough. When it is not clear who made it, the server has the leader compare the database at once (events [1948](replication-events.md#event-1948) and [1951](replication-events.md#event-1951)). A server that alone holds the data keeps what was added, and logs event [1949](replication-events.md#event-1949). When its databases hold less than it left, as after an old backup, it halts as well. Then stop it, put back the files it last ran with, and start it. Without those files, [go on from what it has](#this-server-holds-the-only-copy).

## Leave a cluster

To run a server on its own again, with the databases it holds, have it leave. Only turning `cluster.enabled` off does not do that. The server then refuses to start with "Mnemic Enterprise refused to start: cluster.enabled is false, but cluster.data-dir '<dir>' holds the state of a cluster member", since it would take writes the cluster never sees.

The same refusal comes when `MNEMIC_ENTERPRISE_CONFIG` is not set or names the wrong file. If the server is to stay in the cluster, give it back its settings.

> [!CAUTION]
> A server that left never takes part in its cluster again. To use the machine there later, you add it as a new server.

1. Stop the server.

2. Set both of these, and leave `cluster.data-dir` as it is:

   ```yaml
   cluster:
     enabled: false
     leave: true
   ```

3. Start it. It logs `ENTERPRISE_CLUSTER_LEFT` ([1533](events.md#event-1533)) and runs as a single server. Later starts need no `leave`.

4. On the leader, remove it from the cluster too:

   ```sql
   ALTER CLUSTER REMOVE MEMBER 'mnemic-3'
   ```

   Until you do, the cluster still counts its vote, so a cluster of three can lose no other server.

If `cluster.data-dir` is lost or damaged, the server [may ask you to confirm](#nothing-says-whether-an-install-was-cut-off) that it leaves. It then logs `ENTERPRISE_CLUSTER_LEFT_UNRECORDED` ([1534](events.md#event-1534)). Take `cluster.leave` out of its settings after that, and `cluster.data-dir` too, unless the server forms or joins a cluster again. For that, `cluster.data-dir` must name an empty directory, since the server refuses to start on what is left of the old one. Should the directory turn up again, delete it and start no server on it.

`cluster.leave: true` is refused together with `cluster.enabled: true`, and without `cluster.data-dir`.

**To make the machine part of the cluster again**, set `cluster.enabled: true` and take `cluster.leave` out. Name an empty `cluster.data-dir`, give it a new `cluster.node-id` and [a certificate for it](security.md), and set `cluster.join.discard-local-databases: true` where it holds databases.

### An install was cut off

A server that stops while it installs a snapshot holds databases that may be parts of two states. It then refuses to leave, changes nothing, and names the snapshot: "cluster.leave: the install of the snapshot at 1042 (term 7) was cut off".

- **If the refusal says so, start it once as a member,** with `cluster.enabled: true` and without `cluster.leave`. It finishes the install, or takes a new snapshot from the cluster. Then it can leave. This start needs a valid license. The refusal leaves this step out where such a start is refused too.
- **Otherwise,** go on with another server that holds the data, or [restore a backup](backups.md#restore-the-whole-cluster).
- **Only if there is no other copy of the data,** set `cluster.recovery.force-leave` to the number that the refusal names, beside `cluster.leave: true`. The server leaves with its databases as they are, and logs `ENTERPRISE_CLUSTER_LEFT_UNFINISHED` ([1537](events.md#event-1537)). Check every database before you use it.

### Nothing says whether an install was cut off

The server also refuses when its cluster state is so damaged that nothing can say whether an install was cut off. This is so when the part of `cluster.data-dir` that would say it is damaged or missing. It is also so when the directory is lost or empty, does not say which server it is of, or is under another storage key. The refusal says what is wrong. Other damage in the directory does not matter: the server then leaves, or names the snapshot as above.

- **If the directory is elsewhere,** or its volume is not mounted, put it back whole and start again.
- **Otherwise,** go on with another server that holds the data, or restore a backup.
- **Only if there is no other copy of the data,** confirm it with the word `damaged-state`, beside `cluster.leave: true`:

  ```yaml
  cluster:
    recovery:
      force-leave: damaged-state
  ```

  The server leaves and logs the same event, [1537](events.md#event-1537). If it never halted, its databases are most likely whole. Check them all the same.

The word never confirms an install that is known to be cut off, and a number never confirms damaged state. `0` is refused. A witness holds no data, so you can confirm it at once.

A server whose first start failed, before its cluster was formed, is not asked. Nor is a server that you [restored from a backup](backups.md#restore-the-whole-cluster) into empty directories, since it holds none of its databases yet. A server that you start without Mnemic Enterprise after `--release-required-plugin` cannot ask. Check the databases yourself if such a server had halted.

### Without the add-on

If you have the add-on no more, the server itself can open the data directory once you release it. Take `MNEMIC_REQUIRED_PLUGINS` and `MNEMIC_TRUSTED_SESSION_PLUGINS` out of `/etc/mnemic/server.env`, since they name the add-on. Then run this while no server runs:

> [!CAUTION]
> The server never left its cluster this way, and can never go back to it.

```sh
runuser -u mnemic -- \
  dotnet /opt/mnemic/Mnemic.Server.dll \
  --data-dir /var/lib/mnemic/server \
  --release-required-plugin 6d1f8a3c-2b47-4e0e-9c55-1f7d0b8e4a21
```

The cluster still counts the server's vote until you [remove it](members.md#remove-a-server) on the leader. With the add-on installed again, put the two lines back into `server.env`. The server then refuses to start until `cluster.leave` has it leave.

## See also

- [Repair a server that stopped](recovery.md) — reinstall a server from the others.
- [Add, replace and remove servers](members.md) — join a new server, step by step.
- [Back up and restore a cluster](backups.md) — start over from backups when every server is lost.
- [Recover a cluster that lost its majority](break-glass.md) — go on from one server that is left.
