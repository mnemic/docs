# Cluster settings

Available in: **Mnemic Enterprise**, license capability `cluster`.

Look up every setting of Mnemic Enterprise, with its default, its range and what to choose.

To set up a cluster you need only [what you must set](#what-you-must-set), which [Set up a cluster](setup.md) walks through. Everything else has a default that suits an ordinary cluster in one site.

## At a glance

| Question | Answer |
|---|---|
| Where are the settings? | In a YAML file that the variable `MNEMIC_ENTERPRISE_CONFIG` names. |
| Can a variable set one? | Yes, and it wins over the file ([set a setting](#set-a-setting)). |
| When does a change take effect? | At the server's next start. A setting marked *cluster* changes while the cluster runs ([change a setting of the whole cluster](#change-a-setting-of-the-whole-cluster)). |
| What does a server run with? | Its log lists every setting at the start, with its value and where it came from, as `ENTERPRISE_SETTING` (1501). Secrets are left out. |
| Are the files right? | Run the server's command with `--check-config` added ([check the settings](setup.md#4-write-the-settings)). |

## Set a setting

Write it in the file, by its sections:

```yaml title="enterprise.yaml"
cluster:
  snapshots:
    interval: 30m
```

Or give it in a variable, which sets this one server: `MNEMIC_ENTERPRISE__`, then the name in capitals, with `__` for each `.` and `_` for each `-`:

```sh
MNEMIC_ENTERPRISE__CLUSTER__SNAPSHOTS__INTERVAL=30m
```

[The variable of each setting](#the-variable-of-each-setting) lists them all.

| A value of this kind | Is written as | Example |
|---|---|---|
| Duration | A whole number and `ms`, `s`, `m` or `h` | `250ms` |
| Size | A whole number and `B`, `KiB`, `MiB`, `GiB` or `TiB` | `64MiB` |
| Address | A host name or an IP address, and a port | `mnemic-1:5160`, `[2001:db8::5]:5160` |
| List of addresses | In brackets in the file, separated by commas in a variable | `[mnemic-1:5160, mnemic-2:5160]` |
| Name | 1 to 63 lower-case letters, digits and hyphens, with a letter or a digit first | `prod-eu` |

- `1.5s` and `10` are refused, since a number is whole and needs its unit. Only `0` needs none.
- A setting with an empty value is not set, and has its default.
- An unknown name, or a name given twice, stops the start. So does a variable that begins with `MNEMIC_ENTERPRISE__` and names no setting, or one that is nearly the name of a setting's variable.
- Another variable that begins with `MNEMIC_ENTERPRISE` is ignored with a warning, `ENTERPRISE_UNRECOGNIZED_VARIABLE` (1504).

### Keep a secret in a file

The two secrets, `cluster.join-token` and `cluster.tls.key-password`, are best kept in a file of their own. Add `-file` to the name of the setting, or `_FILE` to its variable:

```yaml title="enterprise.yaml"
cluster:
  join-token-file: /etc/mnemic/join-token
```

The file belongs to the server's user with mode `0600`, or to root with mode `0640` or `0440`. A file that others can read is refused. A line break at its end is no part of the secret.

## What you must set

| Setting | Default | What to choose |
|---|---|---|
| `license.file` | None | The path of the license. Every server needs one, and they may share it. |
| `cluster.enabled` | `false` | `true` on every server. |
| `cluster.cluster-id` | None | One name for the cluster, the same on every server. It stands in every server's certificate and cannot change, so choose it before you make them. |
| `cluster.node-id` | None | A name for this server alone. It stands in its certificate too. Never give a new machine the name of one that is gone. |
| `cluster.data-dir` | None | A directory on a local disk, for this server alone. Name a directory inside a volume, not its mount point, and let the server make it. Use your fastest disk, since every commit is saved here before it is answered. |
| `cluster.advertise` | `cluster.listen`, if that names one address | The address at which the other servers reach this one: its host name and port 5160. At most 255 bytes. |
| `cluster.client-advertise` | None | The address at which clients reach this server: its host name and port 5150. Each server needs its own, since the servers [tell their clients](connect.md) of it. At most 255 bytes. |
| `cluster.seeds` | Empty | The `cluster.advertise` addresses of the first servers that vote, the same list on every server, each once. |
| `cluster.bootstrap` | `false` | `true` on one server, for its first start. Take it out once the cluster runs. That server has the role `voter`. |
| `cluster.tls.certificate-file` | None | This server's certificate, as PEM ([certificates](setup.md#3-make-the-certificates)). |
| `cluster.tls.key-file` | None | Its private key, as PEM. |
| `cluster.tls.trusted-ca-file` | None | The certificate of your cluster's authority, as PEM. It belongs to root or the server's user, and only its owner may write it, as with mode `0644`. Otherwise the server reports `TRUST_FILE_UNSAFE`. |

## What you may want to set before the first start

A setting marked *cluster* has one value for the whole cluster. The file of the server that forms the cluster gives the first one, so put your choices there.

| Setting | Default | Range | What to choose |
|---|---|---|---|
| `cluster.listen` | `0.0.0.0:5160` | Not port 5150, 5151 or 5152 | Keep it, or name one address to listen on that network alone. |
| `cluster.role` | `voter` | `voter`, `witness` or `learner` | `voter` for three or five servers. `witness` for the third where only two machines are to hold the databases. `learner` for a further copy that never votes. |
| `cluster.join-token` | None | At least 16 characters | A secret that a server shows when it joins, beside its certificate. Set it where others can get certificates of your authority. Use 32 random hexadecimal digits, the same on every server. |
| `cluster.join.discard-local-databases` | `false` | | Keep it. `true` lets a server join although it holds databases, and [drops them](setup.md#a-server-that-joins-loses-its-own-databases). |
| `cluster.tls.crl-file` | None | | The revocation list of your authority, if it publishes one, as DER or PEM. |
| `cluster.tls.key-password` | None | | Only for an encrypted key. |
| `license.revocation-file` | None | | Licenses this server must refuse ([licensing](../licensing.md#stop-trusting-a-license)). |
| `cluster.replication.mode` *cluster* | `sync` | `sync` or `async` | Keep it. With `async` a commit can be answered before another server has it, so a failover can lose the last ones. Set that for single collections instead ([how writes are replicated](replication.md)). It gains nothing without `cluster.timing.lease`. |
| `cluster.timing.tick` *cluster* | `10ms` | `1ms` to `1s` | Keep it. It never changes once the cluster is formed. |
| `cluster.timing.heartbeat-interval` *cluster* | `50ms` | `1ms` to `10s` | Keep it in one site. Across sites, at least the round trip between them ([timing](#timing)). |
| `cluster.timing.election-timeout` *cluster* | `300ms` | `1ms` to `60s` | Keep it in one site, for a failover within about a second. Across sites, ten round trips. Longer where machines or disks pause for this long at times. |
| `cluster.timing.lease` *cluster* | `false` | | `true` for faster reads and asynchronous commits, only where [the clocks allow it](#the-leaders-lease). |
| `cluster.timing.lease-drift-ppm` *cluster* | `10000` | `1000` to `100000` | Keep it. |

## What the defaults suit

Change one of these when you see its reason.

### Commits

| Setting | Default | Range | Change it when |
|---|---|---|---|
| `cluster.replication.commit-timeout` *cluster* | `7s` | `1ms` to `5m`, and at most `7.5s` with the server's other defaults | A majority is far away. A commit that no majority confirmed in this time is refused with [`REPLICATION_TIMEOUT`](errors.md#replication_timeout). For a longer one, see [timing](#timing). |
| `cluster.replication.max-queued-bytes` | `64MiB` | `1MiB` to `1GiB` | Bursts of commits are refused with [`REPLICATION_BUSY`](errors.md#replication_busy). |
| `cluster.replication.max-change-set-bytes-in-flight` | `256MiB` | `16MiB` to `16GiB` | Large transactions at the same time are refused with `REPLICATION_BUSY`. Give the server the memory for it. |
| `cluster.replication.max-held-bytes` | `256MiB` | `16MiB` to `16GiB` | Smaller on a machine with little memory. What does not fit is read back from the log. After a lack of memory the server holds less for a while, 16 MiB at the least. Larger with more than 32 databases and very large transactions: otherwise dropping a database can wait until the server is restarted. |
| `cluster.replication.max-batch-bytes` *cluster* | `4MiB` | `64KiB` to `64MiB` | Smaller on a slow link between the servers. It has no effect above `8MiB`, or above 32 MiB divided by the number of the other servers. |
| `cluster.replication.outcome-retention` | `1h` | `1m` to `168h` | Clients ask later than this what became of a commit whose answer they lost. The same on every server. |
| `cluster.replication.outcome-cap` | `1000000` | `1000` to `100000000` | The cluster takes more than 270 commits a second for an hour. The same on every server. |
| `cluster.replication.index-build-quorum` *cluster* | `voters` | `voters` or `majority` | `majority` where a server that is away must not hold up [an index build](index-builds.md). |
| `cluster.transfer-on-stop` *cluster* | `true` | | Keep it. A leader that stops hands over first. |

### Snapshots and the log

A snapshot lets a server drop the part of its log that everybody has.

| Setting | Default | Range | Change it when |
|---|---|---|---|
| `cluster.snapshots.interval` *cluster* | `1h` | `1m` to `168h` | Keep it. |
| `cluster.snapshots.log-size-threshold` *cluster* | `256MiB` | `1MiB` to `1TiB` | Larger under a heavy load of writes, with the disk for it. |
| `cluster.snapshots.full-interval` *cluster* | `24h` | `1m` to `720h`, and at least the interval | Longer for large databases that change little. |
| `cluster.snapshots.retain` *cluster* | `2` | `2` to `100` | Keep it. |
| `cluster.snapshots.chunk-size` | `1MiB` | `4KiB` to `64MiB` | Keep it. |
| `cluster.log.segment-size` | `64MiB` | `1MiB` to `1GiB` | Keep it. |
| `cluster.log.retain-entries` *cluster* | `10000` | `0` to `10000000` | Keep it. |
| `cluster.log.member-hold` *cluster* | `30m` | `0` to `168h` | As long as your longest maintenance of one server, so that it catches up from the log. `0` turns it off. |
| `cluster.log.max-hold-size` *cluster* | `10GiB` | `0` to `1TiB` | Larger, with the disk for it, when a server is away longer than that log lasts. A server never keeps more than 5% of its volume for this. `0` turns it off. |

### New servers

A new server is a learner until it has caught up ([add a server](members.md)).

| Setting | Default | Range | Change it when |
|---|---|---|---|
| `cluster.learners.bandwidth-limit` *cluster* | `0`, no limit | `0`, or `64KiB` or more, for each second | Adding a server slows your clients down. Give it a share of your link. Servers that vote are never slowed. |
| `cluster.learners.auto-promotion` *cluster* | `false` | | Keep it. A server with the role `voter` or `witness` gets its vote without it. `true` promotes those with the role `learner` too. |
| `cluster.learners.auto-promotion-after` *cluster* | `5m` | `1s` to `168h` | Only with the one above. |
| `cluster.learners.promotion-max-lag` *cluster* | `1000` | `0` or more | Larger when a new server never catches up under a heavy load. It counts entries of the log. |
| `cluster.learners.promotion-max-lag-time` *cluster* | `2s` | `100ms` to `1h`, and at least 4 ticks | Together with the one above. |

### Reads on the followers

Available in: **Mnemic Enterprise**, license capabilities `cluster` and `follower-reads`.

[Read on the followers](follower-reads.md) explains what these two do.

| Setting | Default | Range | Change it when |
|---|---|---|---|
| `cluster.follower-reads.enabled` *cluster* | `false` | | `true` to let followers answer reads. |
| `cluster.follower-reads.default-max-staleness` *cluster* | `5s` | `1ms` to `1h` | How old the data may be when a read does not say. |

### The check of the copies

The cluster [compares its copies](consistency-check.md) once a day.

| Setting | Default | Range | Change it when |
|---|---|---|---|
| `cluster.consistency-check.interval` *cluster* | `24h` | `1h` to `720h`, or `0` | `0` to run it by hand alone. |
| `cluster.consistency-check.max-bytes-per-second` *cluster* | `32MiB` | `1MiB` to `1GiB` | Smaller on slow disks. |
| `cluster.consistency-check.slice-bytes` *cluster* | `64MiB` | `1MiB` to `256MiB` | Smaller when a check holds too much history. |
| `cluster.consistency-check.round-timeout` *cluster* | `2m` | `10s` to `1h` | Longer on slow disks. It must be longer than a slice takes at the speed above. |

### Damaged servers and slow disks

[Repair a server that stopped](recovery.md) explains how a server installs itself again.

| Setting | Default | Range | Change it when |
|---|---|---|---|
| `cluster.storage.max-sync-duration` | `20s`, or 4 election timeouts if that is longer | `1s` to `10m`, and at least 4 election timeouts | Longer only on storage that is known to stall. A server whose disk takes longer stops. |
| `cluster.recovery.auto-reinstall` *cluster* | `diverged` | `diverged`, `all` or `off` | `off` to decide about every damaged server yourself. |
| `cluster.recovery.auto-reinstall-delay` *cluster* | `30s` | `0` to `1h` | Keep it. |
| `cluster.recovery.auto-reinstall-limit` *cluster* | `3` | `1` to `100`, in any 24 hours | Keep it. |
| `cluster.recovery.max-concurrent-reinstalls` *cluster* | `1` | `1` to `16` | Keep it. |
| `cluster.recovery.preserved-limit` | `3` | `1` to `100` | Fewer on a small disk. Each copy is as large as the server's data. |
| `cluster.recovery.preserved-retention` | `168h` | `1h` to `8760h` | Shorter on a small disk. The newest copy stays whatever its age. |
| `cluster.recovery.min-free-space` | `1GiB` | `0` or more | Keep it. |

### Certificates, upgrades and metrics

| Setting | Default | Range | Change it when |
|---|---|---|---|
| `cluster.tls.reload-interval` | `1m` | `5s` to `24h`, or `0` | `0` if you reload [certificates](security.md) by hand alone. |
| `cluster.upgrade.auto-finalize` *cluster* | `true` | | `false` before an [upgrade](upgrades.md) you may want to take back. |
| `observability.metrics.enabled` | `true` | | `false` to leave the add-on's [metrics](monitoring.md) out of `/metrics`. |

## For emergencies only

Leave these out. The page that tells you to set one also says when to take it out again.

| Setting | Default | Page |
|---|---|---|
| `cluster.leave` | `false` | [A server's two directories](directories.md) |
| `cluster.recovery.force-single-voter` | None | [Recover a cluster that lost its majority](break-glass.md) |
| `cluster.recovery.force-keep-through` | None | [Recover a cluster that lost its majority](break-glass.md) |
| `cluster.recovery.force-leave` | None | A snapshot's number, or `damaged-state`: [leave after an install that was cut off](directories.md#an-install-was-cut-off) |
| `cluster.recovery.trust-configured-anchors` | `false` | [Secure a cluster](security.md) |

## The server's own variables

These belong to the server itself ([configuration](../configuration.md#standalone-server-environment)). In a cluster it needs or wants them:

| Variable | What to choose |
|---|---|
| `MNEMIC_TRUSTED_SESSION_PLUGINS` | `6d1f8a3c-2b47-4e0e-9c55-1f7d0b8e4a21`, the id of the add-on. A follower hands its sessions to the leader, and a server in a cluster refuses to start without this. |
| `MNEMIC_TRUSTED_SESSION_ALLOW_ADMINISTRATORS` | `true`, so that the sessions of `sa` are handed on too. Refused without it as well. |
| `MNEMIC_REQUIRED_PLUGINS` | The same id, so that a server whose add-on is missing refuses to start. |
| `MNEMIC_ROOT_PASSWORD_FILE` | The same password on every server. The cluster's is that of the server that formed it, and the others take it as they join. |
| `MNEMIC_LOCK_FREE_READS` | `true`, so that no read waits for a change the server applies. |
| `MNEMIC_STORAGE_KEY_FILE` | The same key on every server that holds databases, if you [encrypt what they store](setup.md#encrypt-what-the-servers-store), and a key of its own on a witness. It protects the cluster's log and snapshots too. |

## Change a setting of the whole cluster

Change a setting marked *cluster* with a statement, on any server that holds the databases. It reaches every server and needs no restart:

```sql
ALTER CLUSTER SET 'cluster.snapshots.retain' = 3, 'cluster.learners.promotion-max-lag-time' = '5s'
```

It prints a row for each setting:

```text
 Path                                    | OldValue | NewValue | Index | Outcome
-----------------------------------------+----------+----------+-------+---------
 cluster.snapshots.retain                | 2        | 3        |   785 | set
 cluster.learners.promotion-max-lag-time | 2s       | 5s       |   785 | set
(2 rows)
```

To go back to the value the cluster was formed with:

```sql
ALTER CLUSTER RESET 'cluster.snapshots.retain', 'cluster.learners.promotion-max-lag-time'
```

To see what the cluster runs with, and since when:

```sql
SHOW CLUSTER SETTINGS
```

It lists every setting, also those of the server alone. `Value` is what is in force, `BaselineValue` what a reset returns to, and `ChangedAt` when it last changed ([cluster views](views.md)). On a follower, the session goes to the leader, so you see the leader's values.

### Details

- **Values.** Write a duration, a size and a choice as a string, such as `'600ms'`, `'64MiB'` and `'async'`. Write a number as a number, and a switch as `TRUE` or `FALSE`.
- **Your file does not change it.** Once the cluster runs, a value in a server's own file or variable has no effect. The server logs the difference as `CLUSTER_SETTING_IGNORED` (1749).
- **All or nothing.** The settings of one statement are checked together and change together. A refusal changes none of them.
- **Who may.** The permission `SERVER_OPERATOR` is enough for most. Only `sa` changes `cluster.replication.mode`, `cluster.replication.commit-timeout`, `cluster.timing.lease`, `cluster.timing.lease-drift-ppm`, the settings of `cluster.follower-reads` and those that begin with `cluster.recovery.auto-reinstall` ([who may run cluster statements](permissions.md)).
- **Who did.** Every server logs a change as `CLUSTER_SETTING_CHANGED` (1742), and `SHOW CLUSTER EVENTS DETAIL`, which only `sa` may run, shows who made it.
- **A server that cannot take a change** logs `CLUSTER_SETTING_NOT_APPLIED` (1794) and is degraded with `SETTING_NOT_APPLIED`. It may run with the old value until it takes a later change.
- `ALTER CLUSTER SET AUTO PROMOTION ON` or `OFF` is a short form for `cluster.learners.auto-promotion`.

These are the refusals you may meet:

| Code | What to do |
|---|---|
| [`CLUSTER_SETTING_NOT_RUNTIME`](errors.md#cluster_setting_not_runtime) | The setting belongs to each server, or it is `cluster.timing.tick`, which never changes. For the first, change the file and restart the server. The message names the variable. |
| [`CLUSTER_SETTING_UNKNOWN`](errors.md#cluster_setting_unknown) | No setting has this name. The message suggests the nearest one. |
| [`CLUSTER_SETTING_INVALID`](errors.md#cluster_setting_invalid) | The value is out of its range, or does not go with another setting. The message says which. |
| [`CLUSTER_SETTING_UNLICENSED`](errors.md#cluster_setting_unlicensed) | A server's license does not grant `follower-reads`. |
| [`CLUSTER_MEMBER_UNREACHABLE`](errors.md#cluster_member_unreachable) | The leader still waits to hear what every server's license grants. Run the statement again when all of them are up. |
| [`CLUSTER_CHANGE_IN_PROGRESS`](errors.md#cluster_change_in_progress) | Another change is under way. Run the statement again. |
| [`CLUSTER_SETTING_CHANGED`](errors.md#cluster_setting_changed) | Somebody else changed the setting at the same moment. Read `SHOW CLUSTER SETTINGS` first, and then decide. |
| [`CLUSTER_CHANGE_PENDING`](errors.md#cluster_change_pending) | The change may still take effect. Read `SHOW CLUSTER SETTINGS` before you run it again. |
| [`LEADERSHIP_CHANGED`](errors.md#leadership_changed), [`NO_LEADER`](errors.md#no_leader) | Nothing changed. Run the statement again once a server leads. |

## Timing

Keep the defaults when your servers stand in one site. They let another server lead within about a second.

The leader calls each follower every `cluster.timing.heartbeat-interval`. A follower that hears nothing for `cluster.timing.election-timeout`, or up to twice that, starts an election. So a longer election timeout means a slower failover, and a shorter one means elections for nothing when a network or a disk is slow for a moment.

Across sites, give the heartbeat at least the round trip between them and the election timeout ten round trips. Change both in one statement:

```sql
ALTER CLUSTER SET
    'cluster.timing.heartbeat-interval' = '100ms',
    'cluster.timing.election-timeout' = '1s'
```

- Both are whole multiples of `cluster.timing.tick`.
- The election timeout is at least three heartbeat intervals.
- With the default commit timeout, the election timeout is at most `1.75s`.

Another value is refused with `CLUSTER_SETTING_INVALID`.

### A longer commit timeout or election timeout

A server gives each commit a time in which the cluster must decide it: `MNEMIC_COMMIT_PARTICIPANT_DEADLINE`, 15 seconds by default. Both timeouts must fit into it:

| `MNEMIC_COMMIT_PARTICIPANT_DEADLINE` | Longest commit timeout, with an election timeout of `300ms` | Longest election timeout, with a commit timeout of `7s` |
|---|---|---|
| `15s` | `7.5s` | `1.75s` |
| `20s` | `10s` | `3s` |

The exact rule: the deadline is at least twice the commit timeout, and at least the commit timeout + 1 s + 4 × the election timeout.

To raise the deadline, set the variable to the same value on every server and restart them one at a time. `MNEMIC_LOCK_TIMEOUT` and `MNEMIC_MIGRATION_DRAIN_TIMEOUT`, 30 seconds by default, must each be at least twice as long. So `20s` needs both at `40s` ([configuration](../configuration.md#standalone-server-environment)). Then change the cluster's setting.

A server whose deadline is too short for the cluster refuses to start or to join. A running one refuses commits with [`REPLICATION_UNAVAILABLE`](errors.md#replication_unavailable), reports `COMMIT_WINDOW_TOO_SHORT` and logs `REPLICATION_COMMIT_WINDOW_TOO_SHORT` (1925).

### The leader's lease

With `cluster.timing.lease` on, the leader may answer a read without asking a majority first whether it still leads. Asynchronous commits are answered once the leader has saved them. Both become faster:

```sql
ALTER CLUSTER SET 'cluster.timing.lease' = TRUE
```

> [!WARNING]
> Turn the lease on only on Linux machines whose clock counts every pause: hardware, and virtual machines that are never suspended or moved while they run. Elsewhere a leader that was paused can answer a read with old data, and confirm asynchronous writes that the cluster never gets.

- On Windows the setting has no effect: the leader never takes a lease there.
- With the lease, a failover can lose the last asynchronous commits ([how writes are replicated](replication.md)). A synchronous commit always waits for a majority.
- The leader watches the clocks of the others. It leaves a server whose clock runs wrong out of its lease, and gives the lease up when its own clock jumps, which it logs as `CLUSTER_CLOCK_JUMPED` (1748).
- After an election the lease begins after about 38 seconds, since the new leader measures the clocks first. Until then, everything works as without it.
- A leader that waits longer for its lease logs `CLUSTER_LEASE_UNAVAILABLE` (1747) with the reason. `LeaseAllowed` in `SHOW CLUSTER STATUS` says whether it may have one.

### A clock that runs wrong

The leader compares the clock of every server that votes with its own. It reports a server as `CLOCK_DRIFT` when its clock gains or loses more than half a second in 100 seconds, and logs `CLUSTER_CLOCK_RATE_OUT_OF_BOUND` (1733). That limit is half of `cluster.timing.lease-drift-ppm`.

A sound clock is off by far less. Check the clock source of that machine, or the time settings of its virtual machine and its host. A restart of the server does not clear the report. A clock that runs right again does, after about 30 seconds.

`TIMING_MISMATCH` names a server that runs with another timing than the leader. For a moment after a change that is normal. A server that stays so runs another release.

Both leave the cluster at work and the leader ready, with its health degraded ([health reasons](health.md)).

## The variable of each setting

| Setting | Variable |
|---|---|
| `license.file` | `MNEMIC_ENTERPRISE__LICENSE__FILE` |
| `license.revocation-file` | `MNEMIC_ENTERPRISE__LICENSE__REVOCATION_FILE` |
| `cluster.enabled` | `MNEMIC_ENTERPRISE__CLUSTER__ENABLED` |
| `cluster.cluster-id` | `MNEMIC_ENTERPRISE__CLUSTER__CLUSTER_ID` |
| `cluster.node-id` | `MNEMIC_ENTERPRISE__CLUSTER__NODE_ID` |
| `cluster.data-dir` | `MNEMIC_ENTERPRISE__CLUSTER__DATA_DIR` |
| `cluster.listen` | `MNEMIC_ENTERPRISE__CLUSTER__LISTEN` |
| `cluster.advertise` | `MNEMIC_ENTERPRISE__CLUSTER__ADVERTISE` |
| `cluster.client-advertise` | `MNEMIC_ENTERPRISE__CLUSTER__CLIENT_ADVERTISE` |
| `cluster.role` | `MNEMIC_ENTERPRISE__CLUSTER__ROLE` |
| `cluster.bootstrap` | `MNEMIC_ENTERPRISE__CLUSTER__BOOTSTRAP` |
| `cluster.seeds` | `MNEMIC_ENTERPRISE__CLUSTER__SEEDS` |
| `cluster.join-token` | `MNEMIC_ENTERPRISE__CLUSTER__JOIN_TOKEN` |
| `cluster.leave` | `MNEMIC_ENTERPRISE__CLUSTER__LEAVE` |
| `cluster.transfer-on-stop` | `MNEMIC_ENTERPRISE__CLUSTER__TRANSFER_ON_STOP` |
| `cluster.join.discard-local-databases` | `MNEMIC_ENTERPRISE__CLUSTER__JOIN__DISCARD_LOCAL_DATABASES` |
| `cluster.tls.certificate-file` | `MNEMIC_ENTERPRISE__CLUSTER__TLS__CERTIFICATE_FILE` |
| `cluster.tls.key-file` | `MNEMIC_ENTERPRISE__CLUSTER__TLS__KEY_FILE` |
| `cluster.tls.trusted-ca-file` | `MNEMIC_ENTERPRISE__CLUSTER__TLS__TRUSTED_CA_FILE` |
| `cluster.tls.crl-file` | `MNEMIC_ENTERPRISE__CLUSTER__TLS__CRL_FILE` |
| `cluster.tls.key-password` | `MNEMIC_ENTERPRISE__CLUSTER__TLS__KEY_PASSWORD` |
| `cluster.tls.reload-interval` | `MNEMIC_ENTERPRISE__CLUSTER__TLS__RELOAD_INTERVAL` |
| `cluster.replication.mode` | `MNEMIC_ENTERPRISE__CLUSTER__REPLICATION__MODE` |
| `cluster.replication.index-build-quorum` | `MNEMIC_ENTERPRISE__CLUSTER__REPLICATION__INDEX_BUILD_QUORUM` |
| `cluster.replication.commit-timeout` | `MNEMIC_ENTERPRISE__CLUSTER__REPLICATION__COMMIT_TIMEOUT` |
| `cluster.replication.max-batch-bytes` | `MNEMIC_ENTERPRISE__CLUSTER__REPLICATION__MAX_BATCH_BYTES` |
| `cluster.replication.max-queued-bytes` | `MNEMIC_ENTERPRISE__CLUSTER__REPLICATION__MAX_QUEUED_BYTES` |
| `cluster.replication.max-held-bytes` | `MNEMIC_ENTERPRISE__CLUSTER__REPLICATION__MAX_HELD_BYTES` |
| `cluster.replication.max-change-set-bytes-in-flight` | `MNEMIC_ENTERPRISE__CLUSTER__REPLICATION__MAX_CHANGE_SET_BYTES_IN_FLIGHT` |
| `cluster.replication.outcome-retention` | `MNEMIC_ENTERPRISE__CLUSTER__REPLICATION__OUTCOME_RETENTION` |
| `cluster.replication.outcome-cap` | `MNEMIC_ENTERPRISE__CLUSTER__REPLICATION__OUTCOME_CAP` |
| `cluster.timing.tick` | `MNEMIC_ENTERPRISE__CLUSTER__TIMING__TICK` |
| `cluster.timing.heartbeat-interval` | `MNEMIC_ENTERPRISE__CLUSTER__TIMING__HEARTBEAT_INTERVAL` |
| `cluster.timing.election-timeout` | `MNEMIC_ENTERPRISE__CLUSTER__TIMING__ELECTION_TIMEOUT` |
| `cluster.timing.lease-drift-ppm` | `MNEMIC_ENTERPRISE__CLUSTER__TIMING__LEASE_DRIFT_PPM` |
| `cluster.timing.lease` | `MNEMIC_ENTERPRISE__CLUSTER__TIMING__LEASE` |
| `cluster.snapshots.interval` | `MNEMIC_ENTERPRISE__CLUSTER__SNAPSHOTS__INTERVAL` |
| `cluster.snapshots.log-size-threshold` | `MNEMIC_ENTERPRISE__CLUSTER__SNAPSHOTS__LOG_SIZE_THRESHOLD` |
| `cluster.snapshots.full-interval` | `MNEMIC_ENTERPRISE__CLUSTER__SNAPSHOTS__FULL_INTERVAL` |
| `cluster.snapshots.retain` | `MNEMIC_ENTERPRISE__CLUSTER__SNAPSHOTS__RETAIN` |
| `cluster.snapshots.chunk-size` | `MNEMIC_ENTERPRISE__CLUSTER__SNAPSHOTS__CHUNK_SIZE` |
| `cluster.learners.bandwidth-limit` | `MNEMIC_ENTERPRISE__CLUSTER__LEARNERS__BANDWIDTH_LIMIT` |
| `cluster.learners.auto-promotion` | `MNEMIC_ENTERPRISE__CLUSTER__LEARNERS__AUTO_PROMOTION` |
| `cluster.learners.auto-promotion-after` | `MNEMIC_ENTERPRISE__CLUSTER__LEARNERS__AUTO_PROMOTION_AFTER` |
| `cluster.learners.promotion-max-lag` | `MNEMIC_ENTERPRISE__CLUSTER__LEARNERS__PROMOTION_MAX_LAG` |
| `cluster.learners.promotion-max-lag-time` | `MNEMIC_ENTERPRISE__CLUSTER__LEARNERS__PROMOTION_MAX_LAG_TIME` |
| `cluster.follower-reads.enabled` | `MNEMIC_ENTERPRISE__CLUSTER__FOLLOWER_READS__ENABLED` |
| `cluster.follower-reads.default-max-staleness` | `MNEMIC_ENTERPRISE__CLUSTER__FOLLOWER_READS__DEFAULT_MAX_STALENESS` |
| `cluster.consistency-check.interval` | `MNEMIC_ENTERPRISE__CLUSTER__CONSISTENCY_CHECK__INTERVAL` |
| `cluster.consistency-check.max-bytes-per-second` | `MNEMIC_ENTERPRISE__CLUSTER__CONSISTENCY_CHECK__MAX_BYTES_PER_SECOND` |
| `cluster.consistency-check.slice-bytes` | `MNEMIC_ENTERPRISE__CLUSTER__CONSISTENCY_CHECK__SLICE_BYTES` |
| `cluster.consistency-check.round-timeout` | `MNEMIC_ENTERPRISE__CLUSTER__CONSISTENCY_CHECK__ROUND_TIMEOUT` |
| `cluster.log.segment-size` | `MNEMIC_ENTERPRISE__CLUSTER__LOG__SEGMENT_SIZE` |
| `cluster.log.retain-entries` | `MNEMIC_ENTERPRISE__CLUSTER__LOG__RETAIN_ENTRIES` |
| `cluster.log.member-hold` | `MNEMIC_ENTERPRISE__CLUSTER__LOG__MEMBER_HOLD` |
| `cluster.log.max-hold-size` | `MNEMIC_ENTERPRISE__CLUSTER__LOG__MAX_HOLD_SIZE` |
| `cluster.storage.max-sync-duration` | `MNEMIC_ENTERPRISE__CLUSTER__STORAGE__MAX_SYNC_DURATION` |
| `cluster.recovery.force-single-voter` | `MNEMIC_ENTERPRISE__CLUSTER__RECOVERY__FORCE_SINGLE_VOTER` |
| `cluster.recovery.force-keep-through` | `MNEMIC_ENTERPRISE__CLUSTER__RECOVERY__FORCE_KEEP_THROUGH` |
| `cluster.recovery.force-leave` | `MNEMIC_ENTERPRISE__CLUSTER__RECOVERY__FORCE_LEAVE` |
| `cluster.recovery.auto-reinstall` | `MNEMIC_ENTERPRISE__CLUSTER__RECOVERY__AUTO_REINSTALL` |
| `cluster.recovery.auto-reinstall-delay` | `MNEMIC_ENTERPRISE__CLUSTER__RECOVERY__AUTO_REINSTALL_DELAY` |
| `cluster.recovery.auto-reinstall-limit` | `MNEMIC_ENTERPRISE__CLUSTER__RECOVERY__AUTO_REINSTALL_LIMIT` |
| `cluster.recovery.max-concurrent-reinstalls` | `MNEMIC_ENTERPRISE__CLUSTER__RECOVERY__MAX_CONCURRENT_REINSTALLS` |
| `cluster.recovery.preserved-limit` | `MNEMIC_ENTERPRISE__CLUSTER__RECOVERY__PRESERVED_LIMIT` |
| `cluster.recovery.preserved-retention` | `MNEMIC_ENTERPRISE__CLUSTER__RECOVERY__PRESERVED_RETENTION` |
| `cluster.recovery.min-free-space` | `MNEMIC_ENTERPRISE__CLUSTER__RECOVERY__MIN_FREE_SPACE` |
| `cluster.recovery.trust-configured-anchors` | `MNEMIC_ENTERPRISE__CLUSTER__RECOVERY__TRUST_CONFIGURED_ANCHORS` |
| `cluster.upgrade.auto-finalize` | `MNEMIC_ENTERPRISE__CLUSTER__UPGRADE__AUTO_FINALIZE` |
| `observability.metrics.enabled` | `MNEMIC_ENTERPRISE__OBSERVABILITY__METRICS__ENABLED` |

The two secrets also take a variable that names a file: `MNEMIC_ENTERPRISE__CLUSTER__JOIN_TOKEN_FILE` and `MNEMIC_ENTERPRISE__CLUSTER__TLS__KEY_PASSWORD_FILE`.

## See also

- [Set up a cluster](setup.md) — the settings of a new cluster, step by step.
- [How writes are replicated](replication.md) — synchronous and asynchronous commits.
- [Cluster statements](statements.md) — every `ALTER CLUSTER` statement.
- [Cluster views](views.md) — every column of `SHOW CLUSTER SETTINGS`.
- [Configuration](../configuration.md) — the server's own settings.
