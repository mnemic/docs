# Run a cluster from day to day

Available in: **Mnemic Enterprise**, license capability `cluster`.

See whether each server is ready, point your load balancer at the right ones, restart servers one at a time, and plan their disk space.

## At a glance

| Question | Answer |
|---|---|
| Is a server ready? | `/health/ready` on its port `5151` answers `200` ([readiness](#check-that-a-server-is-ready)). |
| Which server takes writes? | The one whose `/health/writable` answers `200` ([load balancers](#point-a-load-balancer-at-the-servers)). |
| May I stop a server now? | Yes, while the leader's `FaultTolerance` is 1 or more ([how many can fail](#see-how-many-servers-can-fail)). |
| How do I restart them all? | One at a time, the leader last ([restart](#restart-the-servers-one-at-a-time)). |
| How much disk does a server need? | 4 to 5 times the size of the databases ([disk space](#plan-disk-space)). |

Run the statements of this page as a [server operator](permissions.md) or as `sa`, in [the shell](../shell.md) or in [Studio](../studio.md). Server names such as `mnemic-2` stand for your own `cluster.node-id`.

The commands are for servers [set up on their own machines](setup.md), and run on the machine of the server they concern. In [a container](containers.md), run these in the directory of its `compose.yaml` instead:

| On the machine | In a container |
|---|---|
| `mnemic-shell` | `docker compose exec mnemic mnemic-shell` |
| `systemctl restart mnemic` | `docker compose restart mnemic` |
| `curl -i http://127.0.0.1:5151/health/ready` | `docker compose exec mnemic dotnet Mnemic.Server.dll --check-ready`, which ends with exit code `0` when the server is ready |
| `curl http://127.0.0.1:5151/tls` | The line with `certificate fingerprint` in `docker compose logs mnemic` |

### Look at one certain server

A session goes to the leader, also when you sign in on a follower. So `SHOW CLUSTER STATUS` shows the leader unless you ask to stay. On the machine of the server you mean, read the fingerprint of its certificate:

```sh
curl http://127.0.0.1:5151/tls
```

Then give the shell a URL that says to stay:

```sh
mnemic-shell \
  "tcps://sa@localhost/?direct=true&set.cluster.route=local&fingerprint=<fingerprint>"
```

The shell asks for the password. `NodeId`, in the answer of `SHOW CLUSTER STATUS`, names the server that answered. The other ways to connect are in [stay on one server](connect.md#stay-on-one-server).

A statement that names a server, such as `ALTER CLUSTER DRAIN NODE 'mnemic-2'`, needs none of this. Whichever server you are on passes it to the one it names.

## Check that a server is ready

A server is ready when it holds the data it should and may serve its share of the work:

```sh
curl -i http://127.0.0.1:5151/health/ready
```

The diagnostics port answers with status `200` when it is, and `503` when it is not. Ask the server why:

```sql
SHOW CLUSTER HEALTH
```

Returns, on a follower you [stay on](#look-at-one-certain-server) that was drained:

| NodeId | Verdict | Reasons | Ready | AcceptsWrites | RaftRole | LeaderId |
|---|---|---|---|---|---|---|
| `mnemic-2` | `unhealthy` | `DRAINING` | false | false | `follower` | `mnemic-1` |

A server is not ready while one of these holds:

- It starts, joins, is drained, was removed, or receives a snapshot.
- It stopped applying changes, failed, stalled, or lost data it had acknowledged ([health reasons](health.md)).
- It is more than 10,000 log entries behind, until it is within 5,000 again. The reason is `CATCHING_UP` when it has yet to apply them, and `LOG_BEHIND` when it has yet to receive them.
- It has not heard from a leader since it started.

A server that loses its leader stays ready, since it still holds everything it knew to be committed. One you restart while the cluster runs is ready again as soon as it has heard from the leader and is within 5,000 entries of it.

## When no server is ready

After the whole cluster stopped, no server is ready until a majority of those that vote runs again and has elected a leader. A load balancer that sends clients only to ready servers then has none.

1. Start the servers that are stopped, until a majority runs.
2. Reach them by their own addresses, not through the load balancer. On Kubernetes, use the headless service, which publishes the pods that are not ready too ([containers](containers.md)).
3. If a majority is lost for good, start again from one server ([recover a cluster that lost its majority](break-glass.md)). That needs no server to be ready.

## When a server stops by itself

A server that cannot do its work as a member stops. It first logs why as `ENTERPRISE_CLUSTER_STOP_REQUESTED` (1530), with the reason, the setting and the whole message. Its exit status says what to do:

| Exit status | What happened | What to do |
|---|---|---|
| `2` | A setting is refused: the certificate files, the data directory, or `cluster.listen` when the address is taken or is not this machine's. | Change the setting. Started again unchanged, the server meets the same refusal. |
| `2` | The cluster refuses the server for good: it was removed, its kind conflicts, its data is lost, its address is invalid, or it belongs to another cluster. | Follow the message. |
| `2` | A forced start waits for you to confirm its plan ([recover from a lost majority](break-glass.md)). | Confirm it. |
| `3` | The disk failed or stalled, or another part failed as the server started or ran, such as a database that does not open. | Start it again, and see to the cause if it recurs ([repair a server](recovery.md)). |

Under systemd, `RestartPreventExitStatus=2` restarts the server after a `3` and not after a `2`.

- **After a stall** the server ends at once and closes no database. Its next start recovers each one from its log, as after a kill.
- **A refusal that can pass** does not stop the server, such as one over a join token, the timing or the release. The server tries again and reports `JOIN_REFUSED_RETRYING`.
- **A server that stopped applying changes** stays up, so that you can [repair it](recovery.md).
- **A server that Linux kills for lack of memory** logs no reason of its own. It starts again, meets the same large change and is killed again, and `SHOW CLUSTER STATUS` can call it healthy in between. `journalctl -k` names the kill as `oom-kill`, and a container reports `OOMKilled`. Give the server more memory, or swap space, then start it again.

## Point a load balancer at the servers

You need no load balancer for the standard clients, which find the leader by themselves. Where you use one, give each pool its own check on port `5151`:

| Pool or probe | Path | `200` means |
|---|---|---|
| Servers that take writes | `/health/writable` | This server leads, takes writes, and a majority confirmed that a moment ago. |
| Servers that are ready | `/health/ready` | The server [is ready](#check-that-a-server-is-ready). It need not know a leader. |
| Liveness | `/health/live` | The process answers. It never depends on the cluster. |

```bash no-run
curl http://mnemic-1.internal:5151/health/writable
```

On the leader it prints:

```text
{"acceptsWrites":true}
```

- **Let the balancer reach the port.** It listens on loopback only, unless `MNEMIC_DIAGNOSTICS_ADDRESS` names another address, such as `0.0.0.0` ([configuration](../configuration.md)). The port has no sign-in, so keep it inside your network.
- **Check the write pool every second or so.** A balancer sees a change only at its next check.
- **An election never empties the pool of ready servers**, since losing the leader leaves a server ready.
- **Two servers never say `200` for writes at once.** A leader that loses contact with the majority answers `503` before the others may elect another. With the default timing, one answer holds for at most 260 ms.

Three more checks say why. Each answers `200` while it is healthy or degraded, and its body names the reasons:

| Path | What it says | Counts toward `/health/ready` |
|---|---|---|
| `/health/cluster-node` | Whether this server is ready, with the reasons that keep it from it. `CLUSTER_STARTING` stands for a server that starts. | Yes |
| `/health/cluster` | How healthy this server is, with its first eight [reasons](health.md). | No |
| `/health/replication` | Whether this server should take writes, in `acceptsWrites`. | No |

### On Kubernetes

Probe readiness with the server's own command, which runs inside the container and needs no open port:

```yaml
readinessProbe:
  exec:
    command: ["dotnet", "/app/Mnemic.Server.dll", "--check-ready"]
  periodSeconds: 2
  timeoutSeconds: 1
  failureThreshold: 1
livenessProbe:
  httpGet:
    path: /health/live
    port: 5151
  periodSeconds: 10
  failureThreshold: 3
```

The liveness probe is optional, and needs `MNEMIC_DIAGNOSTICS_ADDRESS` set to an address the kubelet reaches. A Service has one readiness for each pod. So route writes through a proxy that checks `/health/writable`, or let the clients find the leader.

## See how many servers can fail

Ask the leader, which you reach from any server:

```sql
SHOW CLUSTER STATUS
```

`FaultTolerance` is the number of servers that vote that the cluster can lose now and still take writes without losing one it acknowledged. The metric is `mnemic_cluster_fault_tolerance`.

| Servers that vote | `FaultTolerance` |
|---|---|
| 3 voters, all healthy | 1 |
| 5 voters, all healthy | 2 |
| 2 voters and a witness, all healthy | 1 |
| 1 voter and 2 witnesses, all healthy | 0 |
| 3 voters, one of them stopped, unreachable or more than 10,000 entries behind | 0 |
| 3 voters, one of them drained | 1 |

Learners never count. Followers show NULL, and so does a leader that is cut off or stalled. At 0, the leader's [health reasons](health.md) `PEER_UNREACHABLE` and `PEER_CANNOT_CAMPAIGN`, and those of the other servers, say why.

### Details

The leader takes the smaller of two numbers, and never less than 0: the healthy servers that vote beyond a majority of all that vote, and the healthy voters that hold data, less one. A server counts as healthy when the leader has heard from it within an election timeout, it is within 10,000 entries of the leader's log, and it may be elected. A drained server, and one that [stepped down](members.md#move-the-leadership) for a time, counts too, since it still stands for election when no leader is left. A change of the members counts from the moment the leader has it in its log.

## Restart the servers one at a time

Restart the followers first and the leader last. The cluster keeps its majority and goes on taking writes.

1. **Check first.** The leader's `FaultTolerance` is at least 1, and `/health/ready` answers `200` on every server. If not, repair that before you restart anything.

2. **Drain a follower**, so that it leaves the load balancer and does not become the leader:

   ```sql
   ALTER CLUSTER DRAIN NODE 'mnemic-2'
   ```

3. **Restart it.** The start ends the drain:

   ```sh
   systemctl restart mnemic
   ```

4. **Wait** until its `/health/ready` answers `200` and the leader's `FaultTolerance` is at least 1 again. Then wait one election timeout more (0.3 s by default). A server that started a moment ago does not vote yet, so losing the leader then takes up to one more election timeout to mend.

5. **Do the same with each other follower.**

6. **Restart the leader last.** As it stops, it finishes the commits under way and hands its leadership to the follower that holds the most.

> [!WARNING]
> Never stop a server while the leader's `FaultTolerance` is 0. The cluster then stops taking writes until the server is back.

A follower's restart, and that of a leader that hands over, holds writes up for about 100 ms with the default timing. A server that is back within 30 minutes (`cluster.log.member-hold`) catches up from the log.

### Details

- **The hand-over at a stop** is `cluster.transfer-on-stop`, on by default. The log shows it as events 1750, 1751 and 1911. With the setting off, drain the leader first, and stop it once the answer's `Leader` names another server.
- **A leader that stops without handing over** costs a failover: an election timeout and an election, under a second with the default timing.
- **A drain refused** with `CLUSTER_TRANSFER_TARGET_UNREACHABLE` or `CLUSTER_TRANSFER_ABANDONED` left the leader leading. Wait until a follower has caught up, and repeat it.

## Take a server out for maintenance

Drain a server before you work on it, and resume it to put it back:

```sql
ALTER CLUSTER DRAIN NODE 'mnemic-2'
```

Returns:

| NodeId | Draining | FrozenUntil | Leader | Outcome |
|---|---|---|---|---|
| `mnemic-2` | true | NULL | `mnemic-1` | `drained` |

```sql
ALTER CLUSTER RESUME NODE 'mnemic-2'
```

A drained server is not ready, reports `DRAINING`, and does not stand for election while there is a leader. It still votes and receives every change, so the cluster keeps its copy and its majority. The leader reports `PEER_DRAINING` meanwhile.

- **Draining the leader** hands its leadership to another server first. A commit made at that moment is refused with `LEADERSHIP_CHANGED`, and the client sends it again to the new leader.
- **Drain a witness as `sa`**, from a session with another server. It refuses an operator with `CLUSTER_NOT_AUTHORIZED` ([a statement for a witness](permissions.md#a-statement-for-a-witness)).
- **A restart ends the drain**, since it is kept in memory only.
- **Both are safe to repeat.** The outcome is then `already-draining` or `already-serving`. Neither needs a leader.
- **`RESUME NODE` also ends the time** for which a server [stepped down](members.md#move-the-leadership). `FrozenUntil` shows the end of that time.

### Errors

| Code | When, and what to do |
|---|---|
| `CLUSTER_CHANGE_UNSAFE` | The server leads, and the cluster has no other server with data that may ever take over. Add one first. |
| `CLUSTER_TRANSFER_TARGET_UNREACHABLE` | The server leads, and no other can take over now. If the others are drained too, the message says so: end that first. Otherwise repeat it once one has caught up. |
| `CLUSTER_TRANSFER_ABANDONED` | The other server did not take over in time. This one leads on, not drained, though the other may still take over late. Repeat it. |
| `CLUSTER_CHANGE_IN_PROGRESS` | Another drain, transfer or step-down is under way. Repeat it. |
| `CLUSTER_NODE_REQUIRED` | The statement names no server. It never guesses which one you mean. |

### Details

A drained server can still lead. When no other voter can, because the others are down or drained too, it is elected all the same. It then takes writes, reports `DRAINING_LEADER` and is ready. It hands over as soon as another voter has caught up and may lead.

## Take a snapshot

A snapshot is a copy of a server's data from which another server can catch up. Every server takes its own, and removes the log a snapshot covers. You need do nothing.

| Setting | Default | What it does |
|---|---|---|
| `cluster.snapshots.full-interval` | 24 h | A full copy of the data, when something changed since the last one. |
| `cluster.snapshots.interval` | 1 h | A short snapshot that copies no data and lets the server remove its log. |
| `cluster.snapshots.log-size-threshold` | 256 MiB | The same, as soon as the log has grown this much. |
| `cluster.snapshots.retain` | 2 | How many full snapshots each server keeps, at least 2. The older one is the reserve if the newest is damaged. |

The settings hold for the whole cluster and [change without a restart](settings.md#change-a-setting-of-the-whole-cluster). An idle server writes no snapshot. A lower `retain` removes the snapshots past it at once.

To take a full snapshot now, as before you add a server, name the server that is to take it:

```sql
ALTER CLUSTER CREATE SNAPSHOT ON NODE 'mnemic-2'
```

Returns:

| NodeId | SnapshotId | Index | Term | SizeBytes | CreatedAt | Outcome |
|---|---|---|---|---|---|---|
| `mnemic-2` | `00000000000000000075-00000000000000000001` | 75 | 1 | 580929 | `2026-12-31 14:13:51 +00:00` | `created` |

The outcome is `unchanged` when the newest snapshot already holds everything. With much log since the last full snapshot, the server can report `LOG_BACKLOG_HIGH` (event [1650](events.md#event-1650)) until the new one is complete. That needs nothing.

`SHOW CLUSTER SNAPSHOTS` lists those of the server your session is on, and the transfers under way ([its columns](views.md)).

> [!IMPORTANT]
> Give every server that holds databases the same `MNEMIC_ARCHIVE_KEY_FILE` and `MNEMIC_STORAGE_KEY_FILE`. A server opens a snapshot another one made only with its keys.

A snapshot is no [backup](backups.md): it stays on the server and goes with it.

### Free log space

```sql
ALTER CLUSTER COMPACT LOG ON NODE 'mnemic-2'
```

It removes the log that the server's newest snapshot covers, and answers one row with `CompactedThrough`, `FirstIndex`, `ReleasedBytes` and the `Outcome`, `compacted` or `unchanged`. It keeps what a transfer, the server's own restart and [the log kept for other servers](#how-much-log-is-kept) still need, and at least 10,000 entries. It removes whole files of `cluster.log.segment-size`.

To give back the log kept for others too, set `cluster.log.max-hold-size` to `'0'` first, and reset it afterwards. A server that lacks that log then catches up from a snapshot.

### Errors

| Code | When, and what to do |
|---|---|
| `CLUSTER_SNAPSHOT_IN_PROGRESS` | Your statement stopped waiting, and the snapshot is still being written. Repeat the statement to wait for it. |
| `CLUSTER_SNAPSHOT_FAILED` | A database is not open on the server or is being reopened (`DATABASE_REOPENING`), or a large transaction is on its way in parts (`CHANGE_SET_IN_PARTS`). Event 1734 names the code. Repeat it once that is over. The earlier snapshots stay. |
| `CLUSTER_APPLY_HALTED` | The server stopped applying changes. [Repair it](recovery.md) first. |
| `CLUSTER_NOT_DATA_NODE` | The server is a witness and holds no databases. |

## Plan disk space

Give each server's `cluster.data-dir` and its databases together 4 to 5 times the size of the databases, and room for the log. In general that is `cluster.snapshots.retain` + 2 to `cluster.snapshots.retain` + 3 times.

| What a server holds, for databases of size S | Size |
|---|---|
| The databases | S |
| The full snapshots it keeps | `cluster.snapshots.retain` × S |
| A snapshot being written | S |
| While it catches up from a snapshot: the one it receives, and the copy it installs | 2 × S |
| Each copy kept from a [reinstall](recovery.md), at most `cluster.recovery.preserved-limit` (3) | S, and up to `cluster.snapshots.retain` × S for the snapshots it had |
| Each snapshot set aside as damaged, for a day | S |
| The log since its last snapshot | About `cluster.snapshots.log-size-threshold` (256 MiB) |
| The log kept for servers that are away | Up to `cluster.log.max-hold-size` (10 GiB) and 5% of the volume |

Watch it with `mnemic_cluster_disk_free_bytes`, and alert before the server does:

- **A server warns** when the free space falls below 5% of the volume, or below twice its newest full snapshot, whichever is more. It logs `CLUSTER_DATA_DIRECTORY_LOW_SPACE` (1768) and reports `DATA_DIR_LOW_SPACE`. It stays ready.
- **The warning ends** once the free space is above that limit by 1% of the volume (event 1769). Until then the server deletes damaged snapshots at once and keeps no log for others.
- **`SHOW CLUSTER STATUS`** shows what each part takes, in `DiskUsedBytes` and the columns after it. The server measures every 10 seconds.

The server watches only the volume of `cluster.data-dir`. When the databases are on another volume, watch that one by other means.

### Details

A leader keeps the log after a snapshot it sends until the follower has caught up. It stops keeping it when the follower leaves the cluster or is not heard from for `cluster.log.member-hold` (30 min), when newer snapshots replaced that one, or when it stops leading. A server that stopped applying changes keeps the log it has yet to apply. It warns past twice `cluster.snapshots.log-size-threshold`, and drops that log past 4 GiB or four times the threshold, whichever is more ([repair a server](recovery.md)).

## When a server catches up

A server that was away for a short time receives the log it missed. One that was away longer, or is new, first receives a snapshot from the leader and then the log. It happens by itself, and your writes go on meanwhile: a slow follower holds up neither the others nor the leader.

- **A transfer that breaks off goes on where it stopped**, after a network fault, a restart of the receiving server and a change of the leader.
- **Every part is checked** before it is used.
- **The leader takes a snapshot at once** when it has none that fits. Servers that are behind at the same time share it.
- **To spare a slow network**, limit what learners receive with `cluster.learners.bandwidth-limit`, for each second: `64KiB` or more, or `0` for no limit. Voters are never limited.

### Details

After a change of the leader, the server that began a transfer goes on with it. The receiver starts again, with a snapshot of the new leader, only when that server lost the snapshot or stays away too long. Too long is the time that sending the part again would take, but at least 10 seconds and at most 10 minutes.

The snapshot always comes from the leader, or from the server that led before, also across a slow link to another region. It travels in parts of `cluster.snapshots.chunk-size` (1 MiB), so memory stays small whatever the size of the data.

A leader holds at most 24 MiB of this in memory for all its followers together, in a cluster of three with the default batch size. In one of five it is 48 MiB, in one of seven 56 MiB and in one of ten 64 MiB. Changes of up to 8 MiB each can raise that to 16 MiB for each follower that reads slowly.

## How much log is kept

A server that is back in time needs only the log it missed, not a whole snapshot. These settings decide how long that is so. They hold for the whole cluster, and a server operator [changes them](settings.md#change-a-setting-of-the-whole-cluster) without a restart:

| Setting | Default | What it does |
|---|---|---|
| `cluster.log.member-hold` | 30 min | How long the log is kept for a server that is away. Raise it before longer maintenance. |
| `cluster.log.max-hold-size` | 10 GiB | The most log kept for that. It never takes more than 5% of the volume, and nothing while space is low. |
| `cluster.log.retain-entries` | 10,000 | The entries each server keeps below its newest snapshot in any case. |

```sql
ALTER CLUSTER SET 'cluster.log.member-hold' = '2h'
```

Past the limit a server gives the log up and logs `CLUSTER_LOG_HOLD_RELEASED` (1662). A server that needed it then gets a snapshot. `mnemic_cluster_log_held_bytes` shows how much is kept.

### Details

Every server that holds databases keeps the same log, so it does not matter which one leads when the absent server returns. Each also keeps its log back to its older snapshot, in case the newest is damaged, and back to its newest full one, from which it can restore lost database files by itself at a start. When that log was given up, such a server halts with `LOG_GAP` and needs a [reinstall](recovery.md) from the leader.

## See also

- [Add, replace and remove servers](members.md) — grow a cluster and move its leadership.
- [Upgrade a cluster](upgrades.md) — a restart of each server onto a new release.
- [Monitor a cluster](monitoring.md) — what to alert on first.
- [Health reasons](health.md) — why a server is degraded or unhealthy.
- [Cluster settings](settings.md) — every setting, with its default and range.
- [Operations](../operations.md) — what holds for every server, in a cluster or not.
