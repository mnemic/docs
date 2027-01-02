# Cluster views

Available in: **Mnemic Enterprise**, license capability `cluster`.

Look up what each `SHOW CLUSTER` view tells you about a cluster, column by column.

Start with the members. Any account may ask, on any server:

```sql
SHOW CLUSTER MEMBERS
```

Returns, with some columns left out:

| NodeId | ClientAddress | Kind | MemberRole | RaftRole | IsLeader |
|---|---|---|---|---|---|
| `node-1` | `localhost:5251` | `data` | `voter` | `leader` | true |
| `node-2` | `localhost:5252` | `data` | `voter` | `follower` | false |
| `node-3` | `localhost:5253` | `data` | `voter` | `follower` | false |

## Every view

| View | Shows | Who may read it |
|---|---|---|
| [`SHOW CLUSTER MEMBERS`](#show-cluster-members) | The servers, their roles and addresses. | Any account. With `DETAIL`, a server monitor. |
| [`SHOW CLUSTER HEALTH`](#show-cluster-health) | Whether a server is well, and why not. | Server monitor |
| [`SHOW CLUSTER STATUS`](#show-cluster-status) | All that one server knows of itself, in one row. | Server monitor |
| [`SHOW CLUSTER DATABASES`](#show-cluster-databases) | How far each database is on a server, its last restore and its last check. | Server monitor |
| [`SHOW CLUSTER INDEX BUILDS`](#show-cluster-index-builds) | The index builds under way. | Server monitor |
| [`SHOW CLUSTER SETTINGS`](#show-cluster-settings) | Every setting, its value and where it comes from. | Server monitor |
| [`SHOW CLUSTER SNAPSHOTS`](#show-cluster-snapshots) | A server's snapshots. | Server monitor |
| [`SHOW CLUSTER PRESERVED`](#show-cluster-preserved) | The copies that a reinstall kept. | Server monitor |
| [`SHOW CLUSTER TRUST`](#show-cluster-trust) | Certificates, authorities, revocations and join tokens. | Server monitor |
| [`SHOW CLUSTER EVENTS`](#show-cluster-events) | What a server logged about the cluster. | Server monitor. With `DETAIL`, the root user. |
| [`SHOW CLUSTER LOG`](#show-cluster-log) | The entries of a server's replication log. | Root user |
| [`SHOW CLUSTER ROLLBACK`](#show-cluster-rollback) | The writes a failover lost. | Root user |
| [`SHOW CLUSTER POSITION`](#show-cluster-position) | How far this database is on this server. | Read permission on the database |
| [`SHOW CLUSTER TRANSACTION`](#show-cluster-transaction) | What became of a commit. | Write permission on the database |

A server operator is a server monitor too ([accounts](permissions.md)). Another account gets `INSUFFICIENT_PRIVILEGE`.

## Read one server's view

A view answers for one server and names it in its first columns. Most answer for the server that your session is on. An ordinary session on a follower is handed on to the leader, so it shows the leader. To ask one server itself, connect to its address and [ask to stay there](connect.md#stay-on-one-server):

```text
tcps://monitor:<password>@mnemic-2.example.com/?direct=true&set.cluster.route=local
```

- **Two views ask further.** `SHOW CLUSTER PRESERVED` asks the server you name, or every server with data. `SHOW CLUSTER TRANSACTION` is answered by the leader alone.
- **Without a leader** the views answer too. Only `SHOW CLUSTER TRANSACTION` and `SHOW CLUSTER ROLLBACK WITH SETTLEMENT` need one.
- **In a transaction** every view runs, but for `SHOW CLUSTER MEMBERS … AFTER … WAIT`.
- **While the server's part in the cluster starts or stops**, the views answer [`CLUSTER_NODE_NOT_RUNNING`](errors.md#cluster_node_not_running), and the message says which. `SHOW CLUSTER DATABASES` and `SHOW CLUSTER INDEX BUILDS` answer all the same.
- **Read the columns by name.** States are lowercase words. Codes are in capitals, and several are joined by commas without spaces.
- **No secret shows.** No view holds a password, a token, a key or a value of a row. A path from the configuration shows as `<path>`.

In the tables, a type with `?` can be null. "Leader" means that the column holds a value on the leader alone, and is null or false elsewhere.

## SHOW CLUSTER MEMBERS

The servers of the cluster as the server you asked knows them, the leader first, then voters, learners and witnesses.

```text
SHOW CLUSTER MEMBERS [ALL] [DETAIL]
SHOW CLUSTER MEMBERS [ALL] AFTER '<topology-version>' WAIT '<duration>'
```

`ALL` adds the servers that were removed, with the role `removed`. A server that is still joining adds a row for itself, with the role `none`.

| Column | Type | Meaning |
|---|---|---|
| `ClusterId` | String | The cluster's id. |
| `NodeId` | String | The server's id. |
| `ClientAddress` | String | Where clients reach it. Empty while unknown. |
| `Kind` | String | `data`, or `witness`. |
| `MemberRole` | String | `voter`, `learner`, `witness`, `none` or `removed`. |
| `RaftRole` | String? | `leader`, `follower`, `candidate` or `pre-candidate`. Null where the server you asked cannot know. |
| `IsLeader` | Bool | Whether it leads. |
| `IsSelf` | Bool | Whether it is the server that answers. |
| `Ready`, `AcceptsWrites`, `HandingOff`, `ServesFollowerReads` | Bool? | On its own row, as in [`SHOW CLUSTER STATUS`](#show-cluster-status). |
| `Draining` | Bool? | Whether it is drained: on its own row, and on the leader for every server. |
| `StalenessMs` | Int64? | On its own row, as in `SHOW CLUSTER STATUS`. |
| `Term` | Int64 | The term of the server that answers. |
| `LeaderId` | String? | The leader it knows. |
| `MembershipIndex`, `MembershipTerm` | Int64 | The position of the last change of the members. |
| `PendingMembershipIndex`, `PendingChange` | Int64?, String? | A change of the members that is not decided yet, such as `promote node-4 to voter`. |
| `TopologyVersion` | String | Changes whenever something changes that clients route by. Compare it for equality only. |
| `ReportedBy` | String | The server that answers. |

`DETAIL` adds:

| Column | Type | Meaning |
|---|---|---|
| `NodeAddress` | String | Where the other servers reach it. |
| `DesiredRole` | String? | The role it told the cluster it is configured for. |
| `Reachable` | Bool? | Leader: whether it was heard from within an election timeout. |
| `Health`, `HealthReasons` | String? | On its own row, as in `SHOW CLUSTER STATUS`. |
| `AppliedIndex` | Int64? | On its own row, the last position applied. |
| `MatchIndex` | Int64? | Leader: the last position the server holds. Null right after an election. |
| `LagEntries` | Int64? | Leader: how many entries the server lacks. On a follower's own row, how many it has not applied. |
| `LagMs` | Int64? | Leader: how long ago the first entry it lacks was stored. 0 when it lacks none. For an old entry, or one from before the leader's start, the true figure can be higher. |
| `LagBytes` | Int64? | Leader: the size of what it lacks. Includes the snapshot when it needs one. |
| `LastContact` | DateTimeOffset? | When the answering server last heard from it. |
| `ConfiguredRole` | String? | The role in its settings now: on its own row, and on the leader once the server reported it. The same holds for the next three columns. |
| `EngineRelease`, `AddOnRelease` | String? | The releases of Mnemic and of Mnemic Enterprise that it runs. |
| `SupportedClusterVersions` | String? | The cluster versions its release supports, such as `1..2`. |
| `LicenseId` | String? | Its license. Null while unknown, or without one. |
| `LicenseStatus` | String? | `valid`, `expiring`, `expired`, `revoked`, `invalid` or `none`. |
| `LicenseNotAfter` | DateTimeOffset? | When its license ends. |
| `LicenseCapabilities` | String? | The capabilities it runs with, such as `cluster,follower-reads`. |
| `LicenseMaxNodes` | Int64? | How many servers its license allows. Null without a limit. |

**Wait for a change.** Give the `TopologyVersion` you saw last, and the view answers as soon as it differs, or when the time is up:

```sql
SHOW CLUSTER MEMBERS AFTER '1.14' WAIT '10s'
```

A wait of more than 60 seconds is cut to 60. A statement timeout that is shorter ends it with `CANCELLED`. A server that holds 4,096 such waits answers a further one at once.

A server that was removed from the cluster answers [`CLUSTER_NODE_REMOVED`](errors.md#cluster_node_removed), except with `DETAIL`, which shows what it knew.

## SHOW CLUSTER HEALTH

One short row for a monitor: is the server well, and does it serve?

The view holds the reasons of the server's part in the cluster, as `/health/cluster` does. It leaves out those of its databases: `COMMIT_WINDOW_TOO_SHORT`, and all that begin with `REPLICATION_` or `INDEX_BUILD_`. Ask `/health/replication` for them ([health reasons](health.md)).

| Column | Type | Meaning |
|---|---|---|
| `NodeId` | String | The server's id. |
| `Verdict` | String | `healthy`, `degraded` or `unhealthy`. |
| `Reasons` | String | Why, as codes. [Health reasons](health.md) explains each. Empty when it is healthy. |
| `Detail` | String | A sentence for each reason, in the same order. |
| `Ready` | Bool | Whether a load balancer should send it clients. |
| `AcceptsWrites` | Bool | Whether it takes writes. |
| `ServesFollowerReads` | Bool | Whether it serves reads as a follower now. |
| `RaftRole` | String | `leader`, `follower`, `candidate` or `pre-candidate`. |
| `LeaderId` | String? | The leader it knows. |
| `Term` | Int64 | Its term. |

`Ready` and `Verdict` can differ. Without a leader every server is unhealthy and still ready, since it answers a write with an error that says to try again. A leader that lost one voter is degraded, and still ready and writable.

## SHOW CLUSTER STATUS

All that one server knows of itself, in one row. The columns are grouped here by what you look for.

**Who it is**

| Column | Type | Meaning |
|---|---|---|
| `ClusterId`, `NodeId` | String | The ids of the cluster and the server. |
| `Kind` | String | `data`, or `witness`. |
| `MemberRole` | String | `voter`, `learner`, `witness`, or `none` while it is no member. |
| `DesiredRole` | String | The role it is configured for. |
| `EngineRelease`, `AddOnRelease` | String | The releases of Mnemic and of Mnemic Enterprise it runs. |
| `Genesis` | String? | The id of the cluster's formation, the same on every server of one cluster. |
| `StartedAt` | DateTimeOffset | When its part in the cluster started. |
| `NodeLimit`, `NodeLimitSetBy` | Int64?, String? | How many servers the licenses allow, and the server whose license sets that. |

**Whether it leads and serves**

| Column | Type | Meaning |
|---|---|---|
| `RaftRole` | String | `leader`, `follower`, `candidate` or `pre-candidate`. |
| `IsLeader` | Bool | Whether it leads. |
| `LeaderId`, `LeaderClientAddress` | String? | The leader it knows, and where clients reach that. |
| `LeaderChangedAt`, `LastLeaderContact` | DateTimeOffset? | When the leader last changed, and when it last heard from the leader. The second is null on the leader. |
| `Term` | Int64 | Its term. It rises with each election. |
| `Health`, `HealthReasons` | String | As `Verdict` and `Reasons` in [`SHOW CLUSTER HEALTH`](#show-cluster-health). |
| `Ready` | Bool | Whether a load balancer should send it clients. |
| `AcceptsWrites` | Bool | Whether it takes writes: it leads, is ready and is not handing over. |
| `FollowerReads` | String | `on`, `off`, or `unlicensed` when it is on and the license does not grant it. |
| `ServesFollowerReads` | Bool | Whether it serves reads as a follower now. |
| `StalenessMs` | Int64? | How old a read on it can be now, in milliseconds. 0 on the leader, and null until it is known. |
| `Draining` | Bool | Whether it is drained. |
| `FrozenUntil` | DateTimeOffset? | Until when it does not take leadership back after `STEP DOWN … FOR`. |
| `HandingOff`, `TransferTarget` | Bool, String? | Leader: whether it is handing leadership over, and to whom. |
| `LeaseAllowed` | Bool | Leader: whether it may use its [lease](replication.md#asynchronous-collections). |
| `FaultTolerance` | Int32? | Leader: how many more voters can fail while the cluster still takes writes. |

**How far it is**

| Column | Type | Meaning |
|---|---|---|
| `FirstIndex`, `LastIndex` | Int64 | The first and last position in its log. |
| `CommitIndex` | Int64 | The last position it knows a majority has. |
| `AppliedIndex` | Int64 | The last position it applied. |
| `VisibleIndex` | Int64 | The position up to which its reads see every change. |
| `ProposalsInFlight` | Int32 | How many changes it sent out that are not decided yet. |
| `InstallingSnapshot` | Bool | Whether it is taking over a snapshot. |
| `InstallStalledSince`, `InstallStalledAt` | DateTimeOffset?, String? | Since when that has stood still, after a minute without progress and the time the disk may need for the database it works on, and at what, such as `opening database shop`. |

**Whether it stopped, and its repair**

| Column | Type | Meaning |
|---|---|---|
| `HaltCode` | String? | Why it stopped applying changes ([repair](recovery.md)). Null while it applies. |
| `HaltReason`, `HaltIndex` | String?, Int64? | The reason in words, and the position it stopped at. |
| `HaltCure` | String? | What mends it: `reinstall`, `reinstall-if-corroborated` (a reinstall, once a majority of the other voters got past that position) or `none` (no reinstall helps). |
| `ReplayHoldReleased` | Bool | Whether it dropped log that it would need to go on. Then only a reinstall helps. |
| `ReinstallPhase` | String? | `waiting`, `pulling`, `receiving`, `installing` or `catching-up`. Null when no reinstall runs. |
| `ReinstallTrigger` | String? | `automatic` or `operator`. |
| `ReinstallHeld` | String? | Why the reinstall waits, such as `NO_SPACE`. |

**The cluster it knows**

| Column | Type | Meaning |
|---|---|---|
| `MembershipIndex`, `MembershipTerm` | Int64 | The position of the last change of the members. |
| `PendingMembershipIndex`, `PendingChange` | Int64?, String? | A change of the members that is not decided yet. |
| `TopologyVersion` | String | As in [`SHOW CLUSTER MEMBERS`](#show-cluster-members). |
| `ActiveClusterVersion`, `FormatLevel` | Int32 | The version and the format level that the cluster runs ([upgrades](upgrades.md)). 0 until they are known. |
| `AutoFinalize` | Bool | Whether the leader raises both by itself after an upgrade. |
| `UpgradeTarget`, `UpgradeTargetFormatLevel` | Int32? | Leader: what `FINALIZE UPGRADE` would raise them to. |
| `ServerFormatLevel` | Int32? | The level this server writes, when that is above the cluster's. |
| `SupportedClusterVersions` | String | The cluster versions its release supports, such as `1..2`. |

**Its disk**

| Column | Type | Meaning |
|---|---|---|
| `LogBytes` | Int64 | The size of its log. |
| `LogBacklogBytes` | Int64? | The log it must keep because it has not been applied or saved yet. A high figure gives the reason `LOG_BACKLOG_HIGH`. Null on a witness. |
| `DiskSampledAt` | DateTimeOffset? | When the columns below were measured, every 10 seconds. |
| `DiskUsedBytes` | Int64? | All its files in the cluster directory, the sum of the next eight. |
| `DiskLogBytes` | Int64? | Its log. |
| `DiskSnapshotBytes` | Int64? | Its snapshots. |
| `DiskIncomingSnapshotBytes` | Int64? | Snapshots being received, written or removed, and damaged ones set aside. |
| `DiskStateMachineBytes` | Int64? | The files of the part that applies changes. |
| `DiskRollbackBytes` | Int64? | The files of [lost writes](lost-writes.md). |
| `DiskPreservedBytes` | Int64? | The copies that a reinstall kept. |
| `DiskEventsBytes` | Int64? | The events it keeps. |
| `DiskOtherBytes` | Int64? | Everything else there. |
| `DataDirFreeBytes`, `DataDirTotalBytes` | Int64? | What is free on the volume, and its size. |
| `DataDirLowSpaceThresholdBytes` | Int64? | Below this many free bytes it reports `DATA_DIR_LOW_SPACE`: 5% of the volume, or twice the newest full snapshot if that is more. |

**Its encryption, and what is not replicated**

| Column | Type | Meaning |
|---|---|---|
| `StorageProtected` | Bool | Whether its files are encrypted with a storage key. |
| `StorageKeyCurrent` | String? | The id of the key for new files. |
| `StorageKeyRotationPending` | Bool | Whether some of the cluster's files still need another key than the current one. On a witness it is true while its snapshot came from a server with databases, which has another key. |
| `StorageKeysInUse` | String | Every key that the cluster's files on this server need, as JSON, and never the databases' key. Keep each of them in the key file ([rotate the storage key](security.md#rotate-the-storage-key)). |
| `PluginStateNotReplicated` | String | What plugins keep on this server alone, as JSON ([what is replicated](replication.md#what-is-replicated)). |

## SHOW CLUSTER DATABASES

A row for each database the server holds, the server's own, `_master`, first.

| Column | Type | Meaning |
|---|---|---|
| `Database`, `DatabaseId` | String | The database. |
| `Ready` | Bool | On the leader, whether it takes commits of the database. |
| `Recovering` | String? | Why the server is reopening the database, as a code. |
| `Waiting` | String? | What holds its changes up, as a [health reason](health.md) of `/health/replication`. |
| `VisibleThrough` | Int64 | The position up to which reads see its changes. |
| `HeldEntries`, `OldestHeldMilliseconds` | Int64, Int64? | How many changes wait to be applied, and how long the oldest has waited. |
| `HeldBytes` | Int64 | What they take in memory. |
| `Spilled`, `RefillFrom` | Bool, Int64? | Whether they are read back from disk, and from which position ([how the followers keep up](replication.md#how-the-followers-keep-up)). |
| `ModeOverrides` | Int64 | How many collections have a [replication mode](replication.md#asynchronous-collections) of their own. |
| `Restore` | String? | The last restore since the server started: `pending`, `installing`, `installed`, `refused` or `abandoned`. |
| `RestoreId`, `RestoreCode`, `RestoreIndex` | String?, String?, Int64? | Its id, the code of one that failed, and its position in the log. |
| `IndexBuilds`, `OldestIndexBuildMilliseconds` | Int64, Int64? | How many index builds are under way, and for how long the server has known the oldest. |

The other columns belong to [the consistency check](consistency-check.md):

| Column | Type | Meaning |
|---|---|---|
| `CheckState` | String | `never`, `running`, `passed`, `incomplete` (something could not be compared or confirmed), `mismatch` (a server was wrong and stopped) or `inconsistent` (no majority agrees). |
| `CheckRun`, `CheckStartedAt`, `CheckEndedAt` | Int64?, DateTimeOffset? | The last run, when it began and when it ended. |
| `CheckSlices`, `CheckBytes` | Int64 | How many slices it has compared, and their size. |
| `CheckUnverified`, `CheckUnconfirmed` | Int64 | How many slices too few servers could compare, and how many showed a difference that was not confirmed. |
| `CheckMissed`, `CheckDiffering` | String? | The servers that missed a slice, with the reason, and those whose copy differs, with where. |
| `CheckPassedAt` | DateTimeOffset? | When a run last passed. |
| `CheckRequestedAt`, `NextCheckAt` | DateTimeOffset? | Since when a request waits, and when the next run is due. |
| `ConsistencyAlarm` | Bool | Whether the alarm keeps this server from leading. |

## SHOW CLUSTER INDEX BUILDS

On the leader, a row for each build on each server. On another server, that server's own builds. [Follow a build](index-builds.md#follow-a-build) shows how to read it.

| Column | Type | Meaning |
|---|---|---|
| `Database`, `DatabaseId` | String?, String | The database. The name is null when this server does not hold it. |
| `BuildId` | String | The id for `CANCEL INDEX BUILD`. |
| `Collection`, `IndexName` | String? | What is built. |
| `Kind` | String | `create`, `include` for a change of the included fields, or `plugin` for an index of a plugin's kind. |
| `BeginIndex` | Int64? | The position the build began at. Null when this server restarted since. |
| `NodeId` | String | The server this row is about. |
| `Counted` | Bool? | Whether the build waits for that server. Null when you did not ask the leader. |
| `Phase` | String | See below. |
| `Attempts`, `ConsecutiveFailures` | Int64? | The attempts since the server started, and how many in a row failed for a reason that stays. |
| `LastFailureCode` | String? | Why the last attempt failed, or what holds the next step up while `RefusedSince` is set. |
| `RowsScanned` | Int64? | The rows read so far. |
| `ReportedAt` | DateTimeOffset? | When the server last reported. Null for the one that answers. |
| `Quorum` | String | `voters` or `majority` ([whom a build waits for](index-builds.md#choose-whom-a-build-waits-for)). |
| `WaitingMilliseconds` | Int64? | On the leader, how long the build has waited since the leader itself was done. |
| `RefusedSince` | DateTimeOffset? | Since when something has kept the build from its next step. |

| `Phase` | Meaning |
|---|---|
| `building` | The server reads the rows. |
| `ready` | It has built the index. |
| `builds-again` | Two rows shared a key of a unique index for a moment. It builds the index again as that takes effect, and the build does not wait for it. |
| `failed` | The last attempt failed. It tries again after a pause. |
| `outrun` | More rows changed than it can track. The leader drops the build. |
| `defective` | It cannot continue its record of the build ([details](index-builds.md#details-1)). |
| `not-reported` | It is down, or has not told the leader yet. |

## SHOW CLUSTER SETTINGS

A row for each setting, with the value this server runs. [Cluster settings](settings.md) explains each.

| Column | Type | Meaning |
|---|---|---|
| `ReportedBy` | String | The server that answers. |
| `Path` | String | The setting. |
| `Value` | String | Its value. `<redacted>` for a secret, `<path>` for a file or folder, and `<unknown>` for a setting of the cluster that this server has still to learn. |
| `Default` | String | Its default. |
| `Source` | String | Where the value comes from: a file, an environment variable, or the entry of the cluster's log that set it. |
| `RuntimeTunable` | Bool | Whether you can change it while the cluster runs. |
| `ClusterWide` | Bool | Whether it has one value for the whole cluster. |
| `BaselineValue` | String? | What `ALTER CLUSTER RESET` returns it to. |
| `EntryIndex`, `ChangedAt` | Int64?, DateTimeOffset? | The entry that last set it, and when. |
| `FileValue` | String? | What this server's own file or environment says, where that differs and is ignored. |
| `Secret` | Bool | Whether it is a secret. |
| `Description` | String | What it does. |

## SHOW CLUSTER SNAPSHOTS

A server's snapshots, the newest first, after any that is being written, received or sent.

| Column | Type | Meaning |
|---|---|---|
| `NodeId` | String | The server. |
| `SnapshotId` | String? | The snapshot. Null while it is not written yet. |
| `State` | String | `published`, `creating`, `receiving` or `sending`. |
| `Kind` | String | `full`, or `compaction` for a witness's, which holds no data. |
| `Format` | Int32? | The format it is written in. |
| `Index`, `Term` | Int64? | The position it stands at. |
| `CreatedAt` | DateTimeOffset? | When it was taken. |
| `SizeBytes` | Int64? | Its size. |
| `ManifestSha256` | String? | The SHA-256 of its list of files. |
| `Peer` | String? | The server it is sent to or received from. |
| `TransferredBytes`, `TotalBytes` | Int64? | How far that is. |
| `StartedAt` | DateTimeOffset? | When that began. |

## SHOW CLUSTER PRESERVED

The copies of a server's state that a reinstall kept, the oldest first ([repair](recovery.md)). It lists every server with data, or the one you name:

```sql
SHOW CLUSTER PRESERVED ON NODE 'node-2'
```

| Column | Type | Meaning |
|---|---|---|
| `NodeId` | String | The server that holds the copy. |
| `Name` | String? | The copy's name, for `ALTER CLUSTER DROP PRESERVED`, such as `20261218T101500Z-APPLY_FAILED`. |
| `CreatedAt` | DateTimeOffset? | When it was made. |
| `HaltCode` | String? | Why the server had stopped. |
| `Bytes` | Int64? | Its size. |
| `Complete` | Bool? | Whether it was written to its end. |
| `Readable` | Bool? | Whether the server holds the keys for its files. |
| `Error` | String? | On a row without a copy: the code with which that server could not be asked. |
| `HeldEntriesOmitted` | Bool? | Whether it lacks changes that the server had received and not applied. |

## SHOW CLUSTER TRUST

What the servers prove themselves with, and what is accepted ([security](security.md)).

| Column | Type | Meaning |
|---|---|---|
| `ReportedBy` | String | The server that answers. |
| `Kind` | String | `member` (a server's certificate), `intermediate`, `authority`, `revocation`, `revocation-list` or `join-token`. |
| `Member` | String? | On a `member` row, the server. |
| `Id` | String? | The certificate's fingerprint, or the join token's id, as the [trust statements](statements.md#trust-between-the-servers) take it. Null on an `unknown` row. |
| `Subject`, `Issuer`, `SerialNumber` | String? | What the certificate says. |
| `NotBefore`, `NotAfter` | DateTimeOffset? | From when and until when it counts. Null for no end. |
| `DaysLeft` | Int64? | Whole days until `NotAfter`, negative after it. |
| `State` | String | See below. |
| `UsedBy` | String? | The servers that use it. Null for none. |
| `Source` | String? | `store` (the cluster's own store), `file` (this server's file) or `store,file`. |
| `AddedAt` | DateTimeOffset? | When it came into the store. |

| `State` | Meaning |
|---|---|
| `valid` | The other servers accept it. |
| `expiring` | They do, and it ends within 30 days. Renew it. |
| `expired`, `not-yet-valid`, `revoked`, `untrusted` | They refuse it. |
| `unknown` | This server has not heard from that one. Ask the leader. |
| `ignored` | An authority in this server's file that the cluster's store lacks, and that counts no more. |
| `active`, `unused`, `unverified`, `stale` | States of a [revocation list](security.md#use-your-authoritys-revocation-lists). |

## SHOW CLUSTER EVENTS

What a server logged about the cluster, the newest first, also from before its last restart. The view keeps events of the level information and above.

```sql
SHOW CLUSTER EVENTS SINCE '2026-12-31T09:30:00Z' LIMIT 50
```

- `SINCE` takes a date or a date and time in ISO 8601, UTC when it names no offset.
- `LIMIT` is 1 to 2000, and 100 without it.
- Without `DETAIL`, the view leaves out every event that a user's statement caused or that names a user. `DETAIL` shows all of them with their user, and needs the root user.

| Column | Type | Meaning |
|---|---|---|
| `NodeId` | String | The server. |
| `Sequence` | Int64 | The event's number on this server. |
| `Time` | DateTimeOffset | When it was recorded, in UTC. |
| `Code`, `Name` | Int32, String | Which event it is, such as 1964 and `REPLICATION_INDEX_BUILD_PUBLISHED`. Look it up under [cluster events](events.md) or [replication events](replication-events.md). |
| `Level` | String | `information`, `warning`, `error` or `critical`. |
| `User` | String? | With `DETAIL`, whose statement caused it. Null for what the server did by itself. |
| `Message` | String | The message, up to 1 KiB. |
| `Properties` | String | Its values as JSON, up to 2 KiB. |

**What is kept.** The newest 1,000 at information and the newest 1,000 at warning and above, with at most 250 of one code in each. They are files in the server's cluster directory. A crash of the server can lose the last tenth of a second of them, and a crash of the machine about the last second. If the files cannot be written, the view goes on from memory.

## SHOW CLUSTER LOG

The entries of a server's replication log, described without their values. It answers what happened at a position that an event or an error names.

```sql
SHOW CLUSTER LOG FROM 4200 LIMIT 50
```

Without `FROM`, the newest come first. With it, they run upward from that position. `LIMIT` is 1 to 1000, and 100 without it.

| Column | Type | Meaning |
|---|---|---|
| `NodeId` | String | The server. |
| `Index`, `Term` | Int64 | The entry's position and term. |
| `EntryType` | String | See below. |
| `Format`, `PayloadBytes` | Int32? | The entry's format and size. |
| `DatabaseId`, `TransactionId` | Guid? | The database and the transaction it belongs to. |
| `Summary` | String | What it does, in words. |
| `Committed`, `Applied` | Bool | Whether this server knows it committed, and has applied it. |

| `EntryType` | What it is, with an example of its `Summary` |
|---|---|
| `term-start` | A new leader's first entry. |
| `membership` | The members: `voters node-1, node-2; learners node-4`. |
| `member-directory`, `member-attributes`, `member-license` | What the cluster keeps of one server, without its address or its license's id. |
| `active-cluster-version` | `active cluster version 2`. |
| `runtime-settings` | Settings of the cluster: `settings change: cluster.timing.election-timeout set to 1s`. |
| `trust` | A change of the trusted certificates or join tokens. |
| `forced-recovery` | A [recovery without a majority](break-glass.md). |
| `data` | A commit, `synchronous commit 912: a change set of 2048 bytes`, or a database created or dropped. |
| `data-part` | A part of a large transaction. |
| `decision` | How transactions ended: `4 items: commit 2, abort 1, fence 1`. |
| `replication-mode` | A collection's mode. |
| `database-restore` | A step of a restore. |
| `consistency` | A step of the consistency check: `check, run 2 round 1 attempt 1`. |
| `type-<n>` | An entry this server does not describe. A witness shows every data entry so. |
| `not-read` | One statement reads at most 64 MiB of log. Ask again `FROM` the first such entry. |
| `unreadable` | Its bytes are damaged. |
| `undescribable` | This release cannot read it. |

## SHOW CLUSTER ROLLBACK

The transactions that a failover took back on this server. [Recover writes a failover lost](lost-writes.md) shows what to do with them.

```sql
SHOW CLUSTER ROLLBACK WITH SETTLEMENT
```

`WITH SETTLEMENT` asks the leader what became of each transaction. Without it, `Settlement` is `not-asked`.

| Column | Type | Meaning |
|---|---|---|
| `NodeId` | String | The server. |
| `File` | String | The file, for `EXPORT CLUSTER ROLLBACK`. |
| `FileFirstIndex`, `FileTerm` | Int64 | The position and term in the file's name. |
| `Index`, `Term` | Int64? | The transaction's position. |
| `DatabaseId`, `Database` | Guid?, String? | The database. The name is null once it is dropped. |
| `TransactionId` | Guid? | The transaction. |
| `CommitTimestamp` | DateTimeOffset? | When the old leader committed it. |
| `Mode` | String? | `sync` or `async`. |
| `AsyncLocalCommit` | Bool | Whether it was asynchronous, and the application was told that it succeeded. |
| `Kind` | String? | `data`, or `host-operation` for a database created or dropped. |
| `Collections` | String | The collections it changed. |
| `Inserted`, `Updated`, `Deleted` | Int64 | How many rows it changed, apart from temporal ones. |
| `TemporalMutations`, `SealMutations`, `StructuralStatements` | Int64 | Its changes to temporal rows, its seals and unseals, and its changes of structure. |
| `Settlement` | String | See below. |
| `State` | String | `complete`, `parts-missing` or `unreadable`. |
| `NotExportableReason` | String? | Why it cannot be exported, as a code. Null when it can. |

| `Settlement` | Meaning |
|---|---|
| `not-asked` | You did not write `WITH SETTLEMENT`. |
| `none` | The leader has no outcome of it, and would have one if it had been decided. It did not commit. |
| `replaced` | The cluster's log holds something else at its position. It did not commit. |
| `committed` | It committed after all, and the application could learn so. |
| `in-history` | The cluster's log holds it. It committed after all, except with `ANSWER_UNKNOWN`. |
| `aborted` | It did not commit, and the application could learn so. With `ANSWER_UNKNOWN`, only the recovered cluster aborted it. |
| `fenced` | Someone asked about it, the application or an operator with `SHOW CLUSTER TRANSACTION`, and heard that it did not commit. With `ANSWER_UNKNOWN` you can still export it. |
| `before-horizon` | It is too old for the leader to tell. It may have committed. |
| `unavailable` | No leader answered. Ask again. |

| `NotExportableReason` | Meaning |
|---|---|
| `HOST_OPERATION` | It created or dropped a database. |
| `MASTER_DATABASE` | It changed users, roles or other data of the server. |
| `UNREADABLE` | A part of the file cannot be read. |
| `PARTS_MISSING` | The file lacks a part of this large transaction. |
| `NOT_ANSWERED` | It was synchronous and never committed. The application was not told that it succeeded. |
| `SETTLED_ELSEWHERE` | The cluster knows how it ended. |
| `ANSWER_UNKNOWN` | It was synchronous, and a forced start set it aside. The application may have been told that it succeeded. Ask it. `INCLUDING UNCERTAIN` exports it. The database may hold it already, and the script then says so. |
| `SETTLEMENT_UNCERTAIN` | Too old to tell. `INCLUDING UNCERTAIN` exports it. |
| `STRUCTURAL_STATEMENT` | It changes the structure of the database, as creating a collection does. |
| `TEMPORAL_MUTATION` | It changes temporal rows. |
| `SEAL_MUTATION` | It seals or unseals rows. |

## SHOW CLUSTER POSITION

How far the database you are connected to is on this server.

| Column | Type | Meaning |
|---|---|---|
| `Position` | Int64 | On the leader, at least the position of every commit it has answered. On a follower, the position up to which its reads see the changes. |
| `IsLeader` | Bool | True only on a leader that takes writes. |
| `NodeId`, `ClusterId` | String | The server and its cluster. |

Clients [read their own writes](../Clients/server-groups.md#read-your-own-writes) by it, and get it with every answer without asking.

## SHOW CLUSTER TRANSACTION

What became of a transaction whose answer was lost. Run it in the transaction's database:

```sql
SHOW CLUSTER TRANSACTION '0a1b2c3d-4e5f-4061-8273-8495a6b7c8d9' WAIT '5s'
```

Returns, for a transaction that never arrived:

| TransactionId | Outcome | Position | DecidedAt | Reason |
|---|---|---|---|---|
| `0a1b2c3d-4e5f-4061-8273-8495a6b7c8d9` | `not-found` | NULL | NULL | NULL |

The leader answers. `WAIT`, at most `'60s'`, waits for a transaction that is not decided yet.

| Column | Type | Meaning |
|---|---|---|
| `TransactionId` | String | The transaction. |
| `Database` | String? | Its database, when its outcome is recorded. |
| `Outcome` | String | See below. |
| `Position` | Int64? | For `committed`, the position from which a server shows it. |
| `DecidedAt` | DateTimeOffset? | When it was decided. |
| `Reason` | String? | Why it did not commit, such as `REPLICATION_TIMEOUT`. |
| `HorizonAt` | DateTimeOffset? | Outcomes from before this time may be forgotten. Null while none is. |
| `HorizonAgeMilliseconds` | Int64? | How long ago that was, less a minute. Null while nothing is forgotten. |

| `Outcome` | What it means |
|---|---|
| `committed` | It took effect. |
| `aborted` | It did not. Run it again. |
| `in-progress` | The leader is still deciding. Ask again, with `WAIT`. |
| `not-found` | It did not commit, and from now on it cannot. Run it again. If it began longer ago than `HorizonAgeMilliseconds`, look for its change in the database first. |
| `unknown` | The id belongs to a statement that does not commit under it, such as `RESTORE DATABASE`. Look at what it was to change. |

The clients [ask by themselves](../Clients/server-groups.md#a-lost-commit). A server keeps each outcome for `cluster.replication.outcome-retention`, 1 hour by default. Asking again is always safe.

## See also

- [Cluster statements](statements.md) — every `ALTER CLUSTER` statement, and what it answers
- [Monitor a cluster](monitoring.md) — which of these to watch, and the metrics
- [Cluster errors](errors.md) — look up the code a view failed with
- [Several servers](../Clients/server-groups.md) — what a client learns of the servers without asking
