# Installation

Install the Mnemic server as a container on a host of your own, and add a client to each application that connects to it.

## Before you start

- A Linux Docker host, `linux/amd64` or `linux/arm64`, with Docker Compose, for the server
- For an application, the runtime its client runs on, which [clients](#clients) lists for each language
- Windows x64 for Studio's desktop application and for embedded databases
- Room for two volumes on the Docker host, one for the databases and one for backups, which the compose file below creates

## Run the server

To run the server with Docker Compose on a Linux Docker host, work in a folder of its own:

1. Write a password for `sa` into `mnemic-root-password.txt`, readable by the container's user, UID `1654`:

   ```sh
   (umask 077 && head -c 24 /dev/urandom | base64 | tr '+/' '-_' > mnemic-root-password.txt)
   sudo chown root:1654 mnemic-root-password.txt
   sudo chmod 0440 mnemic-root-password.txt
   ```

   The file holds the password alone, and a line break at its end is ignored. `sudo cat mnemic-root-password.txt` prints the password, which a client or Studio's sign-in asks for.

2. Save this compose file as `compose.yaml`. It runs the server with a read-only root filesystem, no added privileges and a bounded log:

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

3. Start the server. To encrypt its databases, follow [Encrypt the databases and seal the backups](#encrypt-the-databases-and-seal-the-backups) instead, because the first start decides it:

   ```sh
   docker compose up --wait
   ```

   `--wait` starts the server in the background and returns once its health check passes. When the server refuses its configuration, `docker compose up` fails, saying the container `is unhealthy`, and the container restarts until `docker compose down` stops it. `docker compose logs mnemic` shows why ([server exits with configuration code 2](troubleshooting.md#server-exits-with-configuration-code-2)).

4. Check it worked. Run a statement inside the container with `mnemic-shell`, which connects as `sa` with the root password and needs no URL ([the shell](shell.md)):

   ```sh
   docker compose exec mnemic mnemic-shell -c "LIST DATABASE"
   ```

   It prints:

   ```text
    Name
   ------
   (0 rows)
   ```

   The server holds no database of yours yet.

5. Print the certificate fingerprint the server logs at every start. A client puts it in its URL's `?fingerprint=` to trust the server's self-signed certificate ([certificate fingerprints](security.md#certificate-fingerprints)):

   ```sh
   docker compose logs mnemic \
     | grep -o "certificate fingerprint [0-9A-F]\{64\}" \
     | tail -n 1 \
     | awk '{ print $3 }'
   ```

   The fingerprint is 64 hexadecimal digits, which the command prints alone. It prints:

   ```text
   <fingerprint>
   ```

`docker compose down` stops the server and keeps both volumes. `docker compose down --volumes` deletes them, with the databases and backups they hold.

## Use a certificate of your own

Give the server a certificate that a certificate authority issued for its host name when clients reach it by that name, as in production. A client then trusts the server through its system's trust store and the host name, with no fingerprint. The server's own self-signed certificate, `MNEMIC_TLS=auto`, suits development and a server that only your own clients reach ([certificate fingerprints](security.md#certificate-fingerprints)).

These steps run in the folder where you saved `compose.yaml`:

1. Get the certificate with its chain, here `fullchain.pem`, and its key, here `key.pem`, from your certificate authority. To try the steps without them, make a self-signed pair for `db.example.com`:

   ```sh
   openssl req -x509 \
     -newkey ec \
     -pkeyopt ec_paramgen_curve:P-256 \
     -nodes \
     -subj "/CN=db.example.com" \
     -addext "subjectAltName=DNS:db.example.com" \
     -days 90 \
     -keyout key.pem \
     -out fullchain.pem
   ```

2. Write them into a PFX file protected by a password, and the password into a file of its own. Make both readable by the container's user, UID `1654`:

   ```sh
   (umask 077 && head -c 24 /dev/urandom | base64 | tr '+/' '-_' > mnemic-tls-password.txt)
   openssl pkcs12 -export \
     -inkey key.pem \
     -in fullchain.pem \
     -passout file:mnemic-tls-password.txt \
     -out mnemic-tls.pfx
   sudo chown root:1654 mnemic-tls.pfx mnemic-tls-password.txt
   sudo chmod 0440 mnemic-tls.pfx mnemic-tls-password.txt
   ```

3. Replace `compose.yaml` with this one. It sets `MNEMIC_TLS=file` and gives the server the PFX file and its password as secrets, beside the root password:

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
         - MNEMIC_TLS=file
         - MNEMIC_TLS_CERT_FILE=/run/secrets/mnemic_tls_certificate
         - MNEMIC_TLS_CERT_PASSWORD_FILE=/run/secrets/mnemic_tls_password
         - MNEMIC_ROOT_PASSWORD_FILE=/run/secrets/mnemic_root_password
       secrets:
         - mnemic_root_password
         - mnemic_tls_certificate
         - mnemic_tls_password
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
     mnemic_tls_certificate:
       file: ./mnemic-tls.pfx
     mnemic_tls_password:
       file: ./mnemic-tls-password.txt

   volumes:
     mnemic-data:
     mnemic-backups:
   ```

4. Start the server with the new settings. Compose recreates its container:

   ```sh
   docker compose up --wait
   ```

5. Check it worked. The server's log names the certificate it presents, and Studio presents the same one:

   ```sh
   docker compose logs mnemic | grep -o "subject '[^']*'"
   ```

   It prints:

   ```text
   subject 'CN=db.example.com'
   ```

The server reads the PFX file only when it starts, and it never renews a certificate of your own. When your certificate authority renews it, write the new PFX file in place of the old one and recreate the container, which mounts the new file:

```sh
sudo openssl pkcs12 -export \
  -inkey key.pem \
  -in fullchain.pem \
  -passout file:mnemic-tls-password.txt \
  -out mnemic-tls.pfx.new
sudo chown root:1654 mnemic-tls.pfx.new
sudo chmod 0440 mnemic-tls.pfx.new
sudo mv mnemic-tls.pfx.new mnemic-tls.pfx
docker compose up --wait \
  --force-recreate mnemic
```

A start with a PFX file the server cannot serve exits with code `2`, with a message that names `MNEMIC_TLS_CERT_FILE` ([server exits with configuration code 2](troubleshooting.md#server-exits-with-configuration-code-2)). The server refuses a file without its private key, a certificate that is not valid now, and a password that does not open the file.

## Encrypt the databases and seal the backups

To encrypt the databases on the data volume, give the server a storage key before the volume's first start ([data at rest](security.md#data-at-rest)). To seal every backup the server writes, give it an archive key ([encrypted backups](backup-restore.md#encrypted-backups)). These steps run in the folder where you saved `compose.yaml`.

> [!WARNING]
> Keep a copy of both key files away from the Docker host. Without the storage key the server cannot open its databases, and without the archive key no backup it sealed can be restored.

Before you give the keys:

- A storage key fits a data directory only from its first start ([data at rest](security.md#data-at-rest)). On a data volume whose databases are not encrypted, the server exits with code `2` and prints `Invalid server configuration: MNEMIC_STORAGE_KEY_FILE is set, and the databases of the data directory '/data' are not encrypted (ENCRYPTION_DOWNGRADE).` ([`ENCRYPTION_DOWNGRADE`](MqlReference/errors.md#encryption_downgrade)).
- A server with a storage key has no [point-in-time recovery](wal-archiving-pitr.md), because an encrypted database cannot archive its WAL. With `MNEMIC_WAL_ARCHIVE_URI` set as well, the server exits with code `2` and prints `Invalid server configuration: MNEMIC_STORAGE_KEY_FILE and MNEMIC_WAL_ARCHIVE_URI cannot both be set`.
- A server with an archive key restores only sealed backups. A `RESTORE` of a backup written without the key fails with [`BACKUP_INVALID`](MqlReference/errors.md#backup_invalid) and `The backup is a bare database image, and an engine with an archive protector restores only backups sealed under its archive key` ([restore is rejected](troubleshooting.md#restore-is-rejected)).

1. Write the two key files, readable by the container's user, UID `1654`:

   ```sh
   [ -e mnemic-storage-key.txt ] ||
     (umask 077 && echo "$(cat /proc/sys/kernel/random/uuid) $(head -c 32 /dev/urandom | base64)" \
       > mnemic-storage-key.txt)
   [ -e mnemic-archive-key.txt ] ||
     (umask 077 && echo "archive-1 $(head -c 32 /dev/urandom | base64)" > mnemic-archive-key.txt)
   sudo chown root:1654 mnemic-storage-key.txt mnemic-archive-key.txt
   sudo chmod 0440 mnemic-storage-key.txt mnemic-archive-key.txt
   ```

   A key file holds a key on one line: its id, a space, and the base64 of 32 random bytes ([key files](configuration.md#key-files)). A storage key's id is a UUID, which the Linux kernel makes in `/proc/sys/kernel/random/uuid`, and the server refuses any other. An archive key's id is any name without blanks. `[ -e … ]` keeps a key file that exists, so running the step again never replaces a key the server uses.

2. Replace `compose.yaml` with this one, which adds the two keys as secrets beside the password. Compose mounts each secret read-only under `/run/secrets`. If you gave the server a certificate of your own above, keep its lines in this file too:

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
         - MNEMIC_STORAGE_KEY_FILE=/run/secrets/mnemic_storage_key
         - MNEMIC_ARCHIVE_KEY_FILE=/run/secrets/mnemic_archive_key
       secrets:
         - mnemic_root_password
         - mnemic_storage_key
         - mnemic_archive_key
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
     mnemic_storage_key:
       file: ./mnemic-storage-key.txt
     mnemic_archive_key:
       file: ./mnemic-archive-key.txt

   volumes:
     mnemic-data:
     mnemic-backups:
   ```

> [!CAUTION]
> `docker compose down --volumes` deletes the volumes and everything on them, and cannot be undone.

3. Start the server on new volumes. If you started it above without the keys, its volumes hold databases that are not encrypted, and the server refuses the storage key on them, with the `ENCRYPTION_DOWNGRADE` line above. Stop that server and delete its volumes, with every database and backup on them:

   ```sh
   docker compose down --volumes
   ```

   Then start the server:

   ```sh
   docker compose up --wait
   ```

4. Check it worked. Read whether the database `app` is encrypted, back it up, and read the backup's first eight bytes:

   ```sh
   docker compose exec mnemic mnemic-shell -d app \
     -c "FROM [Mnemic].[Capabilities] WHERE [Name] = 'Encryption' SELECT [Value]"
   docker compose exec mnemic mnemic-shell -d app \
     --format expanded \
     -c "BACKUP TO '/backups/app.mnemic'"
   docker compose exec mnemic head -c 8 /backups/app.mnemic
   ```

   It prints:

   ```text
    Value
   -------
    true
   (1 row)
   -[ RECORD 1 ]-------------------------------------
   Destination                  | /backups/app.mnemic
   SnapshotCommitSequenceNumber | <n>
   IsPointInTimeRecoveryCapable | false
   MNMBSEAL
   ```

   Connecting as `sa` to `app`, which the server does not have yet, creates the database. `true` says its storage is encrypted under the storage key. `--format expanded` prints the backup's row as a record, a line per column. `MNMBSEAL` is the header that begins a sealed backup, where an unsealed one begins with the database file's own header.

[Server exits with configuration code 2](troubleshooting.md#server-exits-with-configuration-code-2) and [restore is rejected](troubleshooting.md#restore-is-rejected) cover these refusals.

## Server container

The server image is `ghcr.io/mnemic/mnemic`, for `linux/amd64` and `linux/arm64`. A release publishes it only after the image passed its qualification, under these tags:

| Tag | Names |
|---|---|
| `:<version>`, such as `:1.0.0` | That release. A published version is never replaced. |
| `:<major>.<minor>`, such as `:1.0` | The newest release of that line. |
| `:1` | The newest 1.x release, which every compose file in this manual runs. |
| `:latest` | The newest release. |

`:1` takes each 1.x release when the container is recreated from a newly pulled image, which [compatibility within 1.x](compatibility.md#compatibility-within-1x) allows. Name a `:<version>` instead to decide when you [upgrade](upgrade.md#upgrade-the-server).

The server listens on every interface inside the container, on these ports:

| Port | Serves | The compose file publishes it |
|---|---|---|
| `5150` | Database connections, over TLS | On `127.0.0.1` |
| `5151` | Health and metrics over HTTP, on loopback inside the container unless `MNEMIC_DIAGNOSTICS_ADDRESS` names another address ([health and metrics](operations.md#health-and-metrics)) | No. The image's health check reads it inside the container. |
| `5152` | Studio, over HTTPS with the server's own certificate ([Studio](studio.md)) | On `127.0.0.1` |

The compose file publishes both ports on `127.0.0.1`, so only programs on the Docker host reach them. To admit clients on other hosts, publish `"5150:5150"` instead, which Docker opens past the host's firewall ([network exposure](security.md#network-exposure)).

The container:

- runs as UID/GID `1654`;
- holds the server, the shell `mnemic-shell` on its `PATH` ([the shell](shell.md)), and the Vamana vector-index and Studio plugins in `/app/plugins`, the default plugin folder (`MNEMIC_PLUGIN_DIR` points elsewhere);
- stores database state under `/data`;
- keeps backups in `/backups`, a volume of its own, so `BACKUP TO '/backups/app.mnemic'` writes a backup apart from the databases it protects ([back up and restore](backup-restore.md));
- supports a read-only root filesystem with writable `/data`, `/backups` and `/tmp`;
- keeps its temporary files, such as sort and index-build spill, in `/data/spill` on the data volume rather than the small `/tmp` tmpfs ([`--spill-dir`](configuration.md#standalone-server-arguments) moves them);
- keeps its log in `/data/logs` on the data volume as well as on standard output, because Docker deletes a container's log with the container ([server log](configuration.md#standalone-server-log));
- runs the .NET server garbage collector within the container's processor and memory limits, from which the runtime derives its heap limit and the server its default [admission budget](configuration.md#memory-settings) ([runtime settings](configuration.md#standalone-server-runtime));
- handles `SIGTERM` with a graceful checkpoint and shutdown.

One server runs on a data volume, and holds `/data/mnemic.lock` while it runs ([data directory](operations.md#data-directory)). A second server started on the same volume exits with code `2` and prints `Invalid server configuration: the data directory '/data' is in use by another Mnemic server (one server per data directory).`

The server requires exactly one of `MNEMIC_ROOT_PASSWORD` or `MNEMIC_ROOT_PASSWORD_FILE`, the password of the built-in `sa` user. It makes a self-signed TLS certificate on its first start unless it is given one of your own ([use a certificate of your own](#use-a-certificate-of-your-own)).

## Clients

Install the client for your application's language from that language's registry:

| Language | Package | Registry | Install | Runtimes |
|---|---|---|---|---|
| [.NET](Clients/DotNet/README.md) | `Mnemic.Client.Remote` | NuGet | `dotnet add package Mnemic.Client.Remote` | .NET 11 |
| [TypeScript](Clients/TypeScript/README.md) | `@mnemic/client` | npm and JSR | `npm install @mnemic/client` | Node.js 22.12 or later, Bun, Deno and Cloudflare Workers |
| [Python](Clients/Python/README.md) | `mnemic` | PyPI | `pip install mnemic` | CPython 3.11 or later |
| [Go](Clients/Go/README.md) | `mnemic.io/go` | The Go module proxy | `go get mnemic.io/go` | Go 1.26 or later |
| [Java](Clients/Java/README.md) | `io.mnemic:mnemic-client` | Maven Central | `implementation("io.mnemic:mnemic-client:<version>")` in Gradle's dependencies | Java 21 or later |
| [Rust](Clients/Rust/README.md) | `mnemic` | crates.io | `cargo add mnemic` | Rust 1.88 or later |
| [PHP](Clients/PHP/README.md) | `mnemic/client` | Packagist | `composer require mnemic/client` | PHP 8.3 or later, 64-bit |

Each guide's *Install* says what else its client needs and which packages sit beside it. The Rust client's async API runs on tokio, the PHP client's TLS needs `ext-openssl`, and some clients keep OpenTelemetry, Kotlin coroutines or their code generator in packages of their own. Bun and Deno install the npm package, and Deno can also take it from JSR. [Compatibility](compatibility.md#client-packages) says how each package is versioned.

## .NET packages

In the project folder of a .NET application that connects to a server, add the remote client:

```shell no-run
dotnet add package Mnemic.Client.Remote
```

In the project folder of a .NET application that keeps an embedded database in its own process, add the in-process client:

```shell no-run
dotnet add package Mnemic.Client.InProcess
```

These entry packages bring their required Mnemic contracts, and the in-process client its language engine, storage engine and production providers, transitively. Do not add internal provider packages unless the application is deliberately composing the engine. The [.NET client](Clients/DotNet/README.md) describes both.

## Studio

Studio is the server's administration tool. The server serves it in a browser on port `5152`, where it connects to that server. Its Windows desktop application connects to any server, and its Setup is [`MnemicStudio-win-Setup.exe`](https://downloads.mnemic.io/studio/MnemicStudio-win-Setup.exe). [Studio](studio.md) says how to open it in a browser and how to install the desktop application.

## See also

- [Configuration](configuration.md)
- [Security](security.md)
- [Operations](operations.md)
- [Back up and restore](backup-restore.md)
- [Upgrade](upgrade.md)
- [Troubleshooting](troubleshooting.md)
