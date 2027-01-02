# Point-in-time recovery

Restore a database to any moment since a base backup, by archiving its write-ahead log (WAL) as the server writes it.

## At a glance

| Setting | Default | What it does |
|---|---|---|
| `MNEMIC_WAL_ARCHIVE_URI` | None: no archive | The archive's directory, as an absolute `file:` URI such as `file:///archive`. Every database archives its WAL there, each in a folder named by its database id. |
| `MNEMIC_ARCHIVE_KEY_FILE` | None: the archive is not sealed | The key file whose first key seals the archive and every backup ([key files](configuration.md#key-files)). |
| `MNEMIC_WAL_ARCHIVE_INTERVAL` | `1m` | How often the server cuts and archives the WAL, as a [duration](configuration.md#durations). |
| `MNEMIC_WAL_ARCHIVE_COMPRESSION` | `None` | `None` or `ZstdFast`, the codec of archived segments. |

The recovery cycle has five parts: [configure the archive](#configure-the-archive), [take base backups](#take-a-base-backup), [monitor the archive](#monitor-the-archive), [run restore drills](#run-restore-drills) and [advance retention](#advance-retention-safely). An archive cannot be combined with `MNEMIC_STORAGE_KEY_FILE`, since an encrypted database cannot archive its WAL ([limitations](limitations.md)).

## Before you start

- These steps run on a server started from the compose file in [installation](installation.md#run-the-server), with its `mnemic-backups` volume at `/backups`. Run them in the folder that holds its `compose.yaml`.
- They run on `shop`, the [sample database](MqlReference/sample-database.md), which [load the sample database](backup-restore.md#load-the-sample-database) puts on the server.
- Two steps of [take a base backup](#take-a-base-backup) change a row of `shop`, so that the restore has a change to bring back and one to undo. On a database of your own, leave those two steps out, and restore to a target of your own.
- `mnemic-shell` inside the container runs each statement as `sa` ([the shell](shell.md)). Every `RESTORE` and `APPLY WAL ARCHIVE RETENTION` need `ServerAdmin`, which only `sa` holds.
- [A server in a cluster](Clustering/backups.md) — **Enterprise.** It refuses a restore to an instant.

## Configure the archive

These steps add an archive to the server, and seal it under an archive key from its first segment. The archive lives on a volume of its own, `mnemic-archive`, which the image gives to the server's user.

Give the archive and its key together, as these steps do, since an archive written without the key is never sealed later ([seal the archive from the first start](#seal-the-archive-from-the-first-start)). A server with the key restores only sealed backups, so take new backups once it runs with the key.

1. Write the archive key file, readable by the container's user, UID `1654`:

   ```sh
   [ -e mnemic-archive-key.txt ] ||
     (umask 077 && echo "archive-1 $(head -c 32 /dev/urandom | base64)" > mnemic-archive-key.txt)
   sudo chown root:1654 mnemic-archive-key.txt
   sudo chmod 0440 mnemic-archive-key.txt
   ```

   The file holds one key a line, newest first ([key files](configuration.md#key-files)). `umask 077` makes the new file yours alone until `chown` and `chmod` give it to the container's user, and `[ -e … ]` keeps a key file that exists, such as the one [encrypted backups](backup-restore.md#encrypted-backups) wrote.

2. Give the server the archive volume, the key and the archive's variables, in `compose.override.yaml` ([change the server's settings](operations.md#change-the-servers-settings)). If you followed [encrypted backups](backup-restore.md#encrypted-backups), the file gives the server the key already: add only the volume, `MNEMIC_WAL_ARCHIVE_URI` and the `volumes:` section.

   ```yaml title="compose.override.yaml"
   services:
     mnemic:
       volumes:
         - mnemic-archive:/archive
       environment:
         - MNEMIC_WAL_ARCHIVE_URI=file:///archive
         - MNEMIC_ARCHIVE_KEY_FILE=/run/secrets/mnemic_archive_key
       secrets:
         - mnemic_archive_key

   secrets:
     mnemic_archive_key:
       file: ./mnemic-archive-key.txt

   volumes:
     mnemic-archive:
   ```

3. Start the server:

   ```sh
   docker compose up --wait
   ```

4. Check it worked. Read the archive's state for `shop`:

   ```sh
   docker compose exec mnemic mnemic-shell -d shop \
     -c "FROM [Mnemic].[WalArchive] SELECT [Enabled], [State], [ProtectionMode]"
   ```

   It prints:

   ```text
    Enabled | State   | ProtectionMode
   ---------+---------+-------------------------
    true    | Healthy | AuthenticatedEncryption
   (1 row)
   ```

   `AuthenticatedEncryption` says the archive is sealed under the archive key.

A volume on the server's own host is no copy of its own. In production, put the archive on storage apart from the data volume, such as a second disk, and copy or replicate it to another machine.

### Details

- The archive's directory must exist, and the server's user must be able to write it. A new named volume mounted at `/archive` is one, since the image gives that directory to the server's user. A directory that is missing, or that the user cannot write, fails the start with exit code `2` before any database opens. The server then prints `Invalid server configuration: MNEMIC_WAL_ARCHIVE_URI names 'file:///archive', whose directory '/archive' the server cannot create files in; give the server's user write access to it.`
- `RESTORE … USING ARCHIVE` names the archive by the variable's value, `'file:///archive'` here.
- Each database admits one writer to its archive at a time, across every process. When that writer dies, the next one takes over, and it deletes whatever the dead writer left in the database's `.staging` folder.
- The server refuses an archive on a file system whose file locks it cannot prove, such as a network mount without lock coordination.
- The archive must not be, or alias, the data directory, a database's WAL or a backup's destination.
- The first key of the key file seals, and every later line is an earlier key, kept only to open what it sealed. Sealing derives a key for each file it seals with HKDF and needs no other state, so restoring or copying a data directory never makes it reuse a nonce.

### Seal the archive from the first start

The archive key seals what a data directory writes from the start that first gives it the key, so set `MNEMIC_ARCHIVE_KEY_FILE` beside `MNEMIC_WAL_ARCHIVE_URI` at that first start. A key setting that does not fit the archive the databases write stops the server at its start with exit code `2`:

| Archive key setting | Refusal |
|---|---|
| `MNEMIC_ARCHIVE_KEY_FILE` set over an archive written without the key | [`WAL_ARCHIVE_PROTECTION_UNSUPPORTED`](MqlReference/errors.md#wal_archive_protection_unsupported) |
| No `MNEMIC_ARCHIVE_KEY_FILE` over a sealed archive | [`WAL_ARCHIVE_PROTECTION_UNSUPPORTED`](MqlReference/errors.md#wal_archive_protection_unsupported) |
| A key file that lists no key the archive was sealed under | [`WAL_ARCHIVE_KEY_MISSING`](MqlReference/errors.md#wal_archive_key_missing) |

[The server exits at its start with an archive key code](troubleshooting.md#the-server-exits-with-wal_archive_protection_unsupported-or-wal_archive_key_missing) quotes each message.

<a id="bring-existing-data-under-the-archive-key"></a>

## Data written without the archive key

The server seals only what a data directory writes from its first start with the key, and cannot bring databases or backups written without it under the key ([limitations](limitations.md#deployment)). A server with an archive key reads only archive history its key authenticates, so it fails to open over an archive written without a key, with `WAL_ARCHIVE_PROTECTION_UNSUPPORTED`. It also restores only sealed backups, and refuses a bare one, such as a backup taken before the key was given, with `BACKUP_INVALID`.

Pointing the original database at a new archive location is not enough. Its WAL keeps the archive timeline it was writing, so that open fails with `WAL_ARCHIVE_TIMELINE_NOT_FOUND`, naming the archive and the timeline.

## Take a base backup

<a id="establish-and-monitor-recoverability"></a>

A point-in-time restore starts from a base backup, a backup taken with `REQUIRE PITR`, and replays the archive onto it. Take one regularly, since a restore replays everything archived after its base.

1. Back up `shop` as a base. `REQUIRE PITR` waits until the archive covers the backup, and fails rather than write an ordinary backup:

   ```sh
   docker compose exec mnemic mnemic-shell -d shop \
     --format expanded \
     -c "BACKUP TO '/backups/shop-base.mnemic' REQUIRE PITR"
   ```

   It prints:

   ```text
   -[ RECORD 1 ]-------------------------------------------
   Destination                  | /backups/shop-base.mnemic
   SnapshotCommitSequenceNumber | <n>
   IsPointInTimeRecoveryCapable | true
   ```

2. The applications go on writing, and the archive keeps every commit. Here a sale lowers a product's stock after the base backup:

   ```sh
   docker compose exec mnemic mnemic-shell -d shop \
     -c "UPDATE [Shop].[Products] SET ([Stock]: 11) WHERE [Sku] = 'ELE-2001'"
   ```

   It prints:

   ```text
   1 row affected
   ```

3. Before a change you may want to undo, mark the moment with a restore point, and keep the id it returns in a file:

   ```sh
   docker compose exec mnemic mnemic-shell -d shop \
     --format csv \
     -c "CREATE RESTORE POINT 'before-price-change'" \
     | tail -n 1 \
     | awk -F , '{ print $1 }' \
     > restore-point-before-price-change.txt
   cat restore-point-before-price-change.txt
   ```

   It prints:

   ```text
   <uuid>
   ```

   That is the restore point's id. A restore names the point by it, and the server lists no restore points, so keep the file with the base backup. `CREATE RESTORE POINT` waits until the archive covers the point, and its label only describes it.

4. Make the change, such as a new price:

   ```sh
   docker compose exec mnemic mnemic-shell -d shop \
     -c "UPDATE [Shop].[Products] SET ([Price]: 2290) WHERE [Sku] = 'ELE-2001'"
   ```

   It prints:

   ```text
   1 row affected
   ```

Copy each base backup and its manifest off the host, as for any [backup](backup-restore.md#back-up-a-database).

## Monitor the archive

`[Mnemic].[WalArchive]` holds one row of the archive's state for the database a connection is bound to:

```sh
docker compose exec mnemic mnemic-shell -d shop \
  --format expanded \
  -c "FROM [Mnemic].[WalArchive] SELECT [State], [AchievedRecoveryLagSeconds], [WriteBlocked]"
```

It prints:

```text
...
State                      | Healthy
AchievedRecoveryLagSeconds | <n>
WriteBlocked               | false
```

Alert before the archive blocks writes, not after:

| Column | Alert when |
|---|---|
| `Enabled` and `State` | `Enabled` is FALSE, or `State` is not `Healthy`. |
| `AchievedRecoveryLagSeconds` | It nears the data loss you accept, and well before `FailureTimeoutSeconds`. |
| `PendingBytes` and `RetainedWalBytes` | They grow without falling back. |
| `AdmissionHeadroomBytes` | It nears 0: at 0 the database refuses writes until the archive catches up. |
| `ConsecutiveFailures`, `FailureAgeSeconds`, `WriteBlocked` and `BlockReason` | Page someone on any failure or block. |

`MNEMIC_WAL_ARCHIVE_INTERVAL` asks for a cut every minute, so a healthy lag stays below about a minute. The lag is the age of `CoveredThroughUtc`, the last moment the archive durably holds. Record `ProgressGeneration`, `RecoveryFloorGeneration`, `ProtectionMode` and `ProtectionKeyId` with each drill as evidence.

The server's `/metrics` publishes the same signals for the whole server ([health and metrics](operations.md#health-and-metrics)): `mnemic_wal_archive_lag` in seconds, `mnemic_wal_archive_failures_total`, `mnemic_wal_archive_pending_bytes`, `mnemic_wal_archive_retained_bytes` and `mnemic_wal_archive_admission_headroom`. A failed archive request logs a `warn` line that begins `Periodic WAL archive publication failed; retained WAL is preserved and retry is scheduled`.

## Run restore drills

A drill proves that the archive restores, without changing the live database. Run the preflight often, such as daily, and the rehearsal on a schedule, such as weekly, as the proof of how long a restore takes. To read the restored data as well, [restore a moment into another database](#restore-a-moment-into-another-database).

1. Run the preflight. It reads the base backup's manifest and the archive's metadata, and checks every segment, key and timeline a restore to the target needs:

   ```sh
   docker compose exec mnemic mnemic-shell -d shop \
     --format expanded \
     -c "VERIFY RESTORE FROM '/backups/shop-base.mnemic' USING ARCHIVE 'file:///archive' TO LATEST"
   ```

   It prints a row that begins:

   ```text
   ...
   Mode                                     | Preflight
   ...
   ```

2. Run the rehearsal. `REPLAY` restores into a private copy beside the database, replays the archive, validates the result and removes the copy:

   ```sh
   docker compose exec mnemic mnemic-shell -d shop \
     --format expanded \
     -c "VERIFY RESTORE FROM '/backups/shop-base.mnemic' USING ARCHIVE 'file:///archive' \
       TO LATEST REPLAY"
   ```

   It prints:

   ```text
   ...
   Mode                                     | Rehearsal
   ...
   RequiredKeyIds                           | ['archive-1']
   ProtectionMode                           | AuthenticatedEncryption
   ...
   TotalDurationMicroseconds                | <n>
   ```

   `TotalDurationMicroseconds` is how long the restore took, and `EstimatedWorkspaceBytes` how much room it needed beside the database.

### Details

- The rehearsal stages its copy in a private folder beside the database, `.mnemic-pitr-rehearsal-*`, so size the data volume for one more copy of it. A real restore stages the same way, in `.mnemic-restore-staging-*`.
- A staging folder that a crash interrupted stays until the next rehearsal, restore or open in that directory reclaims it.
- On a volume whose file locks cannot prove the owner dead, staging uses an `-unleased-` folder that nothing reclaims. Remove one a crash left by hand once its process has exited.
- Track the rehearsal's duration and workspace for small, normal and larger-than-memory restores. The preflight alone is no substitute for it.
- The result's columns are in [WAL archiving and point-in-time recovery](MqlReference/maintenance.md#wal-archiving-and-point-in-time-recovery).

## Restore a moment into another database

Restore the history up to a target into a database of its own, to read or compare it while the live database keeps serving. The copy is a new database: it takes a database id of its own and archives under it, and the restore writes nothing into the live database's history ([database identity](MqlReference/maintenance.md#database-identity)).

1. Create the database, and stage the restore on a connection bound to it:

   ```sh
   docker compose exec mnemic mnemic-shell \
     -c "CREATE DATABASE [shop_then]" > /dev/null
   docker compose exec mnemic mnemic-shell -d shop_then \
     --format expanded \
     -c "RESTORE FROM '/backups/shop-base.mnemic' VERIFY USING ARCHIVE 'file:///archive' TO LATEST"
   ```

   It prints a row that begins:

   ```text
   ...
   Mode                                     | Restore
   ...
   ```

   Its `DatabaseId` names the database the backup was taken of, and its `ChildTimelineId` is `NULL`, since the restore forks no history of that database.

2. Open the copy:

   ```sh
   docker compose exec mnemic mnemic-shell \
     -c "REOPEN DATABASE [shop_then]"
   ```

   It prints:

   ```text
    TerminatedSessions | RestorePromoted
   --------------------+-----------------
                     0 | true
   (1 row)
   ```

3. Check it worked. The copy archives under an id of its own:

   ```sh
   docker compose exec mnemic mnemic-shell -d shop_then \
     -c "FROM [Mnemic].[WalArchive] SELECT [State]"
   ```

   It prints:

   ```text
    State
   ---------
    Healthy
   (1 row)
   ```

Drop the copy with `DROP DATABASE [shop_then]` when you are done. Its folder stays in the archive until a [retention plan](#advance-retention-safely) releases it.

## Restore during an incident

These steps restore `shop` to the restore point the base-backup steps marked: after the sale, which only the archive holds, and before the price change.

1. Stop the applications that write to the database. Keep the database's files, the archive and the base backup as they are, and delete none of the database's later history.
2. Make sure the archive holds the history up to the target. A restore point's history is there already, since `CREATE RESTORE POINT` waited for it. For a later target, such as `TO LATEST`, publish what the database wrote since the last archive cut, while the server serves:

   ```sh
   docker compose exec mnemic mnemic-shell -d shop \
     --format expanded \
     -c "ARCHIVE WAL"
   ```

   It prints:

   ```text
   ...
   CoveredThroughUtc     | <instant>
   ProgressGeneration    | <n>
   ```

   The record names the archive's timeline and last commit first. `CoveredThroughUtc` is the last moment the archive holds. On a server that does not run, publish the tail with the server stopped instead ([publish the WAL tail of a stopped server](#publish-the-wal-tail-of-a-stopped-server)).

3. Preflight the exact target, the restore point whose id the file keeps, and keep the timeline, CSN, time and key ids it resolves as evidence:

   ```sh
   point=$(cat restore-point-before-price-change.txt)
   docker compose exec mnemic mnemic-shell -d shop \
     --format expanded \
     -c "VERIFY RESTORE FROM '/backups/shop-base.mnemic' USING ARCHIVE 'file:///archive' \
       TO RESTORE POINT '$point'" | tee restore-preflight.txt
   ```

   `TO LATEST`, `TO TIMESTAMP '<instant>'` and `TO CSN <n>` name the other targets ([WAL archiving and point-in-time recovery](MqlReference/maintenance.md#wal-archiving-and-point-in-time-recovery)). Run the rehearsal, `… REPLAY`, as well when the incident leaves time for it.

4. Restore. The restore replays into private staging, validates the result, publishes a new child timeline and stages the database to replace the live one at its next open:

   ```sh
   docker compose exec mnemic mnemic-shell -d shop \
     --format expanded \
     -c "RESTORE FROM '/backups/shop-base.mnemic' VERIFY USING ARCHIVE 'file:///archive' \
       TO RESTORE POINT '$point'" | tee restore.txt
   ```

   When the archive holds sibling timelines, name the one to follow with `ON TIMELINE '<timeline>'` before `TO`. The engine never guesses among siblings.

5. Reopen the database, which ends the sessions connected to it and opens it on the restored state:

   ```sh
   docker compose exec mnemic mnemic-shell -c "REOPEN DATABASE [shop]"
   ```

   It prints:

   ```text
    TerminatedSessions | RestorePromoted
   --------------------+-----------------
                     0 | true
   (1 row)
   ```

6. Check it worked. The price is the one before the change, and the stock the one the sale left, which the restore replayed from the archive:

   ```sh
   docker compose exec mnemic mnemic-shell -d shop \
     -c "FROM [Shop].[Products] WHERE [Sku] = 'ELE-2001' SELECT [Sku], [Price], [Stock]"
   ```

   It prints:

   ```text
    Sku      | Price | Stock
   ----------+-------+-------
    ELE-2001 |  2490 |    11
   (1 row)
   ```

   `restore.txt` holds the restore's evidence: its `ReplayedTransactions` counts the commits it replayed from the archive onto the base backup.

7. Take a new base backup, which starts on the child timeline, before you let applications write again:

   ```sh
   docker compose exec mnemic mnemic-shell -d shop \
     -c "BACKUP TO '/backups/shop-base-2.mnemic' REQUIRE PITR" > /dev/null
   ```

Every restore creates a child timeline. The parent timeline and its abandoned later history stay in the archive, unchanged, and can serve another restore.

### Publish the WAL tail of a stopped server

A server that was killed, or that stops at its start, can leave WAL behind that the archive does not hold yet. `--capture-wal-tail` publishes it while no server runs on the data directory. Skip this when the data volume is lost, since a restore never reads a local WAL that is not archived.

1. Stop the server, so that it does not start again meanwhile, and report the tail. The dry run publishes nothing, and prints a line that begins `Dry run: the WAL tail of 'shop' ends at LSN`:

   ```sh
   docker compose stop mnemic
   docker compose run --rm mnemic \
     --capture-wal-tail shop \
     --dry-run
   ```

2. Publish the tail:

   ```sh
   docker compose run --rm mnemic \
     --capture-wal-tail shop
   ```

   It prints a line that begins `Published the WAL tail of 'shop', which ends at LSN`, and then says how far the archive now covers the database. The capture holds the data directory's lock, so no server starts on it meanwhile, and publishes only the last complete, validated group of records.

   When the log ends in an unfinished transaction, the capture leaves that out and keeps its files in a directory beside the log, whose name ends in `.unfinished-` and a position. The report names it. Delete it once the database is restored and complete.

3. Start the server once its fault is fixed, then restore from step 3 of [restore during an incident](#restore-during-an-incident):

   ```sh
   docker compose up --wait
   ```

## Advance retention safely

The archive keeps every segment until a retention plan releases it. Retention runs in two statements on the open database: plan what your backups still need, then apply the plan you reviewed by its digest ([WAL archive retention](MqlReference/maintenance.md#wal-archive-retention)).

1. Keep the backups you still restore from in one directory, such as `/backups`. A backup or timeline the plan leaves out is declared expired.
2. Plan. Planning changes nothing:

   ```sh
   docker compose exec mnemic mnemic-shell -d shop \
     --format expanded \
     -c "PLAN WAL ARCHIVE RETENTION KEEP BACKUPS IN '/backups'" > retention-plan.txt
   ```

   The plan keeps every backup of this database in `/backups` taken with `REQUIRE PITR`, and passes over the others. Add `KEEP TIMELINES ('<timeline>')` to keep a timeline a restore created.

3. Review the plan:

   ```sh
   cat retention-plan.txt
   ```

   `CanApply` must be `true` and `Blockers` empty. Each row names the floor the plan sets on a timeline, and the segments below it that the plan releases. Keep the plan and its `PlanSha256` as change-control evidence.
4. Apply the reviewed plan by its digest, with the same `KEEP` clause. Applying needs `ServerAdmin`, which `sa` holds:

   ```sh
   plan=$(awk -F '|' '/^PlanSha256/ { gsub(/ /, "", $2); print $2; exit }' retention-plan.txt)
   docker compose exec mnemic mnemic-shell -d shop \
     --format expanded \
     -c "APPLY WAL ARCHIVE RETENTION '$plan' KEEP BACKUPS IN '/backups'" | tee retention-applied.txt
   ```

   The apply plans again and applies only when its digest is the one you name. Archiving may go on between the two statements, because new segments land above every floor the plan sets. A plan that does not match the archive fails with [`WAL_ARCHIVE_RETENTION_PLAN_STALE`](MqlReference/errors.md#wal_archive_retention_plan_stale) and changes nothing: plan again and review the new plan.

   Each row names the floor the archive now holds on a timeline, and `Deleted` reads `true` where the apply deleted the segments the plan released.

### Details

- The apply makes every floor durable first, then deletes the released segments in ascending order.
- On a write-once or object-locked archive store, `Deleted` reads `false`: the floors still advance, and the store's own lifecycle removes the released segments. `FencedImmutableDeleteSupported` in `[Mnemic].[WalArchive]` says which kind the archive is.
- If the server stopped during an apply, run the same `APPLY` again. It publishes the floors the plan had not published yet, on every timeline, and deletes what is left.
- A floor never retreats. A backup below a floor cannot be restored: a restore from it fails with [`OBJECT_NOT_IN_PREREQUISITE_STATE`](MqlReference/errors.md#object_not_in_prerequisite_state).
- Timeline manifests and the archive's progress and floor metadata are never deleted.

## Rotate archive keys

1. Write the new key as the first line of the key file, keep every earlier key below it, and recreate the server's container, as steps 1 and 2 of [rotate the archive key](backup-restore.md#rotate-the-archive-key) do.
2. Check it worked. Take a new base backup, which the new key seals, and read the key id its manifest names:

   ```sh
   docker compose exec mnemic mnemic-shell -d shop \
     -c "BACKUP TO '/backups/shop-base-3.mnemic' REQUIRE PITR" > /dev/null
   docker compose exec mnemic grep -o '"keyId":"[^"]*"' /backups/shop-base-3.mnemic.manifest.json \
     | uniq
   ```

   It prints:

   ```text
   "keyId":"archive-2"
   ```

   The archive seals each segment it writes from now on under the new key too, so a preflight from an earlier base lists both keys in `RequiredKeyIds`.

3. Run the preflight and the rehearsal on the new base ([run restore drills](#run-restore-drills)).
4. Remove an earlier key's line only when every base backup, segment, timeline and floor it sealed is below a floor a retention plan applied. A successful write under the new key does not prove an old key safe to destroy.

A restore of anything sealed under a key the file does not list fails with [`WAL_ARCHIVE_KEY_MISSING`](MqlReference/errors.md#wal_archive_key_missing), naming the key. An object that changed after it was sealed fails with `WAL_ARCHIVE_AUTHENTICATION_FAILED` ([engine faults](MqlReference/errors.md#engine-faults)). Key ids appear in `[Mnemic].[WalArchive]` and in retention plans. The keys themselves never do.

## What the engine owns, and what an extension may add

The engine owns:

- the WAL's physical order, its sealing and its checksums;
- the publication of each archived object, once;
- the proof of what the archive's store can do, and the one writer of each database's archive;
- exact targets, bounded replay and child timelines;
- atomic staging, and retention floors that never retreat.

A plugin that implements the cut-fence and point-in-time participant contracts may narrow which cut is eligible, attach critical extensions of its own, provide its own archive and key transports, and veto a fork, a restore or a retention publication. Without such a plugin none of this runs, and the archive's format is the same either way.

## See also

- [WAL archiving and point-in-time recovery](MqlReference/maintenance.md#wal-archiving-and-point-in-time-recovery) — the statements, their results and refusals.
- [Back up and restore](backup-restore.md) — backups without an archive, and the server identity.
- [Configuration](configuration.md#standalone-server-environment) — every variable the server reads.
- [`[Mnemic].[WalArchive]`](MqlReference/system-collections.md#mnemicwalarchive) — every column of the archive's state.
- [Troubleshooting](troubleshooting.md#restore-is-rejected) — when a restore is refused.
