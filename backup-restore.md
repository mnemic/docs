# Back up and restore

Back up databases and the server's identity while the server keeps serving, and restore them when a database, a volume or the host is lost.

## Before you start

- These steps run on a server started from the compose file in [installation](installation.md#run-the-server), which mounts the `mnemic-backups` volume at `/backups`. Run them in the folder that holds its `compose.yaml`.
- They back up and restore `shop`, the [sample database](MqlReference/sample-database.md), whose rows the checks count. [Load the sample database](#load-the-sample-database) puts it on a server that lacks it.
- `mnemic-shell` inside the container runs each statement as `sa` ([the shell](shell.md)). Studio runs the same statements from its query editor ([Studio](studio.md#run-a-statement)).
- `BACKUP` needs the `DDL` permission on its database, which `[Admin]` and `[Owner]` grant. `BACKUP SERVER`, every `RESTORE` and `REOPEN DATABASE` need `ServerAdmin`, which only `sa` holds ([users and roles](MqlReference/auth-admin.md#roles-and-per-database-authorization)).
- A volume on the server's own host is no copy of its own. Copy each backup to storage on another machine.

## Load the sample database

Load the sample database to follow these steps, and the steps of [point-in-time recovery](wal-archiving-pitr.md) and [upgrade](upgrade.md), as written. A server whose `shop` holds the sample already, such as one a client guide's setup program filled, skips this section.

1. Save the sample database's [setup script](MqlReference/sample-database.md#the-setup-script) as `shop-setup.mql` and its [data](MqlReference/sample-database.md#the-data) as `shop-data.mql`, beside `compose.yaml`.

2. Run both in the shell, which creates `shop` when the server has none. `-T` passes the files to the shell on standard input:

   ```sh
   cat shop-setup.mql shop-data.mql \
     | docker compose exec -T mnemic mnemic-shell \
       -d shop \
       -f - > /dev/null
   ```

   The setup script runs once on a database. A second run fails with [`SCHEMA_LEVEL_MISMATCH`](troubleshooting.md#first-program-problems) and changes nothing.

3. Check it worked. Count the products:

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

## Back up a database

`BACKUP TO` writes a copy of the database to a file while reads and writes go on. Beside it, it writes a manifest, `<backup>.manifest.json`, which a restore checks the copy against.

1. Back up `shop`:

   ```sh
   docker compose exec mnemic mnemic-shell -d shop \
     --format expanded \
     -c "BACKUP TO '/backups/shop.mnemic'"
   ```

   It prints:

   ```text
   -[ RECORD 1 ]--------------------------------------
   Destination                  | /backups/shop.mnemic
   SnapshotCommitSequenceNumber | <n>
   IsPointInTimeRecoveryCapable | false
   ```

   `SnapshotCommitSequenceNumber` names the last commit the backup holds. `IsPointInTimeRecoveryCapable` says whether the backup can start a [point-in-time recovery](wal-archiving-pitr.md).

2. Check it worked. List the backup volume:

   ```sh
   docker compose exec mnemic ls /backups
   ```

   It prints:

   ```text
   shop.mnemic
   shop.mnemic.manifest.json
   ```

3. Copy the backup and its manifest out of the container, into a folder `backups`, and from there to storage on another machine:

   ```sh
   mkdir -p backups
   docker compose cp mnemic:/backups/shop.mnemic backups/
   docker compose cp mnemic:/backups/shop.mnemic.manifest.json backups/
   ```

### Details

- The backup holds one committed state of the database: every commit up to `SnapshotCommitSequenceNumber`, and none after it.
- `BACKUP` writes the file and its manifest to disk before it answers, so a crash right after it loses neither.
- Each file is its owner's alone, mode `0600`.
- A backup writes only into a directory that exists. It fails with [`BACKUP_DIRECTORY_NOT_FOUND`](troubleshooting.md#a-backup-fails-with-backup_directory_not_found) for a directory that is missing, and with [`BACKUP_DIRECTORY_UNWRITABLE`](troubleshooting.md#a-backup-fails-with-backup_directory_unwritable) for one the server's user cannot write. Either way it writes nothing.
- A destination that names the database's own file, its WAL or a directory fails with `INVALID_VALUE` ([BACKUP](MqlReference/maintenance.md#backup)).

## Encrypted backups

A server given an archive key, `MNEMIC_ARCHIVE_KEY_FILE`, seals every backup it writes, including the identity backup, and its WAL archive. A sealed file is encrypted and authenticated with AES-256-GCM under a key derived from the archive key with HKDF. It reveals nothing without the key, and a restore refuses it once anything in it changed. Its manifest stays readable. A backup of a database encrypted at rest is encrypted under the storage key as well ([data at rest](security.md#data-at-rest)).

If you followed [Encrypt the databases and seal the backups](installation.md#encrypt-the-databases-and-seal-the-backups), the server has the archive key already: go to step 4.

> [!WARNING]
> Without the archive key no sealed backup can be restored. Keep a copy of the key file off the Docker host.

1. Write the key file, readable by the container's user, UID `1654`:

   ```sh
   [ -e mnemic-archive-key.txt ] ||
     (umask 077 && echo "archive-1 $(head -c 32 /dev/urandom | base64)" > mnemic-archive-key.txt)
   sudo chown root:1654 mnemic-archive-key.txt
   sudo chmod 0440 mnemic-archive-key.txt
   ```

   The file holds one key a line: its id, a space and the base64 of 32 random bytes ([key files](configuration.md#key-files)). `umask 077` makes the new file yours alone until `chown` and `chmod` give it to the container's user, and `[ -e … ]` keeps a key file that exists, so running the step again never replaces a key.

2. Give the key to the server as a secret, in `compose.override.yaml` ([change the server's settings](operations.md#change-the-servers-settings)):

   ```yaml title="compose.override.yaml"
   services:
     mnemic:
       environment:
         - MNEMIC_ARCHIVE_KEY_FILE=/run/secrets/mnemic_archive_key
       secrets:
         - mnemic_archive_key

   secrets:
     mnemic_archive_key:
       file: ./mnemic-archive-key.txt
   ```

3. Start the server again with the key:

   ```sh
   docker compose up --wait
   ```

4. Check it worked. Back up `shop` and read the backup's first eight bytes:

   ```sh
   docker compose exec mnemic mnemic-shell -d shop \
     -c "BACKUP TO '/backups/shop.mnemic'" > /dev/null
   docker compose exec mnemic head -c 8 /backups/shop.mnemic
   ```

   It prints:

   ```text
   MNMBSEAL
   ```

   `MNMBSEAL` begins a sealed backup. A backup that is not sealed begins with the database file's own header.

From now on the server restores only sealed backups, so back up the server identity and every database again, as the next section does, and replace the copies you keep.

### Rotate the archive key

1. Write a new key as the first line of a new key file, and keep the current keys below it:

   ```sh
   (umask 077 && echo "archive-2 $(head -c 32 /dev/urandom | base64)" > mnemic-archive-key.txt.new)
   sudo cat mnemic-archive-key.txt >> mnemic-archive-key.txt.new
   sudo chown root:1654 mnemic-archive-key.txt.new
   sudo chmod 0440 mnemic-archive-key.txt.new
   sudo mv mnemic-archive-key.txt.new mnemic-archive-key.txt
   ```

2. Start the server again on the new file. A container keeps the secret it was created with, so recreate it:

   ```sh
   docker compose up --wait \
     --force-recreate mnemic
   ```

3. Check it worked. Take a new backup and read the key id its manifest names:

   ```sh
   docker compose exec mnemic mnemic-shell -d shop \
     -c "BACKUP TO '/backups/shop.mnemic'" > /dev/null
   docker compose exec mnemic grep -o '"keyId":"[^"]*"' /backups/shop.mnemic.manifest.json | uniq
   ```

   It prints:

   ```text
   "keyId":"archive-2"
   ```

The first key seals everything written from then on. A key below it opens only what it sealed, so remove its line only when no backup you keep was sealed under it. On a server with a WAL archive, the archive's segments need it too, until a retention plan releases them ([rotate archive keys](wal-archiving-pitr.md#rotate-archive-keys)).

### Restoring a sealed backup

A sealed backup restores only on a server whose key file lists the key that sealed it, as its first line or a later one. [Restore is rejected](troubleshooting.md#restore-is-rejected) quotes each refusal:

- A key file without that key refuses the restore with `WAL_ARCHIVE_KEY_MISSING`, naming the key.
- A server without `MNEMIC_ARCHIVE_KEY_FILE` refuses it with `WAL_ARCHIVE_PROTECTION_UNSUPPORTED`.
- A server with an archive key restores only sealed backups, and refuses one written without a key with `BACKUP_INVALID`.
- A sealed backup with a byte or a length other than the one it was sealed with fails with `WAL_ARCHIVE_AUTHENTICATION_FAILED`, and quarantines nothing.

## Back up the server identity

<a id="back-up-the-servers-identity"></a>

The server identity is the server's own database: its users, roles and grants, its TLS key and so its fingerprint, its catalog of databases and its audit state. `BACKUP SERVER TO` backs it up while every database keeps serving. Back it up beside the databases, so a server whose volumes are lost comes back with all of it.

1. Back up the identity, then every database the server holds:

   ```sh
   (
     set -e
     docker compose exec mnemic mnemic-shell \
       -c "BACKUP SERVER TO '/backups/server.mnemic'" > /dev/null
     databases=$(docker compose exec mnemic mnemic-shell \
       --format csv \
       -c "LIST DATABASE")
     echo "$databases" | tail -n +2 | tr -d '\r' |
       while IFS= read -r database; do
         docker compose exec mnemic mnemic-shell -d "$database" \
           -c "BACKUP TO '/backups/$database.mnemic'" < /dev/null > /dev/null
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

   `LIST DATABASE` prints one name a line after its header, which `tail -n +2` skips. A CSV line ends with a carriage return before its line feed, which `tr -d '\r'` removes. `< /dev/null` keeps `docker compose exec` from reading the names still to come. The parentheses run the block in a shell of its own, so a failure ends that shell and leaves your terminal open.

2. Check it worked. List the databases, and every backup with the time it was written, in UTC:

   ```sh
   docker compose exec mnemic sh -c \
     "mnemic-shell -c 'LIST DATABASE' && stat -c '%y %n' /backups/*.mnemic"
   ```

   It prints:

   ```text
    Name
   ------
    shop
   (1 row)
   <instant> /backups/server.mnemic
   <instant> /backups/shop.mnemic
   ```

   Every database has a file of its name, written a moment ago. An older time is an earlier backup's.

   The identity backup is its owner's alone, because it holds the TLS private key and the password hashes:

   ```sh
   docker compose exec mnemic stat -c '%A %n' /backups/server.mnemic
   ```

   It prints:

   ```text
   -rw------- /backups/server.mnemic
   ```

   Note the server's fingerprint, which a server restored from this backup presents again:

   ```sh
   docker compose logs mnemic | grep -o 'certificate fingerprint [0-9A-F]*' | tail -n 1
   ```

3. Copy every file of `/backups` into the folder `backups`, and from there off the host:

   ```sh
   docker compose cp mnemic:/backups/. backups/
   ```

A server without an archive key writes the identity backup unsealed, protected by its file's permissions alone. It logs a warning that begins `BACKUP SERVER wrote /backups/server.mnemic unsealed` for each one. Give it an [archive key](#encrypted-backups) to seal the TLS key and the password hashes.

The identity backup holds the catalog's entries, not the databases, so a restore needs both kinds of backup. Keep these off the volumes the server's data lives on, since a restore needs each of them:

- the backups;
- the archive key file (`MNEMIC_ARCHIVE_KEY_FILE`), when the server has one;
- the storage key file (`MNEMIC_STORAGE_KEY_FILE`) of databases encrypted at rest ([data at rest](security.md#data-at-rest));
- with audit on, the audit anchor and its key ([audit](security.md#audit)).

## Restore a database

<a id="restore-during-an-incident"></a>

Restore a database from its backup when its data is wrong or damaged and the backup's state is the one you want back. To restore it to a moment after the backup, use [point-in-time recovery](wal-archiving-pitr.md#restore-during-an-incident).

1. Stop the applications that write to the database. Keep the database's files, the server's log and the backup as they are until the restore is done ([incident sequence](operations.md#incident-sequence)).
2. Stage the backup. `RESTORE FROM … VERIFY` checks it against its manifest, stages it to replace the database at its next open, and changes nothing yet:

   ```sh
   docker compose exec mnemic mnemic-shell -d shop \
     -c "RESTORE FROM '/backups/shop.mnemic' VERIFY"
   ```

   It prints a line that begins `Backup verified` and says that the backup is staged.

3. Reopen the database. `REOPEN DATABASE` ends every session connected to it, then opens it again on the staged backup:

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

4. Check it worked. Verify every page of the restored database:

   ```sh
   docker compose exec mnemic mnemic-shell -d shop \
     --format csv \
     -c "VERIFY DATABASE" \
     | awk -F , '{ print $1 "," $2 "," $3 }'
   ```

   It prints:

   ```text
   Status,PagesChecked,CorruptionCount
   Healthy,<n>,0
   ```

The restore checks an unsealed backup's exact length and every page's SHA-256 against the manifest, and refuses one that differs with `BACKUP_INVALID` ([restore is rejected](troubleshooting.md#restore-is-rejected)). It authenticates a sealed backup under its key instead, and refuses one that differs with `WAL_ARCHIVE_AUTHENTICATION_FAILED` ([restoring a sealed backup](#restoring-a-sealed-backup)). Keep each backup and its manifest together, and never put an old `.wal` file beside a restored database.

## Restore a database whose file is gone

A database whose file was deleted stays in the server's catalog, and a connect to it fails with [`DATABASE_FILE_MISSING`](troubleshooting.md#a-connect-fails-with-database_file_missing) rather than open an empty database in its place.

1. Stage the backup under the database's catalog entry, so its grants stay, and open it. `RESTORE DATABASE` and `REOPEN DATABASE` run on a server-level connection, or on one bound to another database ([RESTORE DATABASE](MqlReference/maintenance.md#restore-database--verify)):

   ```sh
   docker compose exec mnemic mnemic-shell \
     -c "RESTORE DATABASE [shop] FROM '/backups/shop.mnemic' VERIFY" \
     -c "REOPEN DATABASE [shop]" > /dev/null
   ```

2. Check it worked. The database holds its rows again:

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

## Withdraw a staged restore

A restore staged by mistake, or one whose open keeps failing, is withdrawn before the database opens on it, and the database then opens as it was ([DISCARD RESTORE](MqlReference/maintenance.md#discard-restore)).

1. Withdraw it. `DISCARD RESTORE DATABASE` runs on any connection, whether the database is open or not:

   ```sh
   docker compose exec mnemic mnemic-shell -c "DISCARD RESTORE DATABASE [shop]"
   ```

   It prints:

   ```text
    RestoreDiscarded
   ------------------
    true
   (1 row)
   ```

2. Check it worked. The database's next open promotes nothing:

   ```sh
   docker compose exec mnemic mnemic-shell -c "REOPEN DATABASE [shop]"
   ```

   It prints:

   ```text
    TerminatedSessions | RestorePromoted
   --------------------+-----------------
                     0 | false
   (1 row)
   ```

If the open that failed had already removed the database's WAL, the withdrawal fails with `OBJECT_NOT_IN_PREREQUISITE_STATE`: that open had begun installing the restore, so open the database again to finish it, then stage again what the database should hold. A restore staged over it does not replace it, since the next open finishes the one it claimed first.

## Run a restore drill

A backup proves itself only when it restores. Restore the latest backup into a database of its own on the same server, read it, and drop it again. Do this regularly, such as after each change to the backups or the server.

The drill's database is a new database, so its restore gives it a database id of its own ([database identity](MqlReference/maintenance.md#database-identity)). On a server with a WAL archive it archives under that id, beside the database the backup was taken of.

1. Create a database for the drill, stage the backup for it, and open it:

   ```sh
   docker compose exec mnemic mnemic-shell \
     -c "CREATE DATABASE [shop_drill]" \
     -c "RESTORE DATABASE [shop_drill] FROM '/backups/shop.mnemic' VERIFY" \
     -c "REOPEN DATABASE [shop_drill]" > /dev/null
   ```

2. Check it worked. Count the rows of a collection:

   ```sh
   docker compose exec mnemic mnemic-shell -d shop_drill \
     -c "FROM [Shop].[Products] SELECT COUNT(*) AS [Products]"
   ```

   It prints:

   ```text
    Products
   ----------
           4
   (1 row)
   ```

   Then verify every page:

   ```sh
   docker compose exec mnemic mnemic-shell -d shop_drill \
     --format csv \
     -c "VERIFY DATABASE" \
     | awk -F , '{ print $1 "," $2 "," $3 }'
   ```

   It prints:

   ```text
   Status,PagesChecked,CorruptionCount
   Healthy,<n>,0
   ```

3. Drop the drill's database, which deletes its files:

   ```sh
   docker compose exec mnemic mnemic-shell -c "DROP DATABASE [shop_drill]"
   ```

   It prints:

   ```text
   Database 'shop_drill' dropped.
   ```

Run the drill on a database as large as your largest one to learn how long a restore takes. Size the data volume for one more copy of it, since a restore stages its copy beside the database. [Point-in-time recovery](wal-archiving-pitr.md#run-restore-drills) has drills of its own, and restores a moment of the history into a database of its own too ([restore into another database](wal-archiving-pitr.md#restore-a-moment-into-another-database)).

## Restore a server whose volumes are lost

To bring the server back on new volumes, you need its identity backup, a backup of each database, its archive key file when it had one, and its storage key file when its databases are encrypted at rest. With audit on, you also need its audit anchor and the anchor's key, in the places the server had them ([audit](security.md#audit)). Run these steps in a folder that holds the server's `compose.yaml`, its `compose.override.yaml` if it had one, the password file, the key files and the folder `backups`, which holds the files [back up the server identity](#back-up-the-server-identity) copied. Audit, if it is on, stays on throughout.

1. Copy every backup and its manifest into the new backup volume, before the server starts. Give the server the original archive key file and, for encrypted databases, the original storage key file ([data at rest](security.md#data-at-rest)):

   ```sh
   for path in backups/*.mnemic backups/*.manifest.json; do
     docker compose run --rm \
       -T \
       --entrypoint sh mnemic \
       -c "umask 077 && cat > '/backups/${path#backups/}'" \
       < "$path"
   done
   ```

   `cat` runs as the server's user inside the container, so the server can read the files it writes. `${path#backups/}` is the file's name without its folder.

2. Stage the identity on the new data volume. `--restore-server` checks the backup and stages it while no server runs, so the server's first start restores it:

   ```sh
   docker compose run --rm mnemic \
     --restore-server /backups/server.mnemic
   ```

   It prints a line that begins `Staged the server's identity from`.

3. Start the server. `--wait` returns once it is ready. It comes back with the backed-up users, grants, database catalog and fingerprint, and `sa` signs in with the password the server starts with:

   ```sh
   docker compose up --wait mnemic
   ```

   With audit on, a server that recorded decisions after the backup logs a `crit` line that begins `Recorded a restore of the server's identity in the external audit anchor`. The restore rolled the trail back to its backup, which the anchor accepts and records. A trail that recorded nothing after the backup is the backup's own, so the server logs no such line.

4. Restore each database the restored catalog lists, under its original catalog entry, so its grants stay, and open it:

   ```sh
   (
     set -e
     databases=$(docker compose exec mnemic mnemic-shell \
       --format csv \
       -c "LIST DATABASE")
     echo "$databases" | tail -n +2 | tr -d '\r' |
       while IFS= read -r database; do
         docker compose exec mnemic mnemic-shell \
           -c "RESTORE DATABASE [$database] FROM '/backups/$database.mnemic' VERIFY" \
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

   The restored catalog lists every database the identity backup held, each without its file until its restore. Each restored database, and the server's own, takes a database id of its own, since nothing on the new volumes proves which database held the old ones ([database identity](MqlReference/maintenance.md#database-identity)). On a server with a WAL archive, each archives under its new id from its first open, and the archive keeps the history of the old ids.

5. Check it worked. The server presents the fingerprint clients trusted before, and `shop` holds its rows again:

   ```sh
   docker compose logs mnemic | grep -o 'certificate fingerprint [0-9A-F]*' | tail -n 1
   docker compose exec mnemic mnemic-shell -d shop \
     -c "FROM [Shop].[Products] SELECT COUNT(*) AS [Products]"
   ```

   The first command prints `certificate fingerprint` and the fingerprint the server had before its volumes were lost. The second prints:

   ```text
    Products
   ----------
           4
   (1 row)
   ```

## If something goes wrong

These entries cover the refusals:

- [A backup fails with `BACKUP_DIRECTORY_NOT_FOUND`](troubleshooting.md#a-backup-fails-with-backup_directory_not_found).
- [A backup fails with `BACKUP_DIRECTORY_UNWRITABLE`](troubleshooting.md#a-backup-fails-with-backup_directory_unwritable).
- [Restore is rejected](troubleshooting.md#restore-is-rejected), which covers `WAL_ARCHIVE_KEY_MISSING`.
- A restore staged by mistake, or whose open keeps failing: [withdraw it](#withdraw-a-staged-restore).
- [The server exits with `AUTH_AUDIT_CATALOG_SEMANTICS` on a new data volume](troubleshooting.md#the-server-exits-with-auth_audit_catalog_semantics-on-a-new-data-volume).

## See also

- [BACKUP and RESTORE](MqlReference/maintenance.md#backup) — the statements, their results and every refusal.
- [Server identity](MqlReference/maintenance.md#server-identity) — `BACKUP SERVER`, `RESTORE SERVER` and `RESTORE DATABASE`.
- [Point-in-time recovery](wal-archiving-pitr.md) — restore a database to any moment since a backup.
- [Operations](operations.md#backups) — where backups fit in running a server.
- [Data at rest](security.md#data-at-rest) — the storage key and encrypted databases.
- [Back up and restore a cluster](Clustering/backups.md) — **Enterprise.** What to back up of several servers, and how to restore them.
