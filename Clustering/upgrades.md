# Upgrade a cluster

Available in: **Mnemic Enterprise**, license capability `cluster`.

Move a cluster to a new release one server at a time, while it goes on serving, and keep the way back open.

An upgrade has three parts. First you tell the cluster to wait before it uses anything only the new release can read. Then you upgrade the servers one after another. Last you finalize the upgrade, which ends the way back.

## Before you start

- Back up every database and the server's own ([back up a cluster](backups.md)).
- Get the new release of the server and the release of the add-on that belongs to it. Install all files of both together. A server refuses to start with files of two releases of the add-on, and names them.
- Check that every server is up and ready. `SHOW CLUSTER MEMBERS DETAIL` says `Reachable` true for each, and `/health/ready` answers 200 on each machine. If a server has halted over a fault that the new release mends, upgrade that server first.
- Run the statements in [the shell](../shell.md) on any server, as `sa` or [a user who may run the cluster](permissions.md). The leader answers them, whichever server you connect to. Where a step says "on that server", open a session that stays there ([connect to one server](recovery.md#connect-to-one-server)).

## Keep the way back open

Do this before you upgrade the first server:

```sql
ALTER CLUSTER SET 'cluster.upgrade.auto-finalize' = FALSE
```

By default, the cluster finalizes the upgrade by itself as soon as the last server runs the new release. From that moment no server can go back, except by restoring a backup. With the setting `FALSE`, the cluster waits for you. It holds for every server at once, with no restart.

## Upgrade the servers

Upgrade the followers first, one after another, and the leader last. `SHOW CLUSTER MEMBERS` shows who leads, in `IsLeader`. For each server:

1. Stop the server. A leader hands its leadership to another server first ([restart one server at a time](operations.md)).
2. Move `/opt/mnemic` aside, so that files of two releases never mix, and install the new release of the server and of the add-on in its place ([install them](setup.md#1-install-the-server-and-the-add-on)). In [containers](containers.md), change the image instead. Leave the settings and both directories as they are.
3. Start the server.
4. Wait until it is ready and has caught up. On its machine, this prints `200` then:

   ```sh
   curl -s \
     -o /dev/null \
     -w "%{http_code}\n" \
     http://127.0.0.1:5151/health/ready
   ```

5. Go on to the next server only then. A cluster of three keeps its majority only while the two others are up.

To see which servers still run the previous release, look at `AddOnRelease` and `EngineRelease`:

```sql
SHOW CLUSTER MEMBERS DETAIL
```

Look at your applications for as long as you need before you finalize. The cluster works fully meanwhile, with servers of both releases or all on the new one.

## Finalize the upgrade

> [!CAUTION]
> After this no server can go back to the previous release, except by restoring a backup.

Once every server runs the new release and you do not mean to go back:

```sql
ALTER CLUSTER FINALIZE UPGRADE
```

It answers one row. `Outcome` is `raised`, or `unchanged` when there was nothing left to raise:

| Column | Type | Meaning |
|---|---|---|
| `PreviousVersion` | Int32 | The version the cluster ran before. |
| `ActiveVersion` | Int32 | The version it runs now. |
| `TargetVersion` | Int32 | The highest version every server supports. |
| `PreviousFormatLevel` | Int32 | The format level before. |
| `FormatLevel` | Int32 | The format level now. |
| `Outcome` | String | `raised` or `unchanged`. |
| `WaitingFor` | String, null | The servers that support less than another does, so that the cluster stopped at what they support. Null when there are none. |

You can repeat the statement safely. The setting stays `FALSE`, so the next upgrade waits for you too. To have the cluster finalize by itself from now on, set it back to `TRUE`.

### When it does not finalize

- **A server does not answer.** The statement fails with [`CLUSTER_UPGRADE_NOT_READY`](errors.md#cluster_upgrade_not_ready), which names the server, and nothing was raised. Start the server and run the statement again. If the server is gone for good, see [a server is lost during an upgrade](#a-server-is-lost-during-an-upgrade).
- **The leader took over a moment ago.** The statement is refused and nothing was raised. Run it again.
- **The answer says that the raise is pending.** `SHOW CLUSTER STATUS` shows the new version in `ActiveClusterVersion` once it holds. The leader then logs `CLUSTER_UPGRADE_FINALIZED` ([1688](events.md#event-1688)).
- **`WaitingFor` names a server on the new release.** You hold its format yourself, with `ALTER SERVER HOLD FORMAT LEVEL`. Run `ALTER SERVER RELEASE FORMAT LEVEL` as `sa` on that server, [in a session that stays there](recovery.md#connect-to-one-server), or the leader releases its own. Finalize again once the leader's `SHOW CLUSTER HEALTH` shows `UPGRADE_PENDING`. No upgrade of a cluster needs such a hold.

## Go back to the previous release

Until you finalize, any server can go back:

1. Stop the server.
2. Put the previous release of the server and of the add-on back in `/opt/mnemic`, in place of the new one.
3. Start it with the same settings and directories. It joins again and catches up.

Three cases are different:

- **After you finalized**, there is no way back but a backup. A server started on the previous release refuses to start, with exit status 2, and says what the cluster runs and what the release supports. Its databases are not changed. Install the release the other servers run.
- **A server that [ran the new release outside the cluster](#a-server-writes-above-its-cluster)** cannot go back.
- **A server that is to leave the cluster** while the upgrade waits is a single server from then on, and cannot go back on the new release. Start it on the previous release first, and [leave the cluster](directories.md#leave-a-cluster) there.

> [!WARNING]
> After you finalized, the previous release may refuse a server's data directory with [`FORMAT_LEVEL_UNSUPPORTED`](../MqlReference/errors.md#format_level_unsupported), whose message offers to restore a backup. Do not do that on a server of a cluster. Install the release the other servers run.

A server that was away while you finalized stops applying changes if it comes back on the previous release, with [`CLUSTER_VERSION_ABOVE_BUILD` or `FORMAT_LEVEL_ABOVE_BUILD`](recovery.md#halt-codes). Install the newer release and restart it.

## A server is lost during an upgrade

A finalize waits for every server's answer. So a server whose machine is gone for good holds the upgrade up until you remove it.

1. Look at the leader's view of the servers. The lost one has `Reachable` false:

   ```sql
   SHOW CLUSTER MEMBERS DETAIL
   ```

2. Look at the leader's health. Note whether it shows `PEER_FORMAT_ABOVE_CLUSTER`, or `FORMAT_ABOVE_CLUSTER` for the leader itself:

   ```sql
   SHOW CLUSTER HEALTH
   ```

3. Remove the lost server, by its `cluster.node-id`:

   ```sql
   ALTER CLUSTER REMOVE MEMBER 'mnemic-3'
   ```

4. Go on by what step 2 showed:

   | The leader's health shows | What to do |
   |---|---|
   | Neither | [Add a new server](members.md) in the lost one's place, with empty directories and a new `cluster.node-id`. Wait until it is a voter. Upgrade the servers that are left, and finalize. |
   | `PEER_FORMAT_ABOVE_CLUSTER` | The same. The cluster takes writes all the while. |
   | `FORMAT_ABOVE_CLUSTER` | The cluster takes no writes and can take in no new server. If another server that holds data is only stopped and did not run the new release outside the cluster, start it: it takes over, and the row above applies. Otherwise upgrade the servers that are left, finalize, and add the new server after that. |

If the removal is refused, its message names the server that stands in the way. That is one that stopped applying changes or lost entries of its log, so that the voters left could not elect a leader. [Repair it first](recovery.md), or add a voter first.

If neither is possible, the message names `cluster.recovery.force-single-voter`. Then only the leader holds the data and can lead. [Recover the cluster from it](break-glass.md), finalize there, and add the other servers anew.

## A server writes above its cluster

This happens to a server that ran on the new release outside the cluster before it joined. It already writes files that the previous release cannot read, and that cannot be undone. The server logs `CLUSTER_SERVER_FORMAT_ABOVE_LEVEL` ([1685](events.md#event-1685)) at its start and reports `FORMAT_ABOVE_CLUSTER`. The leader reports `PEER_FORMAT_ABOVE_CLUSTER`.

To avoid it, give a server that you add while an upgrade waits an empty data directory. It can run the new release from the start.

Until you finalize, such a server does less than the others:

- **It votes, applies changes and stays ready**, so go on upgrading the others.
- **If you added it during the upgrade, it stays a learner.** `ALTER CLUSTER PROMOTE MEMBER` is refused with [`CLUSTER_MEMBER_HELD`](errors.md#cluster_member_held). The cluster promotes it by itself after the finalize.
- **It leads only when no other server can.** The cluster then takes no writes, which are refused with `REPLICATION_UNAVAILABLE`, while reads go on. It hands leadership over as soon as another server can take it.
- **It gives no other server a copy of its data.** A server that needs a snapshot or a reinstall waits until another one leads, or until you finalize.
- **A backup taken on it** restores in this cluster only after the finalize. Take your backups on another server until then.

There are two ways out:

- **Finalize**, once no server is to go back. This also works when such a server leads.
- **Replace the server**, to keep the way back for the others. Remove it, empty both its directories, and [add it](members.md) under a new `cluster.node-id`. `ALTER CLUSTER REINSTALL NODE` does not help, since it replaces the databases and not the format.

## Watch an upgrade

| Where | What it shows |
|---|---|
| `SHOW CLUSTER MEMBERS DETAIL` | The releases of each server, and the versions it supports in `SupportedClusterVersions`. |
| `SHOW CLUSTER STATUS` on the leader | What the cluster runs in `ActiveClusterVersion` and `FormatLevel`. `UpgradeTarget` and `UpgradeTargetFormatLevel` have a value while a finalize would raise them. |
| `SHOW CLUSTER HEALTH` on the leader | `UPGRADE_PENDING` while the cluster waits for you to finalize. It is a notice, and the server stays healthy and ready. |
| `SHOW CLUSTER DATABASES` | `CheckState` `incomplete`, with `builds-differ` in `CheckMissed`. The [consistency check](consistency-check.md) compares no definitions between two releases. Ask for a check once every server is upgraded. |
| Metrics | `mnemic_cluster_version_active` and `mnemic_cluster_format_level`, and on the leader `mnemic_cluster_version_target` while a finalize is due. |

| Event | Meaning |
|---|---|
| `CLUSTER_UPGRADE_HELD` ([1687](events.md#event-1687)) | Every server supports more, and the cluster waits for you to finalize. |
| `CLUSTER_UPGRADE_FINALIZED` ([1688](events.md#event-1688)) | The upgrade is finalized. The entry names who did it. |
| `CLUSTER_VERSION_RAISE_SKIPPED` ([1689](events.md#event-1689)) | The cluster had begun to finalize by itself as you set `auto-finalize` to `FALSE`, and left it undone. |
| `CLUSTER_ACTIVE_CLUSTER_VERSION_CHANGED` ([1741](events.md#event-1741)) | The cluster runs another version. |
| `CLUSTER_FORMAT_LEVEL_RAISED` ([1680](events.md#event-1680)) | The format level rose. |
| `CLUSTER_MEMBER_BELOW_ACTIVE_VERSION` ([1686](events.md#event-1686)) | A server runs a release that supports less than the cluster runs. Upgrade it. |
| `CLUSTER_SERVER_FORMAT_ABOVE_LEVEL` ([1685](events.md#event-1685)) | [A server writes above its cluster](#a-server-writes-above-its-cluster). |

A statement that needs a newer version than the cluster runs is refused with [`CLUSTER_VERSION_NOT_ACTIVE`](errors.md#cluster_version_not_active) until you finalize.

## Details

A cluster runs one **version**, the format of its log and of what the servers send each other, and one **format level**, the format of the servers' files and snapshots.

- The cluster runs the highest version that every server supports, and the lowest format level among its voters and learners. A witness does not count for the level.
- Both only rise. A finalize raises them together.
- Each server writes nothing above the cluster's level, whatever its release could write. That is what keeps the way back open.
- A cluster you form starts at the newest version its first server supports, whatever `cluster.upgrade.auto-finalize` says. So form it with the release you mean to run.
- A server whose data directory is held at format level 1, as with `MNEMIC_INITIAL_FORMAT_LEVEL=1`, cannot start in a cluster. Start it once without `cluster.enabled`, run `ALTER SERVER RELEASE FORMAT LEVEL`, and start it in the cluster again.
- A server whose release does not reach the cluster's level is refused when it joins, and keeps trying. Upgrade it, or follow what the refusal names.

## See also

- [Upgrade](../upgrade.md) — move a single server to a new release, and what each release keeps.
- [Run a cluster from day to day](operations.md) — restarts one server at a time, and readiness.
- [Back up and restore a cluster](backups.md) — the backups to take before an upgrade.
- [Add, replace and remove servers](members.md) — put a new server in a lost one's place.
- [Cluster settings](settings.md) — `cluster.upgrade.auto-finalize` and every other setting.
