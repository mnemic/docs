# Upgrade

Move a server to a new Mnemic release, and back to the release before, keeping its data, its users and its clients' trust.

## At a glance

- Within 1.x, a later server opens the data directory, the backups and the WAL archive an earlier one wrote, and serves the clients of every earlier release ([compatibility within 1.x](compatibility.md#compatibility-within-1x)).
- Upgrade the server first, then the clients.
- Back up the server identity and every database before each upgrade. Going back to the earlier release means restoring those backups ([roll back](#roll-back)).
- With the write format ceiling held before the upgrade, going back means starting the earlier release on the same data directory, losing no write ([keep going back possible](#keep-going-back-possible)). That lasts until you release the hold, or a server plugin raises the ceiling past it.
- The server keeps its certificate, so its fingerprint stays and clients connect as before.

## Upgrade the server

These steps upgrade a server started from the compose file in [installation](installation.md#run-the-server). Run them in the folder that holds its `compose.yaml`. Their checks read `shop`, the [sample database](MqlReference/sample-database.md), which [load the sample database](backup-restore.md#load-the-sample-database) puts on the server. On a server of your own, read a collection of yours instead. `ghcr.io/mnemic/mnemic:1` names the newest 1.x release, so pulling it takes the latest one. A `compose.yaml` that names one release, such as `ghcr.io/mnemic/mnemic:1.0.0`, takes the one you write there instead.

1. Back up the server identity and every database into a folder of their own:

   ```sh
   (
     set -e
     docker compose exec mnemic mkdir -p /backups/pre-upgrade
     docker compose exec mnemic mnemic-shell \
       -c "BACKUP SERVER TO '/backups/pre-upgrade/server.mnemic'" > /dev/null
     databases=$(docker compose exec mnemic mnemic-shell \
       --format csv \
       -c "LIST DATABASE")
     echo "$databases" | tail -n +2 | tr -d '\r' |
       while IFS= read -r database; do
         docker compose exec mnemic mnemic-shell -d "$database" \
           -c "BACKUP TO '/backups/pre-upgrade/$database.mnemic'" < /dev/null > /dev/null
         echo "Backed up $database"
       done
     echo "Backed up every database"
   )
   ```

   It prints:

   ```text
   Backed up shop
   Backed up every database
   ```

   The block stops at the first command that fails, and prints its error. Without `Backed up every database` as its last line, a backup is missing: clear the cause and run the block again.

   A backup never makes its directory, so `mkdir` makes it first. [Back up the server identity](backup-restore.md#back-up-the-server-identity) explains the rest of the block.

2. Before you go on, check that every database has its backup. List the databases, and every backup with the time it was written, in UTC:

   ```sh
   docker compose exec mnemic sh -c \
     "mnemic-shell -c 'LIST DATABASE' && stat -c '%y %n' /backups/pre-upgrade/*.mnemic"
   ```

   It prints:

   ```text
    Name
   ------
    shop
   (1 row)
   <instant> /backups/pre-upgrade/server.mnemic
   <instant> /backups/pre-upgrade/shop.mnemic
   ```

   Every database has a file of its name, written a moment ago. An older time is an earlier upgrade's backup.

3. Copy the backups off the host ([back up and restore](backup-restore.md#back-up-the-server-identity)):

   ```sh
   mkdir -p backups
   docker compose cp mnemic:/backups/pre-upgrade backups/
   ```

4. Pull the new release's image:

   ```sh
   docker compose pull
   ```

5. Start the server on the new image. Docker Compose stops the old container before it starts the new one, so the new server takes the data directory's lock when the old one has let go. A second server started beside it on the same volume would be refused ([data directory](operations.md#data-directory)):

   ```sh
   docker compose up --wait
   ```

   `--wait` returns once the new server is ready.

   On its first start, the new server moves what earlier releases kept in the user records to where it keeps it now: each user's last sign-in, and what `sa`'s record held about the configured root password. It finishes before it is ready, and the start fails if it cannot, so the server never serves half-moved records. A password you gave `sa` with `ALTER USER [sa] WITH PASSWORD` stays in place. While the [write format ceiling is held](#keep-going-back-possible) at level `1`, the server leaves the user records as 1.0 reads them, and moves them once the ceiling rises.

   Once it is ready, the server builds each vector index of a 1.0 release again in the background. The indexes answer meanwhile ([memory and recovery](MqlReference/vectors.md#memory-and-recovery)).

6. Check it worked. Read the version the server runs. It names the release you upgraded to, such as `mnemic-server 1.0.1`, followed by `+<commit>` when the release's image names the commit it was built from:

   ```sh
   docker compose exec mnemic dotnet Mnemic.Server.dll --version
   ```

   Then ask the server whether it is ready:

   ```sh
   docker compose exec mnemic dotnet Mnemic.Server.dll --check-ready && echo ready
   ```

   It prints:

   ```text
   ready
   ```

7. Upgrade the clients, once the server runs the new release. A later server serves the clients of earlier releases, while an earlier server may not serve a later client.

The server keeps its certificate across the upgrade, so its fingerprint stays and clients trusted by it connect as before ([certificate fingerprints](security.md#certificate-fingerprints)).

From 1.0.0 or 1.0.1, check four things more:

- Does a database, or a backup, fail to open with [`CATALOG_METADATA_CORRUPT`](MqlReference/errors.md#catalog_metadata_corrupt), where two indexes `both claim non-empty root page`? Then a crash came after a restore. No row is lost, and the upgraded server opens it ([what to do](troubleshooting.md#a-restored-database-does-not-open-after-a-crash-on-100-or-101)).
- Did the server ever crash, or was it killed? Then an index can miss rows. Run `VERIFY DATABASE` in each database, which finds such an index, and build it again ([a query misses rows after a crash](troubleshooting.md#a-query-misses-rows-after-a-crash-on-100-or-101)).
- Did anyone change the type of a field that is the key of an index with an `INCLUDE`? Then a query through that index can fail with [`COVERED_BLOB_CORRUPT`](MqlReference/errors.md#covered_blob_corrupt) and stop the database. Run `VERIFY DATABASE` before the first query, which finds the index, and build it again ([a damaged index](troubleshooting.md#verify-database-reports-a-damaged-index)).
- Did anyone run `SHRINK` after a crash? Then it can have cut a page in use off the file. The database may not open, or an index may have lost a part ([what to do](troubleshooting.md#every-write-fails-with-fsm_page_not_free-after-a-crash-on-100-or-101)).

## Keep going back possible

A later release may write formats an earlier one cannot read, but never above the data directory's [write format ceiling](operations.md#the-write-format-ceiling). While the operator holds the ceiling at a level the earlier release writes, that release still starts on the same data directory, with every write made since the upgrade ([format levels](compatibility.md#format-levels)).

1. Before the upgrade, hold the ceiling where it is. On a release that has the statement, run:

   ```sh
   docker compose exec mnemic mnemic-shell \
     -c "ALTER SERVER HOLD FORMAT LEVEL"
   ```

   A 1.0 release has no such statement and records no ceiling. Instead, set `MNEMIC_INITIAL_FORMAT_LEVEL` for the new release's first start in `compose.override.yaml` ([change the server's settings](operations.md#change-the-servers-settings)):

   ```yaml title="compose.override.yaml"
   services:
     mnemic:
       environment:
         - MNEMIC_INITIAL_FORMAT_LEVEL=1
   ```

   That start records the ceiling at level `1`, the level 1.0 writes, held by the operator ([configuration](configuration.md#data-directory-plugins-and-log)). The setting counts only while the data directory has no record, so you can remove it after that start.

2. Upgrade as in [upgrade the server](#upgrade-the-server), including its backups.

3. To go back, name the earlier release in `compose.override.yaml`, as step 1 of [roll back](#roll-back) does but without a new volume, and start it on the same data directory. Docker Compose stops the upgraded server before it starts the earlier one:

   ```yaml title="compose.override.yaml"
   services:
     mnemic:
       image: ghcr.io/mnemic/mnemic:1.0.1
   ```

   ```sh
   docker compose up --wait
   ```

4. Once you are sure you will not go back, release the hold, so the server writes the newest formats again:

   ```sh
   docker compose exec mnemic mnemic-shell \
     -c "ALTER SERVER RELEASE FORMAT LEVEL"
   ```

   From then on, going back means [rolling back](#roll-back) to the backups.

While the ceiling is held, what needs a higher level is refused with [`FORMAT_LEVEL_NOT_RAISED`](MqlReference/errors.md#format_level_not_raised), such as a plugin that takes part in a database's commits, or a role given a server permission ([roles and permissions](MqlReference/auth-admin.md#roles-and-permissions)). So is restoring the server identity from a backup that a server took at a higher level. A server plugin that needs a higher level for its own state may raise the ceiling past your hold, which then holds the raised level. The server logs that raise as `WRITE_FORMAT_CEILING_RAISED`, naming the plugin. From then on, going back means [rolling back](#roll-back) to the backups. [`[Mnemic].[FormatLevel]`](MqlReference/system-collections.md#mnemicformatlevel) shows the ceiling and what holds it.

After going back, the earlier release shows the last sign-ins it recorded itself, so its [`LIST USERS`](MqlReference/auth-admin.md#list-users) leaves out the sign-ins on the later release.

## Roll back

To go back to the release you upgraded from, start that release on a new data volume and restore the backups you took before the upgrade. The upgraded volume stays as it is, because a later release may write data an earlier one cannot read.

From its first start on, a later release keeps row counts in the catalog of every database, which 1.0 does not know. So 1.0 refuses to start on the data directory. It logs [`CATALOG_METADATA_CORRUPT`](MqlReference/errors.md#catalog_metadata_corrupt) with `contains unknown flag bits` and exits with code `3`, and that is the sign to roll back to the backups. Nothing is damaged: the later release still starts on the directory.

While the write format ceiling is held at a level the earlier release writes, start that release on the same data volume instead ([keep going back possible](#keep-going-back-possible)).

> [!WARNING]
> A rollback restores the state of the backups: every write made since the upgrade is lost. Keep the upgraded data volume until you are sure you need none of it.

1. Name the earlier release and a new data volume. Add these settings to `compose.override.yaml` ([change the server's settings](operations.md#change-the-servers-settings)):

   ```yaml title="compose.override.yaml"
   services:
     mnemic:
       image: ghcr.io/mnemic/mnemic:1.0.1
       volumes:
         - mnemic-data-rollback:/data

   volumes:
     mnemic-data-rollback:
   ```

   The backups stay on `mnemic-backups`, which the server keeps mounted at `/backups`. Audit, if it is on, stays on throughout.

2. Stop the upgraded server, and stage the server identity from its backup on the new volume. `--restore-server` checks the backup and stages it while no server runs, so the earlier release's first start restores it:

   ```sh
   docker compose stop mnemic
   docker compose run --rm mnemic \
     --restore-server /backups/pre-upgrade/server.mnemic
   ```

   It prints a line that begins `Staged the server's identity from`.

3. Start the earlier release in a new container. It brings the server back with the backed-up users, grants, catalog and fingerprint:

   ```sh
   docker compose up --wait \
     --force-recreate mnemic
   ```

   With audit on, it logs a `crit` line that begins `Recorded a restore of the server's identity in the external audit anchor` when the trail recorded decisions after the backup, since the restore rolled the trail back to it.

4. Restore each database under its catalog entry, and open it:

   ```sh
   (
     set -e
     databases=$(docker compose exec mnemic mnemic-shell \
       --format csv \
       -c "LIST DATABASE")
     echo "$databases" | tail -n +2 | tr -d '\r' |
       while IFS= read -r database; do
         docker compose exec mnemic mnemic-shell \
           -c "RESTORE DATABASE [$database] FROM '/backups/pre-upgrade/$database.mnemic' VERIFY" \
           -c "REOPEN DATABASE [$database]" < /dev/null > /dev/null
         echo "Restored $database"
       done
     echo "Restored every database"
   )
   ```

   It prints:

   ```text
   Restored shop
   Restored every database
   ```

   The block stops at the first command that fails, and prints its error. Without `Restored every database` as its last line, a database is missing: clear the cause and run the block again, before any application connects, since it restores every database again.

   The restored catalog lists every database the backup held, each without its file until its restore.

5. Check it worked. The server runs the earlier release. Its version names that release, such as `mnemic-server 1.0.1`, followed by `+<commit>` when the release's image names the commit it was built from:

   ```sh
   docker compose exec mnemic dotnet Mnemic.Server.dll --version
   ```

   It serves `shop` again:

   ```sh
   docker compose exec mnemic mnemic-shell -d shop \
     -c "FROM [Shop].[Products] SELECT COUNT(*) AS [Products]"
   ```

   It prints:

   ```text
    Products
   ----------
           4
   (1 row)
   ```

[Restore a server whose volumes are lost](backup-restore.md#restore-a-server-whose-volumes-are-lost) explains each of these steps.

## Evolving your own schema

Your database's schema changes through [migrations](MqlReference/migrations.md). Each migration moves the database to its next schema level, and an application built for a schema level checks it when it opens the database. Schema levels are your application's own, and independent of Mnemic's versions.

- The .NET client refuses a database of another level when the application names the level it is built for ([.NET](Clients/DotNet/types.md#new-and-existing-collections)).
- Every other client reports the schema level of the database each connection opens. Each guide's *Schema levels* shows how an application compares the level its types describe with the database's at run time, and how a build checks generated types against the database: [TypeScript](Clients/TypeScript/codegen.md#schema-levels), [Python](Clients/Python/codegen.md#schema-levels), [Go](Clients/Go/codegen.md#schema-levels), [Java](Clients/Java/codegen.md#schema-levels), [Rust](Clients/Rust/codegen.md#schema-levels), [PHP](Clients/PHP/codegen.md#schema-levels).

The types an application reads rows into describe the schema at one level, whether you wrote them or a generator did. A decoder refuses a row whose shape a later migration changed, until its type is brought in step ([decoding rows into models](Clients/conventions.md#decoding-rows-into-models)).

## Keeping a database whole

A database, its WAL and its backups belong together, and Mnemic reads each only in a shape it wrote. Never do any of these:

- copy WAL files from one database beside another;
- edit a version marker;
- delete a file beside the database to make it open;
- use a physical backup to convert a database.

Mnemic refuses what it cannot read exactly, because reading it anyway could produce a database that looks right and is not.

A user's password hash is strengthened to the current work factor when the user next signs in, with nothing to do on your side.

## See also

- [Compatibility](compatibility.md#compatibility-within-1x) — what a later 1.x release keeps.
- [Back up and restore](backup-restore.md) — the backups an upgrade and a rollback rely on.
- [Installation](installation.md#run-the-server) — the compose file, and [the image's tags](installation.md#server-container).
- [Release notes](release-notes/1.0.0.md) — what each release changes.
- [Upgrade a cluster](Clustering/upgrades.md) — **Enterprise.** One server at a time, while the cluster goes on.
