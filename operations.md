# Operations

Run one Mnemic server day to day: give it a volume of its own, create your applications' users, watch its health, and back it up.

## At a glance

<a id="deployment-baseline"></a>

| What | How the server behaves | Where |
|---|---|---|
| One server per data volume | A second server on the volume is refused at its start. | [Data directory](#data-directory) |
| One open per database file | A second open of a database file is refused. | [Data directory](#data-directory) |
| Settings | Your changes to the compose file go in `compose.override.yaml` beside it. | [Change the server's settings](#change-the-servers-settings) |
| Applications | Each signs in as a user of its own, granted one role on its database. | [Create an application user](#create-an-application-user) |
| Health | `/health/live`, `/health/ready`, `/metrics` and `/tls` on port `5151`, on loopback inside the container. | [Health and metrics](#health-and-metrics) |
| Stopping | `SIGTERM` withdraws readiness, lets plugins that prepare finish (up to `MNEMIC_STOP_PREPARATION_TIMEOUT`), ends sessions and checkpoints. The compose file's 30-second grace covers a server whose plugins do not prepare. | [Start and stop](#start-and-stop) |
| Integrity | A scrub rechecks 512 cold pages a minute, and `VERIFY DATABASE` checks every page and every index. | [Check integrity](#check-integrity) |
| Backups | `BACKUP TO` and `BACKUP SERVER TO`, while the server serves. | [Backups](#backups) |

These steps run on a server started from the compose file in [installation](installation.md#run-the-server), in the folder that holds its `compose.yaml`. `mnemic-shell` inside the container runs each statement as `sa` ([the shell](shell.md)), and Studio runs the same statements from its query editor ([Studio](studio.md#run-a-statement)).

## Start and stop

Start the server, and wait until it is ready:

```sh
docker compose up --wait mnemic
```

`--wait` returns once the image's health check finds the server ready. Route traffic to it only then.

Stop it with `SIGTERM`, which `docker compose stop` sends:

```sh
docker compose stop mnemic
```

The server reports not ready and lets plugins that asked for it prepare for the stop while it still serves, for up to `MNEMIC_STOP_PREPARATION_TIMEOUT`, `10s` by default ([stopping](configuration.md#stopping)). It then ends running statements and sessions with [`SESSION_TERMINATED`](MqlReference/errors.md#session_terminated), stops accepting connections, writes a checkpoint, flushes its files and exits.

Without plugins that prepare, the stop takes up to about 15 seconds plus the checkpoint. The 30 seconds the compose file gives it (`stop_grace_period`) cover that. With such plugins, give it at least `MNEMIC_STOP_PREPARATION_TIMEOUT` plus 15 seconds, plus the time the plugins take to stop, plus 10 seconds while the databases close. To start with, give it 60 seconds in `compose.override.yaml` ([change the server's settings](#change-the-servers-settings)):

```yaml title="compose.override.yaml"
services:
  mnemic:
    stop_grace_period: 60s
```

Give an orchestrator at least as long. A kill or a crash loses no committed write, since the next start recovers from the WAL, but it is an incident to look into, not a way to stop the server.

Start it again. `docker compose up` also recreates the container when `compose.yaml` changed:

```sh
docker compose up --wait
```

### How long a database takes to open

An open takes about as long for a large database as for a small one. The database keeps each collection's row count, its next generated key and the place where its next row goes. An open reads a page or two for each collection and each index, and one page for each 500 MB of the file. So it does not find a damaged data page: a statement or a backup that reads the page does, or [the check of the pages](#check-integrity). Two things can make it longer:

| Part | When | It takes longer with |
|---|---|---|
| Recovery | After a kill or a crash | The WAL written since the last checkpoint |
| Reading all data pages | At the first open after an upgrade from a release that did not keep the counts, after a restore, and at every open while the [write format ceiling](#the-write-format-ceiling) is held at level 1. An encrypted database reads them too when its recovery was itself cut off, and a collection whose count `VERIFY DATABASE` found wrong is read at the next open | The size of the database file, and the disk's throughput |

When a write of the WAL fails while the database opens, for example on a full disk, the database can open and answer reads but refuse every write, naming `WAL_FLUSH_FAILED`. It takes writes again once you have corrected the disk fault and reopened the database ([writes return `WAL_FLUSH_FAILED`](troubleshooting.md#writes-return-wal_flush_failed)). After a crash the open can also fail with the error of the disk, as it does for an encrypted database. Nothing is lost then: correct the disk fault and open the database again.

Recovery reads and writes each page that the WAL changed once. It took 4 to 9 seconds for a WAL of 80 to 180 MB with changes of 25,000 to 65,000 pages, on a laptop that was busy with other work.

A long open says every five seconds how far it is. Recovery comes first, and the log calls the WAL the recovery log. The first line estimates how long the recovery takes, and the last one says how long each part took:

```text generated
The database was not closed cleanly: recovery redoes the 381432 page changes of its recovery log (177 MB), in about 7 s. The database opens when this is done.
Recovery has checked 13888 of 65013 pages against the log (21%), about 11 s left of this step. It writes no page until all are checked.
Accelerated recovery complete in 12019 ms (log read in 1646 ms, pages checked in 4177 ms and redone in 3350 ms, data file made durable in 2845 ms): 383885 records, 320599 applied, 53920 PageLSN skips, 0 incarnation skips, 6913 left out.
```

When the server reads all pages, it does so after the recovery, in pieces of a megabyte, several at once. A file of 5 GB took 2.5 seconds on a local SSD that reads 2 GB a second. On a disk that reads 250 MB a second, 100 GB take about 7 minutes. Its lines in the log:

```text generated
Reading all 640101 pages of the file (5000 MB): the last data page and the row count of a collection are not kept for this file, so they are taken from its pages. The database opens when this is done.
262144 of 640101 pages read (40%), 410 MB/s.
Read all 640101 pages of the file in 12.2 s.
```

Give an orchestrator's start limit room for both. A start that is ended before the database is open begins again from nothing, and loses no committed write.

When a database with temporal collections is open, the server reads their rows once in the background. Queries and writes do not wait for it. Notifications of versions that begin or end do, and so do the referential actions and view updates of those instants ([subscriptions](MqlReference/subscriptions.md#rules)). While a collection is read, `DEFRAGMENT` makes room for the reading as it does for a long query.

## Change the server's settings

Keep each change to the compose file of [installation](installation.md#run-the-server) in `compose.override.yaml` beside `compose.yaml`, which Docker Compose reads with it. The other pages give each change as entries of that file. A file that takes the entries of two pages holds them in one list or section each, as this one holds the Prometheus settings of [health and metrics](#scrape-the-metrics-with-prometheus) and the archive key of [encrypted backups](backup-restore.md#encrypted-backups):

```yaml
services:
  mnemic:
    environment:
      - MNEMIC_DIAGNOSTICS_ADDRESS=0.0.0.0
      - MNEMIC_ARCHIVE_KEY_FILE=/run/secrets/mnemic_archive_key
    secrets:
      - mnemic_archive_key
  prometheus:
    image: prom/prometheus:v3.5.0
    volumes:
      - ./prometheus.yml:/etc/prometheus/prometheus.yml:ro

secrets:
  mnemic_archive_key:
    file: ./mnemic-archive-key.txt
```

- Create the file if you have none.
- Add each entry a page gives to the list or section of the same name in the file.
- Leave out an entry the file holds already, such as a secret another page added. Compose refuses a file that names a key twice, with a message such as `mapping key "mnemic_archive_key" already defined`.
- An entry for a variable that `compose.yaml` sets replaces its value, as `MNEMIC_AUDIT_MODE=off` replaces `MNEMIC_AUDIT_MODE=DenialsOnly`.
- `docker compose up --detach --wait` recreates the container on the new settings.

## Data directory

The server keeps everything it stores in its data directory, `/data` in the container, on the `mnemic-data` volume:

| Path | What it is |
|---|---|
| `_master.mnemic` | The server's own database: its users, roles, grants, TLS key, catalog of databases and audit state. |
| `<database>.mnemic` | A database's file. |
| `<database>.mnemic.wal` and `<database>.mnemic.wal.d` | The database's write-ahead log. |
| `<database>.mnemic.key-change` | Pages on their way into the database's file while its [storage key changes](security.md#rotate-the-storage-key). After an interruption the next start needs it. |
| `mnemic.lock` and `<database>.mnemic.lock` | The locks that keep a second server or a second open out. |
| `required-plugins.json` | The plugins the data directory requires, once a plugin has recorded that it guards the directory's data ([plugins a data directory requires](#plugins-a-data-directory-requires)). |
| `format-ceiling` | The data directory's [write format ceiling](#the-write-format-ceiling), and whether the operator holds it. |
| `logs` | The [server log](configuration.md#standalone-server-log). |
| `spill` | Temporary files of sorts, joins and index builds. |

Never edit, copy over or delete these files while the server runs, and never delete a lock file to make a server start: a server that crashed or was killed holds no lock, so the next one starts at once.

### One server per data directory

A server locks `mnemic.lock` in its data directory before it opens its log, its spill directory or any database, and holds the lock until it stops. A second server on the directory, such as a second container on the same volume, writes nothing there and exits with code `2`. To see it, start a second server on the volume while the first runs:

```sh
docker compose run --rm mnemic || echo "exit code $?"
```

It prints:

```text
exit code 2
```

The second server says why on standard error: `Invalid server configuration: the data directory '/data' is in use by another Mnemic server (one server per data directory).`

At its start the server also checks that the lock works, by opening `mnemic.lock` a second time and expecting that open to be refused. A file system without file locks fails the check, and so does a server started with `DOTNET_SYSTEM_IO_DISABLEFILELOCKING=1`. The server then exits with code `2` ([the data directory's file locks cannot be verified](troubleshooting.md#the-data-directorys-file-locks-cannot-be-verified)). A data directory the server cannot write, such as one on a read-only volume, fails at the same point with the file system's own error ([permission or read-only filesystem failure](troubleshooting.md#permission-or-read-only-filesystem-failure)).

> [!WARNING]
> Give every server a data volume of its own. The check runs on one machine, so it cannot tell whether a network share's locks reach the other machines that mount it. Two machines that mount one share whose locks stay on each machine, such as NFS mounted with `nolock`, can both open its databases and corrupt them. Keep the data directory on a local disk or a container volume.

On Kubernetes, one pod at a time may hold the volume ([run the server on Kubernetes](#run-the-server-on-kubernetes)).

To run on a file system whose locks cannot be verified anyway, set `MNEMIC_UNSAFE_ALLOW_UNVERIFIED_DATA_LOCK=true`. Nothing then stops a second server from opening the same files. The server logs this warning at every start: `MNEMIC_UNSAFE_ALLOW_UNVERIFIED_DATA_LOCK=true: a data directory or database file whose lock cannot be proved is opened without it, so a second server or program could open the same files and corrupt them`.

### One open per database file

Every database file is held the same way, by the lock file beside it, such as `shop.mnemic.lock`, which the database removes when it closes. A second open of a database file the server holds fails with [`DATABASE_FILE_IN_USE`](troubleshooting.md#an-open-fails-with-database_file_in_use). Its message begins `The database file '/data/shop.mnemic' is already open, in another process or in this one`.

### Remove a database

To remove a database, such as `shop_old`, run `DROP DATABASE` on a server-level connection, which deletes its files with it.

> [!CAUTION]
> `DROP DATABASE` deletes the database's files and its grants, and cannot be undone. It ends every session connected to the database.

```sh no-run
docker compose exec mnemic mnemic-shell -c "DROP DATABASE [shop_old]"
```

A database whose file was deleted by hand stays registered, and a connect to it fails with [`DATABASE_FILE_MISSING`](troubleshooting.md#a-connect-fails-with-database_file_missing) rather than create an empty database in its place.

### Plugins a data directory requires

A plugin that guards the data in a data directory can record that the directory requires it. The server keeps that record in `required-plugins.json`, which names each plugin by its id and the name it had when it was recorded. Only a plugin writes it, through the server, so a directory whose plugins record nothing holds no such file.

The server, `--capture-wal-tail` and `--restore-server` read the record once they hold the data directory's lock and before they open any database. When it names a plugin the server has not loaded, they open no database and exit with code `2`. The line on standard error begins `Invalid server configuration: The data directory /data requires plugin`, names the plugin by its id and name, and says how to release it. `--check-config` reads nothing in the data directory, so it does not check the record ([check a configuration](configuration.md#check-a-configuration)).

When the server left a plugin of its folder out as it loaded it, the line goes on to list what it left out, by file and error type. Put the plugin back in the [plugin folder](configuration.md#data-directory-plugins-and-log), or fix what kept it from loading, and start the server again.

A record that does not parse, such as one edited by hand, refuses the start the same way, and the line says the file `does not parse as a record of the plugins the directory requires`. Restore the file from a copy of the data directory. A record the server may not read, such as one owned by another user, refuses it too. The line then says the server `cannot read` the file and gives the file system's error. Let the server's user read the file, and start the server again.

To retire a plugin the data directory does not need any more, or to open the directory without it on purpose, release the requirement while no server runs. The release takes the data directory's lock, so it is refused while a server runs on the directory:

```sh no-run
docker compose stop mnemic
docker compose run --rm mnemic \
  --release-required-plugin 0b7e1c52-94d3-4a6f-8e21-5c9d3f7a1b60
```

It prints a line that begins `The data directory /data no longer requires plugin`, and exits with code `0`. An id the directory does not require exits with code `2`, and the line names the plugins the directory does require. Releasing the last plugin deletes `required-plugins.json`.

> [!WARNING]
> Never delete `required-plugins.json` to make a server start, unless no plugin needs to guard the directory. A server that opens the directory without the plugin serves its data unguarded.

The record belongs to the data directory, not to the server's identity. `BACKUP SERVER` does not carry it, so a server restored onto a new data volume requires no plugin until a plugin records it again.

### The write format ceiling

Each release reads and writes a range of format levels, and a release that adds a format a former release cannot read opens a new level. The data directory records in `format-ceiling` its write format ceiling, the highest level its server may write, and whether the operator holds it there.

The server, `--capture-wal-tail` and `--restore-server` settle the ceiling at every start, once they hold the data directory's lock and before they open any database:

- A data directory without a record starts at `MNEMIC_INITIAL_FORMAT_LEVEL`, held there by the operator, or at the build's newest level, held by nothing ([configuration](configuration.md#data-directory-plugins-and-log)).
- A ceiling held by nothing rises to the build's newest level.
- A ceiling the operator holds stays at its level across restarts and later releases.
- A plugin the server loaded can hold the ceiling at a level as the server starts, and while it runs. A start without the plugin does not count its hold.

The ceiling never drops: of several holds the lowest wins, and none lowers a recorded level. The start writes the record before it opens a database, and logs `WRITE_FORMAT_CEILING_SETTLED` with the level and what holds it.

[`[Mnemic].[FormatLevel]`](MqlReference/system-collections.md#mnemicformatlevel) shows the ceiling, what holds it and the levels the release reads and writes. While the server runs, `sa` holds the ceiling with [`ALTER SERVER HOLD FORMAT LEVEL`](MqlReference/maintenance.md#alter-server-hold-format-level), which `AT <level>` raises first, and ends the hold with [`ALTER SERVER RELEASE FORMAT LEVEL`](MqlReference/maintenance.md#alter-server-release-format-level). Each writes the record before the ceiling changes, and logs `WRITE_FORMAT_CEILING_RAISED`, `WRITE_FORMAT_CEILING_HELD` or `WRITE_FORMAT_CEILING_RELEASED`. Holding the ceiling keeps going back to an earlier release possible ([upgrade](upgrade.md#keep-going-back-possible)), unless a loaded plugin that needs a higher level raises it past the hold, which then holds the raised level. The server logs that raise as `WRITE_FORMAT_CEILING_RAISED`, naming the plugin.

Nothing above the ceiling is written. A database above it is refused at open, and a restore of one once its copy is read, before the restore is staged. A role that carries a server permission needs level `2`, and a start below that level that finds one serves it but logs `ROLES_ABOVE_WRITE_FORMAT_CEILING` as a warning, naming the role. A release of the ceiling's level refuses such a data directory ([roll back](upgrade.md#roll-back)). The copy is removed. What a plugin would write above it is refused too. Each refusal is [`FORMAT_LEVEL_NOT_RAISED`](MqlReference/errors.md#format_level_not_raised), which names the level, the ceiling and what holds it ([format levels](compatibility.md#format-levels)).

`BACKUP SERVER` carries the ceiling and whether the operator holds it. `RESTORE SERVER`, online or as `--restore-server`, of a backup taken while the operator held the ceiling holds the restoring server's ceiling at the level it is at, once the restore is staged. The ceiling never drops, and a restore raises nothing. A ceiling above the backup's level is logged as a warning. A backup taken at a level above the restoring server's ceiling is refused with `FORMAT_LEVEL_NOT_RAISED` before anything is staged, since its user and role records are in that level's form. To keep the backup's level, restore the backup onto a new data directory whose first start sets `MNEMIC_INITIAL_FORMAT_LEVEL` to that level.

A record at a level this build does not write refuses the start with exit code `2` and [`FORMAT_LEVEL_UNSUPPORTED`](MqlReference/errors.md#format_level_unsupported). The line names the level, the levels the build writes, and a release that writes the level. A damaged record refuses it with exit code `3` and [`FORMAT_LEVEL_RECORD_DAMAGED`](MqlReference/errors.md#format_level_record_damaged): restore the data directory from a backup. Never edit or delete `format-ceiling`.

## Create an application user

Give each application a user of its own on its database, never `sa`. Grant the user that runs the application's migrations `[Admin]`, which may change the schema, and the user the application runs as `[Writer]`, which may read and write rows but not change the schema ([users and roles](MqlReference/auth-admin.md#roles-and-per-database-authorization)).

1. Write a password for each user into a file of its own, which `umask 077` makes readable by you alone from the moment it exists:

   ```sh
   for user in shop_migrator shop_app; do
     (umask 077 && head -c 24 /dev/urandom | base64 | tr '+/' '-_' > "$user-password.txt")
   done
   ```

2. Create the database and the two users, and grant each its role on the database. The statements travel on standard input, so the passwords never stand on a command line:

   ```sh
   docker compose exec -T mnemic mnemic-shell \
     -f - <<EOF
   CREATE DATABASE [shop];
   CREATE USER [shop_migrator] WITH PASSWORD '$(cat shop_migrator-password.txt)';
   GRANT [Admin] TO [shop_migrator] ON DATABASE [shop];
   CREATE USER [shop_app] WITH PASSWORD '$(cat shop_app-password.txt)';
   GRANT [Writer] TO [shop_app] ON DATABASE [shop];
   EOF
   ```

   It prints:

   ```text
   Database 'shop' created.
   1 row affected
   1 row affected
   1 row affected
   1 row affected
   ```

3. Check it worked. List the application user's grants:

   ```sh
   docker compose exec mnemic mnemic-shell -c "LIST GRANTS [shop_app]"
   ```

   It prints:

   ```text
    Username | RoleName | DatabaseName | GrantedAt
   ----------+----------+--------------+----------------------------
    shop_app | Writer   | shop         | <instant>
   (1 row)
   ```

4. Give each application its URL, with its user's password and the server's fingerprint ([connecting](Clients/README.md)):

   ```text
   tcps://shop_app:<password>@<host>:5150/shop?fingerprint=<fingerprint>
   ```

   The fingerprint is on the server's log line that begins `TLS enabled — certificate fingerprint`. A password with characters other than letters, digits, `-`, `.`, `_` and `~` is percent-encoded in the URL, which the passwords above never need.

`LIST GRANTS ON DATABASE [shop]` lists everyone with access to the database. `ALTER USER [shop_app] WITH PASSWORD '…'` changes a password, and `ALTER USER [shop_app] DISABLE` stops new sign-ins ([users and roles](MqlReference/auth-admin.md)). A statement a user's role does not allow fails with [`INSUFFICIENT_PRIVILEGE`](troubleshooting.md#a-statement-fails-with-insufficient_privilege).

A password stored at a lower work factor than the server's current one is raised to it at the user's next sign-in, but only while the server's own database takes writes. A server whose own database does not take writes raises none, and logs as it starts how many users hold a password below the current work factor, so you can have them change it once the database takes writes again.

## Health and metrics

The diagnostics listener serves plain HTTP on port `5151`, or the port `MNEMIC_DIAGNOSTICS_PORT` names:

| Endpoint | Answers |
|---|---|
| `/health/live` | HTTP `200` while the server process runs. |
| `/health/ready` | HTTP `200` when the server accepts connections, is not stopping, its own database is not quarantined and no plugin health check that counts toward readiness is unhealthy, and HTTP `503` otherwise. A user database's quarantine affects that database alone: read it from that database's `[Mnemic].[Health]` ([health](MqlReference/health.md)). |
| `/health` | The server's health, as `{"status":"healthy","ready":true,"acceptsWrites":true,"checks":[…]}`: HTTP `200` while it is `healthy` or `degraded`, and HTTP `503` when it is `unhealthy`, which is exactly when it is not ready. Each check reads `{"name":"server","status":"healthy","contributesToReadiness":true,"reasons":[]}`, the server's own check first and then those its plugins registered. A check that has a say in where writes go also carries `acceptsWrites`. `reasons` holds codes such as `NOT_REPORTED`, and the server's log holds the messages. |
| `/health/{name}` | One check, as a check reads in `/health`: HTTP `200` while it is `healthy` or `degraded`, and HTTP `503` when it is `unhealthy`. `/health/server` is the server's own check. HTTP `404` for a name no check has. |
| `/health/writable` | `{"acceptsWrites":true}` with HTTP `200` when the server is ready, its own database's role is writable and every check that has a say in where writes go says yes. Otherwise `{"acceptsWrites":false}` with HTTP `503`. Route writes by it. |
| `/metrics` | Prometheus text metrics of the server and its plugins, without database, user, statement or path labels, and the meters a plugin exports, with the labels it declares. `mnemic_server_health` (`0` healthy, `1` degraded, `2` unhealthy), `mnemic_server_accepts_writes` and `mnemic_server_health_check{check="<name>"}` follow the health endpoints, and `mnemic_server_metric_series_dropped_total` counts the measurements of exported meters left out. HTTP `503` while four scrapes are already being served. |
| `/tls` | The client port's certificate, as `{"fingerprint":"<64 hex digits>","notAfter":"<UTC instant>","port":5150}`, which `mnemic-shell` connects by. Under `MNEMIC_TLS_CLIENT_CERTIFICATES=require` a `clientCertificate` member follows them, the path of the file that holds the client certificate the server issued at its start for clients on its own host ([mutual TLS](security.md#mutual-tls)). HTTP `404` when TLS is off. |

The image's health check runs `dotnet Mnemic.Server.dll --check-ready`, which asks `/health/ready` and exits with `0` when the server is ready, reading `MNEMIC_DIAGNOSTICS_ADDRESS` and `MNEMIC_DIAGNOSTICS_PORT` as the server does. Authenticated statements read more: `[Mnemic].[Health]`, `[Mnemic].[Capabilities]`, the active queries and sessions, the archive and the statement statistics ([system collections](MqlReference/system-collections.md)).

The listener binds `127.0.0.1` inside the container unless `MNEMIC_DIAGNOSTICS_ADDRESS` names another address. It has no TLS and no authentication, and serves no database content. It shows the process's state, its health checks' names and codes and the certificate's public fingerprint. Under `require` it also shows the path of the issued client certificate's file, which only the server's user can read. The health check reaches a listener on `0.0.0.0` or `::` through loopback, so it needs no change.

### Read the server's health

The server's own check, `server`, is `unhealthy` before the server accepts connections (`NOT_ACCEPTING`), from the moment it begins to stop (`STOPPING`), and while its own database is quarantined (`MASTER_QUARANTINED`). It is `degraded` while its own database is degraded (`MASTER_DEGRADED`). While a server plugin reopens the server's own database in process, the check is at best `degraded` with `MASTER_DEGRADED`, and `unhealthy` with `MASTER_QUARANTINED` once such a reopen failed, until the server stops. Such a reopen ends the sessions that sent a connect before it, and refuses connects.

A plugin can register more checks when the server starts. A check a plugin has not reported on yet is `unhealthy` with `NOT_REPORTED`, and one whose last report has lapsed is `unhealthy` with `REPORT_EXPIRED`. A check that does not count toward readiness (`"contributesToReadiness":false`) makes the server `degraded` at worst and never takes it out of readiness. When the server cannot read its own state, every health endpoint answers `503` with `SNAPSHOT_FAILED`.

The server writes a row to its log each time a check's status or codes change, with the check's name, the plugin that registered it, and each reason's message.

When a plugin exports a meter, the server writes a row to its log at the start with the meter's name, the labels it publishes and the most series one of its instruments publishes. Past that bound, a counter's further label sets add up in one series labelled `otel_metric_overflow="true"`.

A series a plugin exports stays on the endpoint with its last value while the server runs, even after the plugin stops measuring it. The server reads some values from a plugin at each scrape, such as one for each remote endpoint or certificate the plugin follows. A plugin can ask the server to forget, for a meter, such a series once the plugin stops reporting it. The meter's row at the start then ends with `forgetting the label sets its observable instruments stop reporting`. A forgotten series leaves the endpoint at the next scrape, so Prometheus marks it stale and an alert on it resolves, and it stops counting toward the bound.

When one of a meter's readings starts failing, the server writes a warning row with the meter's name. Until none of that meter's readings fails, the series a failing reading does not report keep their last values, and the server forgets none of the meter's series. It forgets those of other meters as before.

Past the bound, the `otel_metric_overflow="true"` series of such a counter adds up only the label sets the plugin reports now, so it can go down, which `rate()` reads as a counter reset.

### Scrape the metrics with Prometheus

1. Let the listener take connections from the compose network, and add a Prometheus service beside the server, in `compose.override.yaml` ([change the server's settings](#change-the-servers-settings)):

   ```yaml title="compose.override.yaml"
   services:
     mnemic:
       environment:
         - MNEMIC_DIAGNOSTICS_ADDRESS=0.0.0.0
     prometheus:
       image: prom/prometheus:v3.5.0
       volumes:
         - ./prometheus.yml:/etc/prometheus/prometheus.yml:ro
   ```

   Leave port `5151` out of the server's `ports`. Prometheus reaches it on the compose network as `mnemic:5151`, and nothing outside that network does.

2. Point Prometheus at the server:

   ```yaml title="prometheus.yml"
   scrape_configs:
     - job_name: mnemic
       scrape_interval: 15s
       static_configs:
         - targets: ["mnemic:5151"]
   ```

3. Start both:

   ```sh
   docker compose up --wait
   ```

4. Check it worked. Within one scrape interval, Prometheus reports the server's target as up:

   ```sh
   docker compose exec prometheus wget -qO- http://localhost:9090/api/v1/targets \
     | grep -o '"health":"[a-z]*"'
   ```

   It prints:

   ```text
   "health":"up"
   ```

### Read a histogram

A histogram, the server's own or one a plugin exports, such as a request's duration, is published with one series for each bucket, so Prometheus can compute its quantiles. For a histogram `example.request.duration` in seconds, the endpoint publishes lines such as these:

```text
# TYPE example_request_duration_seconds histogram
example_request_duration_seconds_bucket{le="0.001"} 0
example_request_duration_seconds_bucket{le="0.0025"} 3
...
example_request_duration_seconds_bucket{le="+Inf"} 42
example_request_duration_seconds_sum 0.913
example_request_duration_seconds_count 42
```

Each `_bucket` series counts the measurements up to and including its `le` bound, so the counts grow from bound to bound. The `le="+Inf"` bucket counts every measurement and equals `_count`. A bucket line of an exported histogram carries the labels the plugin declares, with `le` last. The server's own histograms cover the whole server, so their bucket lines carry `le` alone.

To alert on the 99th percentile over five minutes, query `histogram_quantile(0.99, sum by (le) (rate(example_request_duration_seconds_bucket[5m])))`. For the server's own TLS handshakes, `histogram_quantile(0.99, rate(mnemic_tls_handshake_us_bucket[5m]))` gives the 99th percentile in microseconds.

The plugin chooses a histogram's bounds as its bucket advice: 1 to 32 bounds, each a finite number, in ascending order. Without advice, or with advice that lists no bounds, the histogram's unit chooses them:

| Unit | Bounds |
|---|---|
| `s` | 22 bounds: 1, 2.5 and 5 times each power of ten from `0.001` to `1000`, then `10000` |
| `By` | 15 bounds from `64` to `17179869184` (16 GiB), each four times the one before |
| Any other, or none | 15 bounds: `0`, `5`, `10`, `25`, `50`, `75`, `100`, `250`, `500`, `750`, `1000`, `2500`, `5000`, `7500` and `10000` |

The server chooses the bounds of its own histograms by their unit. Those in seconds and in bytes take the bounds in the table, except `mnemic_btree_internal_pivot_bytes`, whose bounds stop at `1073741824` (1 GiB). Those in microseconds, whose names end in `_us`, take 31 bounds: 1, 2.5 and 5 times each power of ten from `1` to `1000000000`, then `10000000000` (10,000 seconds). `mnemic_slow_query_elapsed_us` counts whole microseconds, so its second bound is `2`. The server's histograms of counts, such as `mnemic_bulkload_rows`, take the bounds of any other unit.

A metric a plugin exports in seconds or bytes names its unit. The endpoint adds `_seconds` to the name of an instrument in `s` and `_bytes` to one in `By`, unless the name ends so already. A counter's `_total` stays last, so a counter `example.sent` in `By` is published as `example_sent_bytes_total`. Every other unit leaves the name as it is.

The server names its own metrics by the same rule, except eight that keep names without their unit in every 1.x release:

- In seconds: `mnemic_wal_archive_lag`, `mnemic_wal_archive_cut_duration`, `mnemic_wal_archive_request_duration`, `mnemic_pitr_replay_duration`, `mnemic_pitr_verify_duration` and `mnemic_pitr_rehearsal_duration`.
- In bytes: `mnemic_wal_archive_admission_headroom` and `mnemic_wal_bytes_per_pass`.

The server's metrics in microseconds end in `_us`.

The rest of the rules:

- A histogram publishes at most 2048 / (bounds + 3) label sets, rounded down, when that is fewer than the most series the plugin set: 58 with 32 bounds. Its further label sets add up in the `otel_metric_overflow="true"` series, which has buckets of its own.
- Another exported instrument named as a histogram's `_bucket`, `_sum` or `_count` series collides with it, and the endpoint publishes neither. The server writes a `warn` line for each.
- An exported instrument named as one of the server's own series, such as a server histogram's `_bucket`, `_sum` or `_count`, is left out, with one `warn` line. The server's series stays.
- The server leaves out a histogram whose advice lists bounds that break the rule above, with one `warn` line: `Exported instrument '<name>' of meter '<meter>' is not published: its bucket advice must be 1 to 32 finite, ascending bounds`.
- The server ignores a measurement that is not a finite number, with one `warn` line for each histogram: `Exported instrument '<name>' of meter '<meter>' recorded a non-finite value, which the endpoint ignores`.

### Metrics to alert on

Every metric covers the whole server. A counter counts since the server started, so alert on its rate.

| Metric | Alert when |
|---|---|
| `mnemic_server_ready` | It is `0`: the server is stopping, takes no connections, or its own database is quarantined. |
| `mnemic_server_active_connections` and `mnemic_server_max_connections` | Sessions near the limit `MNEMIC_MAX_CONNECTIONS` sets. The first can pass the second by three, the places kept for `sa`. |
| `mnemic_server_active_watches` and `mnemic_server_max_watches` | [Watches](Protocol/connection.md#watches) near the limit `MNEMIC_MAX_WATCHES` sets. |
| `mnemic_server_refused_connections_total` | It rises: the server refused clients at a limit. The label `limit` says which: `connections`, `watches`, or `signing_in` when too many connections were signing in at once. |
| `mnemic_server_connections_signing_in` | It stays high: connections arrive and do not sign in, or wait for their password checks. |
| `mnemic_health_transitions_total` | It rises: a database's health changed. Read `[Mnemic].[Health]` to see which. |
| `mnemic_page_checksum_failures_total` and `mnemic_scrub_corruptions_found_total` | They rise above `0`: a page failed its checksum ([`VERIFY DATABASE` reports corruption](troubleshooting.md#verify-database-reports-corruption)). |
| `mnemic_admission_pressure_events_total` | It rises steadily: queries are near the memory budget, spill or are refused ([query spills or is rejected](troubleshooting.md#query-spills-or-is-rejected)). |
| `mnemic_statement_cancellations_total`, `mnemic_lock_timeouts_total` and `mnemic_deadlocks_total` | They rise faster than your workload's baseline. |
| `mnemic_expiry_rows_behind` | It stays above `0`: rows under an [expiry index](MqlReference/indexes.md#expiry-indexes) have expired, and the server could not delete them because transactions held them, or a foreign key or trigger refused. The log names the collection. |
| `mnemic_backup_duration_us_count` | It stops rising on your backup schedule. |
| `mnemic_wal_archive_lag`, `mnemic_wal_archive_failures_total` and `mnemic_wal_archive_admission_headroom` | With an archive: the lag nears the data loss you accept, a request fails, or the headroom nears `0` ([monitor the archive](wal-archiving-pitr.md#monitor-the-archive)). |

`mnemic_tls_cert_expiry_seconds` counts the seconds until the server's certificate expires, one series per certificate, labelled `certificate_fingerprint`, and below `0` once it has. `/tls`'s `notAfter` gives the same instant. A server that made its own certificate renews it over the same key, so its fingerprint stays ([certificate fingerprints](security.md#certificate-fingerprints)). Alert when `mnemic_tls_cert_expiry_seconds` falls below 30 days for a certificate you supplied.

Alert on every line of the [server log](configuration.md#standalone-server-log) at `warn` and above. Page someone on these:

- A `crit` line. The server writes one when a database is quarantined and refuses statements, and as its last line when it ends on a failure and exits with code `3` ([server exits with failure code 3](troubleshooting.md#server-exits-with-failure-code-3)). With audit on, it also writes one when a restore of its identity rolls the audit trail back ([restore a server whose volumes are lost](backup-restore.md#restore-a-server-whose-volumes-are-lost)), and when a start with `MNEMIC_AUDIT_ANCHOR_REPROVISION` makes a new audit anchor ([audit](security.md#audit)). The first start after a server plugin installed a snapshot of another server's master database writes one too, when it records that the install emptied this server's trail.
- A `fail` line that says `engine quarantined`, which names the code of the corruption that quarantined the database.
- A `warn` line that begins `Periodic WAL archive publication failed`, when the archive cannot keep up.

With `MNEMIC_LOG_FORMAT=json`, alert on rows whose `severity` is `13` or more ([JSON rows](configuration.md#json-rows)). Their `level` holds the same `warn`, `fail` and `crit`, and their `message` the text these lines carry, so the pages above work unchanged.

### Run the server on Kubernetes

<a id="probe-readiness-in-kubernetes"></a>

Run the server as a StatefulSet with one replica, or as a Deployment with the `Recreate` strategy, since one server holds a data volume at a time ([one server per data directory](#one-server-per-data-directory)). A Deployment's default `RollingUpdate` starts the new pod before it stops the old one, which still holds the data directory, so the new pod exits with code `2` again and again and the rollout never finishes.

Probe readiness with the image's readiness command, which runs inside the container, so the listener can stay on loopback:

```yaml
readinessProbe:
  exec:
    command: ["dotnet", "/app/Mnemic.Server.dll", "--check-ready"]
  periodSeconds: 10
  timeoutSeconds: 3
  failureThreshold: 3
```

A readiness probe takes the server out of a Service while it is not ready, without restarting it. A liveness probe restarts the container, which destroys the first failure's evidence. Probe liveness, if at all, with `/health/live`, which answers while the server process runs. The kubelet reaches it only where `MNEMIC_DIAGNOSTICS_ADDRESS` names an address it can reach, such as `0.0.0.0`.

## Check integrity

<a id="integrity-checks"></a>

`VERIFY DATABASE` checks every allocated page of a database, and compares every index with its rows, while it serves. Run it after an unusual storage or recovery event, and on a schedule:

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

The check does not stop at the first corrupt page, and Ctrl-C cancels it. It also publishes each corruption it finds through `[Mnemic].[Health]` ([VERIFY DATABASE](MqlReference/maintenance.md#verify-database)). Beside it, the server scrubs 512 cold pages a minute. The scrub finds damage early, and it does not replace verified backups and restore drills.

## Backups

<a id="point-in-time-recovery"></a>

Back up the server identity and every database on a schedule, copy the backups off the host, and rehearse a restore after each change to them. [Back up and restore](backup-restore.md) has the steps:

- [Back up a database](backup-restore.md#back-up-a-database) while it serves.
- [Back up the server identity](backup-restore.md#back-up-the-server-identity), its users, grants and TLS key, beside every database.
- [Seal the backups](backup-restore.md#encrypted-backups) under an archive key.
- [Restore a server whose volumes are lost](backup-restore.md#restore-a-server-whose-volumes-are-lost).

To restore a database to any moment since a backup, add [point-in-time recovery](wal-archiving-pitr.md). Rehearse a restore with a [restore drill](backup-restore.md#run-a-restore-drill) on every server, and on a server with a WAL archive [rehearse the point-in-time restore](wal-archiving-pitr.md#run-restore-drills) too.

## Space maintenance

`DEFRAGMENT` compacts a database's dead space while queries and writes go on, and `SHRINK` then returns the free pages at the file's end to the file system. `DEFRAGMENT INCREMENTAL … BUDGET n` does the work in bounded steps. After an unclean stop has left pages allocated that nothing owns, `RECLAIM ORPHAN PAGES` asks for a repair that runs at the database's next open, such as the one `REOPEN DATABASE` runs ([maintenance](MqlReference/maintenance.md)).

## Incident sequence

1. Stop routing new work to the server when readiness is withdrawn.
2. Keep the server log, the database's files, the WAL archive and the output of `/health/ready`, `/metrics` and `[Mnemic].[Health]` before you change any file.
3. Never edit, truncate, copy over or delete a database's file, its WAL, its WAL archive or its backups.
4. Reopen the database, so recovery can finish: `REOPEN DATABASE [name]` reopens one user database while the others keep serving. The server's own database reopens only when the server restarts.
5. Run `VERIFY DATABASE` once the database opens.
6. When its integrity is still in doubt, [restore a backup](backup-restore.md#restore-a-database) or [restore to a moment](wal-archiving-pitr.md#restore-during-an-incident), and keep the original files for diagnosis.
7. When you ask for support, give the exact Mnemic version, the operating system, the file system, the storage fault, and the last backup and restore drill that succeeded ([requesting support](troubleshooting.md#requesting-support)).

## See also

- [Configuration](configuration.md) — every variable and argument the server reads.
- [Back up and restore](backup-restore.md) — backups, the server identity and restore drills.
- [Point-in-time recovery](wal-archiving-pitr.md) — the WAL archive and restores to a moment.
- [Upgrade](upgrade.md) — move the server to a new release, and back.
- [Troubleshooting](troubleshooting.md) — what each error message means and how to fix it.
- [Security](security.md) — TLS, certificate fingerprints, data at rest and audit.
- [Run a cluster from day to day](Clustering/operations.md) — **Enterprise.** Readiness, load balancers and restarts one server at a time.
