# Upgrade

Move a server to a new Mnemic release, and back to the release before, keeping its data, its users and its clients' trust.

## At a glance

- Within 1.x, a later server opens the data directory, the backups and the WAL archive an earlier one wrote, and serves the clients of every earlier release ([compatibility within 1.x](compatibility.md#compatibility-within-1x)).
- Upgrade the server first, then the clients.
- Back up the server identity and every database before each upgrade. Going back to the earlier release means restoring those backups ([roll back](#roll-back)).
- The server keeps its certificate, so its fingerprint stays and clients connect as before.

## Upgrade the server

These steps upgrade a server started from the compose file in [installation](installation.md#run-the-server). Run them in the folder that holds its `compose.yaml`. Their checks read `shop`, the [sample database](MqlReference/sample-database.md), which [load the sample database](backup-restore.md#load-the-sample-database) puts on the server. On a server of your own, read a collection of yours instead. `ghcr.io/mnemic/mnemic:1` names the newest 1.x release, so pulling it takes the latest one. A `compose.yaml` that names one release, such as `ghcr.io/mnemic/mnemic:1.0.0`, takes the one you write there instead.

1. Back up the server identity and every database into a folder of their own:

   ```sh
   docker compose exec mnemic mkdir -p /backups/pre-upgrade
   docker compose exec mnemic mnemic-shell \
     -c "BACKUP SERVER TO '/backups/pre-upgrade/server.mnemic'" > /dev/null
   for database in $(docker compose exec mnemic mnemic-shell \
       --format csv \
       -c "LIST DATABASE" \
       | tail -n +2 | tr -d '\r'); do
     docker compose exec mnemic mnemic-shell -d "$database" \
       -c "BACKUP TO '/backups/pre-upgrade/$database.mnemic'" > /dev/null
   done
   ```

   A backup never makes its directory, so `mkdir` makes it first. A CSV line ends with a carriage return before its line feed, which `tr -d '\r'` removes.

2. Copy the backups off the host ([back up and restore](backup-restore.md#back-up-the-server-identity)):

   ```sh
   mkdir -p backups
   docker compose cp mnemic:/backups/pre-upgrade backups/
   ```

3. Pull the new release's image:

   ```sh
   docker compose pull
   ```

4. Start the server on the new image. Docker Compose stops the old container before it starts the new one, so the new server takes the data directory's lock when the old one has let go. A second server started beside it on the same volume would be refused ([data directory](operations.md#data-directory)):

   ```sh
   docker compose up --wait
   ```

   `--wait` returns once the new server is ready.

   On its first start, the new server moves what earlier releases kept in the user records to where it keeps it now: each user's last sign-in, and what `sa`'s record held about the configured root password. It finishes before it is ready, and the start fails if it cannot, so the server never serves half-moved records. A password you gave `sa` with `ALTER USER [sa] WITH PASSWORD` stays in place.

5. Check it worked. Read the version the server runs. It names the release you upgraded to, such as `mnemic-server 1.0.1`, followed by `+<commit>` when the release's image names the commit it was built from:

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

6. Upgrade the clients, once the server runs the new release. A later server serves the clients of earlier releases, while an earlier server may not serve a later client.

The server keeps its certificate across the upgrade, so its fingerprint stays and clients trusted by it connect as before ([certificate fingerprints](security.md#certificate-fingerprints)).

## Roll back

To go back to the release you upgraded from, start that release on a new data volume and restore the backups you took before the upgrade. The upgraded volume stays as it is, because a later release may write data an earlier one cannot read.

> [!WARNING]
> A rollback restores the state of the backups: every write made since the upgrade is lost. Keep the upgraded data volume until you are sure you need none of it.

1. Name the earlier release and a new data volume. Add these settings to `compose.override.yaml` ([change the server's settings](operations.md#change-the-servers-settings)):

   ```yaml title="compose.override.yaml"
   services:
     mnemic:
       image: ghcr.io/mnemic/mnemic:1.0.0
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
   for database in $(docker compose exec mnemic mnemic-shell \
       --format csv \
       -c "LIST DATABASE" \
       | tail -n +2 | tr -d '\r'); do
     docker compose exec mnemic mnemic-shell \
       -c "RESTORE DATABASE [$database] FROM '/backups/pre-upgrade/$database.mnemic' VERIFY" \
       -c "REOPEN DATABASE [$database]" > /dev/null
   done
   ```

   The restored catalog lists every database the backup held, each without its file until its restore.

5. Check it worked. The server runs the earlier release. Its version names that release, such as `mnemic-server 1.0.0`, followed by `+<commit>` when the release's image names the commit it was built from:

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
