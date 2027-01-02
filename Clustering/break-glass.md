# Recover a cluster that lost its majority

Available in: **Mnemic Enterprise**, license capability `cluster`.

Start a cluster again from one server when most of its voters are gone for good, and reset a lost root password.

## Is this the right page?

A cluster without a majority of its voters takes no writes. Most often that ends by itself: start the servers that are down, and the cluster goes on with nothing lost.

Use the recovery below only when both are true:

- More than half of the voters are gone for good, with their disks destroyed or their machines lost.
- At least one server that holds the databases is left, and has not halted.

If every server with data has halted, see [Repair a server that stopped](recovery.md#every-server-with-data-halted).

If no server is left, [restore the whole cluster from backups](backups.md#restore-the-whole-cluster).

## Start again from one server

You start one server that is left as the only voter of its cluster, and add the others to it anew.

> [!CAUTION]
> This cannot be undone. Writes that this server does not know to be committed are gone from the databases, even if your applications were told that they succeeded. Those that only the lost servers held are gone for good. Those that this server has in its log go to the folder `rollback`, and you can [write them again](lost-writes.md). Every other server of the old cluster is removed from it for good.

1. **Make sure that the lost servers cannot come back.** Wipe their disks, or take their machines off the network for good.

2. **Stop every server that is left**, in the ordinary way, so that each saves how far its log was committed. Do not kill them.

3. **Read what each of them holds.** On each server that holds databases, add its own `cluster.node-id` to its settings, and change nothing else:

   ```yaml
   cluster:
     recovery:
       force-single-voter: mnemic-2
   ```

   Start it. It refuses to start, with exit status 2, changes no log, metadata or database, and writes its plan to its log, which `journalctl -u mnemic` shows:

   ```text
   Forced recovery would keep the log through index K (term tK),
   discard N entries (K+1 to L) into rollback/, and remove members [S]. …
   ```

   Write down K, the last position its databases hold, and tK, the term.

   If the plan names a snapshot, the server received it from the old cluster and never installed it. It can hold writes that no other server has left, and the recovered cluster does not have them.

4. **Choose the server to go on with.** Take the one with the highest term. Among servers with the same term, take the one with the highest K. It holds the most of what the cluster had committed. Take `force-single-voter` out of the settings of all the others, and leave them stopped.

5. **Start the chosen server** with its K as the confirmation:

   ```yaml
   cluster:
     recovery:
       force-single-voter: mnemic-2
       force-keep-through: 1042
   ```

   It keeps its log through that position, and moves what comes after to `rollback` in its `cluster.data-dir`, with a copy of the writes before it whose outcome it does not know and which its databases are not known to hold. Every snapshot the plan named goes to `preserved/<time>-FORCED_RECOVERY/` there. It removes every other server from the cluster. It logs `CLUSTER_FORCED_SINGLE_VOTER` ([1783](events.md#event-1783)) with all of this, and then leads and serves. Its databases keep a change they hold even where the old cluster aborted it, and event [1952](replication-events.md#event-1952) names each such database.

   Copy a snapshot in `preserved` away if it can hold writes you miss. It counts towards `cluster.recovery.preserved-limit`, and is deleted in its turn as every preserved copy is.

6. **Check your data** on it, [look for confirmed writes](lost-writes.md#list-the-lost-writes) in what went to `rollback`, and [back it up](backups.md#take-a-backup).

7. **Take both settings out** before its next start. With `force-single-voter` still set, the next start is refused.

8. **Add the other machines as new servers**, one after another. For each one, change its settings and start it:

   - Give it a new `cluster.node-id` and [a certificate for it](security.md).
   - Name the recovered server in `cluster.seeds`, an empty `cluster.data-dir`, and no `cluster.bootstrap`.
   - Set `cluster.join.discard-local-databases: true`, since it still holds the databases of before. They are deleted as it joins.
   - Start it, and wait until `SHOW CLUSTER MEMBERS` lists it as `voter`. Then take `discard-local-databases` out again.

If the server goes down during step 5, start it again. It completes the recovery, with the settings or without.

A server of the old cluster that comes back after all is refused as `REMOVED` once it reaches the recovered one. Do not rely on that in place of step 1: lost voters that come back together and are a majority of the old cluster can elect a leader and take writes of their own. Stop them at once. The recovered server does not know of them, and reports itself healthy. Once they reach it they stop, but the writes they took are on them alone. To read those, [start one of them by itself](directories.md#this-server-holds-the-only-copy).

### The recovery is refused

The message names `cluster.recovery.force-single-voter` and the reason, and no log, metadata or database changes.

| Reason | What to do |
|---|---|
| The server is a witness, or has no data. | Choose another server. |
| The server was removed from the cluster. | Choose another server. |
| It is the only server of its cluster. | Take the settings out and start it. It needs no recovery. |
| It had halted, other than over a change that the log aborted. | Choose another server. If none is left, do what the message says. Where its databases are whole, have it [leave its cluster and form a new one](directories.md#this-server-holds-the-only-copy): it keeps every database, also with writes that the lost servers never had. Where they may not be whole, [restore a backup](backups.md#restore-the-whole-cluster). |
| Its databases hold writes that its log lost, or its log ends without it as a member. | Choose another server. If none is left, have this one [leave its cluster and form a new one](directories.md#this-server-holds-the-only-copy). |
| It was still installing a snapshot, or must first repair itself from one it holds. | Start it once without the settings, stop it in the ordinary way, and try again. |
| `software-version`: its release cannot run the cluster's version. | Install the release the cluster ran, and read the plan again. |
| The settings name another server's id, or `force-keep-through` stands alone. | Correct the settings. |

A server that reports `STATE_LOST`, because its disk lost entries it had confirmed, can be used. It is then the only copy, and it votes and leads again.

## Reset a lost root password

The password of `sa` is the same on every server. A restart of one server with a new password in its settings changes it for the whole cluster. You need no password for this.

1. **Choose a follower that holds data.** A witness holds no users and refuses with [`CLUSTER_CHANGE_NOT_ON_WITNESS`](errors.md#cluster_change_not_on_witness). The leader works too, but its restart costs a pause in writes.

2. **Write the new password** where that server reads it. In [Set up a cluster](setup.md) that is `/etc/mnemic/root-password`, which `MNEMIC_ROOT_PASSWORD_FILE` names. A server that takes it from `MNEMIC_ROOT_PASSWORD` needs the new value there.

3. **Restart that server.** It sends the change to the leader, and every server takes it at once.

4. **Read its log.** It first says at Warning that the reset waits, and then that it was applied. While the cluster has no leader, the server tries again at least every 5 seconds.

5. **Sign in** on any server with the new password.

6. **Write the new password on the other servers too**, so that all say the same. They need no restart.

If the reset does not go through:

- **It waits for more than 30 seconds.** The server logs `REPLICATION_PORTABLE_WRITE_STALLED` ([1940](replication-events.md#event-1940)) with the reason, and its health is degraded until the reset runs. Most often the cluster has no leader.
- **The leader refused it, or the server could not learn how it ended.** The log says so at Warning. The server tries again at its next start.
- **Somebody changed the password meanwhile.** Their change stands, and the reset does nothing.
- **You do not want it any more.** Set the old password back in the settings and restart that server.

The leader logs `REPLICATION_PORTABLE_WRITE_RUN_FOR_MEMBER` ([1939](replication-events.md#event-1939)) with the server that sent the reset.

## See also

- [Repair a server that stopped](recovery.md) — for a cluster that still has its majority.
- [Back up and restore a cluster](backups.md) — start over when no server is left.
- [Recover writes a failover lost](lost-writes.md) — find the confirmed writes among what the recovery moved to `rollback`, and write them again.
- [Secure a cluster](security.md) — for servers that refuse each other's certificates.
- [Add, replace and remove servers](members.md) — add the other machines again.
