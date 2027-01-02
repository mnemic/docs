# Back up and restore a cluster

Available in: **Mnemic Enterprise**, license capability `cluster`.

Back up the databases of a cluster, and restore one of them or the whole cluster when something went wrong.

A cluster keeps your data when a server fails. It does not protect you from a mistake: a `DROP DATABASE`, a wrong `UPDATE` or a faulty release of your application reaches every server within milliseconds. Nor does it protect you from losing all the machines at once. So a cluster needs backups as much as a single server does.

## Before you start

- The commands use the machines, folders and names of [Set up a cluster](setup.md). In [a container](containers.md) the paths are those of the container.
- `BACKUP TO` needs the `DDL` permission on its database. `BACKUP SERVER`, every `RESTORE` and `REOPEN DATABASE` need `ServerAdmin`, which only `sa` holds.
- A session is served by the leader, whichever server it connects to. So a backup is written on the leader's machine, and a restore reads its file there.

Run the commands as root. This gives [the shell](../shell.md) the password of `sa`, for as long as the terminal is open:

```sh
export MNEMIC_ROOT_PASSWORD_FILE=/etc/mnemic/root-password
```

Whoever runs the shell, the server itself writes and reads the backup files, as the user `mnemic`. So that user must be able to enter their folder.

## What to back up

| What | How | How often |
|---|---|---|
| Every database | `BACKUP TO` | As often as you can afford to lose what was written since: at least daily, or hourly where a day's work is too much. Also before every upgrade and every migration of your own. |
| The users, roles and grants, and the list of databases | `BACKUP SERVER TO` | Every time you back up the databases. |
| The storage key and the archive key, if you use them, and the key of your certificate authority, `cluster-ca.key` | A copy, kept apart from the backups | Once, and after each change. |
| `/etc/mnemic`: the settings, the license and the password file | A copy, kept apart from the backups | After each change. |

The backups of one server are enough, since every server holds the same data. Keep them for longer than it takes you to notice a mistake: many days, not one.

Do not copy the folder `cluster.data-dir` as a backup. It holds one server's votes and log, which no other server can use, and which that server must never go back to ([a server's two directories](directories.md#put-a-directory-back)).

### Keep the keys

- **The storage key.** With `MNEMIC_STORAGE_KEY_FILE` the databases are encrypted, and so are their backups. Without that key nobody can read them again.
- **The archive key.** Give the servers one with `MNEMIC_ARCHIVE_KEY_FILE`, the same file on every machine. It seals every backup, including the server's own, which holds the password hashes and a TLS key. Without an archive key that backup is written unsealed.
- **Keep both apart from the backups.** Whoever has a backup and its key has your data. A backup whose key is lost is lost too.

## Take a backup

Run the same script on every machine at the same time. The server that leads takes the backups, and the others do nothing.

1. Save this as `/usr/local/bin/mnemic-backup` on each machine:

   ```sh
   #!/bin/sh
   set -eu
   export PATH="/usr/local/bin:$PATH"
   export MNEMIC_ROOT_PASSWORD_FILE=/etc/mnemic/root-password
   curl -sf http://127.0.0.1:5151/health/writable > /dev/null || exit 0
   to=/var/backups/mnemic/$(date -u +%Y%m%dT%H%M%SZ)
   mkdir -m 0700 "$to.part"
   mnemic-shell -c "BACKUP SERVER TO '$to.part/server.mnemic'"
   mnemic-shell \
     --format csv \
     -c "LIST DATABASE" > "$to.part/databases.csv"
   tail -n +2 "$to.part/databases.csv" | tr -d '\r' |
     while IFS= read -r database; do
       mnemic-shell \
         -d "$database" \
         -c "BACKUP TO '$to.part/$database.mnemic'" < /dev/null
     done
   mv "$to.part" "$to"
   ```

   It writes to a folder that ends in `.part`, and takes that ending off once every backup is done. So a folder without it is whole. A run that fails leaves its `.part` folder behind. Delete it when you have seen why.

2. Make it executable, and make the folder it writes to, on each machine:

   ```sh
   chmod 0755 /usr/local/bin/mnemic-backup
   install -d \
     -o mnemic \
     -g mnemic \
     -m 0700 \
     /var/backups/mnemic
   ```

3. Try it on every machine. It must run as `mnemic`, since the server writes into the folder that the script makes:

   ```sh
   runuser -u mnemic -- /usr/local/bin/mnemic-backup
   ```

   Then have cron or a systemd timer run it. This line in `/etc/cron.d/mnemic-backup` runs it every hour:

   ```text
   0 * * * * mnemic /usr/local/bin/mnemic-backup
   ```

4. Copy the new folder to other storage at once, where none of the cluster's machines can delete it. Leave out a folder that ends in `.part`: its run goes on, or it failed. Each backup is two files, such as `shop.mnemic` and `shop.mnemic.manifest.json`. Keep them together. Then delete the folder on the server, or the backups fill its disk.

5. Alert when no new folder has arrived on that storage. Do not count on cron to tell you: on a machine without mail it discards what the script prints, and logs no failure. The script ends with an error at the first backup that fails, as when the leader changes while it runs. The next run takes them all again.

> [!WARNING]
> Do not drop a database while the script runs. It signs in as `sa`, and `sa` [creates a database it connects to](../MqlReference/connecting.md#the-sessions-database). The dropped database would come back, empty, on every server.

The script takes names with spaces. A name with a comma, an apostrophe or a `]` stops it with an error, and the databases after it in the list get no backup.

Each backup holds one committed moment of its database, and is on disk when the statement answers. The cluster goes on serving meanwhile.

**Try a restore regularly**, since a backup counts only once you have restored it. Restore the newest onto a server outside the cluster, on another machine, and look at your data ([back up and restore](../backup-restore.md)).

### Take the backup on a follower

To spare the leader, open a session that stays on a follower, with `-d shop` for the database, and run `BACKUP TO` in it ([connect to one server](recovery.md#connect-to-one-server)). The file holds what that server had applied, which is at most a moment behind the leader. This also works on a server that has lost the other two.

## Restore one database

Restore the database on the running cluster, which installs the backup on every server. Use this to take back a drop or a wrong change.

> [!CAUTION]
> Everything written to the database since the backup is gone afterwards, on every server. Back up its present state first if any of it matters.

1. Find out which server leads. It is the row with `IsLeader` true:

   ```sh
   mnemic-shell -c "SHOW CLUSTER MEMBERS"
   ```

2. Copy both files of the backup to that machine, readable by the user `mnemic`.

3. If the database was dropped, create it again, empty:

   ```sh
   mnemic-shell -c "CREATE DATABASE [shop]"
   ```

   The drop revoked every grant on the database, and the restore does not bring them back. Give them again, such as `GRANT [Writer] TO [app] ON DATABASE [shop]`.

4. Restore it:

   ```sh
   from=/var/backups/mnemic/20260601T020000Z
   mnemic-shell -c "RESTORE DATABASE [shop] FROM '$from/shop.mnemic' VERIFY"
   ```

   It answers `Database 'shop' was restored from the backup`, with the size of the backup and the position of the log at which every server installs it.

5. Check it. `Restore` says `installed` for the database, and your data is as it was at the backup:

   ```sh
   mnemic-shell \
     --format expanded \
     -c "SHOW CLUSTER DATABASES"
   ```

The other databases are untouched and go on serving. While the restore runs, reads of the restored database see what it held before, and its commits are refused with `REPLICATION_UNAVAILABLE`, which clients send again.

If the statement ends without an answer, by a timeout or a lost connection, the restore goes on. Do not run it again before `SHOW CLUSTER DATABASES` shows how it ended.

### When a restore is refused

Nothing changes on any server when a restore is refused.

| Code | What it means | What to do |
|---|---|---|
| [`BACKUP_NOT_FOUND`](../MqlReference/errors.md#backup_not_found), [`BACKUP_INVALID`](../MqlReference/errors.md#backup_invalid) | The leader cannot find or read the file. | Copy both files of the backup to the leader's machine again. |
| [`LEADERSHIP_CHANGED`](errors.md#leadership_changed) | This session stays on a server that does not lead. | Run it on the leader, which the message names. |
| [`CLUSTER_RESTORE_IN_PROGRESS`](errors.md#cluster_restore_in_progress) | A restore is still under way. It also refuses a drop or a reopen of that database. | Wait until `SHOW CLUSTER DATABASES` shows that it ended. |
| [`CLUSTER_RESTORE_REFUSED`](errors.md#cluster_restore_refused) | Too many servers could not install the backup. The message names the code that says why, such as a key that differs from the leader's, or a full disk. | Clear the cause and restore again. |
| [`CLUSTER_RESTORE_NO_SPACE`](errors.md#cluster_restore_no_space) | The leader has too little room in `cluster.data-dir`. | Free the room that [the next section](#details-of-a-restore) gives. |
| [`CLUSTER_RESTORE_SPACE_UNKNOWN`](errors.md#cluster_restore_space_unknown) | The leader started a moment ago and has not measured its disk. | Run it again after a moment. |
| [`CLUSTER_RESTORE_ORIGIN_AHEAD`](errors.md#cluster_restore_origin_ahead) | The backup is of another cluster, and stands ahead of this cluster's log. | Restore it on a server outside the cluster, and [form a new cluster from it](#restore-the-whole-cluster). |
| [`CLUSTER_RESTORE_IN_DOUBT`](errors.md#cluster_restore_in_doubt) | The statement ended before the restore did. The message gives the restore's id. | Look for that `RestoreId` in `SHOW CLUSTER DATABASES`, and wait until it ended. |

### Details of a restore

1. The leader stops taking commits to the database, and waits for those under way.
2. It verifies the backup and prepares the image to install.
3. The image goes to every server through the cluster's log. Each server that holds data logs `REPLICATION_RESTORE_STARTED` ([1975](replication-events.md#event-1975)), checks the image and rehearses the install.
4. Once a majority of the voters that hold data could install it, all of them install it at the same position of the log, and log `REPLICATION_RESTORE_INSTALLED` ([1976](replication-events.md#event-1976)). If too many could not, none does, and each logs `REPLICATION_RESTORE_ENDED_UNINSTALLED` ([1977](replication-events.md#event-1977)).

`Restore` in `SHOW CLUSTER DATABASES` is `pending`, `installing`, `installed`, `refused` or `abandoned`. A server shows only the restores since its own start. For one that did not install, `RestoreCode` says why:

| `RestoreCode` | What happened |
|---|---|
| `RESTORE_INTERRUPTED` | The leader was lost before the whole image was sent. Restore again. |
| `RESTORE_STALLED` | For 30 minutes, the servers that were ready or still making progress were no majority. Clear what holds the others, and restore again. |
| `RESTORE_CANCELLED` | You cancelled the statement, or an operator did with `CANCEL QUERY`. |
| `RESTORE_DATABASE_DROPPED` | The database was dropped meanwhile. |
| `RESTORE_NO_SPACE` | A server has less room free in `cluster.data-dir` than the image takes. |

- **Room.** The log carries the image on every server that votes, including a witness, until the next snapshot. No snapshot is taken while a restore runs. The leader needs room in `cluster.data-dir` for its own copy of the image and twice the image besides. Every other server that holds data needs room there for one copy, and room for another on the volume of the database's file.
- **One at a time.** The cluster runs one restore at a time.
- **Which backups.** A backup of this cluster's database restores, and so does one that a server outside a cluster took.
- **A server that could not install** what the majority did stops with `RESTORE_INSTALL_FAILED`. [Restart it, and reinstall it if it halts again](recovery.md#halt-codes).

## Restore the whole cluster

When every machine is lost, one server restores the backups alone and forms the cluster again. The others join it empty. Follow the steps in this order.

1. **Set the machines up** with steps 1 to 4 of [Set up a cluster](setup.md), with the settings, the password file, the license and the keys you kept. Both `/var/lib/mnemic/server` and `/var/lib/mnemic/cluster` must be empty or missing on every machine. Start no server yet.

2. **Copy the newest folder whose name does not end in `.part`** to `mnemic-1`, as `/var/backups/mnemic/restore`, readable by the user `mnemic`. It holds two files for the server and two for each database in its `databases.csv`.

3. **Restore the server's own database** on `mnemic-1`. This checks the backup and stages it for the next start:

   ```sh
   runuser -u mnemic -- \
     env $(cat /etc/mnemic/server.env) \
     dotnet /opt/mnemic/Mnemic.Server.dll \
     --data-dir /var/lib/mnemic/server \
     --restore-server /var/backups/mnemic/restore/server.mnemic
   ```

   It can run only once in the same directories. If you named the wrong backup, begin again at step 1.

4. **Start `mnemic-1` once without the cluster.** The backup is of a server of the lost cluster, so this start has it leave that cluster for good. If it refuses because nothing says whether the install of a snapshot was cut off, the directories were not empty: begin again at step 1.

   With a storage key the server logs an error with `DATABASE_FILE_MISSING` for each database. That is right, since step 5 brings them back. It also logs event 1534. Leave `cluster.data-dir` in the settings, since step 7 forms the new cluster there.

   The two variables hold for this command alone, so do not write them to a file. The server runs in this terminal until step 7:

   ```sh
   runuser -u mnemic -- \
     env $(cat /etc/mnemic/server.env) \
     MNEMIC_ENTERPRISE__CLUSTER__ENABLED=false \
     MNEMIC_ENTERPRISE__CLUSTER__LEAVE=true \
     dotnet /opt/mnemic/Mnemic.Server.dll \
     --data-dir /var/lib/mnemic/server
   ```

5. **Restore every database it lists**, from a second terminal on `mnemic-1`:

   ```sh
   export MNEMIC_ROOT_PASSWORD_FILE=/etc/mnemic/root-password
   from=/var/backups/mnemic/restore
   (
     set -e
     databases=$(mnemic-shell \
       --format csv \
       -c "LIST DATABASE")
     echo "$databases" | tail -n +2 | tr -d '\r' |
       while IFS= read -r database; do
         mnemic-shell \
           -c "RESTORE DATABASE [$database] FROM '$from/$database.mnemic' VERIFY" \
           -c "REOPEN DATABASE [$database]" < /dev/null
       done
     echo "Restored every database"
   )
   ```

   It stops at the first error. Without `Restored every database` at the end, something is missing. Mend what the error names, and run the block again. It restores every database again.

6. **Look at your data** on `mnemic-1`. Go on only when it is what you expect, since the other servers take it from here.

7. **Form the cluster.** Stop the server on `mnemic-1` with Ctrl+C. Check that its settings hold `bootstrap: true`, and that no other machine's do. Then start all three servers as in [Set up a cluster](setup.md). `mnemic-1` forms the cluster with the databases it restored, and the others take them from it.

8. **Check it.** `SHOW CLUSTER MEMBERS` lists every server as `voter` once it has caught up.

9. **Take `bootstrap: true` out** of the settings of `mnemic-1` again. The new cluster knows nothing of the old one's own settings: set them again with [`ALTER CLUSTER SET`](settings.md), and make each [asynchronous collection](replication.md#asynchronous-collections) asynchronous again.

10. **Give your applications the new certificate fingerprints.** Each server makes a new TLS certificate for its clients, except `mnemic-1`, which has the one in its backup.

## Reopen a database

`REOPEN DATABASE` ends the sessions of a database on one server and opens it again there. No write is lost. It runs on the leader, unless you [connect to one server](recovery.md#connect-to-one-server) and stay there:

```sql
REOPEN DATABASE [shop]
```

The server keeps what the cluster commits meanwhile, and applies it once the database is open. Its log may show `REPLICATION_APPLY_RETRYING` ([1907](replication-events.md#event-1907)) with `ENGINE_CLOSING` for that moment. While a restore of the database is under way, a reopen is refused with [`CLUSTER_RESTORE_IN_PROGRESS`](errors.md#cluster_restore_in_progress).

## Restores that a cluster refuses

Restoring one server alone would set it apart from the others for good. So every server of a cluster refuses these with [`CLUSTER_OPERATION_NOT_REPLICATED`](errors.md#cluster_operation_not_replicated), and changes nothing:

- `RESTORE FROM` in a database, including a restore to an instant
- `RESTORE SERVER`
- `RESTORE DATABASE [_master]`
- `DISCARD RESTORE DATABASE`

So a cluster goes back to a backup, not to an instant between two. Back up as often as the work you can afford to lose. Verifying a backup, and rehearsing a [restore to an instant](../wal-archiving-pitr.md), work on a cluster too.

> [!WARNING]
> Never copy a database's files into a server of a cluster, neither from a backup nor from another server. The server finds them at its next start and stops applying changes ([writes from outside the cluster](directories.md#writes-from-outside-the-cluster)).

A restore that was staged on a server before it joined a cluster refuses that server's start, with exit status 2 and a message that names the database. [Remove the server and add it back](members.md) with empty directories.

What each of these statements answers on each kind of server is in [Cluster statements](statements.md).

## See also

- [Back up and restore](../backup-restore.md) — the same statements on a single server, step by step.
- [Repair a server that stopped](recovery.md) — reinstall one server from the others, which needs no backup.
- [A server's two directories](directories.md) — what to do when one server lost a disk.
- [Recover a cluster that lost its majority](break-glass.md) — go on from one server that is left.
- [Cluster statements](statements.md) — every statement, and where it runs.
