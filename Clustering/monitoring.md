# Monitor a cluster

Available in: **Mnemic Enterprise**, license capability `cluster`.

Set up the few alerts that matter for a cluster first, then look up any metric that a server exports.

Each server exports the metrics of its own part in the cluster beside those that [every server has](../operations.md#health-and-metrics), at `/metrics` on its diagnostics port:

```bash
curl http://127.0.0.1:5151/metrics
```

Among others, the leader of a healthy cluster of three answers:

```text
mnemic_cluster_role 3
mnemic_cluster_fault_tolerance 1
mnemic_cluster_peer_lag_time_seconds{peer="node-2"} 0
mnemic_cluster_peer_lag_time_seconds{peer="node-3"} 0
```

Collect them from every server, since each knows only its own. `observability.metrics.enabled` set to false turns the metrics of the add-on off ([settings](settings.md)).

## At a glance

Alert on these first. A number is an event, which you find in the server's log or as a rise of `mnemic_cluster_events_total` with that `code`.

| Alert when | What it means | Look at |
|---|---|---|
| No server reads `mnemic_cluster_role` 3 for longer than an election takes | The cluster has no leader and takes no writes. | [`NO_LEADER`](health.md#no_leader) |
| `mnemic_cluster_fault_tolerance` is 0 on the leader for longer than a restart takes | The cluster cannot lose another server: one that votes is away, has halted or is far behind. It is always 0 with fewer than three servers that vote, or when only one of them holds data. | [`PEER_UNREACHABLE`](health.md#peer_unreachable), [`PEER_CANNOT_CAMPAIGN`](health.md#peer_cannot_campaign) |
| Event 1530, 1762, 1764, 1797 or 1798 is **in the log** | A server stopped itself. | [Events](events.md#event-1530) |
| `mnemic_cluster_apply_halted` is 1 | A server applies nothing more, until it is mended. | [`APPLY_HALTED`](health.md#apply_halted) |
| Event 1795 is not followed by 1796 within a minute | A server stands still. | [1795](events.md#event-1795) |
| Event 1982 or 1983 | The servers hold different data. | [1982](replication-events.md#event-1982), [1983](replication-events.md#event-1983) |
| Event 1768 | The disk of a server is low on space. | [`DATA_DIR_LOW_SPACE`](health.md#data_dir_low_space) |
| `mnemic_cluster_peer_lag_time_seconds` keeps rising for a server | That server falls behind. | [A server that is slow](#a-server-that-is-slow-or-falls-behind) |
| `mnemic_cluster_tls_certificate_expiry_seconds` is below 30 days, and again below 7 | A certificate ends, and the servers will refuse each other. | [1774](events.md#event-1774) |
| `mnemic_enterprise_license_expiry_seconds` is below 14 days | The license ends. | [Licensing](../licensing.md) |
| `mnemic_cluster_transport_handshakes_total` with `outcome="refused"` rises | A server, or a stranger, is turned away. | [The reasons](#reasons-of-a-refused-connection) |

A server that stops itself is gone before the next collection, so no metric shows events 1762, 1764, 1797 and 1798. Alert on them in the log, by number and not by level.

As expressions for Prometheus, some of them are:

```text
max(mnemic_cluster_role) < 3
absent(mnemic_cluster_role)
mnemic_cluster_fault_tolerance == 0 and mnemic_cluster_role == 3
mnemic_cluster_apply_halted == 1
increase(mnemic_cluster_events_total{code=~"1768|1982|1983"}[10m]) > 0
mnemic_cluster_tls_certificate_expiry_seconds < 30 * 86400
mnemic_enterprise_license_expiry_seconds < 14 * 86400
```

## Read a metric

- **Metrics of the leader count only on the leader.** A server that stops leading goes on showing the last value of a metric such as `mnemic_cluster_peer_lag` until it restarts. So does the leader for a server you removed. Read them where `mnemic_cluster_role` is 3.
- **A name that ends in `_total`** only rises, and begins at 0 at each start. Alert on its rise. Each event number, and each reason of a refused connection, is there from the first collection with 0.
- **A counter or a duration that has counted nothing** since the start is not there yet, except those two. A missing `mnemic_cluster_reinstalls_total` means that nothing was reinstalled.
- **A duration** is a histogram, with `_bucket`, `_sum` and `_count` after its name.
- **The number of series is bounded.** Beyond 256 for a metric of the cluster or of its connections, 64 of replication and 512 of events, further ones are counted together in a series with `otel_metric_overflow="true"`, or left out where the metric can also fall.

## A server that is slow or falls behind

Compare two metrics on the leader for that server: `mnemic_cluster_peer_lag_time_seconds` and `mnemic_cluster_transport_round_trip_seconds`.

| Lag | Round trip | Where to look |
|---|---|---|
| Rises | Rises | The network to that server, or its whole process, such as a CPU that is overloaded. |
| Rises | Steady | Its disk, or how fast it applies changes. |
| Any | No new values | `mnemic_cluster_transport_probes_unanswered_total`. If it rises while `mnemic_cluster_transport_connected` is 1, the server is very slow, stands still or is reached in one direction only. |

`mnemic_cluster_transport_dropped_total` with `purpose="raft"` and `reason="overflow"` rises when a server or the network to it takes the changes more slowly than they are written.

## Metrics

A server without a cluster exports only the four `mnemic_enterprise_license_` metrics, which stand under [licensing](../licensing.md).

### State, leader and members

| Metric | Labels | What it tells |
|---|---|---|
| `mnemic_cluster_role` |  | What the server is: 0 follower, 1 and 2 in an election, 3 leader. |
| `mnemic_cluster_term` |  | The number of the leader's term. It rises with each election. |
| `mnemic_cluster_fault_tolerance` |  | On the leader: how many servers that vote can fail while the cluster still takes writes and has a server with the data. |
| `mnemic_cluster_elections_total` |  | Elections this server started, and each time it asked whether it could win one. |
| `mnemic_cluster_step_downs_total` | `reason` | How often it stopped leading. |
| `mnemic_cluster_commit_index` |  | The position in the log up to which a majority holds everything. |
| `mnemic_cluster_applied_index` |  | The position up to which this server has applied it. |
| `mnemic_cluster_peer_match_index` | `peer` | On the leader: the position up to which each server holds the log. |
| `mnemic_cluster_peer_lag` | `peer` | On the leader: how many entries of the log each server lacks. |
| `mnemic_cluster_peer_lag_time_seconds` | `peer` | On the leader: how old the first entry is that each server lacks. 0 when it lacks none. |
| `mnemic_cluster_peer_lag_size_bytes` | `peer` | On the leader: how many bytes each server lacks. |
| `mnemic_cluster_driver_stalled` |  | 1 while the server's part in the cluster stands still. |
| `mnemic_cluster_driver_stalls_total` |  | How often it stood still. |
| `mnemic_cluster_proposals_in_flight` |  | Changes this server has sent out and whose outcome is open. |
| `mnemic_cluster_proposal_duration_seconds` | `outcome` | How long they took. |
| `mnemic_cluster_proposals_dropped_total` | `reason` | Changes dropped before they were sent. |
| `mnemic_cluster_messages_rejected_total` | `reason` | Messages of other servers that were refused. |
| `mnemic_cluster_version_active` |  | The active version of the cluster. 0 before the first one. |
| `mnemic_cluster_version_target` |  | On the leader: the version an upgrade waits to reach. Absent when none waits. |
| `mnemic_cluster_format_level` |  | The data format the cluster writes. |
| `mnemic_cluster_lease_enabled` |  | 1 while `cluster.timing.lease` is on. |
| `mnemic_cluster_lease_allowed` |  | On the leader: 1 while enough servers support its lease. |
| `mnemic_cluster_lease_remaining_seconds` |  | On the leader: how long the lease still holds. 0 without one. |

### Applying, snapshots and disk

| Metric | Labels | What it tells |
|---|---|---|
| `mnemic_cluster_apply_halted` |  | 1 while the server has stopped applying changes and is not mended. |
| `mnemic_cluster_apply_duration_seconds` |  | How long it took to apply a batch of changes. |
| `mnemic_cluster_reinstalls_total` | `reason`, `outcome` | Reinstallations from the leader, by the code of the halt. |
| `mnemic_cluster_preserved_copies` |  | Copies of old data that reinstallations kept. |
| `mnemic_cluster_preserved_size_bytes` |  | Their size. |
| `mnemic_cluster_snapshot_sent_bytes_total` |  | Bytes of snapshots sent. |
| `mnemic_cluster_snapshot_received_bytes_total` |  | Bytes of snapshots received and verified. |
| `mnemic_cluster_snapshot_quarantined_total` |  | Damaged snapshots set aside since the start. |
| `mnemic_cluster_log_size_bytes` |  | The size of the log on disk. |
| `mnemic_cluster_log_first_index` |  | The oldest position the log still holds. |
| `mnemic_cluster_log_backlog_bytes` |  | The log kept until this server has applied and saved it. Absent on a witness. |
| `mnemic_cluster_log_held_bytes` |  | The log kept only for a server that is away or for the older snapshot. |
| `mnemic_cluster_log_replay_released` |  | 1 while a halted server has given up the log it kept for itself. |
| `mnemic_cluster_disk_usage_bytes` | `kind` | What the files of `cluster.data-dir` take. |
| `mnemic_cluster_disk_free_bytes` | `volume` | The free bytes of its volume. |
| `mnemic_cluster_disk_total_bytes` | `volume` | The size of its volume. |

### Connections and certificates

| Metric | Labels | What it tells |
|---|---|---|
| `mnemic_cluster_transport_connected` | `peer` | 1 while this server has a connection to the other, 0 while not. |
| `mnemic_cluster_transport_round_trip_seconds` | `peer` | How long the other server takes to answer. Measured every 2 seconds. |
| `mnemic_cluster_transport_probes_unanswered_total` | `peer` | Measurements that got no answer within 2 seconds. |
| `mnemic_cluster_transport_sent_bytes_total` | `peer`, `purpose` | Bytes sent. |
| `mnemic_cluster_transport_received_bytes_total` | `peer`, `purpose` | Bytes received. |
| `mnemic_cluster_transport_dropped_total` | `peer`, `purpose`, `reason` | Messages never sent. |
| `mnemic_cluster_transport_handshakes_total` | `direction`, `outcome`, `reason` | Attempts to connect, on both ends. |
| `mnemic_cluster_transport_connections_untrusted_total` | `reason` | Open connections closed because a certificate was not trusted any more. |
| `mnemic_cluster_tls_certificate_expiry_seconds` | `kind`, `fingerprint` | The time until each certificate ends. Negative afterwards. |
| `mnemic_cluster_tls_certificate_reloads_total` | `reason`, `outcome` | Reloads of the certificate files. |

### Commits and databases

| Metric | Labels | What it tells |
|---|---|---|
| `mnemic_replication_commits_total` | `mode`, `outcome` | Commits, by how they ended. |
| `mnemic_replication_commit_duration_seconds` | `mode` | How long the cluster took to accept a commit. |
| `mnemic_replication_inflight` |  | Commits that wait for an answer. |
| `mnemic_replication_async_acks_total` | `path` | Commits to asynchronous collections, by how they were answered. |
| `mnemic_replication_window_waits_total` | `outcome` | Commits answered only after their decision was sent out. |
| `mnemic_replication_queue_bytes` | `lane` | Bytes that wait to be sent. |
| `mnemic_replication_queue_wait_seconds` | `lane` | How long they waited. |
| `mnemic_replication_decision_duration_seconds` |  | How long a decision on commits took. |
| `mnemic_replication_decision_items` |  | How many commits each decision held. |
| `mnemic_replication_entry_bytes` | `type` | The size of each entry sent. |
| `mnemic_replication_apply_duration_seconds` |  | How long a database took to apply a change, or several at once. |
| `mnemic_replication_apply_batch_size` |  | How many changes it applied at once. |
| `mnemic_replication_held_bytes` | `kind` | Changes received and not applied yet. |
| `mnemic_replication_held_oldest_age_seconds` |  | How long the oldest of them has waited. |
| `mnemic_replication_apply_spilled_databases` |  | Databases so far behind that their changes are read back from the disk. |
| `mnemic_replication_apply_refill_bytes_total` |  | Bytes read back for them. |
| `mnemic_replication_outcomes` |  | Ended transactions the server remembers. |
| `mnemic_replication_outcomes_over_cap_total` |  | How often there were more than `cluster.replication.outcome-cap`. |
| `mnemic_replication_leader_wait_duration_seconds` | `where`, `outcome` | How long a client waited for a leader. |
| `mnemic_replication_sessions_ended_total` | `reason` | Sessions ended because the leadership moved. |
| `mnemic_replication_sessions_evicted_total` |  | Sessions beyond the 65,536 that a server follows. |
| `mnemic_replication_portable_state_catch_ups_total` | `outcome` | How often a server waited for the leader's users and grants before it refused somebody. |

### Index builds and the check

| Metric | Labels | What it tells |
|---|---|---|
| `mnemic_replication_index_builds_in_progress` |  | Index builds on this server. |
| `mnemic_replication_index_builds_run_failures_total` |  | Attempts that failed. |
| `mnemic_replication_index_builds_quorum_wait_seconds` |  | On the leader: how long a finished build waited for the other servers. |
| `mnemic_replication_index_builds_publish_held_apply_seconds` |  | How long an index held up the changes of its database as it took effect. |
| `mnemic_replication_consistency_rounds_total` | `outcome` | Comparisons of the servers' copies. Every server with data counts the same ones, so do not add them up. |
| `mnemic_replication_consistency_missed_total` | `reason` | Servers that could not be compared ([the reasons](consistency-check.md#a-server-could-not-be-compared)). |
| `mnemic_replication_consistency_bytes_total` |  | Bytes this server read for it. |
| `mnemic_replication_consistency_last_passed_age_seconds` |  | How long ago the check last passed, for the database that has waited longest. |

### Events

| Metric | Labels | What it tells |
|---|---|---|
| `mnemic_cluster_events_total` | `code` | Events from 1600 on, by number. |
| `mnemic_cluster_events_by_level_total` | `level` | The same events by level. |
| `mnemic_cluster_events_unwritten_total` |  | Events kept in memory only, because the disk did not keep up with them. |

## Label values

| Label | Values |
|---|---|
| `peer` | The `cluster.node-id` of a server of the cluster. `_OTHER` stands for all others, such as one that asks to join. |
| `purpose` | `raft` (the changes), `snapshot`, `forward` (statements passed on), `control` |
| `kind` of the disk | `log`, `snapshots`, `incoming`, `state-machine`, `rollback`, `preserved`, `events`, `other` |
| `kind` of a certificate | `node` (the server's own), `intermediate`, `anchor` (a trusted authority) |
| `kind` of held bytes | `memory`, `spilled` (to be read back from the disk) |
| `volume` | `cluster`, the volume of `cluster.data-dir` |
| `mode` | `sync` |
| `direction` | `inbound`, `outbound` |
| `outcome` of a commit | `committed`, `timeout`, `leadership`, `busy`, `settled`, `unavailable`, `unsupported`, `unknown` |
| `outcome` of a change sent out | `Committed`, `Superseded` (another change took its place), `Indeterminate` (this server cannot tell) |
| `outcome` of a wait for a leader | `leader`, `ready` (the leader had the database ready), `expired`, `cancelled` |
| `outcome` of a window wait | `committed`, `leadership`, `unknown` |
| `outcome` of a reinstallation | `completed`, `failed`, `held` |
| `outcome` of a comparison | `agreed`, `mismatch`, `unresolved`, `unverified` |
| `outcome` of a catch-up | `current`, `caught-up`, `timed-out`, `unavailable`, `cancelled` |
| `reason` of a step-down | `quorum-lost` (the majority was lost), `transfer`, `forced`, `removed`, `higher-term` (another leader was elected) |
| `reason` of a dropped change | `Backpressure` (too many changes are undecided), `TransferInProgress` and `LeaderLeaving` (another server takes the lead), `LeaderNotReady` (its election is a moment ago), `WitnessLeader`. Any other is a change of the members that was refused. |
| `reason` of a dropped message | `overflow`, `connection-lost` |
| `reason` of a rejected message | `version`, `malformed`, `sender`, `recipient`, `genesis`, `refused` |
| `reason` of a connection that lost its trust | `expired`, `anchor-removed`, `revoked`, `crl` |
| `reason` and `outcome` of a reload | `statement`, `interval` and `reloaded`, `trust-reloaded`, `unchanged`, `failed` |
| `path` | `sync`, `lease`, `commit` |
| `lane` | `data`, `control` |
| `type` | `data`, `part` (of a large transaction), `decision` |
| `where` | `connect`, `statement` |
| `reason` of an ended session | [The reasons of event 1942](replication-events.md#reasons-of-event-1942) |
| `level` | `trace`, `debug`, `information`, `warning`, `error`, `critical` |
| `code` | The number of an [event](events.md) or a [replication event](replication-events.md) |

A failed reload is logged only when the same files fail at two intervals in a row. The metric counts each one, so alert on `outcome="failed"` to see the first.

### Reasons of a refused connection

`mnemic_cluster_transport_handshakes_total` counts each attempt on both ends. Its `outcome` is `established`, `refused` or `failed`, and its `reason` one of these:

| `reason` | What it means |
|---|---|
| `none` | The connection was established. |
| `untrusted` | The certificate comes from no trusted authority. |
| `revoked`, `crl` | The certificate is revoked by a statement or a setting, or by a revocation list. |
| `expired` | The certificate has ended or is not valid yet. |
| `usage` | The certificate may not be used for this purpose. |
| `identity` | The certificate belongs to another server than the caller says, or two servers use one `cluster.node-id`. |
| `cluster` | The caller belongs to another cluster. |
| `not-authorized` | The caller is no server of this cluster, or was removed. |
| `version` | The releases do not understand each other. |
| `malformed` | The caller does not speak the protocol of the cluster. |
| `limit` | Too many connections. |
| `recycled` | The connection was closed to take up a new certificate. |
| `timeout` | The other end did not answer in time. |
| `other` | See event [1602](events.md#event-1602) or [1603](events.md#event-1603). |

## See also

- [Health reasons](health.md) — look up why a server is degraded or unhealthy.
- [Cluster events](events.md) — look up an event by its number.
- [Replication events](replication-events.md) — look up an event of a database's replication.
- [Run a cluster from day to day](operations.md) — set up readiness and load balancers.
- [Operations](../operations.md) — see the health checks and metrics that every server has.
