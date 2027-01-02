# Health reasons

Available in: **Mnemic Enterprise**, license capability `cluster`.

Look up why a server of a cluster reports that it is degraded or unhealthy, and read what to do about it.

Ask the server itself, on its diagnostics port. One check answers for its part in the cluster, the other for its databases. Each names a verdict and the reasons for it, the most severe first:

```bash
curl http://127.0.0.1:5151/health/cluster
curl http://127.0.0.1:5151/health/replication
```

A healthy server answers the first with:

```json
{"name":"cluster","status":"healthy","contributesToReadiness":false,"reasons":[]}
```

`SHOW CLUSTER HEALTH` shows what the first check does, with a sentence for each reason. It leaves out the reasons of the databases, which begin with `REPLICATION_`, `INDEX_BUILD_` or `COMMIT_WINDOW_`. It answers for the server that the session is on, and an ordinary session is handed on to the leader. To ask a follower, connect to it with `direct=true` ([views](views.md)).

## At a glance

| Verdict | What it means |
|---|---|
| healthy | Nothing to do. |
| degraded | The server works, and something needs attention or is under way. |
| unhealthy | The server does not do its part. In a cluster of three, one unhealthy server means that you cannot lose another, unless it only says `DRAINING`. |

- **Begin with the first reason.** Others often follow from it.
- **Ask every server.** The leader reports what it sees of the others, and those reasons begin with "On the leader".
- **If every server says `NO_LEADER`,** the cluster takes no writes. Begin there.

The reasons stand in three groups: [act now](#act-now), [look today](#look-today) and [passes by itself](#passes-by-itself). Search the page for the code. A link to a reason ends in its code in lower case, as in `health.md#no_leader`.

## Act now

| Reason | Verdict | What it means | What to do |
|---|---|---|---|
| <a id="apply_halted"></a>`APPLY_HALTED` | unhealthy | The server stopped applying changes for good. It serves nothing, and the cluster goes on without it. Event [1730](events.md#event-1730) gives a code. | Look up the code in [recovery](recovery.md). Most often you reinstall the server from the leader. |
| <a id="bootstrap_refused"></a>`BOOTSTRAP_REFUSED` | unhealthy | The server was to form the cluster and refused for good. A seed already belongs to a cluster, a leader reached this server, or another server is to form the cluster too. | Take `cluster.bootstrap` off this server if the cluster exists. Only one server may have it ([setup](setup.md)). Event [1761](events.md#event-1761). |
| <a id="certificate_untrusted"></a>`CERTIFICATE_UNTRUSTED` | unhealthy | The server's own certificate is not valid by its own trust: it has ended or is not valid yet, is revoked, or comes from an authority that is not trusted. The other servers refuse it. | If it is not valid yet, check the clock of the machine. Otherwise install a certificate that is trusted and reload. That clears it ([security](security.md)). Event [1776](events.md#event-1776). |
| <a id="cluster_start_failed"></a>`CLUSTER_START_FAILED` | unhealthy | The server's part in the cluster failed to start, and the server is asked to stop. On the check `replication` it reads degraded. | Read events [1530](events.md#event-1530) and [1798](events.md#event-1798) in the log. |
| <a id="commit_window_too_short"></a>`COMMIT_WINDOW_TOO_SHORT` | degraded | A database allows its commits less time than the cluster needs, so all of them are refused. | Set back the change of `cluster.replication.commit-timeout` or `cluster.timing.election-timeout`, or give this server the commit deadline of the others ([settings](settings.md#a-longer-commit-timeout-or-election-timeout)). Replication event [1925](replication-events.md#event-1925). |
| <a id="data_dir_low_space"></a>`DATA_DIR_LOW_SPACE` | degraded | The volume of `cluster.data-dir` is low. Less is free than the larger of 5% of its size and twice the newest snapshot. The server still serves. | Free space or enlarge the volume. It clears once 1% of the volume more than that is free ([operations](operations.md)). Event [1768](events.md#event-1768). |
| <a id="diverged"></a>`DIVERGED` | unhealthy | This server holds changes that the cluster's log contradicts, and it applies nothing more. | Look up the code of event [1731](events.md#event-1731) in [recovery](recovery.md). Do not delete its directories before that. |
| <a id="driver_stalled"></a>`DRIVER_STALLED` | unhealthy | The server's part in the cluster stands still, as when the disk does not answer or the CPU is overloaded. It takes no writes and no reads. | Look at the disk and the CPU. It clears by itself when the server goes on. Event [1795](events.md#event-1795). |
| <a id="duplicate_node_id"></a>`DUPLICATE_NODE_ID` | degraded | Two running servers use the same `cluster.node-id`, and this server refuses both. `SHOW CLUSTER STATUS` names the id. | Stop the one that should not run. It clears once the other alone has connected for 60 seconds, or when the id is removed from the cluster. Event [1615](events.md#event-1615). |
| <a id="node_id_in_use"></a>`NODE_ID_IN_USE` | unhealthy | The other servers refuse this one, because a second running server has the same `cluster.node-id`, such as a copy of its machine. | Stop the copy that should not run, and leave the other running. To run the copy as a server of its own, give it a new `cluster.node-id` and an empty `cluster.data-dir` ([members](members.md)). Event [1784](events.md#event-1784). |
| <a id="no_leader"></a>`NO_LEADER` | unhealthy | This server has heard no leader for an election timeout. If every server says so, the cluster has lost its majority and takes no writes. | Bring the missing servers back, or mend the network. If this server alone says so, look at its own connections. If a majority is lost for good, see [break-glass](break-glass.md). |
| <a id="no_data_leader"></a>`NO_DATA_LEADER` | unhealthy | A witness has led for ten election timeouts (3 seconds by default), as no server with data can take over: each has halted, is behind, is down or may not lead. The cluster takes no writes. The witness and every server that follows it say so. | Bring a server with data back. If [all of them halted](recovery.md#every-server-with-data-halted), follow the steps there. |
| <a id="peer_cannot_campaign"></a>`PEER_CANNOT_CAMPAIGN` | degraded | On the leader: another server may not take the lead. It has halted, or its log contradicts the cluster's, or its copy of a database is in doubt. | Read the health of that server itself. If it says `REPLICATION_INCONSISTENT`, follow [the check](consistency-check.md). Otherwise find which servers hold the acknowledged writes before you remove it or clear its directory ([recovery](recovery.md)). |
| <a id="peer_unreachable"></a>`PEER_UNREACHABLE` | degraded | On the leader: a server that votes has not been heard from for an election timeout. The cluster can lose one server fewer. | Check that server and the network to it. Event [1707](events.md#event-1707). |
| <a id="raft_failed"></a>`RAFT_FAILED` | unhealthy | The server's part in the cluster failed or hung, and the server stopped itself. | Start it again. If it repeats, look at CPU and memory, and report it with the log. Event [1764](events.md#event-1764). |
| <a id="reinstall_held"></a>`REINSTALL_HELD` | unhealthy | The server is to replace its data with the leader's, and cannot go on. `SHOW CLUSTER STATUS` gives the reason ([below](#reasons-of-reinstall_held)). | Do what event [1754](events.md#event-1754) says ([recovery](recovery.md)). |
| <a id="removed"></a>`REMOVED` | unhealthy | This server was removed from the cluster. | Stop it, if you meant to remove it. To use the machine again, see [directories](directories.md). Event [1717](events.md#event-1717). |
| <a id="replication_apply_stalled"></a>`REPLICATION_APPLY_STALLED` | degraded | A database has waited 10 seconds or more for one change to be applied or written to disk. | Check the disk and the load of this server. Replication event [1913](replication-events.md#event-1913). |
| <a id="replication_inconsistent"></a>`REPLICATION_INCONSISTENT` | degraded | The servers hold different copies of a database, and no majority says which is right. No other server takes over from the leader until that is settled. | Do not restart the leader now. Follow [the check](consistency-check.md). Replication event [1983](replication-events.md#event-1983). |
| <a id="startup_refused"></a>`STARTUP_REFUSED` | unhealthy | The server refused its start because of a contradiction that does not pass by itself. | Correct the setting that `SHOW CLUSTER STATUS` and event [1761](events.md#event-1761) name, and start the server again. |
| <a id="state_lost"></a>`STATE_LOST` | unhealthy | The server's log contradicts the leader's. Either this server lost entries it acknowledged, or the leader lacks a write, and this server may hold its only copy. It votes no more. | Find which servers hold the acknowledged writes before clearing any data directory ([recovery](recovery.md)). Event [1765](events.md#event-1765). |
| <a id="storage_failed"></a>`STORAGE_FAILED` | unhealthy | Reading or persisting the cluster's log or state failed, and the server stopped itself. | Check the disk under `cluster.data-dir`. Event [1762](events.md#event-1762) names the file. |
| <a id="storage_stalled"></a>`STORAGE_STALLED` | unhealthy | A write to disk took longer than `cluster.storage.max-sync-duration`, and the server stopped itself. It comes with `STORAGE_FAILED` and `DRIVER_STALLED`. | Check the disk under `cluster.data-dir`, or under the database that event [1797](events.md#event-1797) names. |

### Reasons of REINSTALL_HELD

| Reason | What lifts it |
|---|---|
| `OPERATOR_NEEDED` | The server does not reinstall itself after this halt. Do what `HaltCure` says ([recovery](recovery.md#a-server-halted)), most often a restart first, and `ALTER CLUSTER REINSTALL NODE` if it halts again. |
| `RATE_LIMITED` | It has reinstalled itself `cluster.recovery.auto-reinstall-limit` times within a day. Run the statement, or wait until the oldest is a day old. |
| `INSTALL_FAILING` | Three attempts failed in a row. Find the cause in event [1756](events.md#event-1756), then run the statement. |
| `REINSTALL_LOOP` | The halt came back three times. Find its cause on this server first. |
| `PRESERVE_LIMIT` | Too many copies of old data are kept. Drop one you do not need any more with `ALTER CLUSTER DROP PRESERVED`. |
| `PRESERVE_WAITS` | The server waits for a database that is still opening before it copies the old data. It goes on by itself. Do not restart the server, since the opening would begin again. |
| `PRESERVE_FAILED` | The old data could not be copied. The server tried up to five times, or once if the disk or the storage key refused it. Mend the cause and restart the server, which tries again. |
| `NO_SPACE` | The disk lacks room. Event [1756](events.md#event-1756) gives the bytes needed. |
| `STORAGE_KEY_MISMATCH` | The server lacks a storage key. Add it to its key file, below the keys it has, and restart it. |
| `NO_DATA_SOURCE` | A witness leads, or the leader has no data. It goes on by itself once a server with data leads ([recovery](recovery.md#every-server-with-data-halted)). |
| `NOT_CORROBORATED` | It waits until a majority of the servers that vote and hold data has applied the change it stopped at. Bring the others back. |
| `NOT_CURABLE` | No reinstallation cures this halt. Mend its cause and restart, or remove the server and add it again with a new `cluster.node-id`. |
| `STATE_LOST` | As for [`STATE_LOST`](#state_lost) above. |

## Look today

| Reason | Verdict | What it means | What to do |
|---|---|---|---|
| <a id="bootstrap_flag_unsafe"></a>`BOOTSTRAP_FLAG_UNSAFE` | degraded | `cluster.bootstrap` is still set, and the server knows no seed but itself. Started with an empty directory, it would form a second cluster. | Remove `cluster.bootstrap`, or list the other servers in `cluster.seeds`. Event [1782](events.md#event-1782). |
| <a id="certificate_expiring"></a>`CERTIFICATE_EXPIRING` | degraded | The server's certificate, one of its chain or the authority it comes from ends within 7 days. | Renew the certificate and reload ([security](security.md#replace-a-servers-certificate)), or [move to a new authority](security.md#move-to-a-new-authority) if that is what ends. The server looks again after each reload and every hour. Event [1774](events.md#event-1774). |
| <a id="certificate_reload_failed"></a>`CERTIFICATE_RELOAD_FAILED` | degraded | The certificate, its key or the trusted authorities could not be reloaded. The server keeps the certificate it had. | Correct the file that event [1775](events.md#event-1775) names. If the log holds [1663](events.md#event-1663) instead, no file is wrong, and the server tries again by itself. The next reload that succeeds clears it. |
| <a id="certificate_revocation_list_stale"></a>`CERTIFICATE_REVOCATION_LIST_STALE` | degraded | A revocation list is past its next update. What its authority has revoked since is not refused. | Put the current list in `cluster.tls.crl-file` and reload. Event [1778](events.md#event-1778). |
| <a id="certificate_revocation_list_unverified"></a>`CERTIFICATE_REVOCATION_LIST_UNVERIFIED` | degraded | A revocation list was not signed by the authority it names, or that one may not sign lists. The list does not apply. | Replace it with the list the authority signed, and reload. Event [1778](events.md#event-1778). |
| <a id="clock_drift"></a>`CLOCK_DRIFT` | degraded | On the leader: the clock of another server runs too fast or too slow. The bound is half of `cluster.timing.lease-drift-ppm`. | Check the clock source of the server that event [1733](events.md#event-1733) names. |
| <a id="follower_reads_unlicensed"></a>`FOLLOWER_READS_UNLICENSED` | degraded | Follower reads are turned on, but the license this server started with does not grant them. It answers none. | Install a license with `follower-reads` and restart the server. Event [1788](events.md#event-1788). |
| <a id="format_above_cluster"></a>`FORMAT_ABOVE_CLUSTER` | degraded | This server's databases are in a newer format than the cluster uses. It leads only when no other server can, and then takes no writes. | Run `ALTER CLUSTER FINALIZE UPGRADE` once no server has to go back, or replace this server ([upgrades](upgrades.md)). Event [1685](events.md#event-1685). |
| <a id="index_build_failing"></a>`INDEX_BUILD_FAILING` | degraded | Building an index has failed three times in a row on this server, or the record of a build is damaged. | Look up the code of replication event [1962](replication-events.md#event-1962) or [1966](replication-events.md#event-1966) ([index builds](index-builds.md)). |
| <a id="index_build_stalled"></a>`INDEX_BUILD_STALLED` | degraded | An index build has made no progress for ten minutes: it waits for a server, for the database or for a long transaction. | `SHOW CLUSTER INDEX BUILDS` names the server. Replication events [1961](replication-events.md#event-1961), [1967](replication-events.md#event-1967) and [1968](replication-events.md#event-1968). |
| <a id="join_refused_retrying"></a>`JOIN_REFUSED_RETRYING` | degraded | The server asked to join and was refused, for a reason that can pass, such as another join token. It keeps trying. | Correct the setting that `SHOW CLUSTER STATUS` names. Event [1715](events.md#event-1715) on the leader. |
| <a id="license_limit_exceeded"></a>`LICENSE_LIMIT_EXCEEDED` | degraded | The cluster has more servers than a license allows. It keeps running. | Install a license with a larger `maxNodes` on the server that `NodeLimitSetBy` in `SHOW CLUSTER STATUS` names, and run `ALTER LICENSE RELOAD` [on that server itself](../licensing.md#renew-a-license). Or remove servers. Event [1786](events.md#event-1786). |
| <a id="log_backlog_high"></a>`LOG_BACKLOG_HIGH` | degraded | The log this server keeps on disk until its changes are applied is past twice the larger of the snapshot trigger and `cluster.replication.max-held-bytes`. Most often the server has halted. It can also have been reinstalled or restarted a moment ago, and still have much log to apply. | Look for `APPLY_HALTED` and follow [recovery](recovery.md). Without a halt, wait while `VisibleIndex` rises towards `CommitIndex`. It clears below half of that. Event [1650](events.md#event-1650). |
| <a id="log_retention_limit"></a>`LOG_RETENTION_LIMIT` | degraded | That log reached its bound, the larger of 4 GiB and four times the larger of the same two, and the server cannot drop any of it. | Follow the reason: [`NOT_HALTED`, `NOT_CURABLE_BY_REINSTALL` or `FLOOR_TOO_LOW`](#reasons-of-log_retention_limit). It clears below half the bound. Event [1652](events.md#event-1652). |
| <a id="member_license_expiring"></a>`MEMBER_LICENSE_EXPIRING` | degraded | On the leader: the license of another server ends within seven days. | Install the renewed license there and run `ALTER LICENSE RELOAD` [on that server itself](../licensing.md#renew-a-license). Event [1787](events.md#event-1787) names the server. |
| <a id="member_license_invalid"></a>`MEMBER_LICENSE_INVALID` | degraded | On the leader: the license of another server has expired, is revoked or does not verify. | Install a valid license there and run `ALTER LICENSE RELOAD` [on that server itself](../licensing.md#renew-a-license). Event [1787](events.md#event-1787) names the server. |
| <a id="peer_format_above_cluster"></a>`PEER_FORMAT_ABOVE_CLUSTER` | degraded | On the leader: the databases of another server are in a newer format than the cluster uses. | As for `FORMAT_ABOVE_CLUSTER`. |
| <a id="replication_portable_write_stalled"></a>`REPLICATION_PORTABLE_WRITE_STALLED` | degraded | A change that only the leader can make, such as a new root password set on this follower, has waited 30 seconds. It is sent again until it runs. | Check that this server reaches a leader. Replication event [1940](replication-events.md#event-1940). |
| <a id="setting_not_applied"></a>`SETTING_NOT_APPLIED` | degraded | This server does not know a setting of the cluster, or a part of it could not take the new value and may run with the old one. | Upgrade the server if its release is older than the others'. Otherwise set the value again. Event [1794](events.md#event-1794). |
| <a id="snapshot_install_stalled"></a>`SNAPSHOT_INSTALL_STALLED` | degraded | The installation of a snapshot has stood still for a minute, and for the time the disk may need for the database it works on. That is about 17 minutes for 1 GB, an hour for 100 GB and six hours for 1 TB. `InstallStalledAt` in `SHOW CLUSTER STATUS` says at what, and `InstallStalledSince` since when. | Check the disk. If it is well and nothing moves, restart the server. Event [1709](events.md#event-1709). |
| <a id="snapshot_quarantined"></a>`SNAPSHOT_QUARANTINED` | degraded | A snapshot on this server's disk was damaged within the last day. The server set it aside and used an older one. | Check the disk ([recovery](recovery.md)). Event [1660](events.md#event-1660). |
| <a id="snapshot_transfer_failing"></a>`SNAPSHOT_TRANSFER_FAILING` | degraded | On the leader: the last snapshot sent to another server did not arrive. | If it lasts, check the network, and the disk of the receiving server. Event [1725](events.md#event-1725). |
| <a id="storage_key_mismatch"></a>`STORAGE_KEY_MISMATCH` | degraded | The storage keys of a server do not match the cluster's, or this server lacks the key of the snapshot it was offered. | Add the missing key to that server's `MNEMIC_STORAGE_KEY_FILE`, below the keys it has, and restart it. Take none away ([security](security.md#rotate-the-storage-key)). Event [1767](events.md#event-1767) names the server and the key. |
| <a id="timing_mismatch"></a>`TIMING_MISMATCH` | degraded | On the leader: another server that votes runs with other cluster timing. It has not taken the last change yet, or runs another release. | Look at the leader's log for [1693](events.md#event-1693), and check that every server runs the same release. It clears once that server has the last change. |
| <a id="trust_break_glass"></a>`TRUST_BREAK_GLASS` | degraded | The server runs with `cluster.recovery.trust-configured-anchors`, and may trust an authority that the cluster has removed. | Remove the setting and restart, once the cluster trusts the authority your certificates come from ([security](security.md)). Event [1682](events.md#event-1682). |
| <a id="trust_file_unsafe"></a>`TRUST_FILE_UNSAFE` | degraded | Others than its owner may write `cluster.tls.trusted-ca-file`, or it belongs to neither the server's user nor root. The cluster takes nothing over from it. Never on Windows. | Correct the owner and the mode of the file. The next reload clears it ([security](security.md)). Events [1681](events.md#event-1681) and [1698](events.md#event-1698). |
| <a id="upgrade_pending"></a>`UPGRADE_PENDING` | a notice | On the leader: every server supports the newer version, and `cluster.upgrade.auto-finalize` is false. It changes neither the verdict nor readiness. On a healthy leader only `SHOW CLUSTER HEALTH` shows it. | Run `ALTER CLUSTER FINALIZE UPGRADE` once no server has to go back ([upgrades](upgrades.md)). Event [1687](events.md#event-1687). |
| <a id="witness_log_uncompacted"></a>`WITNESS_LOG_UNCOMPACTED` | degraded | The log of this witness is above 1 GiB, because a server with data is away or far behind. | Bring that server back or remove it, before the witness's disk is full. |

### Reasons of LOG_RETENTION_LIMIT

| Reason | What it means |
|---|---|
| `NOT_HALTED` | The server has not halted, but applies nothing or very slowly. Look for `REPLICATION_APPLY_STALLED`. |
| `NOT_CURABLE_BY_REINSTALL` | The server has halted, and its log is still needed: a restart cures it, or the log is evidence. Look up the code in [recovery](recovery.md). |
| `FLOOR_TOO_LOW` | The server has halted, and the other servers have not saved enough yet, as when two of three halted. Mend the others first. |

## Passes by itself

| Reason | Verdict | What it means | What to do |
|---|---|---|---|
| <a id="bootstrap_waiting"></a>`BOOTSTRAP_WAITING` | unhealthy | The server is to form the cluster and waits until every seed has answered. | Start the servers that `SHOW CLUSTER STATUS` names. For a new cluster, you can take one that will never come out of `cluster.seeds`. If the cluster ran before, remove `cluster.bootstrap` instead. Let no orchestrator restart a server for this reason ([setup](setup.md)). Event [1780](events.md#event-1780). |
| <a id="catching_up"></a>`CATCHING_UP` | degraded | The server shows data that is more than 10,000 changes behind what it knows to be committed. It is not ready. It ends within 5,000. | Wait. If the distance grows, look at the server's disk and load. |
| <a id="cluster_starting"></a>`CLUSTER_STARTING` | unhealthy | The server is starting. | Wait. |
| <a id="draining"></a>`DRAINING` | unhealthy | Somebody drained this server. It is not ready, so that a load balancer takes it out. It still votes and receives changes. | Run `ALTER CLUSTER RESUME NODE` when the work is done. A restart ends it too. Event [1789](events.md#event-1789). |
| <a id="draining_leader"></a>`DRAINING_LEADER` | degraded | Somebody drained the leader, and no other server can take over yet. It goes on taking writes and stays ready. | Wait. If it lasts, check that another server that votes is up and has caught up. |
| <a id="index_build_holding_apply"></a>`INDEX_BUILD_HOLDING_APPLY` | degraded | An index took effect before this server had built it. Later changes of that database wait, and on the leader its writes are refused. | Wait. `SHOW CLUSTER INDEX BUILDS` shows how far it is. With `INDEX_BUILD_FAILING` beside it, mend that first. Replication event [1965](replication-events.md#event-1965). |
| <a id="joining"></a>`JOINING` | degraded | The server joins the cluster, and no leader has sent it anything yet. | Wait. If it lasts, look for event [1718](events.md#event-1718) or [1719](events.md#event-1719). |
| <a id="leadership_handing_off"></a>`LEADERSHIP_HANDING_OFF` | degraded | A server that must not lead was elected, and hands the leadership on. The cluster takes no writes meanwhile. | Wait a moment. If it lasts, event [1739](events.md#event-1739) says why. |
| <a id="leadership_unconfirmed"></a>`LEADERSHIP_UNCONFIRMED` | degraded | This server leads, but no majority has answered it lately. The check `/health/writable` fails, so a load balancer sends no writes here. | Wait. If it lasts, `NO_LEADER` or another leader follows. Look at the connections between the servers. |
| <a id="log_behind"></a>`LOG_BEHIND` | degraded | The server does not lead, and has received more than 10,000 changes fewer than the leader holds, or has heard no leader since its start. It is not ready. It ends within 5,000. | Wait. With `NO_LEADER` beside it, follow that one. |
| <a id="node_not_ready"></a>`NODE_NOT_READY` | unhealthy | The server is not ready, and no other reason says why, as while it installs a snapshot. | Wait. `SHOW CLUSTER STATUS` shows what it does. |
| <a id="peer_draining"></a>`PEER_DRAINING` | degraded | On the leader: somebody drained another server, so that it does not take over. | Nothing. Resume that server when the work is done. |
| <a id="peer_frozen"></a>`PEER_FROZEN` | degraded | On the leader: another server is kept from the lead until a set time. | Nothing. It ends by itself. |
| <a id="promotion_pending"></a>`PROMOTION_PENDING` | degraded | On the leader: a server that is to vote is still a learner, so the cluster tolerates fewer failures than you set it up for. | Wait until it has caught up. If it lasts, check that it runs, and look for event [1712](events.md#event-1712). |
| <a id="reinstalling"></a>`REINSTALLING` | degraded | The server replaces its data with the leader's, and catches up. | Wait. Event [1753](events.md#event-1753) is its beginning. |
| <a id="replication_apply_retrying"></a>`REPLICATION_APPLY_RETRYING` | degraded | A database does not take a change at the moment, often because a session holds the rows. It is tried again. | Wait. If it lasts, end the long transaction. Replication event [1907](replication-events.md#event-1907). |
| <a id="replication_not_ready"></a>`REPLICATION_NOT_READY` | degraded | On the leader: a database has not applied everything yet, so its commits are refused. | Wait for replication event [1920](replication-events.md#event-1920). |
| <a id="replication_recovering"></a>`REPLICATION_RECOVERING` | degraded | A database is being closed and opened again, and its commits are refused until then. | Wait. If it repeats, read replication event [1903](replication-events.md#event-1903): it says whether the disk or the memory is the cause. |
| <a id="replication_starting"></a>`REPLICATION_STARTING` | degraded | The server's part in the cluster does not run yet. Every statement on a database fails with `NO_LEADER`. | Wait. |

## The checks that show a reason

Each check answers at `/health/<check>` on the diagnostics port, with HTTP `503` while it is unhealthy and `200` otherwise. A load balancer asks other paths ([operations](operations.md)).

| Check | What it shows | Counts toward readiness |
|---|---|---|
| `cluster` | The verdict and its first eight reasons. | No |
| `cluster-node` | Only the reasons for which the server is not ready. | Yes |
| `replication` | The reasons of the databases, and why a leader takes no writes: `DRIVER_STALLED` or `LEADERSHIP_UNCONFIRMED`. | No |
| `license` | The state of the license ([licensing](../licensing.md)). | No |

`REPORT_EXPIRED` in place of a reason means that the check could not report lately ([1531](events.md#event-1531)).

## See also

- [Cluster events](events.md) — look up the event a reason names.
- [Repair a server that stopped](recovery.md) — look up the code of a halt.
- [Run a cluster from day to day](operations.md) — set up readiness and load balancers.
- [Monitor a cluster](monitoring.md) — choose what to alert on.
