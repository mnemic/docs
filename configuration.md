# Configuration

Configure the standalone server through its environment variables and arguments.

An application in another language connects to a server, and its client's own settings are in the client's guide ([clients](Clients/README.md)).

## At a glance

These are the settings most deployments change. The [environment tables](#standalone-server-environment) list every one.

| Setting | Default | Set it to |
|---|---|---|
| `MNEMIC_ROOT_PASSWORD_FILE` | None: one root-password source is required | Give `sa` its password from a [secret file](security.md#secrets-in-files). |
| `MNEMIC_TLS` | `auto`: a self-signed certificate the server renews | `file`, to serve a [certificate of your own](installation.md#use-a-certificate-of-your-own). |
| `MNEMIC_TLS_CLIENT_CA_FILE` | None | Require a client certificate from clients on other hosts ([mutual TLS](security.md#mutual-tls)). |
| `MNEMIC_MAX_CONNECTIONS` | `1000` | Admit more or fewer concurrent sessions. |
| `MNEMIC_STATEMENT_TIMEOUT` | None | Cancel every statement that runs longer than a [duration](#durations). |
| `MNEMIC_AUDIT_MODE` | `off` | Keep a trail of authorization decisions ([audit](security.md#audit)). |
| `MNEMIC_WAL_ARCHIVE_URI` | None | Archive the WAL for [point-in-time recovery](wal-archiving-pitr.md#configure-the-archive). |
| `MNEMIC_STORAGE_KEY_FILE` | None | Encrypt the databases at rest, from a data directory's first start ([data at rest](security.md#data-at-rest)). |
| `MNEMIC_ARCHIVE_KEY_FILE` | None | Seal every backup and the WAL archive ([encrypted backups](backup-restore.md#encrypted-backups)). |
| `LOG_LEVEL` | `Information` | Log more or less ([server log](#standalone-server-log)). |
| [Settings of the add-on](Clustering/settings.md) **Enterprise** | None | Name the add-on's settings file with `MNEMIC_ENTERPRISE_CONFIG`. |

## Change a setting

Set a variable in the `environment` list of the server's `compose.yaml`, and start the server again. These steps set a statement timeout of 30 seconds, in the folder of the compose file from [installation](installation.md#run-the-server):

1. Write a password file for `sa`, if the folder holds none yet, readable by the container's user, UID `1654`:

   ```sh
   [ -e mnemic-root-password.txt ] ||
     head -c 24 /dev/urandom | base64 | tr '+/' '-_' > mnemic-root-password.txt
   sudo chown root:1654 mnemic-root-password.txt
   sudo chmod 0440 mnemic-root-password.txt
   ```

2. Add `MNEMIC_STATEMENT_TIMEOUT=30s` to the `environment` list:

   ```yaml title="compose.yaml"
   services:
     mnemic:
       image: ghcr.io/mnemic/mnemic:1
       ports:
         - "127.0.0.1:5150:5150"
         - "127.0.0.1:5152:5152"
       volumes:
         - mnemic-data:/data
         - mnemic-backups:/backups
       read_only: true
       tmpfs:
         - /tmp:size=64m,mode=1777
       cap_drop:
         - ALL
       security_opt:
         - no-new-privileges:true
       environment:
         - MNEMIC_TLS=auto
         - MNEMIC_ROOT_PASSWORD_FILE=/run/secrets/mnemic_root_password
         - MNEMIC_STATEMENT_TIMEOUT=30s
       secrets:
         - mnemic_root_password
       restart: unless-stopped
       stop_grace_period: 30s
       mem_limit: 8g
       logging:
         driver: json-file
         options:
           max-size: "16m"
           max-file: "4"

   secrets:
     mnemic_root_password:
       file: ./mnemic-root-password.txt

   volumes:
     mnemic-data:
     mnemic-backups:
   ```

3. Start the server with the changed settings. Compose recreates its container, and the databases stay on their volume:

   ```sh
   docker compose up --wait
   ```

4. Check it worked. Read the variable inside the container, and ask the server whether it is ready:

   ```sh
   docker compose exec mnemic printenv MNEMIC_STATEMENT_TIMEOUT
   docker compose exec mnemic dotnet Mnemic.Server.dll --check-ready && echo ready
   ```

   It prints:

   ```text
   30s
   ready
   ```

   The server checks every setting before it opens a database, so a ready server took them all. A value it refuses stops its start with exit code `2` and a message that names the variable, and `docker compose up` then fails, saying the container `is unhealthy` ([server exits with configuration code 2](troubleshooting.md#server-exits-with-configuration-code-2)). For the quickstart's container, which `docker run --name mnemic` started, the readiness check is `docker exec mnemic dotnet Mnemic.Server.dll --check-ready`.

## Standalone server arguments

The image's entry point runs the server with `--data-dir /data --listen-address 0.0.0.0`. Arguments given after the image's name in `docker run`, or in a compose file's `command`, follow them. To list every argument and every variable the server and its plugins read, run the image with `--help`:

```sh
docker run --rm ghcr.io/mnemic/mnemic:1 \
  --help
```

It prints:

```text
Usage: dotnet Mnemic.Server.dll [options]
       docker run <image> [options]

Options:
  --data-dir <path>          Database directory (default: ./data)
  --spill-dir <path>         Temporary-file directory (default: <data-dir>/spill)
  --log-dir <path>           Log-file directory (default: <data-dir>/logs)
  --port <0-65535>           TCP port (default: 5150; 0 selects an ephemeral port)
  --diagnostics-port <1-65535>
                             Diagnostics port (default: MNEMIC_DIAGNOSTICS_PORT)
  --diagnostics-address <ip> Numeric diagnostics address (default: MNEMIC_DIAGNOSTICS_ADDRESS)
  --listen-address <ip>      Numeric listen address (default: 127.0.0.1)
  --check-ready              Probe /health/ready and exit 0 when ready, 1 otherwise
  --check-config             Check the configuration and create every plugin, then exit:
                             0 valid, 2 refused, 3 failed; opens no data, binds nothing
  --capture-wal-tail <database>
                             Publish the database's surviving WAL tail to its
                             archive while no server runs, then exit
  --dry-run                  With --capture-wal-tail: report the tail, publish nothing
  --restore-server <backup>  Stage a BACKUP SERVER backup as the server's identity while
                             no server runs, then exit; the next start restores it
  --release-required-plugin <id>
                             Release the data directory's requirement of the
                             plugin with this id while no server runs, then exit
  -h, --help                 Show help and exit
  --version                  Show version and exit

Required environment:
  MNEMIC_ROOT_PASSWORD       Root password value
  MNEMIC_ROOT_PASSWORD_FILE  Or a file containing the root password

Transport environment:
  MNEMIC_TLS=auto|file|off   TLS mode (default: auto)
  MNEMIC_TLS_CERT_FILE       PFX path when TLS mode is file
  MNEMIC_TLS_CERT_PASSWORD   Optional PFX password
  MNEMIC_TLS_CERT_PASSWORD_FILE
                             Or a file containing the PFX password
  MNEMIC_TLS_CLIENT_CA_FILE  PEM file of the CAs client certificates are checked
                             against; turns on mutual TLS
  MNEMIC_TLS_CLIENT_CERTIFICATES=require|require-remote
                             Whether loopback peers need one too (default: require-remote)
  MNEMIC_TLS_CLIENT_REVOCATION=online|offline|nocheck
                             Client certificate revocation check (default: online)
  MNEMIC_ACCEPT_PLAINTEXT_CREDENTIALS=true
                             Acknowledge any plaintext listener
  MNEMIC_UNSAFE_ALLOW_REMOTE_PLAINTEXT=true
                             Also allow non-loopback plaintext
  MNEMIC_DIAGNOSTICS_ADDRESS Numeric diagnostics address (default: 127.0.0.1)
  MNEMIC_DIAGNOSTICS_PORT    Diagnostics port (default: 5151)

Session environment (a duration is a whole number and ms, s, m, h or d, such as 30s):
  MNEMIC_MAX_CONNECTIONS     Concurrent client sessions (default: 1000)
  MNEMIC_MAX_WATCHES         Concurrent watches beside them (default: 5 for each session)
  MNEMIC_REMEMBER_PASSWORD_CHECKS=off|<duration>
                             How long a checked password signs in cheaply (default: 10m)
  MNEMIC_STATEMENT_TIMEOUT   Deadline of every statement (default: none)
  MNEMIC_IDLE_SESSION_TIMEOUT
                             Close a session idle outside a transaction (default: none)
  MNEMIC_TRANSACTION_IDLE_TIMEOUT
                             Roll back a transaction idle this long (default: 5m)
  MNEMIC_TRUSTED_SESSION_PLUGINS
                             Plugin ids trusted to vouch for a session's user (comma-separated)
  MNEMIC_TRUSTED_SESSION_ALLOW_ADMINISTRATORS=true
                             Let them vouch for the server's administrator too

Stop environment:
  MNEMIC_STOP_PREPARATION_TIMEOUT
                             Longest wait for plugins preparing for a stop (default: 10s)

Audit environment:
  MNEMIC_AUDIT_MODE=off|DenialsOnly|AllowsAndDenials
                             Authorization decisions kept (default: off)
  MNEMIC_AUDIT_FAILURE_MODE=DropWrite|FailOperation|Shutdown
                             What a decision that cannot be kept does (default: DropWrite)
  MNEMIC_AUDIT_ANCHOR_FILE   Absolute path of the audit anchor file
  MNEMIC_AUDIT_ANCHOR_KEY_FILE
                             File holding the anchor key, base64 of 32 or more bytes
  MNEMIC_AUDIT_BINDING_ID    UUID binding the anchor to this deployment
  MNEMIC_AUDIT_ANCHOR_REPROVISION=true
                             Start one new anchor beside a trail whose anchor is lost
  MNEMIC_AUDIT_RETENTION     Age audit rows are deleted at (default: 2160h)

Archive and encryption environment:
  MNEMIC_WAL_ARCHIVE_URI     Absolute file: URI every database archives its WAL under
  MNEMIC_WAL_ARCHIVE_INTERVAL
                             Archive cut cadence (default: 1m)
  MNEMIC_WAL_ARCHIVE_COMPRESSION=None|ZstdFast
                             Archived segment codec (default: None)
  MNEMIC_ARCHIVE_KEY_FILE    Key file whose first key seals the archive and backups
  MNEMIC_STORAGE_KEY_FILE    Key file whose first key encrypts every database at rest;
                             refused beside MNEMIC_WAL_ARCHIVE_URI

Memory environment:
  MNEMIC_ADMISSION_MAX_BYTES Query-admission budget in bytes (default: automatic)
  MNEMIC_BUFFER_POOL_BYTES   Buffer pool of each database in bytes (default: 0, automatic)
  MNEMIC_SNAPSHOT_HISTORY_BYTES
                             History budget all databases share (default: automatic)

Lock and commit environment (the last two apply to a plugin that takes part in commits):
  MNEMIC_LOCK_TIMEOUT        Longest wait for a lock (default: 30s)
  MNEMIC_MIGRATION_DRAIN_TIMEOUT
                             Longest wait of a schema change for admitted statements
                             (default: 30s)
  MNEMIC_LOCK_FREE_READS=true|false
                             Reads latch pages instead of locking collections
                             (default: false)
  MNEMIC_COMMIT_PARTICIPANT_DEADLINE
                             Longest wait for the plugin's answer to a commit, at most
                             half of each wait above (default: 15s, or less)
  MNEMIC_MAX_COMMIT_CHANGESET_BYTES
                             Bytes of changes one commit may hand the plugin
                             (default: 268435456)

Statistics environment:
  MNEMIC_STATEMENT_STATS_CAPACITY
                             Statement shapes [Mnemic].[StatementStats] keeps in each
                             database (default: none, the collection stays empty)

Data directory environment:
  MNEMIC_UNSAFE_ALLOW_UNVERIFIED_DATA_LOCK=true
                             Run where the data directory's lock cannot be proved
  MNEMIC_INITIAL_FORMAT_LEVEL
                             Format level a new data directory is held at
                             (default: this build's newest, not held)

Logging environment:
  LOG_LEVEL                  Lowest level logged (default: Information)
  MNEMIC_LOG_FORMAT          Row format: text or json (default: text)
  MNEMIC_LOG_FILE_MAX_BYTES  Size a log file is rolled at (default: 16777216;
                             0 logs to standard output only)
  MNEMIC_LOG_FILE_COUNT      Log files kept, the current one included (default: 8)

Plugin environment (the directory, the plugins it must have, then each variable its plugins read):
  MNEMIC_PLUGIN_DIR          Plugin directory (default: plugins beside the server)
  MNEMIC_REQUIRED_PLUGINS    Plugin ids the server refuses to start without (comma-separated)
  MNEMIC_STUDIO              on or off: whether the server serves Studio (default: on)
  MNEMIC_STUDIO_URLS         Studio's listener URLs, separated by ; (default: port 5152)
  MNEMIC_VAMANA_BUILD_MEMORY_BYTES
                             Bytes vector index builds share (default: 0, a quarter of the memory)
  MNEMIC_VAMANA_BUILD_THREADS
                             Vector indexes built at once (default: 0, a quarter of the cores)
  MNEMIC_VAMANA_PAGE_CACHE_BYTES
                             Vamana page cache of each database in bytes (default: 0, automatic)
```

The help ends with the plugin folder's variables, `MNEMIC_PLUGIN_DIR` and `MNEMIC_REQUIRED_PLUGINS`, and then the variables each plugin in that folder declares it reads, here those of the Studio and Vamana plugins the image ships. The [environment](#standalone-server-environment) tables below describe each one.

| Argument | Default | Meaning |
|---|---:|---|
| `--data-dir <path>` | `./data` | Directory containing master and user databases. |
| `--spill-dir <path>` | `<data-dir>/spill` | Directory holding the process's temporary files: sort, hash-join and index-build spill, and backup and archive scratch. |
| `--log-dir <path>` | `<data-dir>/logs` | Directory holding the server's [log file](#standalone-server-log). |
| `--port <0-65535>` | `5150` | Database TCP port. `0` selects an ephemeral port. |
| `--diagnostics-port <1-65535>` | `5151` | HTTP diagnostics port. It takes precedence over `MNEMIC_DIAGNOSTICS_PORT`. |
| `--diagnostics-address <ip>` | `127.0.0.1` | Numeric IPv4 or IPv6 diagnostics-listener address. It takes precedence over `MNEMIC_DIAGNOSTICS_ADDRESS`. |
| `--listen-address <ip>` | `127.0.0.1` | Numeric IPv4 or IPv6 database-listener address. |
| `--check-ready` | — | Probe `/health/ready` on the diagnostics address, through loopback for `0.0.0.0` and `::`. It exits `0` when ready and `1` otherwise. |
| `--check-config` | — | Check the configuration without starting: resolve every argument and variable and create every plugin as a start does, then exit ([check a configuration](#check-a-configuration)). It opens no database, creates no directory and binds no port. |
| `--capture-wal-tail <database>` | — | While no server runs on the data directory, publish the database's surviving WAL tail to its archive, then exit ([restore during an incident](wal-archiving-pitr.md#restore-during-an-incident)). |
| `--dry-run` | — | With `--capture-wal-tail`, report the tail and publish nothing. |
| `--restore-server <backup>` | — | While no server runs on the data directory, verify a `BACKUP SERVER` backup and stage it as the server's identity, then exit. The next start restores it, with audit on too ([roll back](upgrade.md#roll-back)). It exits `0` once the backup is staged, `2` for a setting it refuses or a data directory a server holds, and `3` when the backup does not verify. |
| `--release-required-plugin <id>` | — | While no server runs on the data directory, remove its requirement of the plugin with this id ([plugins a data directory requires](operations.md#plugins-a-data-directory-requires)), then exit. It exits `0` once released, and `3` when the record cannot be written. It exits `2` for an id that is no plugin id or that the directory does not require, a record it cannot read or of a later format, a data directory a server holds, or another mode beside it. |
| `-h`, `--help` | — | Print help and exit. |
| `--version` | — | Print semantic version and exit. |

Duplicate, positional, malformed, and unknown host arguments fail with exit code `2`. The database port and the diagnostics port must differ, wherever each is set. A server started with both on one port exits with code `2`, such as `Invalid server configuration: --port and the diagnostics port must differ; both are 5151. Name another with --diagnostics-port or MNEMIC_DIAGNOSTICS_PORT.`

The server process exits with `0` when it stopped on request, and with `2` when it refused its arguments or configuration, including a setting a loaded plugin refuses, also while the server runs. It also exits with `2` for a plugin it does not load, one built for a later release or for another plugin API version, or one whose types it cannot load.

The server process exits with `3` when it ended on a failure, at startup or while it ran or stopped, including a failure a plugin asked the server to stop on. That failure is the last row of its [log](#standalone-server-log), at `crit`. Any other status is the runtime's or the operating system's, such as `137` for a process that was killed.

A plugin whose failure would keep the server from stopping in order, such as a disk that stopped answering, can ask it to end at once instead. The server then also exits with `3`, without waiting for its connections, its plugins or its databases to close. Its next start recovers each database from its WAL and reclaims what it left in its [spill directory](#the-spill-directory), as after a crash.

`--check-ready` exits with `0` for a ready server and with `1` otherwise. `--check-config` exits with `0` for a configuration it accepts, with `2` and the start's own refusal for an argument or a setting it refuses, and with `3` where a start would end on a failure as it creates its plugins. It passes what only a start finds, such as a data directory a server holds ([check a configuration](#check-a-configuration)). `--capture-wal-tail` exits with `0` once it reported or published the tail, and with `3` when the capture fails. It exits with `2` for a configuration it refuses, such as no `MNEMIC_WAL_ARCHIVE_URI`, a plugin setting the plugin refuses or a data directory a server holds.

### Check a configuration

`--check-config` checks a configuration without starting the server. It reads the arguments and the environment as a start reads them, in the same order and with the same refusals. Then it creates every plugin in the plugin folder, as a start creates them, and exits. Run it after you change a setting and before you start the server with it, in the folder of the compose file from [installation](installation.md#run-the-server):

```sh
docker compose run --rm mnemic \
  --check-config
```

A configuration it accepts prints one line on standard output, naming each plugin it created with its version, such as the line below. A line break, a tab or another control character in a plugin's name or a file's name is written as an escape, such as `\n`, as in a log row, so the result is always one line.

```text
The configuration is valid; plugins created: Mnemic Studio 1.0.0, Managed Vamana vector index 1.0.0
```

| Exit code | Meaning |
|---|---|
| `0` | Every setting is valid, and every plugin the folder offers was created. The line also names each file or plugin type the server leaves out, after `; left out:`, the file by its name, with the type of its failure, such as `Broken.dll (System.BadImageFormatException)`. A file is left out when it does not load as an assembly, or when it is a library beside the plugins whose types cannot be resolved. A start leaves it out too and runs without it, so a line that names one needs your attention. |
| `2` | An argument or a setting is refused, or a plugin refuses a setting it reads. So is a plugin folder with a plugin that cannot be loaded, or without one that `MNEMIC_REQUIRED_PLUGINS` names. A plugin cannot be loaded when it is built for a later release of an engine assembly than the server's, such as `Mnemic.Abstractions`, or for another plugin API version. Nor can a plugin whose types the server cannot load, such as one copied without an assembly it needs. The line names the plugin's file and that assembly. Standard error ends with the refusal a start prints. It is one line that begins `Invalid server configuration:`. For an argument the server cannot parse, such as `--port abc` or `--check-config` beside another mode, a line names the argument instead. `Run the server with --help for its options.` follows it. |
| `3` | A start would end on a failure as it creates its plugins, such as for two plugins with one Id. An error row carries the failure, at every `LOG_LEVEL` but `None`, and the last line on standard error is `Configuration check failed:` with the failure's type. |

The rows the check logs, such as each plugin it loads, go to standard error at `LOG_LEVEL`, in `MNEMIC_LOG_FORMAT`, before its last line. The error row of exit code `3` is written at every level but `None`, even at `Critical`, as a start writes its last row. The last line names the failure only by its type. The last line is plain text in either format.

The check reads the files its settings name, as a start does. These are the root-password file, the client CA file, and the archive and storage key files. With `MNEMIC_TLS=file` it reads the TLS certificate and its password file, and with audit on the audit anchor's key file. It writes only probes, files it deletes as it closes them. One goes into the WAL archive's directory when `MNEMIC_WAL_ARCHIVE_URI` is set, and one beside the audit anchor when audit is on and the anchor does not exist yet. When the anchor exists, the check opens it for reading and writing, and closes it again.

It does not create the data directory or read anything in it, take the data directory's lock, open or roll the log file, create the spill directory, bind the database or diagnostics port, open a database or start a plugin. So it passes what only a start finds:

- a storage or archive key that does not fit the data directory ([key settings the data directory refuses](#key-settings-the-data-directory-refuses));
- a data, log or spill directory the server cannot create or write;
- the data directory's lock, which only a start takes. So the check accepts these data directories, which a start refuses:
  - one another server holds ([the data directory is in use](troubleshooting.md#the-data-directory-is-in-use))
  - one whose lock file another program keeps open ([another program keeps a lock file open](troubleshooting.md#another-program-keeps-a-lock-file-open))
  - one on a file system whose file locks cannot be verified, unless `MNEMIC_UNSAFE_ALLOW_UNVERIFIED_DATA_LOCK=true` ([the data directory's file locks cannot be verified](troubleshooting.md#the-data-directorys-file-locks-cannot-be-verified));
- a port another process holds;
- a plugin the data directory requires that the server has not loaded, or a record of those plugins the server cannot read ([plugins a data directory requires](operations.md#plugins-a-data-directory-requires));
- a [write format ceiling](operations.md#the-write-format-ceiling) that cannot settle: a record of it this build does not write or cannot read, a plugin's hold outside the levels the build writes, or `MNEMIC_INITIAL_FORMAT_LEVEL` outside them for a directory without a record;
- a setting a plugin refuses as a database opens or as the plugin starts, such as Studio's web host and its listener URLs.

Since it takes no lock, the check runs beside a server on the same data directory. On Windows with audit on, a running server keeps its audit anchor open for writing, so a check beside it exits with `2`.

### The spill directory

At start the server creates a missing data directory with the process's default permissions, and then the spill directory, owner-only on Linux and macOS. It keeps its temporary files in one leased directory inside the spill directory. A graceful shutdown deletes that directory, and the next start reclaims it after a crash, a kill or a plugin's request to end at once.

The default keeps spill on the data volume, because a container's `/tmp` is typically a small tmpfs: the shipped compose file mounts 64 MiB there, which a large `CREATE INDEX` or a spilling sort or join exceeds. Spill is encrypted under a key that never leaves the process, but it takes data-volume space while a statement runs.

- A data directory the server cannot create, or a spill directory it cannot create or write, fails startup with exit code `2`.
- Leftovers are reclaimed only from the directory the current run uses, so remove the old one by hand after moving `--spill-dir`.
- The spill directory needs a file system whose file locks every process sharing it can see, which rules out a network or bind mount without lock coordination. Where the server cannot prove the lock on its leased directory, it logs a warning at start, and what a crash or kill leaves in the spill directory is never reclaimed.

## Standalone server environment

The server reads these variables once, at its start. Set them in the `environment` list of its compose file, as [change a setting](#change-a-setting) shows. Exactly one root-password source is required. A value the server refuses fails startup with exit code `2` and a message that names its variable, before any database file exists:

```text
Invalid server configuration: MNEMIC_TLS=off sends every password in cleartext; set MNEMIC_ACCEPT_PLAINTEXT_CREDENTIALS=true to acknowledge it.
```

A `true` or `false` setting, and a setting that names one of a list of values, takes its value in any case. A [duration](#durations) is a whole number and its unit, such as `30s`.

### Credentials and TLS

| Variable | Default | What it sets |
|---|---|---|
| `MNEMIC_ROOT_PASSWORD` | None | `sa`'s password. Set exactly one of it and `MNEMIC_ROOT_PASSWORD_FILE`. |
| `MNEMIC_ROOT_PASSWORD_FILE` | None | A [secret file](security.md#secrets-in-files) holding `sa`'s password. Terminal CR and LF characters are removed. |
| `MNEMIC_TLS` | `auto` | `auto` serves a self-signed certificate the server makes, keeps and renews ([certificate fingerprints](security.md#certificate-fingerprints)). `file` serves the PFX file `MNEMIC_TLS_CERT_FILE` names. `off` serves plain TCP. |
| `MNEMIC_TLS_CERT_FILE` | None | The PFX file `MNEMIC_TLS=file` requires. Its certificate carries its private key and is valid now ([use a certificate of your own](installation.md#use-a-certificate-of-your-own)). |
| `MNEMIC_TLS_CERT_PASSWORD` | None | The PFX file's password. Set at most one of it and `MNEMIC_TLS_CERT_PASSWORD_FILE`, or neither for a PFX file without one. Setting both fails startup in every TLS mode. |
| `MNEMIC_TLS_CERT_PASSWORD_FILE` | None | A [secret file](security.md#secrets-in-files) holding the PFX file's password, read only by `MNEMIC_TLS=file`. |
| `MNEMIC_ACCEPT_PLAINTEXT_CREDENTIALS` | `false` | `true` acknowledges that `MNEMIC_TLS=off` sends every password in cleartext. Required beside `MNEMIC_TLS=off`. |
| `MNEMIC_UNSAFE_ALLOW_REMOTE_PLAINTEXT` | `false` | `true` also allows plain TCP on a listen address that is not loopback, as on an isolated development network. |

### Mutual TLS

| Variable | Default | What it sets |
|---|---|---|
| `MNEMIC_TLS_CLIENT_CA_FILE` | None | A PEM file of the certificate authorities that issue client certificates. It turns on [mutual TLS](security.md#mutual-tls) beside `MNEMIC_TLS=auto` or `file`, and its certificates are the only trust anchors a client certificate's chain may end at. |
| `MNEMIC_TLS_CLIENT_CERTIFICATES` | `require-remote` | `require-remote` lets a client on the server's own host sign in with its password alone. `require` makes every client present a certificate. Needs `MNEMIC_TLS_CLIENT_CA_FILE`. |
| `MNEMIC_TLS_CLIENT_REVOCATION` | `online` | `online`, `offline` or `nocheck`: how the server checks the revocation of a client certificate whose chain names a CRL distribution point or an OCSP responder. Needs `MNEMIC_TLS_CLIENT_CA_FILE`. |

### Connections and sessions

| Variable | Default | What it sets |
|---|---|---|
| `MNEMIC_DIAGNOSTICS_ADDRESS` | `127.0.0.1` | Numeric IPv4 or IPv6 address of the [diagnostics listener](operations.md#health-and-metrics). `0.0.0.0` or `::` serves it on every interface, so a scraper in another container can reach it, and `--check-ready` still reaches it through loopback. |
| `MNEMIC_DIAGNOSTICS_PORT` | `5151` | Port of the diagnostics listener, `1` through `65535`. `--check-ready` and `mnemic-shell` read it too, so one variable moves the listener, the image's health check and the shell's connection to the local server. |
| `MNEMIC_MAX_CONNECTIONS` | `1000` | Concurrent client sessions, a positive whole number. A client past the limit reads [`RESOURCE_PRESSURE`](MqlReference/errors.md#resource_pressure) and may try again. Three more sessions are kept for `sa`, so you can sign in to a full server. Give your applications a user of their own, or they take those too. The server logs `Connection limit reached` at `warn`, at most every 10 seconds, with the number refused since. |
| `MNEMIC_MAX_WATCHES` | 5 × `MNEMIC_MAX_CONNECTIONS` | Concurrent [watches](Protocol/connection.md#watches), a positive whole number: connections on which a client only waits to be told of changes in a [server group](Protocol/server-groups.md). A client's pool keeps one to each server of a group. They do not count toward `MNEMIC_MAX_CONNECTIONS`. Each costs about 24 KB of memory. Unset, the limit is `5000` at the default number of sessions, and it falls and rises with that number ([connections and open files](#connections-and-open-files)). |
| `MNEMIC_REMEMBER_PASSWORD_CHECKS` | `10m` | A [duration](#durations) of at most `1d`, or `off`. For that long after it checked a user's password in full, the server signs the user in again with that password at a sixtieth of the cost. Read at start, and the log then says what holds ([remembered password checks](security.md#remembered-password-checks)). |
| `MNEMIC_STATEMENT_TIMEOUT` | None | A [duration](#durations) after which the server cancels a statement with [`CANCELLED`](MqlReference/errors.md#cancelled), at most `4294967294ms`. A session's `SET STATEMENT TIMEOUT` and a statement's `OPTION(TIMEOUT ...)` override it ([statement timeouts](MqlReference/cancellation.md)). |
| `MNEMIC_IDLE_SESSION_TIMEOUT` | None | A duration after which the server closes a session that sent no statement and holds no transaction. Pings do not count as statements. |
| `MNEMIC_TRANSACTION_IDLE_TIMEOUT` | `5m` | A duration after which the server rolls back a transaction that ran no statement. It is always on ([idle transactions](#idle-transactions)). |
| `MNEMIC_TRUSTED_SESSION_PLUGINS` | None | Comma-separated ids of the server plugins trusted to vouch for a session's user, which then signs in with no password ([sessions a plugin vouches for](#sessions-a-plugin-vouches-for)). Unset, no plugin may. |
| `MNEMIC_TRUSTED_SESSION_ALLOW_ADMINISTRATORS` | `false` | `true` lets those plugins vouch for `sa`, the one user who administers the server, too. Otherwise such a session fails with [`INSUFFICIENT_PRIVILEGE`](MqlReference/errors.md#insufficient_privilege). |

### Connections and open files

A server holds more connections than `MNEMIC_MAX_CONNECTIONS` alone says. This is the most it holds at once at the defaults:

| Connections | At most |
|---|---|
| Sessions, `MNEMIC_MAX_CONNECTIONS` | 1,000 |
| Sessions kept for `sa` | 3 |
| Watches, `MNEMIC_MAX_WATCHES` | 5,000 |
| Connections that are still signing in, as many as all of the above | 6,003 |
| In all | 12,006 |

To bound the server more tightly, lower `MNEMIC_MAX_CONNECTIONS`. The watches and the connections signing in follow it: with `MNEMIC_MAX_CONNECTIONS=100` the server holds 1,206 connections at most.

Each connection is an open file to the operating system, and so is each file of a database. The system may let the server's process open fewer files than its settings allow connections. The server then logs one row at `warn` as it starts, and starts all the same. The row begins `The server's settings let it hold 12006 connections at once` and gives the system's number too. Either lower the settings or raise the limit, with room for the files of your databases:

- In a systemd unit, `LimitNOFILE=16384`.
- In a container, `--ulimit nofile=16384:16384`, or `ulimits` in a compose file.
- In a shell, `ulimit -n 16384` before you start the server.

On macOS a .NET program opens at most 10,240 files, whatever the limit says, so a server at the defaults logs the row there. `MNEMIC_MAX_CONNECTIONS=800` ends it.

### Sessions a plugin vouches for

A plugin you list in `MNEMIC_TRUSTED_SESSION_PLUGINS` carries a session to the server over a connection of its own, and the session signs in as the user the plugin names, with no password. List only a plugin whose documentation asks for it.

- The server's directory still checks the user: an unknown or disabled user fails to sign in.
- The audit trail records each sign-in as the plugin's ([`LIST AUDIT`](MqlReference/auth-admin.md#list-audit)).
- The session counts toward `MNEMIC_MAX_CONNECTIONS`, and the server's stop ends it as it ends every session.
- Such a plugin may also route the sessions clients open on this server to another server, which then serves them. A client signs in here first, and its password never leaves this server ([routed sessions](Protocol/connection.md#routed-sessions)).
- A plugin reads whether you list it and whether `MNEMIC_TRUSTED_SESSION_ALLOW_ADMINISTRATORS` is `true`. A plugin that needs either may refuse to start, and then names each setting to change.

### Stopping

| Variable | Default | What it sets |
|---|---|---|
| `MNEMIC_STOP_PREPARATION_TIMEOUT` | `10s` | A [duration](#durations), at most `4294967294ms`: the longest the server waits, once a stop begins, for plugins that prepare for the stop before it stops accepting connections. A server whose plugins do not prepare does not wait. Give the server a stop grace that covers it ([start and stop](operations.md#start-and-stop)). |

### Audit

| Variable | Default | What it sets |
|---|---|---|
| `MNEMIC_AUDIT_MODE` | `off` | The authorization decisions the server keeps: `off`, `DenialsOnly` or `AllowsAndDenials` ([audit](security.md#audit)). A mode other than `off` needs the three anchor variables below. |
| `MNEMIC_AUDIT_FAILURE_MODE` | `DropWrite` | What happens when a decision's record cannot be kept: `DropWrite`, `FailOperation` or `Shutdown`. |
| `MNEMIC_AUDIT_ANCHOR_FILE` | None | Absolute path of the append-only anchor file that detects a rolled-back audit trail. Its directory must exist, and the server's user must be able to write the anchor there. |
| `MNEMIC_AUDIT_ANCHOR_KEY_FILE` | None | A [secret file](security.md#secrets-in-files) holding the anchor's key as base64 text of at least 32 bytes, such as `head -c 32 /dev/urandom` piped to `base64` writes. A binary file is refused. |
| `MNEMIC_AUDIT_BINDING_ID` | None | A UUID that binds the anchor to this deployment, such as `cat /proc/sys/kernel/random/uuid` prints on Linux. The nil UUID is refused. |
| `MNEMIC_AUDIT_ANCHOR_REPROVISION` | `false` | `true` makes this start replace an anchor that holds no frame, beside a trail that holds rows, with a new anchor at the trail's current head. Set it for one start only. |
| `MNEMIC_AUDIT_RETENTION` | `2160h` | A [duration](#durations) after which audit rows are deleted, 90 days by default. It is always on while audit is on. |

### Archive and encryption

| Variable | Default | What it sets |
|---|---|---|
| `MNEMIC_WAL_ARCHIVE_URI` | None | Absolute `file:` URI of the directory the master database and every user database archive their WAL under, such as `file:///archive`, for [point-in-time recovery](wal-archiving-pitr.md#configure-the-archive). Each database keeps its own folder there, and `RESTORE ... USING ARCHIVE` names the archive by this value. The directory must exist, and the server's user must be able to write it. Refused beside `MNEMIC_STORAGE_KEY_FILE`. |
| `MNEMIC_WAL_ARCHIVE_INTERVAL` | `1m` | A [duration](#durations) between archive cuts, at most `4294967294ms`. |
| `MNEMIC_WAL_ARCHIVE_COMPRESSION` | `None` | The codec of archived segments: `None` or `ZstdFast`. |
| `MNEMIC_ARCHIVE_KEY_FILE` | None | A [key file](#key-files) whose first key seals every backup, the server identity's backup, every plugin snapshot and the WAL archive, with or without an archive. Set it from a data directory's first start when it archives its WAL ([seal the archive](wal-archiving-pitr.md#seal-the-archive-from-the-first-start)). |
| `MNEMIC_STORAGE_KEY_FILE` | None | A [key file](#key-files) whose first key encrypts and authenticates the master database and every user database at rest ([data at rest](security.md#data-at-rest)). Each key id is a UUID. Refused beside `MNEMIC_WAL_ARCHIVE_URI`, because an encrypted database cannot archive its WAL. |

### Memory settings

| Variable | Default | What it sets |
|---|---|---|
| `MNEMIC_ADMISSION_MAX_BYTES` | 25% of the memory available to the process, from 256 MiB through 1 GiB | The query-admission budget in bytes, a positive 64-bit integer, which every database of the server shares. `sa`, or a holder of `ServerOperator`, changes it while the server runs with `ALTER ENGINE SET ADMISSION`, which is kept in the master database and restored at the next start. |
| `MNEMIC_BUFFER_POOL_BYTES` | `0` | The buffer-pool capacity in bytes of every database the server opens, including master. `0` leaves each pool automatic, so the databases share the process's [storage-cache budget](#memory). A positive value gives each database a pool of its own of that capacity, and a node budget of its own as large, never below 64 MiB. |
| `MNEMIC_SNAPSHOT_HISTORY_BYTES` | 2 GiB or a tenth of the memory available to the process, whichever is less | The bytes of document history that open snapshots retain, a positive 64-bit integer: one budget every database of the server shares. A commit that would cross it ends the oldest open snapshots, whose next read fails with [`SNAPSHOT_TOO_OLD`](MqlReference/errors.md#snapshot_too_old). |
| `MNEMIC_STATEMENT_STATS_CAPACITY` | None | How many statement shapes [`[Mnemic].[StatementStats]`](MqlReference/system-collections.md#mnemicstatementstats) keeps in each database, a positive 32-bit integer. Unset, the collection stays empty. Each shape costs about 1.5 KiB and its text. |

### Locks and commits

| Variable | Default | What it sets |
|---|---|---|
| `MNEMIC_LOCK_TIMEOUT` | `30s` | A [duration](#durations), at most `2147483647ms`: how long an operation waits for a lock before it fails with [`LOCK_TIMEOUT`](MqlReference/errors.md#lock_timeout). |
| `MNEMIC_MIGRATION_DRAIN_TIMEOUT` | `30s` | A duration, at most `2147483647ms`: how long a migration, or another catalog change, waits for the statements already admitted to finish before it fails with `LOCK_TIMEOUT`. |
| `MNEMIC_LOCK_FREE_READS` | `false` | `true` makes a read latch each page while it reads it instead of locking its collection against commits, so the commits of a collection written often wait only for the reads of the pages they replace. |
| `MNEMIC_COMMIT_PARTICIPANT_DEADLINE` | `15s`, or half of the shorter of the two waits above when that is less | A duration from `1s` to `10m`: how long a plugin that takes part in each commit of a database may take to answer for one commit. A commit it has not answered by then fails with [`COMMIT_OUTCOME_UNKNOWN`](MqlReference/errors.md#commit_outcome_unknown). |
| `MNEMIC_MAX_COMMIT_CHANGESET_BYTES` | `268435456` (256 MiB) | The bytes of changes one commit may hand a plugin that takes part in each commit, a positive 64-bit integer. Each changed row counts its key, its values before and after the change, the `CreatedBy` attribution of each, and 256 bytes more. A row a statement derives, such as a view's, counts as much as a row a write changes. Statement text counts nothing. A write that would take its transaction past it fails with [`COMMIT_CHANGESET_TOO_LARGE`](MqlReference/errors.md#commit_changeset_too_large). A plugin that takes a transaction's changes in parts while it runs takes them as the transaction writes them, so the limit counts only the changes it has not taken. Such a plugin needs a limit of at least twice its part, and refuses a smaller one as a setting it cannot run with, which stops the start with exit code `2` ([configuration code 2](troubleshooting.md#server-exits-with-configuration-code-2)). |

The deadline is at most half of `MNEMIC_LOCK_TIMEOUT` and of `MNEMIC_MIGRATION_DRAIN_TIMEOUT`, so a wait queued behind the plugin keeps half its time. A longer one stops the start with exit code `2` before any database opens, naming the deadline's variable and the variable of each wait it is longer than half of, with that wait's value.

The deadline and the change-set limit apply only to a database a plugin takes part in the commits of, which none of the plugins the image ships does. The server checks them all the same.

### Data directory, plugins and log

| Variable | Default | What it sets |
|---|---|---|
| `MNEMIC_UNSAFE_ALLOW_UNVERIFIED_DATA_LOCK` | `false` | `true` runs the server on a data directory whose file locks cannot be verified, and opens every database file in it without its lock ([data directory](operations.md#data-directory)). It logs a warning at every start. |
| `MNEMIC_INITIAL_FORMAT_LEVEL` | unset: a new data directory starts at the build's newest format level, held by nothing | The format level a data directory's [write format ceiling](operations.md#the-write-format-ceiling) is held at when the directory records no ceiling yet. A level the build does not write refuses that start with exit code `2` and [`FORMAT_LEVEL_OUT_OF_RANGE`](MqlReference/errors.md#format_level_out_of_range). A directory that records its ceiling keeps it, and a start whose variable names another level than the recorded one logs that it ignores the variable. A value that is not a positive 32-bit integer fails startup with exit code `2` before the server uses the data directory. |
| `MNEMIC_PLUGIN_DIR` | `plugins` beside the server binary, `/app/plugins` in the image | The folder the server loads its plugins from. |
| `MNEMIC_REQUIRED_PLUGINS` | unset: no plugin is required | Plugin ids (UUIDs), separated by commas, that the plugin folder must provide. One is missing when no file in the folder holds it, its assembly does not load, or creating it fails. With one missing, the server refuses to start, and `--capture-wal-tail`, `--restore-server` and `--check-config` refuse to run, each with exit code `2`. The refusal names each missing id and the folder, and lists what the server left out as it loaded the folder, by file and error type. A value that is not such a list fails startup with exit code `2` before the server uses the data directory. |
| `MNEMIC_STUDIO` | `on` | `off` makes the Studio plugin serve no Studio, while the server keeps its other plugins. Any other value than `on` or `off` fails startup with exit code `2`. |
| `MNEMIC_STUDIO_URLS` | `https://<listen address>:5152`, or `http://127.0.0.1:5152` beside `MNEMIC_TLS=off` | Studio's listener URLs, separated by `;`. A URL may serve plain HTTP only on loopback, and HTTPS only while the server has a certificate to present ([Studio](studio.md)). |
| `MNEMIC_VAMANA_PAGE_CACHE_BYTES` | `0`, the plugin's default | A non-negative 64-bit byte count of decoded adjacency pages the Vamana vector-index plugin caches for each database ([vector-index cache](#vector-index-cache)). The plugin reads it when the server loads it, and another value fails startup with exit code `2`. |
| `MNEMIC_VAMANA_BUILD_THREADS` | `0`, a quarter of the cores and at least one | How many vector indexes the server builds at once in the background, over all its databases, each on one core ([vector-index builds](#vector-index-builds)). It is a non-negative 32-bit integer, and another value fails startup with exit code `2`. |
| `MNEMIC_VAMANA_BUILD_MEMORY_BYTES` | `0`, a quarter of the memory and at least 256 MiB | A non-negative 64-bit byte count: how much memory those builds may need together. Another value fails startup with exit code `2`. |
| `LOG_LEVEL` | `Information` | Lowest level written to the [log](#standalone-server-log): `Trace`, `Debug`, `Information`, `Warning`, `Error`, `Critical` or `None`. |
| `MNEMIC_LOG_FORMAT` | `text` | `json` writes each log row as one JSON object on one line ([JSON rows](#json-rows)). Any value other than `text` or `json`, in any case, fails startup with exit code `2`. |
| `MNEMIC_LOG_FILE_MAX_BYTES` | `16777216` (16 MiB) | Size in bytes a log file is rolled at. `0` keeps no log file. |
| `MNEMIC_LOG_FILE_COUNT` | `8` | Log files kept, from `1` through `1024`, counting the current one. |

### Key files

`MNEMIC_ARCHIVE_KEY_FILE` and `MNEMIC_STORAGE_KEY_FILE` each name a key file, which holds the keys of its purpose, the newest first:

```text
# The first key protects what the server writes from now on.
<key id> <base64 of 32 random bytes>
# A previous key, kept to read what it protected.
<previous key id> <base64 of 32 random bytes>
```

- Each line names one key: its id, a blank, and the base64 of exactly 32 random bytes, such as `head -c 32 /dev/urandom | base64` writes.
- A storage key's id is a UUID in its 36-character form, never the nil UUID. An archive key's id is any text of up to 256 bytes without a blank, a control character or `#`.
- `#` starts a comment that runs to the end of its line. Blank lines, blanks around the two fields and Windows line ends are allowed, and no two lines name one id.
- The file is strict UTF-8 of at most 1 MiB, without a byte order mark. A refusal names the file and its line, never a key.

To rotate a key, write a new key as the first line and keep the current one below it, then recreate the server's container, which reads the file only at its start. The first key protects everything written from then on, and each later line is kept to read what it protected. With a new storage key, the start rewrites every database whose key is not the first line's ([rotate the storage key](security.md#rotate-the-storage-key)). With a new archive key, the archive and the backups the server writes from then on are sealed under it ([rotate archive keys](wal-archiving-pitr.md#rotate-archive-keys)).

### Key settings the data directory refuses

A key setting that does not fit the data directory stops the server at its start with exit code `2`, before it serves a client. The master database's open decides it, since every database takes the same settings. The refusal names the variable, the code and what to do, such as one that begins `Invalid server configuration: MNEMIC_STORAGE_KEY_FILE is set, and the databases of the data directory '/data' are not encrypted (ENCRYPTION_DOWNGRADE)`.

| Setting at the start | Refusal |
|---|---|
| `MNEMIC_STORAGE_KEY_FILE` on a data directory whose databases are not encrypted | [`ENCRYPTION_DOWNGRADE`](MqlReference/errors.md#encryption_downgrade) |
| No `MNEMIC_STORAGE_KEY_FILE` on an encrypted data directory | [`ENCRYPTION_KEY_REQUIRED`](MqlReference/errors.md#encryption_key_required) |
| A storage key file that lists no key the master database was encrypted under | [`ENCRYPTION_KEY_MISSING`](MqlReference/errors.md#encryption_key_missing) |
| A storage key file with a third key first while a change of the master database's key has not ended | [`ENCRYPTION_KEY_CHANGE_UNFINISHED`](MqlReference/errors.md#encryption_key_change_unfinished) |
| `MNEMIC_ARCHIVE_KEY_FILE` over a WAL archive the databases wrote without it, or no `MNEMIC_ARCHIVE_KEY_FILE` over a sealed one | [`WAL_ARCHIVE_PROTECTION_UNSUPPORTED`](MqlReference/errors.md#wal_archive_protection_unsupported) |
| An archive key file that lists no key the WAL archive was sealed under | [`WAL_ARCHIVE_KEY_MISSING`](MqlReference/errors.md#wal_archive_key_missing) |

With `MNEMIC_STORAGE_KEY_FILE` the server opens every database at its start. A user database the key does not fit, or one whose staged restore it does not fit, is logged and left closed while the server serves the others ([what storage encryption refuses](security.md#what-storage-encryption-refuses)).

### Idle transactions

A transaction that ran no statement for `MNEMIC_TRANSACTION_IDLE_TIMEOUT`, `5m` by default, is rolled back:

- A statement sent after the timeout finds the transaction rolled back.
- A transaction the client never follows up is rolled back at the connection's next check, at most a quarter of the timeout later and never more than 7.5 seconds. For a timeout shorter than `4s`, it is at most 1 second later.
- The connection stays open. Its statements fail with [`TX_ABORTED`](MqlReference/errors.md#tx_aborted) until it sends `ROLLBACK`, and a `COMMIT` fails too as it ends the transaction.
- Each refusal ends with `First failure: Transaction auto-rolled-back after 5m of inactivity.`, which names the timeout in the largest unit that holds it whole, so `300s` reads `5m` and `90s` reads `90s`.

### Durations

The timeout, retention and archive-interval settings take a duration: a positive whole number directly followed by its unit, `ms`, `s`, `m`, `h` or `d`, a day being 24 hours.

```text
MNEMIC_STATEMENT_TIMEOUT=30s
MNEMIC_IDLE_SESSION_TIMEOUT=15m
MNEMIC_TRANSACTION_IDLE_TIMEOUT=2m
MNEMIC_AUDIT_RETENTION=720h
```

- The unit is required and lower case. A bare number such as `200` is refused, because it could mean seconds or milliseconds.
- A sign, a fraction, a space and any other unit are refused, so write `1500ms` for `1.5s` and `36h` for a day and a half.
- Zero is refused, so no duration turns a setting off.
- `MNEMIC_STATEMENT_TIMEOUT`, `MNEMIC_WAL_ARCHIVE_INTERVAL` and `MNEMIC_STOP_PREPARATION_TIMEOUT` are at most `4294967294ms` (about 49.7 days), the longest timer the server sets.
- `MNEMIC_LOCK_TIMEOUT` and `MNEMIC_MIGRATION_DRAIN_TIMEOUT` are at most `2147483647ms` (about 24.9 days), and `MNEMIC_COMMIT_PARTICIPANT_DEADLINE` lies between `1s` and `10m`.
- `MNEMIC_STOP_PREPARATION_TIMEOUT` has no off state: a server whose plugins do not prepare for a stop does not wait.

Two of the settings are off while their variable is unset, and two are always on:

| Variable | Unset | To turn it off |
|---|---|---|
| `MNEMIC_STATEMENT_TIMEOUT` | No deadline | Leave it unset. |
| `MNEMIC_IDLE_SESSION_TIMEOUT` | No timeout | Leave it unset. |
| `MNEMIC_TRANSACTION_IDLE_TIMEOUT` | `5m` | It is always on. Set a longer duration. |
| `MNEMIC_AUDIT_RETENTION` | `2160h` | It is always on while audit is on. Set a longer duration. |

A refused duration fails startup with exit code `2` and a message such as `Invalid server configuration: MNEMIC_STATEMENT_TIMEOUT must be a positive whole number followed by ms, s, m, h or d, such as 30s; got '200'.`

MQL's [`SET STATEMENT TIMEOUT`](MqlReference/cancellation.md#set-statement-timeout) also reads a bare number as seconds, which these settings refuse.

### What the server leaves at its defaults

The server sets nothing beyond these variables and its arguments. A plugin it loads reads its own settings, such as `MNEMIC_VAMANA_PAGE_CACHE_BYTES`. A setting the plugin refuses fails startup with exit code `2`, and the server prints one line that begins `Invalid server configuration:`, with no `crit` row:

- A plugin that reads the setting when it is loaded refuses it before any database opens.
- A plugin that reads it as a database opens at the start, or as the plugin starts, refuses it later. The server then first stops what it started and closes its databases.
- A plugin that reads it again while the server runs, such as from a file it watches, asks the server to stop. The server writes one `fail` row under `PLUGIN_STOP_REQUESTED` and a `warn` row that it is stopping on the failure. It stops in order without waiting for plugins to [prepare for the stop](#stopping), and exits with code `2`, with the plugin's message after `Invalid server configuration:`.

`--capture-wal-tail` and `--restore-server` exit with `2` in the same way when a plugin refuses its setting as they open the master database, and when the plugin folder does not provide a plugin `MNEMIC_REQUIRED_PLUGINS` names. They also exit with `2`, as the server does, when the data directory requires a plugin the server has not loaded ([plugins a data directory requires](operations.md#plugins-a-data-directory-requires)).

Every database opens with the engine's defaults apart from what the variables set and the scrub cadence: the server scrubs cold pages every minute, at most 512 pages at a time. Its databases read at a snapshot ([what a server transaction gets](MqlReference/transactions.md#what-a-server-transaction-gets)), share one snapshot history budget ([memory](#memory)) and lock their files ([data directory](operations.md#data-directory)). A limit no variable sets, such as the in-memory query state, keeps its default ([limits and background work](#limits-and-background-work)).

The auth plugin's authentication bounds keep their defaults too: its attempt limits per source address and user name, its concurrency bound and its authentication deadline.

## Standalone server log

The server writes its log to standard output and appends the same rows to `mnemic-server.log` in the log directory, `logs` inside the data directory unless `--log-dir` names another. A container runtime deletes a container's log with the container, so the file on the data volume is the copy that survives recreating it. The file is appended to across server runs. `--check-ready`, `--help` and `--version` write no log.

A row that would grow the file past `MNEMIC_LOG_FILE_MAX_BYTES` rolls it first. The file becomes `mnemic-server.1.log`, each older file moves one number up, and the oldest of the `MNEMIC_LOG_FILE_COUNT` files kept is deleted, so the defaults bound the log at 128 MiB of the data volume. `MNEMIC_LOG_FILE_MAX_BYTES=0` keeps no file and logs to standard output only. A log directory the server cannot create or write, and a log file setting that is not a valid number, fail startup with exit code `2`.

Each row is one line:

```text
2026-01-15T10:38:56.629Z info ClientConnection [FK_VIOLATION] db=shop conn=4f5af58d user=sa: Request 8 answered with User error: ...
```

| Part | Meaning |
|---|---|
| Timestamp | UTC, with milliseconds. |
| Level | `trce`, `dbug`, `info`, `warn`, `fail` or `crit`. |
| Category | The component that wrote the row. |
| `[CODE]` | The stable error code of the outcome the row reports, the same code a client is answered with, absent on a row that reports none. |
| `event=` | The number of the row's event, where its writer gave one, such as a plugin that numbers the events it documents. The server's own rows carry none, except a row it writes in place of one it could not render, which keeps that row's number. |
| `db=` | The database the row concerns, absent on a row of the server itself. |
| `conn=` | The first eight hexadecimal digits of the connection's id, which its `Client connected` row carries in full. A row no session caused has none. |
| `user=` | The session's authenticated user. |
| Message | The text after the colon. An exception follows it as its type, message and stack frames, separated by ` \| `. |

A row never spans lines: line breaks and other control characters are written as escapes, and an over-long message or stack is cut with a count of what was left out. The parts keep their names and their order, and a row shows a part only when it has a value for it.

The level says whose failure a row reports. An error a client is answered with, such as a constraint violation or a syntax error, is one `info` row under its code without a stack, and the engine's own row for it is `dbug`. Text that does not parse is never logged, only [where it fails](MqlReference/auth-admin.md#how-credentials-are-masked). `warn` and above mean the server needs attention: `fail` is a failure of the server or an engine with its stack. `crit` means an engine entered quarantine or the server process ended on a failure. Alert on `warn` and above, on a `[CODE]`, or on an `event=` number a plugin documents.

With audit on, `crit` also means the audit trail lost its proof of what came before, for one of these reasons ([audit](security.md#audit)):

- A restore of the server's identity rolled the trail back ([restore a server whose volumes are lost](backup-restore.md#restore-a-server-whose-volumes-are-lost)).
- A start with `MNEMIC_AUDIT_ANCHOR_REPROVISION` made a new anchor.
- A server plugin installed a snapshot of another server's master database, which empties this server's trail.

Nothing else is logged at `crit`: a plugin's failure, and a row of the web server the Studio plugin runs, is logged at `fail` at most.

A failure that would otherwise show only when the server stops is logged when it happens, and the server stops on one it cannot serve past:

- A connection that ends on a process-terminal failure, such as memory exhaustion, writes one `fail` row under `CONNECTION_TERMINAL_FAILURE` with the failure. The row names its session where the session itself ended on it.
- A server loop that ends on a failure, accepting connections or certificate renewal, writes one `fail` row under `SERVER_LOOP_STOPPED` that names the loop.
- A background maintenance worker of a database that ends on a failure writes one `fail` row under `BACKGROUND_WORKER_STOPPED` that names the worker. The database's [health](MqlReference/health.md) becomes `Degraded` under the same code, and the worker does not run again until the database reopens. A worker's ordinary failure leaves the server running with that database `Degraded`. Expiry and the reclamation of pages go on after a turn that failed. When ten turns in a row have failed, the health becomes `Degraded` under `BACKGROUND_WORKER_FAILING` until one succeeds, and the log has a `warn` row for the first failure and for every tenth.
- A server plugin's reopen of the server's own database that fails writes one `fail` row under [`MASTER_DATABASE_REOPEN_FAILED`](MqlReference/errors.md#master_database_reopen_failed) with the failure, which says whether the database's old instance had begun closing.
- A plugin that cannot serve past a failure of its own asks the server to stop, and the server writes one `fail` row under `PLUGIN_STOP_REQUESTED` that names the plugin and what to fix, with the failure's cause. A plugin that refuses its configuration while the server runs asks the same way, and the server then exits with code `2` instead ([what the server leaves at its defaults](#what-the-server-leaves-at-its-defaults)). A request made once the server is already stopping, such as on `SIGTERM`, is logged the same way and does not change how the server exits.
- When a plugin asks the server to end at once, on a failure that would keep it from stopping in order, the server writes `(Failure, Immediate)` in its `PLUGIN_STOP_REQUESTED` row. A `crit` row `The server ended at once on a failure` follows, and the server waits at most 2 seconds for its log. It then exits with code `3` without stopping in order, even while a stop is already under way.

A failure reported while the server starts fails the start, and the server stops what it had started, including a listener.

After a connection's or a loop's row, after a worker's row whose failure is process-terminal, and after a failed reopen's row, a `warn` row says that the server is stopping on the failure. The same `warn` row follows a plugin's request to stop, for its configuration or on a failure. The server then stops in order without waiting for plugins to [prepare for the stop](#stopping). It exits with code `3`, or `2` for a plugin's configuration, whether the plugin asked to stop for it or refused a setting as the reopen opened the server's own database again. Run the server under a supervisor that restarts it, as the shipped compose file does with `restart: unless-stopped`.

Logging never delays a statement. When rows are logged faster than they can be written, rows below `warn` are dropped first, and a `LOG_ROWS_DROPPED` row counts what was lost. A log file that becomes unwritable while the server runs is reported once as `LOG_FILE_UNWRITABLE` on standard output, which keeps every row, and `LOG_FILE_RESUMED` reports when the file takes rows again.

### JSON rows

`MNEMIC_LOG_FORMAT=json` writes each row as one JSON object on one line instead, both to standard output and to the log file, for a log collector that reads JSON lines. The row above becomes:

```json generated
{"time":"2026-01-15T10:38:56.629Z","level":"info","severity":9,"category":"Mnemic.Server.ClientConnection","code":"FK_VIOLATION","db":"shop","conn":"4f5af58d","user":"sa","message":"Request 8 answered with User error: ...","attr":{"RequestId":8,"Class":"User","Reason":"..."}}
```

| Field | Meaning |
|---|---|
| `time` | UTC, with milliseconds. |
| `level` | The level as the text row writes it: `trce`, `dbug`, `info`, `warn`, `fail` or `crit`. |
| `severity` | The level as an OpenTelemetry severity number: `1` for `trce`, `5` for `dbug`, `9` for `info`, `13` for `warn`, `17` for `fail` and `21` for `crit`. |
| `category` | The full name of the component that wrote the row. |
| `code` | The text row's `[CODE]`. |
| `event` | The text row's `event=` number. |
| `db`, `conn`, `user` | The text row's `db=`, `conn=` and `user=`. |
| `message` | The message. |
| `exception` | The exception, as the text row writes it: its type, message and stack frames, separated by ` \| `. |
| `attr` | The values the message was written from, under the names its writer gave them, such as `RequestId` above. A `Database` or `Code` value that `db` or `code` already holds is not repeated. |
| `attrOmitted` | How many values `attr` left out, to keep the row bounded or because a value has no name. |
| `scope` | The named values of the scopes the row was written in, such as the values a plugin puts in scope around its work. Where scopes name the same value, the innermost one's is kept. |
| `scopeOmitted` | How many values `scope` left out, to keep the row bounded or because a value has no name, counting a scope whose values could not be read as one. |

The fields come in this order, and a row has a field only when it has a value for it. A row never spans lines: line breaks, other control characters and the Unicode line and paragraph separators are written as JSON escapes. A message, an exception and the session's fields are cut where the text row cuts them, a name in `attr` or `scope` at 128 characters and a value at 1,024, each with a count of what was left out. `attr` holds at most 32 values and 6,144 characters, and `scope` 16 values and 2,048 characters.

A value that fails to render is written as `<unrenderable: Type>`, naming its .NET type. A value its writer gave no name, which a JSON member cannot carry, and a scope whose values cannot be read, such as a dictionary another thread changes, are left out and counted. In every case the rest of the row is kept.

In `attr` and `scope`, a value of the .NET types `sbyte`, `byte`, `short`, `ushort`, `int`, `uint`, `long`, `ulong`, `Int128`, `UInt128` and `decimal`, and a finite `float` or `double`, is a JSON number, and `true`, `false` and `null` are JSON's own. Any other value is a string, among them `NaN`, `Infinity` and a number of another type, such as a `BigInteger`. An integer beyond 2^53 is still a number, which a reader that holds every number as a double, such as one written in JavaScript, rounds.

The names in `attr` and `scope` are not fields of the row: they are the names the row's writer gave its values, and a name is something to filter or alert on only where its writer documents it. The server documents none of its own, and a later version may rename one, as it may reword a message. A plugin may document the names of its rows' values, which makes them part of that plugin's contract.

The log's own rows, such as `LOG_ROWS_DROPPED`, are JSON rows too, and so are the rows `--capture-wal-tail` and `--restore-server` write to standard error. A refusal at startup is one line of plain text on standard error in either format. Most refusals come before the log exists, an unknown `MNEMIC_LOG_FORMAT` among them. A plugin's refusal of its settings, and a storage or archive key the data directory does not fit, are refused once the log has opened. Where standard output and standard error are read together, as in a container's log, that one plain line may then follow JSON rows.

## Standalone server runtime

The standalone server runs the .NET server garbage collector with background collection and the runtime's dynamic heap-count adaptation, which starts the process on one heap and adds heaps as load grows. The runtime's own environment variables override the shipped configuration and are read once at process start:

| Variable | Effect |
|---|---|
| `DOTNET_gcServer` | `0` selects the workstation collector. |
| `DOTNET_gcConcurrent` | `0` makes full collections blocking. |
| `DOTNET_GCDynamicAdaptationMode` | `0` disables dynamic adaptation, so the server keeps one heap per processor it may use. |
| `DOTNET_GCHeapCount` | Hexadecimal upper bound on the number of heaps. |
| `DOTNET_GCHeapHardLimitPercent` | Hexadecimal share of physical or container memory the heap may commit. Inside a memory-limited container the default is 75%. |

## Memory and limits

Every database the server opens caches its pages and bounds its statements by the rules below.

### Memory

Page frames and decoded index nodes are cached in process memory. With `MNEMIC_BUFFER_POOL_BYTES` left at `0`, every database of the server shares one storage-cache budget, split evenly between page frames and decoded nodes:

```text
storage-cache budget = max(256 MiB, 50% of (available memory − 1 GiB))
```

The available memory is the runtime's, which honours a container's memory limit. 256 MiB is the default size of WiredTiger's cache. A database takes frames and nodes only as its working set needs them:

- A database that warms after the others filled the page-frame budget still grows to its fair share of it: the budget divided among the active databases, those that asked for a frame within the last second.
- Meanwhile a background pass takes cold, clean frames back from the databases above their share.
- A positive `MNEMIC_BUFFER_POOL_BYTES` gives each database a pool of its own of that capacity, and a node budget of its own as large, never below 64 MiB.

When `NodeCacheLoadCount` in `[Mnemic].[Metrics]` climbs with the write rate, the indexes' working set has outgrown the node budget. Set `MNEMIC_BUFFER_POOL_BYTES`, or raise it, to give each database a pool and a node budget of their own of that size.

The snapshot history budget, `MNEMIC_SNAPSHOT_HISTORY_BYTES`, is one budget for the whole server. A container's memory limit bounds its default, and opening more databases does not multiply it.

### Limits and background work

These limits bound what a statement holds and waits for, and how often expired rows are deleted. Every database of the standalone server runs with them. The lock wait and the migration drain are [settings](#locks-and-commits), and no setting changes the others:

| Limit | Value | What it bounds |
|---|---|---|
| In-memory query state, `MaxInMemoryStreamingState` in [`[Mnemic].[Capabilities]`](MqlReference/system-collections.md#mnemiccapabilities) | 64 MiB | The query state a statement keeps in memory before it spills or is refused, such as a hash join's build side, a window's partition or a covered range's candidates. A covered range past it fails with [`COVERED_STATE_LIMIT`](MqlReference/errors.md#covered_state_limit). An online index build that tracks more changes fails with [`ONLINE_BUILD_CAPACITY_EXCEEDED`](MqlReference/errors.md#online_build_capacity_exceeded). |
| Expiry sweep | 1 s | How often the engine deletes the rows an expiry index has expired. |
| Lock wait | 30,000 ms, or `MNEMIC_LOCK_TIMEOUT` | How long an operation waits for a lock before it fails with [`LOCK_TIMEOUT`](MqlReference/errors.md#lock_timeout). |
| Migration drain | 30,000 ms, or `MNEMIC_MIGRATION_DRAIN_TIMEOUT` | How long a migration, or another catalog change, waits for the statements already admitted to finish before it fails with [`LOCK_TIMEOUT`](MqlReference/errors.md#lock_timeout). |

### Vector-index cache

The Vamana vector-index plugin the image ships caches decoded adjacency pages in process memory, up to [`MNEMIC_VAMANA_PAGE_CACHE_BYTES`](#data-directory-plugins-and-log) for each database. Every vector index of the database shares those bytes, so a hot index takes the share a cold one leaves unused, and adding indexes adds no memory.

The default, `0`, takes:

- 32 MiB beside an automatic buffer pool;
- an eighth of the database's own buffer pool, `MNEMIC_BUFFER_POOL_BYTES / 8`, and at least 4 MiB.

An approximate search whose distinct page working set could exceed the cache declines to the exact path. The server's `/metrics` shows how often searches miss the cache as `mnemic_vector_ann_page_reads_total` and `mnemic_vector_ann_page_cache_hits_total` ([health and metrics](operations.md#health-and-metrics)).

### Vector-index builds

The Vamana vector-index plugin builds an index's graph in the background, on one core. The builds of all databases of the server share two bounds:

- [`MNEMIC_VAMANA_BUILD_THREADS`](#data-directory-plugins-and-log): how many run at once;
- [`MNEMIC_VAMANA_BUILD_MEMORY_BYTES`](#data-directory-plugins-and-log): how much memory they may need together, by an estimate the plugin makes before each.

A build that finds no room waits, and the smallest goes first. A build that needs more memory than the bound by itself still runs, alone.

## See also

- [Installation](installation.md)
- [Security](security.md)
- [Operations](operations.md)
- [Troubleshooting](troubleshooting.md#server-exits-with-configuration-code-2)
